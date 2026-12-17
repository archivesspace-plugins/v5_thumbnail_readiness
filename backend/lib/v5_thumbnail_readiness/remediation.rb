require_relative 'reports'

module V5ThumbnailReadiness
  # Applies an edited report CSV. Each record (or, for publication, each digital object, component and
  # file version) is checked and changed in its own transaction: the lock version and the flags the report
  # showed must still be in the database, otherwise that record is skipped and the others go ahead.
  # Writes plain SQL, like the v5 migrations do, so instance ids stay and old records need not pass
  # today's validation. Changed records get a new lock version and system_mtime, so they are reindexed.
  class Remediation
    # status: changed (would change in a dry run), unchanged, skipped, error
    Result = Struct.new(:row_numbers, :status, :message, keyword_init: true)
    # Worst first
    STATUS_ORDER = ['error', 'skipped', 'changed', 'would change', 'unchanged'].freeze

    RECORD_TABLES = {'resource' => :resource, 'archival_object' => :archival_object, 'accession' => :accession}.freeze

    attr_reader :results, :changed_uris, :warnings

    def initialize(db, rows, username:, dry_run:)
      @db = db
      @rows = rows
      @username = username
      @dry_run = dry_run
      @results = []
      @changed_uris = []
      @warnings = []
      @bumps = Hash.new(0)
    end

    def report
      @report ||= begin
        reports = @rows.map { |row| row['report'] }.uniq
        raise ArgumentError, 'The file has no rows' if @rows.empty?
        raise ArgumentError, "The file is not a report of this plugin (column \"report\": #{reports.join(', ')})" unless reports.length == 1 && Reports::ALL.include?(reports.first)
        raise ArgumentError, "The resource cover report has nothing to apply: follow the workarounds in #{Reports.readme(Reports::RESOURCE_COVER)}" if reports.first == Reports::RESOURCE_COVER

        missing = Reports::COLUMNS[reports.first] - @rows.first.keys
        raise ArgumentError, "Columns missing: #{missing.join(', ')}" unless missing.empty?

        reports.first
      end
    end

    def run
      report == Reports::PUBLICATION_MISMATCH ? apply_publication : apply_representatives
      self
    end

    # Each row once, by the status its result CSV row shows
    def summary
      row_statuses.values.group_by(&:first).map { |status, list| [status, list.length] }.to_h
    end

    # Row number (header = 1) => [status, message]. A row with several results (publish, then unpublish a
    # file version) gets the worst status and every message.
    def row_statuses
      @results.each_with_object({}) do |r, h|
        r.row_numbers.each do |n|
          status, message = h[n]
          h[n] = status ? [[status, r.status].min_by { |s| STATUS_ORDER.index(s) }, "#{message}; #{r.message}"] : [r.status, r.message]
        end
      end
    end

    private

    # [row number (header = 1), row]
    def numbered
      @numbered ||= @rows.each_with_index.map { |row, i| [i + 2, row] }
    end

    def result(rows, status, message)
      @results << Result.new(row_numbers: rows.map { |n, _| n }, status: status, message: message)
    end

    def yes?(value)
      value.to_s.strip.casecmp('y').zero?
    end

    # --- Representative instances (multiple_thumbnails, accession_representatives)

    def apply_representatives
      allowed = report == Reports::ACCESSION_REPRESENTATIVES ? %w[accession] : %w[resource archival_object]
      numbered.group_by { |_, row| row['record_uri'] }.each do |uri, rows|
        types = rows.map { |_, row| row['record_type'] }.uniq
        next result(rows, 'error', "record_type must be #{allowed.join(' or ')}") unless types.length == 1 && allowed.include?(types.first)

        chosen = rows.select { |_, row| yes?(row['make_representative']) }
        next result(rows, 'unchanged', 'no Y in make_representative') if chosen.empty?
        next result(rows, 'error', 'more than one Y in make_representative') if chosen.length > 1

        transaction(rows) { change_representative(uri, RECORD_TABLES.fetch(types.first), rows, chosen.first[1]) }
      end
    end

    def change_representative(uri, table, rows, chosen)
      record_id = id_from_uri(uri, table)
      fk = :"#{table}_id"
      instances = @db[:instance].join(:instance_do_link_rlshp, :instance_id => :id)
                    .where(Sequel.qualify(:instance, fk) => record_id).order(Sequel.qualify(:instance, :id))
                    .select(Sequel.qualify(:instance, :id), Sequel.qualify(:instance, :is_representative),
                            Sequel.qualify(:instance_do_link_rlshp, :digital_object_id)).all
      by_key = keyed_instances(instances)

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
      lock!(table, record_id, rows.first[1]['record_lock_version'])
      return [:changed, "would make #{done}"] if @dry_run

      @db[:instance].where(fk => record_id).update(:is_representative => nil)
      @db[:instance].where(:id => target[:id]).update(:is_representative => 1)
      touch_record(table, record_id)
      [:changed, "made #{done}"]
    end

    # "<digital object uri>#<n-th instance of it on the record>" => instance row
    def keyed_instances(instances)
      seen = Hash.new(0)
      repos = @db[:digital_object].where(:id => instances.map { |i| i[:digital_object_id] }).to_hash(:id, :repo_id)
      instances.each_with_object({}) do |i, h|
        do_id = i[:digital_object_id]
        h["/repositories/#{repos[do_id]}/digital_objects/#{do_id}##{seen[do_id] += 1}"] = i
      end
    end

    def instance_key(row)
      "#{row['digital_object_uri']}##{row['instance_occurrence']}"
    end

    # --- Publication (publication_mismatch)

    def apply_publication
      rows = numbered
      rows.group_by { |_, row| row['hidden_record_uri'] }.each do |uri, group|
        publish = group.any? { |_, row| yes?(row['publish']) }
        unsuppress = group.any? { |_, row| yes?(row['unsuppress']) }
        unless publish || unsuppress
          # Rows marked only to unpublish their file version get that result below
          idle = group.reject { |_, row| yes?(row['unpublish_file_version']) }
          result(idle, 'unchanged', 'no Y in publish, unsuppress or unpublish_file_version') unless idle.empty?
          next
        end

        transaction(group) { change_publication(uri, group.first[1], publish, unsuppress) }
      end

      rows.select { |_, row| yes?(row['unpublish_file_version']) }.group_by { |_, row| row['file_version_id'] }.each do |id, group|
        transaction(group) { unpublish_file_version(Integer(id), group.map { |_, row| row }) }
      end

      warn_still_hidden(rows)
    end

    def change_publication(uri, row, publish, unsuppress)
      table = row['hidden_record_type'] == 'digital_object_component' ? :digital_object_component : :digital_object
      id = id_from_uri(uri, table)
      current = @db[table].where(:id => id).select(:publish, :suppressed).first
      return [:error, 'no longer exists'] unless current

      reported = [row['hidden_record_published'] == 'true', row['hidden_record_suppressed'] == 'true']
      return [:skipped, 'published or suppressed changed since the report'] unless reported == [current[:publish] == 1, current[:suppressed] == 1]

      changes = {}
      changes[:publish] = 1 if publish && current[:publish] != 1
      changes[:suppressed] = 0 if unsuppress && current[:suppressed] == 1
      return [:unchanged, 'already published and unsuppressed'] if changes.empty?

      lock!(table, id, row['hidden_record_lock_version'])
      links = changes.key?(:suppressed) && table == :digital_object ? suppressed_links(id) : []
      done = changes.keys.map { |k| k == :publish ? 'published' : 'unsuppressed' }.join(' and ')
      done += " with #{links.length} instance link#{links.length == 1 ? '' : 's'}" unless links.empty?
      return [:changed, "would be #{done}"] if @dry_run

      @db[table].where(:id => id).update(changes)
      @db[:instance_do_link_rlshp].where(:id => links).update(:suppressed => 0, :system_mtime => now) unless links.empty?
      touch_digital_record(table, id)
      [:changed, done]
    end

    # Suppressing a digital object suppressed its instance links too; those of records that are not
    # suppressed themselves are unsuppressed with it
    def suppressed_links(digital_object_id)
      @db[:instance_do_link_rlshp].join(:instance, :id => :instance_id)
        .where(Sequel.qualify(:instance_do_link_rlshp, :digital_object_id) => digital_object_id,
               Sequel.qualify(:instance_do_link_rlshp, :suppressed) => 1)
        .select(Sequel.qualify(:instance_do_link_rlshp, :id), :resource_id, :archival_object_id, :accession_id).all
        .reject { |link| owner_suppressed?(link) }.map { |link| link[:id] }
    end

    def owner_suppressed?(link)
      %i[resource archival_object accession].any? do |t|
        link[:"#{t}_id"] && @db[t].where(:id => link[:"#{t}_id"]).get(:suppressed) == 1
      end
    end

    # The file version must still belong to the row's digital object or one of its components, and its
    # owner must be unchanged since the report
    def unpublish_file_version(id, rows)
      reported = rows.map { |row| row.values_at('digital_object_uri', 'file_version_owner_lock_version') }.uniq
      return [:error, "file version #{id}: rows disagree on digital_object_uri or file_version_owner_lock_version"] unless reported.length == 1

      do_uri, owner_lock_version = reported.first
      fv = @db[:file_version].where(:id => id).select(:publish, :digital_object_id, :digital_object_component_id).first
      return [:error, "file version #{id} no longer exists (saving its digital object replaces file versions): run the report again"] unless fv

      owner_table, owner_id = fv[:digital_object_component_id] ? [:digital_object_component, fv[:digital_object_component_id]] : [:digital_object, fv[:digital_object_id]]
      do_id = owner_table == :digital_object ? owner_id : @db[:digital_object_component].where(:id => owner_id).get(:root_record_id)
      return [:error, "file version #{id} does not belong to #{do_uri}"] unless do_id == id_from_uri(do_uri, :digital_object)
      return [:unchanged, "file version #{id} already unpublished"] unless fv[:publish] == 1

      lock!(owner_table, owner_id, owner_lock_version)
      return [:changed, "file version #{id} would be unpublished"] if @dry_run

      @db[:file_version].where(:id => id).update(:publish => 0)
      touch_digital_record(owner_table, owner_id)
      [:changed, "file version #{id} unpublished"]
    end

    # An image whose chain keeps an unpublished or suppressed record, and whose file version stays
    # published, will not show in v5
    def warn_still_hidden(rows)
      changed = @results.select { |r| ['changed', 'would change'].include?(r.status) }.flat_map(&:row_numbers)
      rows.group_by { |_, row| row.values_at('record_uri', 'image_path', 'digital_object_uri', 'file_version_id') }.each do |(record_uri, path, do_uri, fv_id), group|
        next unless group.any? { |n, row| changed.include?(n) && (yes?(row['publish']) || yes?(row['unsuppress'])) }
        next if group.any? { |n, row| changed.include?(n) && yes?(row['unpublish_file_version']) }
        next if group.all? { |n, row| fixed_row?(n, row, changed) }

        @warnings << "#{record_uri}: the #{path} image of #{do_uri} (file version #{fv_id}) still won't show in v5: part of it stays unpublished or suppressed"
      end
    end

    def fixed_row?(number, row, changed)
      return false unless changed.include?(number)

      (row['hidden_record_published'] == 'true' || yes?(row['publish'])) &&
        (row['hidden_record_suppressed'] != 'true' || yes?(row['unsuppress']))
    end

    # --- Shared

    # Dry runs and records that are not changed roll back
    def transaction(rows)
      outcome = nil
      @pending_bumps = []
      @db.transaction(:savepoint => true) do
        outcome = yield
        raise Sequel::Rollback if @dry_run || outcome.first != :changed
      end
      @pending_bumps.each { |key| @bumps[key] += 1 } if outcome.first == :changed && !@dry_run
      status = outcome[0] == :changed && @dry_run ? 'would change' : outcome[0].to_s
      result(rows, status, outcome[1])
    rescue LockError => e
      result(rows, 'skipped', e.message)
    rescue StandardError => e
      result(rows, 'error', "#{e.class}: #{e.message}")
    end

    class LockError < StandardError; end

    # Fails unless the lock version is the one in the report, plus this run's own earlier changes (a digital
    # object published here, then one of its file versions unpublished); bumps it
    def lock!(table, id, expected)
      expected = Integer(expected) + @bumps[[table, id]]
      updated = @db[table].where(:id => id, :lock_version => expected)
                  .update(:lock_version => Sequel.+(:lock_version, 1), :system_mtime => now, :user_mtime => now,
                          :last_modified_by => @username)
      raise LockError, "#{uri_for(table, id)} changed since the report (lock version)" unless updated == 1

      @pending_bumps << [table, id]
    end

    # Reindex the record, and for an archival object its resource (its cover may come from the tree)
    def touch_record(table, id)
      @db[table].where(:id => id).update(:system_mtime => now)
      @changed_uris << uri_for(table, id)
      return unless table == :archival_object

      @db[:resource].where(:id => @db[:archival_object].where(:id => id).select(:root_record_id)).update(:system_mtime => now)
    end

    # A digital object or component changed: reindex it and every record with an instance of its digital object
    def touch_digital_record(table, id)
      do_id = table == :digital_object ? id : @db[:digital_object_component].where(:id => id).get(:root_record_id)
      @db[:digital_object].where(:id => do_id).update(:system_mtime => now)
      @changed_uris << uri_for(table, id)
      links = @db[:instance].join(:instance_do_link_rlshp, :instance_id => :id)
                .where(Sequel.qualify(:instance_do_link_rlshp, :digital_object_id) => do_id)
                .select(:resource_id, :archival_object_id, :accession_id).all
      %i[resource archival_object accession].each do |t|
        ids = links.map { |l| l[:"#{t}_id"] }.compact.uniq
        ids.each { |record_id| touch_record(t, record_id) }
      end
    end

    def uri_for(table, id)
      repo_id = @db[table].where(:id => id).get(:repo_id)
      "/repositories/#{repo_id}/#{table}s/#{id}"
    end

    def id_from_uri(uri, table)
      match = %r{\A/repositories/(\d+)/#{table}s/(\d+)\z}.match(uri.to_s)
      raise ArgumentError, "not a #{table} URI: #{uri}" unless match

      id = Integer(match[2])
      raise ArgumentError, "#{uri} not found in repository #{match[1]}" unless @db[table].where(:id => id).get(:repo_id) == Integer(match[1])

      id
    end

    def now
      @now ||= Time.now
    end
  end
end
