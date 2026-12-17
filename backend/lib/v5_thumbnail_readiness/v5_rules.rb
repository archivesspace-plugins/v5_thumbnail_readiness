require_relative 'model'
require_relative 'legacy'

module V5ThumbnailReadiness
  # Read-only copy of how v5 finds an image (release-v5.x b707e20bd3): the display thumbnail the upgrade
  # flags (migration 180, MigrationUtils::FileVersionDisplayFlags in common/db/migrations/utils.rb) and the
  # thumbnail rules of backend/app/model/thumbnails. Nothing here writes.
  module V5Rules
    IMAGE_FORMATS = %w[jpeg gif].freeze

    module_function

    # The file version migration 180 flags as display thumbnail, from one record's file versions in id order
    def display_thumbnail(file_versions)
      published = file_versions.select { |fv| fv.publish == 1 }
      tiers = [
        ->(fv) { fv.is_representative },
        ->(fv) { fv.use_statement == 'image-thumbnail' },
        ->(fv) { uri(fv).start_with?('http') && fv.xlink_show == 'embed' && !iiif_manifest?(fv) }
      ]
      tiers.each do |tier|
        found = published.find(&tier)
        return found if found
      end
      published.select { |fv| uri(fv).start_with?('data:') && fv.xlink_show == 'embed' }.last ||
        published.find { |fv| IMAGE_FORMATS.include?(fv.file_format_name) }
    end

    # Published and unsuppressed: v5 shows nothing of a digital object otherwise
    def shown?(digital_object)
      digital_object.publish && !digital_object.suppressed
    end

    # A display thumbnail of its own, else on a published, unsuppressed component without an unpublished
    # or suppressed ancestor
    def image?(digital_object)
      return false unless shown?(digital_object)
      return true if display_thumbnail(digital_object.file_versions)

      digital_object.components.any? do |component|
        display_thumbnail(component.file_versions) &&
          digital_object.component_chain(component.id).all? { |c| c.publish && !c.suppressed }
      end
    end

    # Archival objects v5 looks at for a resource's thumbnail, in tree order: published, unsuppressed,
    # without an unpublished or suppressed ancestor
    def tree_order(tree)
      Legacy.walk_order(tree.reject(&:suppressed))
    end

    def iiif_manifest?(fv)
      fv.file_format_name == 'iiif' && fv.use_statement == 'text-json' && fv.xlink_show == 'embed'
    end

    def uri(fv)
      fv.file_uri.to_s.strip
    end
  end
end
