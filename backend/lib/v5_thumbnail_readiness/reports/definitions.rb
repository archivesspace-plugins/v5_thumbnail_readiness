module V5ThumbnailReadiness
  # The four reports of the ANW-3070 specification. Each returns CSV rows (hashes keyed by column) for
  # one record; the first column names the report, so the remediation job knows what it was given.
  module Reports
    MULTIPLE_THUMBNAILS = 'multiple_thumbnails'.freeze
    RESOURCE_COVER = 'resource_cover'.freeze
    PUBLICATION_MISMATCH = 'publication_mismatch'.freeze
    ACCESSION_REPRESENTATIVES = 'accession_representatives'.freeze
    ALL = [MULTIPLE_THUMBNAILS, RESOURCE_COVER, PUBLICATION_MISMATCH, ACCESSION_REPRESENTATIVES].freeze

    NO_REPRESENTATIVE = 'no_representative'.freeze
    REPRESENTATIVE_NOT_SHOWN = 'representative_not_shown'.freeze
    UPGRADE_MARKS_COMPETING = 'upgrade_marks_competing'.freeze
    OWN_REPRESENTATIVE_NOT_SHOWN = 'own_representative_not_shown'.freeze

    # Values of the case column, with the report log line that explains each
    CASES = {
      NO_REPRESENTATIVE => 'No representative instance, two or more thumbnails or icons. Put Y on the instance v5 should show.',
      REPRESENTATIVE_NOT_SHOWN => 'The representative instance cannot be shown in this version, so the other instances show too; ' \
                                  'v5 shows only the representative one. A Y on another instance moves the flag.',
      UPGRADE_MARKS_COMPETING => 'The upgrade marks a single instance representative on competing_record_uri (the resource or an ' \
                                 'archival object in its tree), whose image v5 shows instead (or, for the resource, its icon when ' \
                                 'the tree has no v5 image).',
      OWN_REPRESENTATIVE_NOT_SHOWN => "The resource's own representative instance cannot be shown in this version, so the " \
                                      "thumbnail comes from its tree; v5 shows the resource's own image instead (or its icon " \
                                      'when the tree has no v5 image).'
    }.freeze

    README = 'https://github.com/archivesspace-plugins/v5_thumbnail_readiness'.freeze
    README_SECTIONS = {
      MULTIPLE_THUMBNAILS => 'records-showing-several-thumbnails-or-icons',
      RESOURCE_COVER => 'resources-whose-thumbnail-may-change',
      PUBLICATION_MISMATCH => 'thumbnails-from-unpublished-or-suppressed-digital-objects',
      ACCESSION_REPRESENTATIVES => 'accessions-with-more-than-one-representative-instance'
    }.freeze

    RECORD_COLUMNS = %w[report case repository record_type record_uri identifier title record_published
                        record_suppressed record_lock_version].freeze
    INSTANCE_COLUMNS = %w[instance_occurrence digital_object_uri digital_object_title digital_object_published
                          digital_object_suppressed current_display current_representative make_representative].freeze

    COLUMNS = {
      MULTIPLE_THUMBNAILS => RECORD_COLUMNS + INSTANCE_COLUMNS,
      RESOURCE_COVER => RECORD_COLUMNS + %w[cover_from_record_uri cover_digital_object_uri competing_record_uri
                                            would_185_remark],
      PUBLICATION_MISMATCH => RECORD_COLUMNS + %w[image_path digital_object_uri file_version_id file_uri
                                                  file_version_owner_lock_version hidden_record_uri hidden_record_type hidden_record_lock_version
                                                  hidden_record_published hidden_record_suppressed publish unsuppress
                                                  unpublish_file_version],
      ACCESSION_REPRESENTATIVES => RECORD_COLUMNS + INSTANCE_COLUMNS
    }.freeze

    # Columns the archivist fills in with Y
    EDITABLE = {
      MULTIPLE_THUMBNAILS => %w[make_representative],
      RESOURCE_COVER => [],
      PUBLICATION_MISMATCH => %w[publish unsuppress unpublish_file_version],
      ACCESSION_REPRESENTATIVES => %w[make_representative]
    }.freeze

    def self.readme(report)
      "#{README}##{README_SECTIONS.fetch(report)}"
    end
  end
end
