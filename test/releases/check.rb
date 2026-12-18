# Runs the plugin's report and remediation jobs on the records of seed.rb and checks the CSVs and the
# records. Used by run.sh. [Scenario N]: the numbered Use Cases/Behavior Scenarios of the ANW-3070 specification.
# The checks run in this order: each changes the records the next ones see.
require_relative 'seed'
require_relative 'checks/helpers'

@failures = 0
check('job types registered', (%w[v5_thumbnail_readiness_report_job v5_thumbnail_readiness_remediate_job] - call(:Get, '/job_types').keys).empty?)

%w[multiple_thumbnails resource_cover publication_mismatch accession_representatives all_repositories].each do |name|
  require_relative "checks/#{name}"
end

puts @failures.zero? ? 'ALL PASSED' : "#{@failures} FAILED"
exit(@failures.zero? ? 0 : 1)
