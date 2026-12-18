require_relative '../reports'
require_relative 'results'
require_relative 'writer'
require_relative 'representative_changes'
require_relative 'publication_changes'

module V5ThumbnailReadiness
  module Remediation
    # One edited report CSV. Each record (or, for publication, each digital object, component and file
    # version) is checked and changed in its own transaction: the lock version and the flags the report
    # showed must still be in the database, otherwise that record is skipped and the others go ahead.
    class Upload
      attr_reader :warnings

      # canceled: see Writer
      def initialize(db, rows, username:, dry_run:, canceled: nil)
        @rows = rows
        @results = Results.new
        @writer = Writer.new(db, username: username, dry_run: dry_run, canceled: canceled)
        @warnings = []
      end

      # The report the file comes from; raises unless it is one this job can apply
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
        changes = if report == Reports::PUBLICATION_MISMATCH
                    PublicationChanges.new(@writer, @results)
                  else
                    RepresentativeChanges.new(@writer, @results, report)
                  end
        changes.apply(@rows.each_with_index.map { |row, i| [i + 2, row] })
        @warnings = changes.warnings
        self
      end

      def results
        @results.to_a
      end

      def changed_uris
        @writer.changed_uris
      end

      def summary
        @results.summary
      end

      # Row number (header = 1) => [status, message]
      def row_statuses
        @results.row_statuses
      end
    end
  end
end
