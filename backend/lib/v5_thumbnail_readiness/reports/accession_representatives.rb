require_relative 'rows'

module V5ThumbnailReadiness
  module Reports
    # Accession with more than one representative instance (possible only through the API). Migration 183
    # keeps the first, but the archivist may choose another.
    module AccessionRepresentatives
      module_function

      def rows(accession, repository)
        return [] unless accession.type == :accession
        return [] if accession.instances.count(&:is_representative) < 2

        Rows.instance_rows(ACCESSION_REPRESENTATIVES, '', accession, repository, nil)
      end
    end
  end
end
