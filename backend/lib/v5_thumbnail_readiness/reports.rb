require_relative 'reports/definitions'
require_relative 'reports/rows'
require_relative 'reports/multiple_thumbnails'
require_relative 'reports/resource_cover'
require_relative 'reports/publication_mismatch'
require_relative 'reports/accession_representatives'

module V5ThumbnailReadiness
  # Rows of one record for each report
  module Reports
    module_function

    def multiple_thumbnails(record, repository, tree: [])
      MultipleThumbnails.rows(record, repository, tree: tree)
    end

    def resource_cover(resource, repository, tree:)
      ResourceCover.rows(resource, repository, tree: tree)
    end

    def publication_mismatch(record, repository, tree: [])
      PublicationMismatch.rows(record, repository, tree: tree)
    end

    def accession_representatives(accession, repository)
      AccessionRepresentatives.rows(accession, repository)
    end

    def short_uri(uri)
      Rows.short_uri(uri)
    end
  end
end
