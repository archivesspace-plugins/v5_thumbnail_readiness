require 'tempfile'
require_relative '../lib/v5_thumbnail_readiness'

class V5ThumbnailReadinessRemediateRunner < JobRunner

  register_for_job_type('v5_thumbnail_readiness_remediate_job',
                        :create_permissions => :administer_system,
                        :cancel_permissions => :administer_system)

  def run
    dry_run = @json.job['dry_run'] != false
    input = @job.job_files.first
    raise 'Attach the edited report CSV' unless input

    rows = V5ThumbnailReadiness::CsvFile.read(input.full_file_path)

    DB.open(false) do |db|
      V5ThumbnailReadiness.check_schema!(db)
      remediation = V5ThumbnailReadiness::Remediation::Upload.new(db, rows, :username => @job.owner.username, :dry_run => dry_run,
                                                                  :canceled => -> { canceled? })
      log("#{dry_run ? 'Dry run, nothing is written. ' : ''}Report: #{remediation.report}, #{V5ThumbnailReadiness.count(rows.length, 'row')}")
      remediation.run

      log(remediation.summary.map { |status, n| "#{status}: #{V5ThumbnailReadiness.count(n, 'row')}" }.join(', '))
      remediation.warnings.each { |w| log("Warning: #{w}") }
      attach_result(rows, remediation.row_statuses)
      log('Download the result CSV under Files: the second file, after your upload')
    end

    self.success!
  rescue StandardError => e
    log("Error: #{e.message}")
    raise e
  end

  private

  def attach_result(rows, statuses)
    columns = (rows.first.keys - %w[result message]) + %w[result message] # an uploaded result CSV has them already
    result_rows = rows.each_with_index.map do |row, i|
      status, message = statuses.fetch(i + 2, ['', ''])
      row.merge('result' => status, 'message' => message)
    end
    file = Tempfile.new(['result', '.csv'])
    V5ThumbnailReadiness::CsvFile.write(file, columns, result_rows)
    file.flush
    file.rewind
    @job.add_file(file)
  ensure
    file.close! if file
  end

  def log(message)
    Log.info("v5_thumbnail_readiness: #{message}")
    @job.write_output(message)
  end
end
