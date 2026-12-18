require_relative '../legacy'
require_relative 'rows'

module V5ThumbnailReadiness
  module Reports
    # Record whose image today comes from an unpublished or suppressed digital object or component, which
    # v5 does not show. One row per hidden record in the image's chain.
    module PublicationMismatch
      module_function

      def rows(record, repository, tree: [])
        image_sources(Legacy.display(record, tree: tree)).flat_map do |path, digital_object, component, file_version|
          hidden_chain(digital_object, component).map do |hidden, hidden_uri, hidden_type|
            Rows.record_columns(PUBLICATION_MISMATCH, '', record, repository).merge(
              'image_path' => path,
              'digital_object_uri' => V5ThumbnailReadiness.digital_object_uri(digital_object),
              'file_version_id' => file_version.id.to_s,
              'file_uri' => Rows.short_uri(file_version.file_uri),
              'file_version_owner_lock_version' => (component || digital_object).lock_version.to_s,
              'hidden_record_uri' => hidden_uri,
              'hidden_record_type' => hidden_type,
              'hidden_record_lock_version' => hidden.lock_version.to_s,
              'hidden_record_published' => hidden.publish.to_s,
              'hidden_record_suppressed' => hidden.suppressed.to_s,
              'publish' => '', 'unsuppress' => '', 'unpublish_file_version' => ''
            )
          end
        end
      end

      # [image path, digital object, component, file version] of each image the page shows today
      def image_sources(display)
        case display.source
        when :representative, :tree
          image = display.image
          [[display.source.to_s, image.digital_object, image.component, image.file_version]]
        when :older
          display.cards.map do |card|
            ['older', card.instance.digital_object, nil, card.image_file_version || card.link_file_version]
          end
        else
          []
        end
      end

      # The digital object, the component the image comes from and that component's ancestors, those
      # unpublished or suppressed in v5's sense
      def hidden_chain(digital_object, component)
        chain = [[digital_object, V5ThumbnailReadiness.digital_object_uri(digital_object), 'digital_object']]
        if component
          chain += digital_object.component_chain(component.id).map do |c|
            [c, V5ThumbnailReadiness.component_uri(digital_object, c), 'digital_object_component']
          end
        end
        chain.select { |hidden, _, _| !hidden.publish || hidden.suppressed }
      end
    end
  end
end
