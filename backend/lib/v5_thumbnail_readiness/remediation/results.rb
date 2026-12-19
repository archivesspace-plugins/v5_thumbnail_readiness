module V5ThumbnailReadiness
  module Remediation
    # status: changed (would change in a dry run), unchanged, skipped, canceled, error
    Result = Struct.new(:row_numbers, :status, :message, keyword_init: true)

    # The results of one upload, by row number (header = 1)
    class Results
      # Worst first
      STATUS_ORDER = ['error', 'skipped', 'canceled', 'changed', 'would change', 'unchanged'].freeze

      def initialize
        @list = []
      end

      # rows: [row number, row] pairs
      def add(rows, status, message)
        @list << Result.new(row_numbers: rows.map { |n, _| n }, status: status, message: message)
      end

      def to_a
        @list.dup
      end

      def changed_row_numbers
        @list.select { |r| ['changed', 'would change'].include?(r.status) }.flat_map(&:row_numbers)
      end

      # Row number => [status, message]. A row with several results (publish, then unpublish a file version)
      # gets the worst status and every message.
      def row_statuses
        @list.each_with_object({}) do |r, h|
          r.row_numbers.each do |n|
            status, message = h[n]
            h[n] = status ? [[status, r.status].min_by { |s| STATUS_ORDER.index(s) }, "#{message}, and #{r.message}"] : [r.status, r.message]
          end
        end
      end

      # Each row once, by the status its result CSV row shows
      def summary
        row_statuses.values.group_by(&:first).map { |status, list| [status, list.length] }.to_h
      end
    end
  end
end
