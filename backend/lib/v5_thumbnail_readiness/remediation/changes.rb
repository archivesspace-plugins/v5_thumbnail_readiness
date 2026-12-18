module V5ThumbnailReadiness
  module Remediation
    # Applies the marked rows of one report; rows are [row number, row] pairs
    class Changes
      attr_reader :warnings

      def initialize(writer, results)
        @writer = writer
        @results = results
        @warnings = []
      end

      def apply(_rows)
        raise NotImplementedError
      end

      private

      def db
        @writer.db
      end

      # Each group of rows is checked and changed in its own transaction, so a stale record is skipped and
      # the others go ahead
      def change(rows, &block)
        return result(rows, 'canceled', 'not applied: the job was canceled') if @writer.canceled?

        @results.add(rows, *@writer.transaction(&block))
      end

      def result(rows, status, message)
        @results.add(rows, status, message)
      end

      def yes?(value)
        value.to_s.strip.casecmp('y').zero?
      end

      def id_from_uri(uri, table)
        @writer.uris.id_from_uri(uri, table)
      end
    end
  end
end
