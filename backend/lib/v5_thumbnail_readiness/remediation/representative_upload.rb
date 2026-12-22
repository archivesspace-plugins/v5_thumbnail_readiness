require_relative 'upload'
require_relative 'representative_changes'

module V5ThumbnailReadiness
  module Remediation
    # A several thumbnails or an accession representatives report: moves or keeps representative instances
    class RepresentativeUpload < Upload
      private

      def build_changes
        RepresentativeChanges.new(@writer, @results, report)
      end
    end
  end
end
