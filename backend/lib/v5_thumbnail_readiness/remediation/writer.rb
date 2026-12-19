require_relative 'record_uris'

module V5ThumbnailReadiness
  module Remediation
    # Writes plain SQL that sets only the flags in the report, like the v5 migrations do. A record save
    # (update_from_json) would rewrite every field and recreate the subrecords with new ids. Unsuppressing
    # goes through ArchivesSpace's set_suppressed. Changed records get a new lock version and system_mtime,
    # so they are reindexed.
    class Writer
      class StaleRecordError < StandardError; end

      attr_reader :db, :uris, :changed_uris

      # canceled: called between records. Once it returns true, nothing more is written
      def initialize(db, username:, dry_run:, canceled: nil)
        @db = db
        @uris = RecordUris.new(db)
        @username = username
        @dry_run = dry_run
        @canceled = canceled
        @changed_uris = []
        @bumps = Hash.new(0)
      end

      def dry_run?
        @dry_run
      end

      def canceled?
        @was_canceled ||= !!(@canceled && @canceled.call)
      end

      # Each write its own time: records commit one by one, and the indexers only look back 30 seconds
      def now
        Time.now
      end

      # The block returns [status symbol, message]. Dry runs and records that are not changed roll back.
      # Returns [status, message] as the result CSV shows them.
      def transaction
        outcome = nil
        @pending_bumps = []
        @db.transaction(:savepoint => true) do
          outcome = yield
          raise Sequel::Rollback if @dry_run || outcome.first != :changed
        end
        @pending_bumps.each { |key| @bumps[key] += 1 } if outcome.first == :changed && !@dry_run
        [outcome[0] == :changed && @dry_run ? 'would change' : outcome[0].to_s, outcome[1]]
      rescue StaleRecordError => e
        ['skipped', e.message]
      rescue StandardError => e
        ['error', "#{e.class}: #{e.message}"]
      end

      # ArchivesSpace's optimistic locking, as one UPDATE: bumps the lock version if it is still the one in the
      # report (plus this run's own earlier bumps: a digital object published here, then one of its file
      # versions unpublished), else raises StaleRecordError
      def bump_lock_version!(table, id, reported)
        expected = Integer(reported) + @bumps[[table, id]]
        updated = @db[table].where(:id => id, :lock_version => expected)
                    .update(:lock_version => Sequel.+(:lock_version, 1), :system_mtime => now, :user_mtime => now,
                            :last_modified_by => @username)
        raise StaleRecordError, "#{@uris.uri_for(table, id)} changed since the report (lock version)" unless updated == 1

        @pending_bumps << [table, id]
      end

      # ArchivesSpace's own unsuppress, as the staff interface's button: the record, its components and all its
      # relationships (instance links, agents, subjects, events)
      def unsuppress!(table, id)
        model = {:digital_object => ::DigitalObject, :digital_object_component => ::DigitalObjectComponent}.fetch(table)
        record = model.any_repo.filter(:id => id).first
        ::RequestContext.open(:repo_id => record.repo_id) { record.set_suppressed(false) }
      end

      # Reindex the record, and for an archival object its resource (its cover may come from the tree)
      def touch_record(table, id)
        @db[table].where(:id => id).update(:system_mtime => now)
        @changed_uris << @uris.uri_for(table, id)
        return unless table == :archival_object

        @db[:resource].where(:id => @db[:archival_object].where(:id => id).select(:root_record_id)).update(:system_mtime => now)
      end

      # A digital object or component changed: reindex it and every record with an instance of its digital object
      def touch_digital_record(table, id)
        do_id = table == :digital_object ? id : @db[:digital_object_component].where(:id => id).get(:root_record_id)
        @db[:digital_object].where(:id => do_id).update(:system_mtime => now)
        @changed_uris << @uris.uri_for(table, id)
        links = @db[:instance].join(:instance_do_link_rlshp, :instance_id => :id)
                  .where(Sequel.qualify(:instance_do_link_rlshp, :digital_object_id) => do_id)
                  .select(:resource_id, :archival_object_id, :accession_id).all
        %i[resource archival_object accession].each do |t|
          links.map { |l| l[:"#{t}_id"] }.compact.uniq.each { |record_id| touch_record(t, record_id) }
        end
      end
    end
  end
end
