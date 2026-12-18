require_relative 'model'

module V5ThumbnailReadiness
  # Read-only copy of the condition of the v5 migration
  # 185_mark_single_digital_object_instance_representative.rb (release-v5.x 02875ff4c7), so the reports
  # leave out what the upgrade handles by itself. Nothing here writes.
  module Migration185
    ALLOWED_SCHEMES = %w[http https data].freeze

    module_function

    # Whether the upgrade will mark this resource's or archival object's only shown instance representative.
    # 185 leaves records with any instance marked representative, digital object or not.
    def marks?(record)
      record.type != :accession && !record.any_representative && record.representative_instance.nil? &&
        shown_instances(record).length == 1
    end

    # Instances 185 counts: published, unsuppressed digital object with a published http, https or data:
    # file version (scheme in any case, around spaces trimmed, any XLink Show)
    def shown_instances(record)
      record.instances.select do |instance|
        digital_object = instance.digital_object
        digital_object.publish && !digital_object.suppressed &&
          digital_object.file_versions.any? { |fv| fv.publish == 1 && allowed_scheme?(fv.file_uri) }
      end
    end

    def allowed_scheme?(file_uri)
      scheme = file_uri.to_s.strip[/\A([a-z][a-z0-9+.\-]*):/i, 1]
      !scheme.nil? && ALLOWED_SCHEMES.include?(scheme.downcase)
    end
  end
end
