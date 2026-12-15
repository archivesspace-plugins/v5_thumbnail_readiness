require_relative '../reports'
require_relative 'results'
require_relative 'writer'

module V5ThumbnailReadiness
  module Remediation
    # Applies one edited report CSV. Each record is changed in its own transaction, and only if it is
    # unchanged since the report. Otherwise it is skipped and the others go ahead.
    # Upload.for picks the subclass for the file's report.
    class Upload
      attr_reader :report, :warnings

      def self.for(db, rows, username:, dry_run:, canceled: nil)
        report = report_of(rows)
        upload = report == Reports::PUBLICATION_MISMATCH ? PublicationUpload : RepresentativeUpload
        upload.new(db, rows, report, username: username, dry_run: dry_run, canceled: canceled)
      end

      def self.report_of(rows)
        raise ArgumentError, 'The file has no rows' if rows.empty?

        reports = rows.map { |row| row['report'] }.uniq
        raise ArgumentError, "The file is not a report of this plugin (column \"report\": #{reports.join(', ')})" unless reports.length == 1 && Reports::ALL.include?(reports.first)
        raise ArgumentError, "The resource cover report has nothing to apply: follow the workarounds in #{Reports.readme(Reports::RESOURCE_COVER)}" if reports.first == Reports::RESOURCE_COVER

        missing = Reports::COLUMNS[reports.first] - rows.first.keys
        raise ArgumentError, "Columns missing: #{missing.join(', ')}" unless missing.empty?

        reports.first
      end

      def initialize(db, rows, report, username:, dry_run:, canceled: nil)
        @rows = rows
        @report = report
        @results = Results.new
        @writer = Writer.new(db, username: username, dry_run: dry_run, canceled: canceled)
        @warnings = []
      end

      def run
        changes = build_changes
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

      private

      def build_changes
        raise NotImplementedError
      end
    end
  end
end
