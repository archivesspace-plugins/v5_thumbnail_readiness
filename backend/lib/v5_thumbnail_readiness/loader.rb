require 'json'
require 'set'
require_relative 'model'

module V5ThumbnailReadiness
  # Reads records, their digital object instances and digital objects with plain Sequel, in batches, across
  # the repositories asked for. Read-only.
  class Loader
    BATCH = Integer(ENV.fetch('V5_THUMBNAIL_READINESS_BATCH_SIZE', '500'))
    FILE_URI_PREFIX = 512 # enough to tell the scheme, since data: URIs can be megabytes
    # Digital objects read are kept for the records that share them, up to this many, then read again
    CACHE_LIMIT = 10 * BATCH

    attr_reader :repositories

    # repo_ids: empty for all repositories
    def initialize(db, repo_ids = [])
      @db = db
      repos = db[:repository].exclude(:repo_code => '_archivesspace').select(:id, :repo_code)
      repos = repos.where(:id => repo_ids) unless repo_ids.empty?
      @repositories = repos.to_hash(:id, :repo_code)
      @enum_values = db[:enumeration_value].to_hash(:id, :value)
      @digital_objects = {}
    end

    # Ids of the records of type (:resource, :archival_object, :accession) with a digital object instance
    def record_ids_with_instances(type)
      @db[:instance].join(:instance_do_link_rlshp, :instance_id => :id)
        .join(type, :id => Sequel.qualify(:instance, :"#{type}_id"))
        .where(Sequel.qualify(type, :repo_id) => @repositories.keys)
        .select(Sequel.qualify(:instance, :"#{type}_id")).distinct.map(:"#{type}_id").sort
    end

    # Ids of the resources with an archival object that has a digital object instance
    def resource_ids_with_tree_instances
      @db[:instance].join(:instance_do_link_rlshp, :instance_id => :id)
        .join(:archival_object, :id => Sequel.qualify(:instance, :archival_object_id))
        .where(Sequel.qualify(:archival_object, :repo_id) => @repositories.keys)
        .select(Sequel.qualify(:archival_object, :root_record_id)).distinct.map(:root_record_id).sort
    end

    def each_record(type, ids, &block)
      ids.each_slice(BATCH) { |slice| records(type, slice).each(&block) }
    end

    # The resource's archival objects, with their digital object instances
    def tree(resource)
      ids = @db[:archival_object].where(:root_record_id => resource.id).select_map(:id)
      ids.each_slice(BATCH).flat_map { |slice| records(:archival_object, slice) }
    end

    def records(type, ids)
      instances = instances_by_record(type, ids)
      marked = Set.new(@db[:instance].where(:"#{type}_id" => ids, :is_representative => 1).select_map(:"#{type}_id"))
      @db[type].where(:id => ids).order(:id).select(*record_columns(type)).map do |row|
        Record.new(type: type, id: row[:id], repo_id: row[:repo_id], title: title(type, row),
                   identifier: identifier(type, row), publish: row[:publish] == 1, suppressed: row[:suppressed] == 1,
                   lock_version: row[:lock_version], parent_id: row[:parent_id], position: row[:position],
                   root_record_id: row[:root_record_id], instances: instances.fetch(row[:id], []),
                   any_representative: marked.include?(row[:id]))
      end
    end

    def repository_code(repo_id)
      @repositories[repo_id]
    end

    def digital_object(id)
      @digital_objects.clear if @digital_objects.size > CACHE_LIMIT
      load_digital_objects([id]) unless @digital_objects.key?(id)
      @digital_objects[id]
    end

    private

    def record_columns(type)
      common = %i[id repo_id publish suppressed lock_version]
      case type
      when :archival_object then common + %i[display_string title component_id ref_id parent_id position root_record_id]
      when :resource then common + %i[title identifier]
      else common + %i[title display_string identifier]
      end
    end

    def title(type, row)
      type == :resource ? row[:title] : (row[:display_string] || row[:title])
    end

    def identifier(type, row)
      return row[:component_id] || row[:ref_id] if type == :archival_object

      parts = JSON.parse(row[:identifier].to_s) rescue [row[:identifier]]
      Array(parts).compact.reject { |p| p.to_s.empty? }.join('-')
    end

    # { record id => [Instance] }, instances in id order
    def instances_by_record(type, ids)
      fk = :"#{type}_id"
      @digital_objects.clear if @digital_objects.size > CACHE_LIMIT
      rows = @db[:instance].join(:instance_do_link_rlshp, :instance_id => :id)
               .where(Sequel.qualify(:instance, fk) => ids)
               .order(Sequel.qualify(:instance, :id))
               .select(Sequel.qualify(:instance, :id), Sequel.qualify(:instance, fk), Sequel.qualify(:instance, :is_representative),
                       Sequel.qualify(:instance_do_link_rlshp, :digital_object_id))
               .all
      load_digital_objects(rows.map { |r| r[:digital_object_id] }.uniq.reject { |id| @digital_objects.key?(id) })
      rows.group_by { |r| r[fk] }.each_with_object({}) do |(record_id, list), h|
        h[record_id] = list.map do |r|
          Instance.new(id: r[:id], is_representative: r[:is_representative] == 1,
                       digital_object: @digital_objects.fetch(r[:digital_object_id]))
        end
      end
    end

    def load_digital_objects(ids)
      ids.each_slice(BATCH) do |slice|
        file_versions = file_versions(:digital_object_id, slice)
        components = components(slice)
        @db[:digital_object].where(:id => slice).select(:id, :repo_id, :title, :publish, :suppressed, :lock_version).each do |row|
          @digital_objects[row[:id]] = DigitalObject.new(
            id: row[:id], repo_id: row[:repo_id], title: row[:title], publish: row[:publish] == 1,
            suppressed: row[:suppressed] == 1, lock_version: row[:lock_version],
            file_versions: file_versions.fetch(row[:id], []), components: components.fetch(row[:id], [])
          )
        end
      end
    end

    # { digital object id => [Component] }
    def components(digital_object_ids)
      rows = @db[:digital_object_component].where(:root_record_id => digital_object_ids)
               .select(:id, :root_record_id, :parent_id, :position, :publish, :suppressed, :lock_version).all
      file_versions = rows.map { |r| r[:id] }.each_slice(BATCH).each_with_object({}) do |slice, h|
        h.update(file_versions(:digital_object_component_id, slice))
      end
      rows.group_by { |r| r[:root_record_id] }.each_with_object({}) do |(do_id, list), h|
        h[do_id] = list.map do |r|
          Component.new(id: r[:id], parent_id: r[:parent_id], position: r[:position], publish: r[:publish] == 1,
                        suppressed: r[:suppressed] == 1, lock_version: r[:lock_version],
                        file_versions: file_versions.fetch(r[:id], []))
        end
      end
    end

    # { owner id => [FileVersion] } in id order. publish stays the raw column value (see Legacy)
    def file_versions(owner_column, owner_ids)
      @db[:file_version].where(owner_column => owner_ids).order(:id)
        .select(:id, owner_column, :publish, :is_representative, :use_statement_id, :xlink_show_attribute_id, :file_format_name_id,
                Sequel.function(:substring, :file_uri, 1, FILE_URI_PREFIX).as(:file_uri))
        .all.group_by { |r| r[owner_column] }
        .each_with_object({}) do |(owner_id, list), h|
          h[owner_id] = list.map do |r|
            FileVersion.new(id: r[:id], file_uri: r[:file_uri], publish: r[:publish],
                            is_representative: r[:is_representative] == 1,
                            use_statement: @enum_values[r[:use_statement_id]],
                            xlink_show: @enum_values[r[:xlink_show_attribute_id]],
                            file_format_name: @enum_values[r[:file_format_name_id]])
          end
        end
    end
  end
end
