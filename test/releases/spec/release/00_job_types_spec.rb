require_relative '../release_helper'

RSpec.describe 'The plugin' do
  it 'registers both job types' do
    expect(call(:Get, '/job_types').keys).to include('v5_thumbnail_readiness_report_job', 'v5_thumbnail_readiness_remediate_job')
  end
end
