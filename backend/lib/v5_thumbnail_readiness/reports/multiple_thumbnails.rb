require_relative '../legacy'
require_relative '../migration_185'
require_relative 'rows'

module V5ThumbnailReadiness
  module Reports
    # Resources and archival objects that show several thumbnails or icons today, where v5 shows only one.
    # Two cases: no representative instance (migration 185 only marks records with a single one), or a
    # representative instance this version cannot display, so the other instances show instead.
    module MultipleThumbnails
      module_function

      def rows(record, repository, tree: [])
        return [] if record.type == :accession

        display = Legacy.display(record, tree: tree)
        return [] unless display.source == :older

        kase = case_of(record, display)
        kase ? Rows.instance_rows(MULTIPLE_THUMBNAILS, kase, record, repository, display) : []
      end

      def case_of(record, display)
        representative = record.representative_instance
        if representative.nil?
          NO_REPRESENTATIVE if display.cards.length >= 2 && !Migration185.marks?(record)
        elsif display.cards.any? { |card| card.instance.digital_object.id != representative.digital_object.id }
          REPRESENTATIVE_NOT_SHOWN
        end
      end
    end
  end
end
