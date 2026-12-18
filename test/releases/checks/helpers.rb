# Jobs and checks shared by the report checks

def check(label, ok, detail = nil)
  @failures += 1 unless ok
  puts "#{ok ? 'PASS' : 'FAIL'} #{label}#{ok || detail.nil? ? '' : ": #{detail}"}"
end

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

def report(name, scope: 'repository')
  status, log, out = run_job('v5_thumbnail_readiness_report_job', {'report' => name, 'scope' => scope})
  check("#{name}: completed", status == 'completed', log)
  rows = CSV.parse(out.to_s, headers: true).map(&:to_h)
  [rows, out, log]
end

def by_record(rows)
  rows.group_by { |r| TITLE[r['record_uri']] || r['record_uri'] }
end

def remediate(rows, dry_run:)
  csv = CSV.generate { |c| c << rows.first.keys; rows.each { |r| c << r.values } }
  status, log, out = run_job('v5_thumbnail_readiness_remediate_job', {'dry_run' => dry_run}, csv: csv)
  check("remediate#{dry_run ? ' dry run' : ''}: completed", status == 'completed', log)
  counted = log.scan(/(?:would change|changed|unchanged|skipped|error): (\d+) rows?/).flatten.sum(&:to_i)
  check("remediate#{dry_run ? ' dry run' : ''}: each row counted once", counted == rows.length, log)
  [CSV.parse(out.to_s, headers: true).map(&:to_h), log]
end

def reps(title)
  call(:Get, U.fetch(title))['instances'].map { |i| i['is_representative'] ? 'Y' : '' }
end
