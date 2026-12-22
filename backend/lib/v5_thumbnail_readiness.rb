require_relative 'v5_thumbnail_readiness/loader'
require_relative 'v5_thumbnail_readiness/reports'
require_relative 'v5_thumbnail_readiness/remediation/publication_upload'
require_relative 'v5_thumbnail_readiness/remediation/representative_upload'
require_relative 'v5_thumbnail_readiness/csv_file'

module V5ThumbnailReadiness
  # Schema versions of 3.4.0 .. 4.2.1. v5 starts at 176, and 180 adds the display flags this plugin prepares for.
  SUPPORTED_SCHEMA = (172..175).freeze

  def self.pluralize(n, noun)
    "#{n} #{noun}#{n == 1 ? '' : 's'}"
  end

  def self.check_schema!(db)
    version = db[:schema_info].get(:version).to_i
    return if SUPPORTED_SCHEMA.cover?(version)

    if version > SUPPORTED_SCHEMA.last
      raise 'This database is already upgraded to v5 (schema version %d): the plugin prepares data before the upgrade and has nothing to do here. Uninstall it.' % version
    end

    raise 'This plugin supports ArchivesSpace 3.4.0 to 4.2.1 (schema version %d found). Upgrade to 4.2.1 first, then run it.' % version
  end

  # Builds the rows of one report over the repositories the loader reads
  class ReportBuilder
    def initialize(loader)
      @loader = loader
    end

    # Yields after each record, for cancelation
    def rows(report)
      rows = []
      each_record_for(report) do |record|
        rows.concat(rows_for(report, record))
        yield if block_given?
      end
      rows
    end

    private

    def each_record_for(report, &block)
      case report
      when Reports::MULTIPLE_THUMBNAILS
        %i[resource archival_object].each { |type| @loader.each_record(type, @loader.record_ids_with_instances(type), &block) }
      when Reports::RESOURCE_COVER
        @loader.each_record(:resource, @loader.resource_ids_with_tree_instances, &block)
      when Reports::PUBLICATION_MISMATCH
        resources = (@loader.record_ids_with_instances(:resource) | @loader.resource_ids_with_tree_instances).sort
        @loader.each_record(:resource, resources, &block)
        %i[archival_object accession].each { |type| @loader.each_record(type, @loader.record_ids_with_instances(type), &block) }
      when Reports::ACCESSION_REPRESENTATIVES
        @loader.each_record(:accession, @loader.record_ids_with_instances(:accession), &block)
      else
        raise ArgumentError, "Unknown report #{report}"
      end
    end

    def rows_for(report, record)
      repository = @loader.repository_code(record.repo_id)
      case report
      when Reports::MULTIPLE_THUMBNAILS then Reports.multiple_thumbnails(record, repository, tree: tree(record))
      when Reports::RESOURCE_COVER then Reports.resource_cover(record, repository, tree: tree(record))
      when Reports::PUBLICATION_MISMATCH then Reports.publication_mismatch(record, repository, tree: tree(record))
      else Reports.accession_representatives(record, repository)
      end
    end

    # A resource's tree matters only when it has no representative image of its own
    def tree(record)
      return [] unless record.type == :resource && Legacy.representative_image(record).nil?

      @loader.tree(record)
    end
  end
end
