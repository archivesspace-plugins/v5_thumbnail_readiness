require_relative 'legacy'
require_relative 'migration_185'
require_relative 'v5_rules'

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

    module_function

    def readme(report)
      "#{README}##{README_SECTIONS.fetch(report)}"
    end

    # Resource or archival object whose page shows one card per instance today, which v5 replaces with
    # a single thumbnail: no representative instance and two or more cards, which migration 185 leaves
    # alone, or a representative instance that 4.2.1 cannot display, with cards of other digital objects.
    def multiple_thumbnails(record, repository, tree: [])
      return [] if record.type == :accession

      display = Legacy.display(record, tree: tree)
      return [] unless display.source == :older

      representative = record.representative_instance
      kase = if representative.nil?
               NO_REPRESENTATIVE if display.cards.length >= 2 && !Migration185.marks?(record)
             elsif display.cards.any? { |card| card.instance.digital_object.id != representative.digital_object.id }
               REPRESENTATIVE_NOT_SHOWN
             end
      return [] unless kase

      instance_rows(MULTIPLE_THUMBNAILS, kase, record, repository, display)
    end

    # Resource whose cover comes from an archival object in its tree and changes in v5, which takes the
    # thumbnail from the resource's own instance (representative, or marked by migration 185) if it shows an
    # image, else from the first archival object in the tree with one, else the resource's own icon.
    # Listed when that is the resource itself, or an archival object only migration 185 makes representative.
    def resource_cover(resource, repository, tree:)
      return [] unless resource.type == :resource

      display = Legacy.display(resource, tree: tree)
      return [] unless display.source == :tree

      own = upgraded_representative(resource)
      competing = if own && V5Rules.image?(own.digital_object)
                    resource
                  elsif (first = V5Rules.tree_order(tree).find { |ao| (i = upgraded_representative(ao)) && V5Rules.image?(i.digital_object) })
                    first if first.representative_instance.nil?
                  elsif own && V5Rules.shown?(own.digital_object)
                    resource
                  end
      return [] unless competing

      kase = competing.equal?(resource) && resource.representative_instance ? OWN_REPRESENTATIVE_NOT_SHOWN : UPGRADE_MARKS_COMPETING
      [record_columns(RESOURCE_COVER, kase, resource, repository).merge(
        'cover_from_record_uri' => display.cover_record.uri,
        'cover_digital_object_uri' => V5ThumbnailReadiness.digital_object_uri(display.image.digital_object),
        'competing_record_uri' => competing.uri,
        'would_185_remark' => yes(kase == OWN_REPRESENTATIVE_NOT_SHOWN && Migration185.shown_instances(resource).length == 1)
      )]
    end

    # The instance v5 takes the record's thumbnail from: its representative one, else the one migration 185 marks
    def upgraded_representative(record)
      record.representative_instance || (Migration185.marks?(record) ? Migration185.shown_instances(record).first : nil)
    end

    # Record whose image today comes from an unpublished or suppressed digital object or component, which
    # v5 does not show. One row per hidden record in the image's chain.
    def publication_mismatch(record, repository, tree: [])
      display = Legacy.display(record, tree: tree)
      sources = case display.source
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

      sources.flat_map do |path, digital_object, component, file_version|
        hidden_chain(digital_object, component).map do |hidden, hidden_uri, hidden_type|
          record_columns(PUBLICATION_MISMATCH, '', record, repository).merge(
            'image_path' => path,
            'digital_object_uri' => V5ThumbnailReadiness.digital_object_uri(digital_object),
            'file_version_id' => file_version.id.to_s,
            'file_uri' => short_uri(file_version.file_uri),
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

    # Accession with more than one representative instance (possible only through the API). Migration 183
    # keeps the first; the archivist may choose another.
    def accession_representatives(accession, repository)
      return [] unless accession.type == :accession
      return [] if accession.instances.count(&:is_representative) < 2

      instance_rows(ACCESSION_REPRESENTATIVES, '', accession, repository, nil)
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

    def short_uri(uri)
      uri = uri.to_s.strip
      uri.length > 120 ? "#{uri[0, 120]}..." : uri
    end

    def yes(flag)
      flag ? 'Y' : ''
    end
  end
end
