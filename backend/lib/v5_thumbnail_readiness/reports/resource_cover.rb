require_relative '../legacy'
require_relative '../migration_185'
require_relative '../v5_rules'
require_relative 'rows'

module V5ThumbnailReadiness
  module Reports
    # Resources whose thumbnail comes from an archival object in their tree today and changes in v5.
    # v5 uses the resource's own representative instance first, then the first image in the tree, then
    # the resource's icon. Listed when the new thumbnail is the resource's own, or comes from an archival
    # object that only migration 185 makes representative.
    module ResourceCover
      module_function

      def rows(resource, repository, tree:)
        return [] unless resource.type == :resource

        display = Legacy.display(resource, tree: tree)
        return [] unless display.source == :tree

        competing = competing_record(resource, tree)
        return [] unless competing

        kase = competing.equal?(resource) && resource.representative_instance ? OWN_REPRESENTATIVE_NOT_SHOWN : UPGRADE_MARKS_COMPETING
        [Rows.record_columns(RESOURCE_COVER, kase, resource, repository).merge(
          'cover_from_record_uri' => display.cover_record.uri,
          'cover_digital_object_uri' => V5ThumbnailReadiness.digital_object_uri(display.image.digital_object),
          'competing_record_uri' => competing.uri,
          'would_185_remark' => Rows.yes(kase == OWN_REPRESENTATIVE_NOT_SHOWN && Migration185.shown_instances(resource).length == 1)
        )]
      end

      # The record v5 takes the thumbnail from instead of today's tree cover, or nil when it stays
      def competing_record(resource, tree)
        own = upgraded_representative(resource)
        if own && V5Rules.image?(own.digital_object)
          resource
        elsif (first = V5Rules.tree_order(tree).find { |ao| (i = upgraded_representative(ao)) && V5Rules.image?(i.digital_object) })
          first if first.representative_instance.nil?
        elsif own && V5Rules.shown?(own.digital_object)
          resource
        end
      end

      # The instance v5 takes the record's thumbnail from: its representative one, else the one migration 185 marks
      def upgraded_representative(record)
        record.representative_instance || (Migration185.marks?(record) ? Migration185.shown_instances(record).first : nil)
      end
    end
  end
end
