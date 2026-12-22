require_relative '../release_helper'

# Scenarios of the ANW-3070 specification tested here:
#   1   Identify resources and archival objects fitting pre-Make Representative conditions to show
#       multiple thumbnails or icons from digital object instances
RSpec.describe 'The report scope (scenario 1)' do
  context 'Scenario 1: an administrator runs the several thumbnails report' do
    it 'covers both repositories when the scope is all repositories' do
      rows, log = report('multiple_thumbnails', scope: 'all')
      [CODE, CODE2].each { |code| expect(log).to match(/repositories: .*\b#{code}\b/) }
      expect(by_record(rows).keys).to include('Multi B', 'Other repo')
    end

    it 'leaves the other repository out when the scope is this repository' do
      rows, = report('multiple_thumbnails')
      expect(by_record(rows).keys).not_to include('Other repo')
    end
  end
end
