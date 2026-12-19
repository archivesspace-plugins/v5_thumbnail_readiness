require_relative 'definitions'

module V5ThumbnailReadiness
  module Reports
    # The columns every report shares, and the per-instance rows of the representative reports
    module Rows
      module_function

      def record_columns(report, kase, record, repository)
        {
          'report' => report,
          'case' => kase,
          'repository' => repository.to_s,
          'record_type' => record.type.to_s,
          'record_uri' => record.uri,
          'identifier' => record.identifier.to_s,
          'title' => record.title.to_s,
          'record_published' => record.publish.to_s,
          'record_suppressed' => record.suppressed.to_s,
          'record_lock_version' => record.lock_version.to_s
        }
      end

      # One row per instance. display gives the card each instance shows today, if any
      def instance_rows(report, kase, record, repository, display)
        cards = display ? display.cards : []
        seen = Hash.new(0)
        record.instances.map do |instance|
          digital_object = instance.digital_object
          card = cards.find { |c| c.instance.equal?(instance) }
          record_columns(report, kase, record, repository).merge(
            'instance_occurrence' => (seen[digital_object.id] += 1).to_s,
            'digital_object_uri' => V5ThumbnailReadiness.digital_object_uri(digital_object),
            'digital_object_title' => digital_object.title.to_s,
            'digital_object_published' => digital_object.publish.to_s,
            'digital_object_suppressed' => digital_object.suppressed.to_s,
            'current_display' => card ? card.kind.to_s.tr('_', ' ') : 'none',
            'current_representative' => yes(instance.is_representative),
            'make_representative' => ''
          )
        end
      end

      def short_uri(uri)
        uri = uri.to_s.strip
        uri.length > 120 ? "#{uri[0, 120]}..." : uri
      end

      def yes(flag)
        flag ? 'Y' : ''
      end
    end
  end
end
