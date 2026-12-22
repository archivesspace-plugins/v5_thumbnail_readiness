require 'tempfile'
require_relative '../lib/v5_thumbnail_readiness'

class V5ThumbnailReadinessReportRunner < JobRunner

  register_for_job_type('v5_thumbnail_readiness_report_job',
                        :create_permissions => :administer_system,
                        :cancel_permissions => :administer_system)

  def run
    report = @json.job['report']
    repo_ids = @json.job['scope'] == 'repository' ? [@job.repo_id] : []

    DB.open(false) do |db|
      V5ThumbnailReadiness.check_schema!(db)
      loader = V5ThumbnailReadiness::Loader.new(db, repo_ids)
      log("Report: #{report}, repositories: #{loader.repositories.values.sort.join(', ')}")

      rows = V5ThumbnailReadiness::ReportBuilder.new(loader).rows(report) do
        raise 'Canceled' if canceled?
      end

      attach_csv(report) do |io|
        V5ThumbnailReadiness::CsvFile.write(io, V5ThumbnailReadiness::Reports::COLUMNS.fetch(report), rows,
                                            editable: V5ThumbnailReadiness::Reports::EDITABLE.fetch(report))
      end
      records = rows.map { |row| row['record_uri'] }.uniq.length
      found = "#{V5ThumbnailReadiness.pluralize(records, 'record')}, #{V5ThumbnailReadiness.pluralize(rows.length, 'row')}."
      log("#{found} #{rows.empty? ? 'Nothing to do for this report.' : 'Download the CSV under Files.'}")
      log_cases(rows)
      log("What the report lists and what to do: #{V5ThumbnailReadiness::Reports.readme(report)}") unless rows.empty?
    end

    self.success!
  rescue StandardError => e
    log("Error: #{e.message}")
    raise e
  end

  private

  def log_cases(rows)
    by_case = rows.group_by { |row| row['case'] }
    V5ThumbnailReadiness::Reports::CASES.each do |kase, explanation|
      next unless by_case[kase]

      log("#{kase}: #{V5ThumbnailReadiness.pluralize(by_case[kase].map { |row| row['record_uri'] }.uniq.length, 'record')}. #{explanation}")
    end
  end

  def attach_csv(name)
    file = Tempfile.new([name, '.csv'])
    yield file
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
