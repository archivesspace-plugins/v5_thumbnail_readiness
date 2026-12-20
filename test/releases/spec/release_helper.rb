# Seeds the records of seed.rb once, then the release specs run the plugin's jobs on them. The specs run in
# file and definition order (--order defined): each group changes the records the next ones see.
require_relative '../seed'

def run_job(type, fields, csv: nil)
  job = {'jsonmodel_type' => 'job', 'job' => {'jsonmodel_type' => type}.merge(fields)}
  id = if csv
         req = Net::HTTP::Post.new("#{R}/jobs_with_files")
         req.set_form([['job', job.to_json], ['files[0]', StringIO.new(csv), {filename: 'edited.csv', content_type: 'text/csv'}]],
                      'multipart/form-data')
         JSON.parse(request(req))['id']
       else
         call(:Post, "#{R}/jobs", job)['id']
       end
  status = nil
  300.times do
    status = call(:Get, "#{R}/jobs/#{id}")['status']
    break if %w[completed failed canceled].include?(status)

    sleep 2
  end
  log = request(Net::HTTP::Get.new("#{R}/jobs/#{id}/log"))
  files = call(:Get, "#{R}/jobs/#{id}/output_files")
  out = files.empty? ? nil : request(Net::HTTP::Get.new("#{R}/jobs/#{id}/output_files/#{files.last}")).force_encoding('UTF-8')
  [status, log, out]
end

# Rows keyed by column, without the (editable) marks, and the header as written
def parse_csv(text)
  table = CSV.parse(text.to_s, headers: true)
  [table.map { |row| row.to_h.transform_keys { |k| k.sub(' (editable)', '') } }, table.headers]
end

def report(name, scope: 'repository')
  status, log, out = run_job('v5_thumbnail_readiness_report_job', {'report' => name, 'scope' => scope})
  raise "#{name} report #{status}: #{log}" unless status == 'completed'

  rows, header = parse_csv(out)
  [rows, log, header]
end

def csv_of(rows)
  CSV.generate do |csv|
    csv << rows.first.keys
    rows.each { |r| csv << r.values }
  end
end

# The result rows, the log and the header. Raises unless the job completed and its totals count each row once.
def remediate(rows, dry_run:)
  status, log, out = run_job('v5_thumbnail_readiness_remediate_job', {'dry_run' => dry_run}, csv: csv_of(rows))
  raise "Apply Changes #{status}: #{log}" unless status == 'completed'

  counted = log.scan(/(?:would change|changed|unchanged|skipped|error): (\d+) rows?/).flatten.sum(&:to_i)
  raise "Apply Changes counted #{counted} of #{rows.length} rows: #{log}" unless counted == rows.length

  rows, header = parse_csv(out)
  [rows, log, header]
end

def by_record(rows)
  rows.group_by { |r| TITLE[r['record_uri']] || r['record_uri'] }
end

# 'Y' or '' per instance of the record
def reps(title)
  call(:Get, U.fetch(title))['instances'].map { |i| i['is_representative'] ? 'Y' : '' }
end
