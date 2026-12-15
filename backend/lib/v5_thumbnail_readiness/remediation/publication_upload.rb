require_relative 'upload'
require_relative 'publication_changes'

module V5ThumbnailReadiness
  module Remediation
    # A publication report: publishes or unsuppresses digital objects and components, unpublishes file versions
    class PublicationUpload < Upload
      private

      def build_changes
        PublicationChanges.new(@writer, @results)
      end
    end
  end
end
