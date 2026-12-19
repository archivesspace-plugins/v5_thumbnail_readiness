require_relative 'changes'

module V5ThumbnailReadiness
  module Remediation
    # multiple_thumbnails and accession_representatives: one Y per record makes that instance the only
    # representative one
    class RepresentativeChanges < Changes
      RECORD_TABLES = {'resource' => :resource, 'archival_object' => :archival_object, 'accession' => :accession}.freeze

      def initialize(writer, results, report)
        super(writer, results)
        @allowed = report == Reports::ACCESSION_REPRESENTATIVES ? %w[accession] : %w[resource archival_object]
      end

      def apply(rows)
        rows.group_by { |_, row| row['record_uri'] }.each do |uri, group|
          types = group.map { |_, row| row['record_type'] }.uniq
          next result(group, 'error', "record_type must be #{@allowed.join(' or ')}") unless types.length == 1 && @allowed.include?(types.first)

          chosen = group.select { |_, row| yes?(row['make_representative']) }
          next result(group, 'unchanged', 'no Y in make_representative') if chosen.empty?
          next result(group, 'error', 'more than one Y in make_representative') if chosen.length > 1

          change(group) { change_representative(uri, RECORD_TABLES.fetch(types.first), group, chosen.first[1]) }
        end
      end

      private

      def change_representative(uri, table, rows, chosen)
        record_id = id_from_uri(uri, table)
        fk = :"#{table}_id"
        by_key = keyed_instances(record_id, fk)

        # Only instances with a row are compared: rows may be deleted, and the lock version catches edits
        present = rows.map { |_, row| instance_key(row) }
        reported = rows.select { |_, row| yes?(row['current_representative']) }.map { |_, row| instance_key(row) }.sort
        current = by_key.select { |_, i| i[:is_representative] == 1 }.keys.sort
        return [:skipped, 'representative instances changed since the report'] unless reported == (current & present).sort

        target = by_key[instance_key(chosen)]
        return [:error, "no instance #{instance_key(chosen)} on the record"] unless target
        return [:unchanged, 'already the only representative instance'] if current == [instance_key(chosen)]

        replaced = current - [instance_key(chosen)]
        done = "#{instance_key(chosen)} representative#{replaced.empty? ? '' : " instead of #{replaced.join(', ')}"}"
        @writer.bump_lock_version!(table, record_id, rows.first[1]['record_lock_version'])
        return [:changed, "would make #{done}"] if @writer.dry_run?

        db[:instance].where(fk => record_id).update(:is_representative => nil)
        db[:instance].where(:id => target[:id]).update(:is_representative => 1)
        @writer.touch_record(table, record_id)
        [:changed, "made #{done}"]
      end

      # "<digital object uri>#<n-th instance of it on the record>" => instance row
      def keyed_instances(record_id, fk)
        instances = db[:instance].join(:instance_do_link_rlshp, :instance_id => :id)
                      .where(Sequel.qualify(:instance, fk) => record_id).order(Sequel.qualify(:instance, :id))
                      .select(Sequel.qualify(:instance, :id), Sequel.qualify(:instance, :is_representative),
                              Sequel.qualify(:instance_do_link_rlshp, :digital_object_id)).all
        seen = Hash.new(0)
        repos = db[:digital_object].where(:id => instances.map { |i| i[:digital_object_id] }).to_hash(:id, :repo_id)
        instances.each_with_object({}) do |i, h|
          do_id = i[:digital_object_id]
          h["/repositories/#{repos[do_id]}/digital_objects/#{do_id}##{seen[do_id] += 1}"] = i
        end
      end

      def instance_key(row)
        "#{row['digital_object_uri']}##{row['instance_occurrence']}"
      end
    end
  end
end
