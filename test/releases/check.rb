# Runs the plugin's report and remediation jobs on the records of seed.rb and checks the CSVs and the
# records. Used by run.sh. [Scenario N]: the numbered Use Cases/Behavior Scenarios of the ANW-3070 specification.
require_relative 'seed'

def check(label, ok, detail = nil)
  @failures += 1 unless ok
  puts "#{ok ? 'PASS' : 'FAIL'} #{label}#{ok || detail.nil? ? '' : ": #{detail}"}"
end

@failures = 0
check('job types registered', (%w[v5_thumbnail_readiness_report_job v5_thumbnail_readiness_remediate_job] - call(:Get, '/job_types').keys).empty?)

# --- Jobs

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

# Multiple thumbnails
rows, raw, log = report('multiple_thumbnails')
cases = by_record(rows).map { |title, list| [title, list.map { |r| r['case'] }.uniq.join] }.to_h
check('[Scenario 1] multiple: cases', cases == {'Multi A' => 'no_representative', '=Formula' => 'no_representative', 'C1 data' => 'representative_not_shown',
                                   'C3 link' => 'representative_not_shown', 'C4 unpublished' => 'representative_not_shown'}, cases.inspect)
check('[Scenario 1] multiple: log explains each case', log.include?('no_representative: 2 records. No representative instance') &&
                                         log.include?('representative_not_shown: 3 records. The representative instance') &&
                                         log.include?('v5_thumbnail_readiness#records-showing-several-thumbnails-or-icons'), log)
check('[Scenario 1] multiple: formula title guarded', raw.include?("'=Formula"))

edit = rows.map(&:dup)
choose = ->(title, n) { edit.select { |r| TITLE[r['record_uri']] == title }[n]['make_representative'] = 'Y' }
choose.('Multi A', 1)
choose.('C1 data', 1)
choose.('C3 link', 1)
choose.('=Formula', 0)
choose.('=Formula', 1) # two Y on one record
edit.each { |r| r['title'] = "'#{r['title']}" if r['title'].start_with?('=') } # as a spreadsheet saves it
call(:Post, U['C3 link'], call(:Get, U['C3 link']).merge('title' => 'C3 link edited')) # changed after the report

result, = remediate(edit, dry_run: true)
statuses = by_record(result).map { |title, list| [title, list.map { |r| r['result'] }.uniq.join] }.to_h
check('[Scenario 2] multiple dry run: statuses', statuses.values_at('Multi A', 'C1 data', 'C3 link', 'C4 unpublished') == ['would change', 'would change', 'skipped', 'unchanged'], statuses.inspect)
check('[Scenario 3] multiple dry run: two Y on one record is an error', statuses['=Formula'] == 'error', statuses.inspect)
check('[Scenario 2] multiple dry run: nothing written', reps('Multi A') == ['', ''] && reps('C1 data') == ['Y', ''])
c1 = result.find { |r| TITLE[r['record_uri']] == 'C1 data' }['message']
check('[Scenario 2] multiple dry run: says what a move replaces', c1.include?('instead of') && c1.scan('#1').length == 2, c1)

result, = remediate(edit, dry_run: false)
check('[Scenario 2] multiple: Multi A second instance representative', reps('Multi A') == ['', 'Y'], reps('Multi A').inspect)
check('[Scenario 2] multiple: C1 flag moved', reps('C1 data') == ['', 'Y'], reps('C1 data').inspect)
check('[Scenario 3] multiple: two Y on one record changes nothing', reps('=Formula') == ['', ''] &&
      result.select { |r| TITLE[r['record_uri']] == '=Formula' }.all? { |r| r['result'] == 'error' && r['message'].include?('more than one Y') },
      [reps('=Formula'), result.select { |r| TITLE[r['record_uri']] == '=Formula' }].inspect)
check('multiple: C3 skipped (lock version)', reps('C3 link') == ['Y', ''] && result.any? { |r| r['result'] == 'skipped' && r['message'].include?('lock version') })
again, = report('multiple_thumbnails')
check('[Scenario 2] multiple: fixed records gone from the report', (by_record(again).keys & ['Multi A', 'C1 data']).empty?, by_record(again).keys.inspect)
only_y = again.select { |r| TITLE[r['record_uri']] == 'C4 unpublished' }.last.merge('make_representative' => 'Y') # the current representative's row deleted
result, = remediate([only_y], dry_run: false)
check('[Scenario 2] multiple: deleted rows are fine', reps('C4 unpublished') == ['', 'Y'] && result.first['message'].include?('instead of'), [reps('C4 unpublished'), result.first].inspect)

# Resource cover
rows, _, log = report('resource_cover')
cases = by_record(rows).map { |title, list| [title, list.first.values_at('case', 'competing_record_uri', 'would_185_remark')] }.to_h
check('[Scenarios 4, 5] cover: cases', cases.keys.sort == ['Cover A', 'Cover B', 'Cover Earlier'] &&
                      cases['Cover A'] == ['upgrade_marks_competing', U['Cover A'], ''] &&
                      cases['Cover B'] == ['own_representative_not_shown', U['Cover B'], ''] &&
                      cases['Cover Earlier'][0] == 'upgrade_marks_competing', cases.inspect)
check('[Scenarios 4, 5] cover: log explains each case', log.include?('upgrade_marks_competing: 2 records.') &&
                                      log.include?('own_representative_not_shown: 1 record.'), log)
status, log, = run_job('v5_thumbnail_readiness_remediate_job', {'dry_run' => true}, csv: CSV.generate { |c| c << rows.first.keys; rows.each { |r| c << r.values } })
check('[Scenarios 4, 5] cover: nothing to apply', status == 'failed' && log.include?('nothing to apply') && log.include?('#resources-whose-thumbnail-may-change'), log)

# Publication mismatch

# A repository viewer, who does not see suppressed records or links
viewers = call(:Get, "#{R}/groups?group_code=repository-viewers").first['uri']
viewer = "viewer#{rand(1_000_000)}"
viewer_password = rand(36**16).to_s(36)
call(:Post, "/users?password=#{viewer_password}&groups[]=#{viewers}", 'username' => viewer, 'name' => viewer)
login(viewer, viewer_password)
viewer_links = ->(title) { call(:Get, U.fetch(title))['instances'].count { |i| i['digital_object'] } }
links_before = viewer_links.('Mismatch older')
login('admin', 'admin')

rows, = report('publication_mismatch')
hidden = by_record(rows).map { |title, list| [title, list.map { |r| [r['image_path'], TITLE[r['hidden_record_uri']] || r['hidden_record_type']] }] }.to_h
check('[Scenario 6] mismatch: rows', hidden == {'Mismatch rep' => [%w[representative digital_object]], 'Mismatch older' => [%w[older digital_object]],
                                   'Mismatch component' => [%w[representative mm-child], %w[representative mm-parent]],
                                   'Mismatch unpublish' => [%w[representative mm-unpub]],
                                   'Mismatch accession' => [%w[representative digital_object]]}, hidden.inspect)
unpublish_row = rows.find { |r| TITLE[r['record_uri']] == 'Mismatch unpublish' }
edit = rows.map(&:dup)
edit.each do |r|
  r['publish'] = 'Y' if ['Mismatch rep', 'Mismatch accession'].include?(TITLE[r['record_uri']]) || TITLE[r['hidden_record_uri']] == 'mm-child'
  r['unsuppress'] = 'Y' if TITLE[r['record_uri']] == 'Mismatch older'
  next unless TITLE[r['record_uri']] == 'Mismatch unpublish'

  r['unpublish_file_version'] = 'Y'
  r['file_version_id'] = rows.find { |o| TITLE[o['record_uri']] == 'Mismatch rep' }['file_version_id'] # another digital object's
end
result, log = remediate(edit, dry_run: false)
mm_rep_do = call(:Get, U['Mismatch rep'])['instances'].first['digital_object']['ref']
check('[Scenario 7] mismatch: digital object published', call(:Get, mm_rep_do)['publish'] == true)
check('[Scenario 7] mismatch: digital object of the accession published', call(:Get, call(:Get, U['Mismatch accession'])['instances'].first['digital_object']['ref'])['publish'] == true)
older_do = call(:Get, U['Mismatch older'])['instances'].first['digital_object']['ref']
check('[Scenario 7] mismatch: digital object unsuppressed', call(:Get, older_do)['suppressed'] == false)
login(viewer, viewer_password)
links_after = viewer_links.('Mismatch older')
login('admin', 'admin')
check('[Scenario 7] mismatch: instance link unsuppressed for viewers', [links_before, links_after] == [1, 2], [links_before, links_after].inspect)
wrong = result.find { |r| TITLE[r['record_uri']] == 'Mismatch unpublish' }
check('mismatch: file version of another digital object rejected', wrong['result'] == 'error' && wrong['message'].include?('does not belong'), wrong.inspect)
check('mismatch: that file version still published', call(:Get, mm_rep_do)['file_versions'].first['publish'] == true)

unpub_do = call(:Get, U['mm-unpub'])
call(:Post, U['mm-unpub'], unpub_do.merge('title' => 'mm-unpub edited')) # changed after the report: new file version ids
stale = unpublish_row.merge('unpublish_file_version' => 'Y')
result, = remediate([stale], dry_run: false)
check('mismatch: unpublish not applied when the digital object changed', result.first['result'] == 'error' && result.first['message'].include?('run the report again'), result.first.inspect)
fresh = report('publication_mismatch')[0].find { |r| TITLE[r['record_uri']] == 'Mismatch unpublish' }
result, = remediate([fresh.merge('unpublish_file_version' => 'Y')], dry_run: false)
check('[Scenario 7] mismatch: file version unpublished', result.first['result'] == 'changed' && call(:Get, U['mm-unpub'])['file_versions'].first['publish'] == false, result.first.inspect)
check('[Scenario 7] mismatch: component published, parent left suppressed', call(:Get, U['mm-child'])['publish'] == true && call(:Get, U['mm-parent'])['suppressed'] == true)
check('[Scenario 7] mismatch: warning for the component image', log.include?("Warning: #{U['Mismatch component']}"), log)
again, = report('publication_mismatch')
check('[Scenario 7] mismatch: only the parent left', by_record(again).keys == ['Mismatch component'] && again.length == 1, by_record(again).inspect)

# Accession representatives
rows, = report('accession_representatives')
check('[Scenario 9] accessions: rows', by_record(rows).keys == ['Two reps'] && rows.map { |r| r['current_representative'] } == ['Y', 'Y', ''])
two = rows.map(&:dup)
two[0]['make_representative'] = two[1]['make_representative'] = 'Y' # both left representative
result, = remediate(two, dry_run: false)
check('[Scenario 11] accessions: two representatives left is an error', reps('Two reps') == ['Y', 'Y', ''] &&
      result.all? { |r| r['result'] == 'error' && r['message'].include?('more than one Y') }, [reps('Two reps'), result].inspect)
edit = rows.map(&:dup)
edit[1]['make_representative'] = 'Y'
remediate(edit, dry_run: false)
check('[Scenario 10] accessions: one representative left', reps('Two reps') == ['', 'Y', ''], reps('Two reps').inspect)
again, = report('accession_representatives')
check('[Scenario 10] accessions: none left', again.empty?)

# All repositories
rows, _, log = report('multiple_thumbnails', scope: 'all')
check('[Scenario 1] all repositories: both repositories in the log', [CODE, CODE2].all? { |c| log[/repositories: .*\b#{c}\b/] }, log)
check('[Scenario 1] all repositories: records of both', (['=Formula', 'Other repo'] - by_record(rows).keys).empty?, by_record(rows).keys.inspect)
rows, = report('multiple_thumbnails')
check('[Scenario 1] one repository: the other left out', !by_record(rows).key?('Other repo'), by_record(rows).keys.inspect)

puts @failures.zero? ? 'ALL PASSED' : "#{@failures} FAILED"
exit(@failures.zero? ? 0 : 1)
