require_relative 'changes'

module V5ThumbnailReadiness
  module Remediation
    # publication_mismatch: publish or unsuppress digital objects and components, unpublish file versions
    class PublicationChanges < Changes
      def apply(rows)
        rows.group_by { |_, row| row['hidden_record_uri'] }.each do |uri, group|
          publish = group.any? { |_, row| yes?(row['publish']) }
          unsuppress = group.any? { |_, row| yes?(row['unsuppress']) }
          unless publish || unsuppress
            # Rows marked only to unpublish their file version get that result below
            idle = group.reject { |_, row| yes?(row['unpublish_file_version']) }
            result(idle, 'unchanged', 'no Y in publish, unsuppress or unpublish_file_version') unless idle.empty?
            next
          end

          change(group) { change_publication(uri, group.first[1], publish, unsuppress) }
        end

        rows.select { |_, row| yes?(row['unpublish_file_version']) }.group_by { |_, row| row['file_version_id'] }.each do |id, group|
          change(group) { unpublish_file_version(Integer(id), group.map { |_, row| row }) }
        end

        warn_still_hidden(rows)
      end

      private

      def change_publication(uri, row, publish, unsuppress)
        table = row['hidden_record_type'] == 'digital_object_component' ? :digital_object_component : :digital_object
        id = id_from_uri(uri, table)
        current = db[table].where(:id => id).select(:publish, :suppressed).first
        return [:error, 'no longer exists'] unless current

        # spreadsheets save the report's true and false as TRUE and FALSE
        reported = [yes?(row['hidden_record_published']), yes?(row['hidden_record_suppressed'])]
        return [:skipped, 'published or suppressed changed since the report'] unless reported == [current[:publish] == 1, current[:suppressed] == 1]

        changes = {}
        changes[:publish] = 1 if publish && current[:publish] != 1
        changes[:suppressed] = 0 if unsuppress && current[:suppressed] == 1
        return [:unchanged, 'already published and unsuppressed'] if changes.empty?

        @writer.bump_lock_version!(table, id, row['hidden_record_lock_version'])
        done = changes.keys.map { |k| k == :publish ? 'published' : 'unsuppressed with its components and links' }.join(' and ')
        return [:changed, "would be #{done}"] if @writer.dry_run?

        db[table].where(:id => id).update(:publish => 1) if changes.key?(:publish)
        @writer.unsuppress!(table, id) if changes.key?(:suppressed)
        @writer.touch_digital_record(table, id)
        [:changed, done]
      end

      # The file version must still belong to the row's digital object or one of its components, and its
      # owner must be unchanged since the report
      def unpublish_file_version(id, rows)
        reported = rows.map { |row| row.values_at('digital_object_uri', 'file_version_owner_lock_version') }.uniq
        return [:error, "file version #{id}: rows disagree on digital_object_uri or file_version_owner_lock_version"] unless reported.length == 1

        do_uri, owner_lock_version = reported.first
        fv = db[:file_version].where(:id => id).select(:publish, :is_representative, :digital_object_id, :digital_object_component_id).first
        return [:error, "file version #{id} no longer exists (saving its digital object replaces file versions): run the report again"] unless fv

        owner_table, owner_id = fv[:digital_object_component_id] ? [:digital_object_component, fv[:digital_object_component_id]] : [:digital_object, fv[:digital_object_id]]
        do_id = owner_table == :digital_object ? owner_id : db[:digital_object_component].where(:id => owner_id).get(:root_record_id)
        return [:error, "file version #{id} does not belong to #{do_uri}"] unless do_id == id_from_uri(do_uri, :digital_object)
        return [:unchanged, "file version #{id} already unpublished"] unless fv[:publish] == 1

        @writer.bump_lock_version!(owner_table, owner_id, owner_lock_version)
        # ArchivesSpace does not save an unpublished representative file version
        done = "unpublished#{fv[:is_representative] == 1 ? ' and no longer representative' : ''}"
        return [:changed, "file version #{id} would be #{done}"] if @writer.dry_run?

        db[:file_version].where(:id => id).update(:publish => 0, :is_representative => nil)
        @writer.touch_digital_record(owner_table, owner_id)
        [:changed, "file version #{id} #{done}"]
      end

      # An image whose chain keeps an unpublished or suppressed record, and whose file version stays
      # published, will not show in v5
      def warn_still_hidden(rows)
        changed = @results.changed_row_numbers
        unsuppressed = rows.select { |n, row| changed.include?(n) && yes?(row['unsuppress']) }.map { |_, row| row['hidden_record_uri'] }
        rows.group_by { |_, row| row.values_at('record_uri', 'image_path', 'digital_object_uri', 'file_version_id') }.each do |(record_uri, path, do_uri, fv_id), group|
          next unless group.any? { |n, row| changed.include?(n) && (yes?(row['publish']) || yes?(row['unsuppress'])) }
          next if group.any? { |n, row| changed.include?(n) && yes?(row['unpublish_file_version']) }
          next if group.all? { |n, row| fixed_row?(n, row, changed, unsuppressed) }

          @warnings << "#{record_uri}: the #{path} image of #{do_uri} (file version #{fv_id}) still won't show in v5: part of it stays unpublished or suppressed"
        end
      end

      # Unsuppressing a record also unsuppresses everything below it, so a component counts as unsuppressed
      # when it, its digital object or one of its ancestors was
      def fixed_row?(number, row, changed, unsuppressed)
        published = yes?(row['hidden_record_published']) || (changed.include?(number) && yes?(row['publish']))
        shown = !yes?(row['hidden_record_suppressed']) || !(covering_uris(row) & unsuppressed).empty?
        published && shown
      end

      def covering_uris(row)
        uris = [row['hidden_record_uri']]
        return uris unless row['hidden_record_type'] == 'digital_object_component'

        uris << row['digital_object_uri']
        id = row['hidden_record_uri'][%r{/digital_object_components/(\d+)\z}, 1]
        while id && (id = db[:digital_object_component].where(:id => Integer(id)).get(:parent_id))
          uris << @writer.uris.uri_for(:digital_object_component, id)
        end
        uris
      end
    end
  end
end
