require_relative 'legacy'
require_relative 'migration_185'

module V5ThumbnailReadiness
  # The four reports of the ANW-3070 specification. Each returns CSV rows (hashes keyed by column) for
  # one record; the first column names the report, so the remediation job knows what it was given.
  module Reports
    MULTIPLE_THUMBNAILS = 'multiple_thumbnails'.freeze
    RESOURCE_COVER = 'resource_cover'.freeze
    PUBLICATION_MISMATCH = 'publication_mismatch'.freeze
    ACCESSION_REPRESENTATIVES = 'accession_representatives'.freeze
    ALL = [MULTIPLE_THUMBNAILS, RESOURCE_COVER, PUBLICATION_MISMATCH, ACCESSION_REPRESENTATIVES].freeze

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

    # Resource or archival object whose page shows one card per instance today, which v5 replaces with
    # a single thumbnail. a: no representative instance and two or more cards, which migration 185 leaves
    # alone. b: a representative instance that 4.2.1 cannot display, with cards of other digital objects.
    def multiple_thumbnails(record, repository, tree: [])
      return [] if record.type == :accession

      display = Legacy.display(record, tree: tree)
      return [] unless display.source == :older

      representative = record.representative_instance
      kase = if representative.nil?
               'a' if display.cards.length >= 2 && !Migration185.marks?(record)
             elsif display.cards.any? { |card| card.instance.digital_object.id != representative.digital_object.id }
               'b'
             end
      return [] unless kase

      instance_rows(MULTIPLE_THUMBNAILS, kase, record, repository, display)
    end

    # Resource whose cover comes from an archival object in its tree and may change in v5.
    # a: the resource itself, or an archival object before the cover one, has a single instance that
    # migration 185 will mark. b: the resource has its own representative instance, which 4.2.1 cannot
    # display; v5 shows it before looking in the tree.
    def resource_cover(resource, repository, tree:)
      return [] unless resource.type == :resource

      display = Legacy.display(resource, tree: tree)
      return [] unless display.source == :tree

      if resource.representative_instance
        kase = 'b'
        competing = resource
      else
        kase = 'a'
        competing = ([resource] + Legacy.walk_order(tree).take_while { |ao| !ao.equal?(display.cover_record) })
                      .find { |record| Migration185.marks?(record) }
        return [] unless competing
      end

      [record_columns(RESOURCE_COVER, kase, resource, repository).merge(
        'cover_from_record_uri' => display.cover_record.uri,
        'cover_digital_object_uri' => V5ThumbnailReadiness.digital_object_uri(display.image.digital_object),
        'competing_record_uri' => competing.uri,
        'would_185_remark' => yes(kase == 'b' && Migration185.shown_instances(resource).length == 1)
      )]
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
