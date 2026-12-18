require_relative '../legacy'
require_relative '../migration_185'
require_relative 'rows'

module V5ThumbnailReadiness
  module Reports
    # Resource or archival object whose page shows one card per instance today, which v5 replaces with
    # a single thumbnail: no representative instance and two or more cards, which migration 185 leaves
    # alone, or a representative instance that 4.2.1 cannot display, with cards of other digital objects.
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
