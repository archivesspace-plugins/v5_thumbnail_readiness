# Seeds the cases of the specification through the backend API of a fresh 3.4.0 .. 4.2.1 instance, runs
# the plugin's report and remediation jobs and checks the CSVs and the records. Used by run.sh.
require 'net/http'
require 'json'
require 'csv'

BACKEND = URI(ENV.fetch('BACKEND_URL', 'http://localhost:8089'))

def request(req)
  req['X-ArchivesSpace-Session'] = @session if @session
  res = Net::HTTP.start(BACKEND.host, BACKEND.port, read_timeout: 300) { |http| http.request(req) }
  raise "#{req.method} #{req.path}: #{res.code} #{res.body[0, 400]}" unless res.is_a?(Net::HTTPSuccess)

  res.body
end

def call(method, path, body = nil)
  req = Net::HTTP.const_get(method).new(path, 'Content-Type' => 'application/json')
  req.body = body.to_json if body
  JSON.parse(request(req))
end

def check(label, ok, detail = nil)
  @failures += 1 unless ok
  puts "#{ok ? 'PASS' : 'FAIL'} #{label}#{ok || detail.nil? ? '' : ": #{detail}"}"
end

def login(user, password)
  @session = nil
  @session = JSON.parse(Net::HTTP.post_form(URI("#{BACKEND}/users/#{user}/login"), password: password).body)['session']
end

@failures = 0
login('admin', 'admin')
puts "ArchivesSpace #{call(:Get, '/')['archivesSpaceVersion']}"
check('job types registered', (%w[v5_thumbnail_readiness_report_job v5_thumbnail_readiness_remediate_job] - call(:Get, '/job_types').keys).empty?)

# --- Seed

CODE = "V5TR#{rand(100_000)}".freeze
repo = call(:Post, '/repositories', repo_code: CODE, name: 'v5 thumbnail readiness test')['id']
R = "/repositories/#{repo}".freeze

def fv(uri, show: 'embed', publish: true, rep: false, use: nil)
  {'file_uri' => uri, 'xlink_show_attribute' => show, 'xlink_actuate_attribute' => 'onLoad', 'publish' => publish,
   'is_representative' => rep, 'use_statement' => use}.compact
end

def img(n, **opts)
  fv("https://example.org/#{n}.jpg", **opts)
end

def link(n)
  fv("https://example.org/page/#{n}", show: 'new')
end

DATA = 'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg=='.freeze

def dobj(title, file_versions = [], publish: true, suppressed: false, repo: R)
  uri = call(:Post, "#{repo}/digital_objects", 'title' => title, 'digital_object_id' => "#{title}-#{rand(1_000_000)}",
                                             'publish' => publish, 'file_versions' => file_versions)['uri']
  call(:Post, "#{uri}/suppressed?suppressed=true") if suppressed
  uri
end

def component(do_uri, title, file_versions, parent: nil, publish: true, suppressed: false)
  json = {'title' => title, 'digital_object' => {'ref' => do_uri}, 'publish' => publish, 'file_versions' => file_versions}
  json['parent'] = {'ref' => parent} if parent
  uri = call(:Post, "#{R}/digital_object_components", json)['uri']
  call(:Post, "#{uri}/suppressed?suppressed=true") if suppressed
  uri
end

def inst(do_uri, rep: false)
  {'instance_type' => 'digital_object', 'digital_object' => {'ref' => do_uri}, 'is_representative' => rep}
end

def resource(title, instances = [], repo: R)
  call(:Post, "#{repo}/resources", 'title' => title, 'id_0' => "#{title}-#{rand(1_000_000)}", 'level' => 'collection',
                                 'publish' => true, 'instances' => instances,
                                 'dates' => [{'date_type' => 'single', 'label' => 'creation', 'expression' => '2000'}],
                                 'extents' => [{'portion' => 'whole', 'number' => '1', 'extent_type' => 'linear_feet'}],
                                 'lang_materials' => [{'language_and_script' => {'language' => 'eng', 'script' => 'Latn'}}],
                                 'finding_aid_language' => 'eng', 'finding_aid_script' => 'Latn')['uri']
end

def ao(resource_uri, title, instances = [], parent: nil, repo: R)
  json = {'title' => title, 'level' => 'file', 'publish' => true, 'resource' => {'ref' => resource_uri}, 'instances' => instances}
  json['parent'] = {'ref' => parent} if parent
  call(:Post, "#{repo}/archival_objects", json)['uri']
end

def accession(title, instances)
  call(:Post, "#{R}/accessions", 'title' => title, 'id_0' => "#{title}-#{rand(1_000_000)}", 'accession_date' => '2020-01-01',
                                  'publish' => true, 'instances' => instances)['uri']
end

U = {} # title => uri

main = resource('Main')
U['Multi A'] = ao(main, 'Multi A', [inst(dobj('multi-1', [img(1)])), inst(dobj('multi-2', [img(2)]))])
U['=Formula'] = ao(main, '=Formula', [inst(dobj('icon', [link(3)])), inst(dobj('image', [img(4)]))])
U['Single'] = ao(main, 'Single', [inst(dobj('single', [img(5)]))])
U['C1 data'] = ao(main, 'C1 data', [inst(dobj('c1', [fv(DATA)]), rep: true), inst(dobj('c1-other', [img(6)]))])
U['C3 link'] = ao(main, 'C3 link', [inst(dobj('c3', [link(7)]), rep: true), inst(dobj('c3-other', [img(8)]))])
U['C4 unpublished'] = ao(main, 'C4 unpublished', [inst(dobj('c4', [img(9, publish: false)]), rep: true), inst(dobj('c4-other', [img(10)]))])
U['Rep ok'] = ao(main, 'Rep ok', [inst(dobj('rep-ok', [img(11)]), rep: true), inst(dobj('rep-ok-other', [img(12)]))])
U['Mismatch rep'] = ao(main, 'Mismatch rep', [inst(dobj('mm-rep', [img(13)], publish: false), rep: true)])
U['Mismatch older'] = ao(main, 'Mismatch older', [inst(dobj('mm-older', [img(14)], suppressed: true)), inst(dobj('mm-older-2', [img(15)]))])
mm_do = dobj('mm-component')
parent = component(mm_do, 'mm-parent', [], suppressed: true)
U['mm-child'] = component(mm_do, 'mm-child', [img(16, rep: true)], parent: parent, publish: false)
U['mm-parent'] = parent
U['Mismatch component'] = ao(main, 'Mismatch component', [inst(mm_do, rep: true)])
U['mm-unpub'] = dobj('mm-unpub', [img(17)], publish: false)
U['Mismatch unpublish'] = ao(main, 'Mismatch unpublish', [inst(U['mm-unpub'], rep: true), inst(dobj('mm-unpub-2', [img(18)]))])

U['Cover A'] = resource('Cover A', [inst(dobj('cover-a-own', [link(20)]))])
ao(U['Cover A'], 'Cover A child', [inst(dobj('cover-a-child', [img(21)]), rep: true)])
U['Cover B'] = resource('Cover B', [inst(dobj('cover-b-own', [fv(DATA)]), rep: true), inst(dobj('cover-b-other', [img(22)]))])
ao(U['Cover B'], 'Cover B child', [inst(dobj('cover-b-child', [img(23)]), rep: true)])
U['Cover Earlier'] = resource('Cover Earlier')
ao(U['Cover Earlier'], 'Earlier single', [inst(dobj('earlier', [img(24)]))])
ao(U['Cover Earlier'], 'Earlier cover', [inst(dobj('earlier-cover', [img(25)]), rep: true)])

U['Two reps'] = accession('Two reps', [inst(dobj('acc-1', [img(30)]), rep: true), inst(dobj('acc-2', [img(31)]), rep: true),
                                       inst(dobj('acc-3', [img(32)]))])
U['One rep'] = accession('One rep', [inst(dobj('acc-4', [img(33)]), rep: true), inst(dobj('acc-5', [img(34)]))])
U['Mismatch accession'] = accession('Mismatch accession', [inst(dobj('mm-acc', [img(35)], publish: false), rep: true)])

# A second repository, for the all repositories scope
CODE2 = "V5TR2#{rand(100_000)}".freeze
R2 = "/repositories/#{call(:Post, '/repositories', repo_code: CODE2, name: 'v5 thumbnail readiness test 2')['id']}".freeze
other = resource('Other collection', repo: R2)
U['Other repo'] = ao(other, 'Other repo', [inst(dobj('other-1', [img(40)], repo: R2)), inst(dobj('other-2', [img(41)], repo: R2))], repo: R2)
TITLE = U.invert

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
  [CSV.parse(out.to_s, headers: true).map(&:to_h), log]
end

def reps(title)
  call(:Get, U.fetch(title))['instances'].map { |i| i['is_representative'] ? 'Y' : '' }
end

# Multiple thumbnails
rows, raw = report('multiple_thumbnails')
cases = by_record(rows).map { |title, list| [title, list.map { |r| r['case'] }.uniq.join] }.to_h
check('multiple: cases', cases == {'Multi A' => 'a', '=Formula' => 'a', 'C1 data' => 'b', 'C3 link' => 'b', 'C4 unpublished' => 'b'}, cases.inspect)
check('multiple: formula title guarded', raw.include?("'=Formula"))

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
check('multiple dry run: statuses', statuses.values_at('Multi A', 'C1 data', 'C3 link', 'C4 unpublished') == ['would change', 'would change', 'skipped', 'unchanged'], statuses.inspect)
check('multiple dry run: two Y on one record is an error', statuses['=Formula'] == 'error', statuses.inspect)
check('multiple dry run: nothing written', reps('Multi A') == ['', ''] && reps('C1 data') == ['Y', ''])

result, = remediate(edit, dry_run: false)
check('multiple: Multi A second instance representative', reps('Multi A') == ['', 'Y'], reps('Multi A').inspect)
check('multiple: C1 flag moved', reps('C1 data') == ['', 'Y'], reps('C1 data').inspect)
check('multiple: two Y on one record changes nothing', reps('=Formula') == ['', ''] &&
      result.select { |r| TITLE[r['record_uri']] == '=Formula' }.all? { |r| r['result'] == 'error' && r['message'].include?('more than one Y') },
      [reps('=Formula'), result.select { |r| TITLE[r['record_uri']] == '=Formula' }].inspect)
check('multiple: C3 skipped (lock version)', reps('C3 link') == ['Y', ''] && result.any? { |r| r['result'] == 'skipped' && r['message'].include?('lock version') })
again, = report('multiple_thumbnails')
check('multiple: fixed records gone from the report', (by_record(again).keys & ['Multi A', 'C1 data']).empty?, by_record(again).keys.inspect)
only_y = again.select { |r| TITLE[r['record_uri']] == 'C4 unpublished' }.last.merge('make_representative' => 'Y') # the current representative's row deleted
result, = remediate([only_y], dry_run: false)
check('multiple: deleted rows are fine', reps('C4 unpublished') == ['', 'Y'] && result.first['message'].include?('instead of'), [reps('C4 unpublished'), result.first].inspect)

# Resource cover
rows, = report('resource_cover')
cases = by_record(rows).map { |title, list| [title, list.first.values_at('case', 'competing_record_uri', 'would_185_remark')] }.to_h
check('cover: cases', cases.keys.sort == ['Cover A', 'Cover B', 'Cover Earlier'] &&
                      cases['Cover A'] == ['a', U['Cover A'], ''] && cases['Cover B'] == ['b', U['Cover B'], ''] &&
                      cases['Cover Earlier'][0] == 'a', cases.inspect)
status, log, = run_job('v5_thumbnail_readiness_remediate_job', {'dry_run' => true}, csv: CSV.generate { |c| c << rows.first.keys; rows.each { |r| c << r.values } })
check('cover: nothing to apply', status == 'failed' && log.include?('nothing to apply'), log)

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
check('mismatch: rows', hidden == {'Mismatch rep' => [%w[representative digital_object]], 'Mismatch older' => [%w[older digital_object]],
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
check('mismatch: digital object published', call(:Get, mm_rep_do)['publish'] == true)
check('mismatch: digital object of the accession published', call(:Get, call(:Get, U['Mismatch accession'])['instances'].first['digital_object']['ref'])['publish'] == true)
older_do = call(:Get, U['Mismatch older'])['instances'].first['digital_object']['ref']
check('mismatch: digital object unsuppressed', call(:Get, older_do)['suppressed'] == false)
login(viewer, viewer_password)
links_after = viewer_links.('Mismatch older')
login('admin', 'admin')
check('mismatch: instance link unsuppressed for viewers', [links_before, links_after] == [1, 2], [links_before, links_after].inspect)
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
check('mismatch: file version unpublished', result.first['result'] == 'changed' && call(:Get, U['mm-unpub'])['file_versions'].first['publish'] == false, result.first.inspect)
check('mismatch: component published, parent left suppressed', call(:Get, U['mm-child'])['publish'] == true && call(:Get, U['mm-parent'])['suppressed'] == true)
check('mismatch: warning for the component image', log.include?("Warning: #{U['Mismatch component']}"), log)
again, = report('publication_mismatch')
check('mismatch: only the parent left', by_record(again).keys == ['Mismatch component'] && again.length == 1, by_record(again).inspect)

# Accession representatives
rows, = report('accession_representatives')
check('accessions: rows', by_record(rows).keys == ['Two reps'] && rows.map { |r| r['current_representative'] } == ['Y', 'Y', ''])
two = rows.map(&:dup)
two[0]['make_representative'] = two[1]['make_representative'] = 'Y' # both left representative
result, = remediate(two, dry_run: false)
check('accessions: two representatives left is an error', reps('Two reps') == ['Y', 'Y', ''] &&
      result.all? { |r| r['result'] == 'error' && r['message'].include?('more than one Y') }, [reps('Two reps'), result].inspect)
edit = rows.map(&:dup)
edit[1]['make_representative'] = 'Y'
remediate(edit, dry_run: false)
check('accessions: one representative left', reps('Two reps') == ['', 'Y', ''], reps('Two reps').inspect)
again, = report('accession_representatives')
check('accessions: none left', again.empty?)

# All repositories
rows, _, log = report('multiple_thumbnails', scope: 'all')
check('all repositories: both repositories in the log', [CODE, CODE2].all? { |c| log[/repositories: .*\b#{c}\b/] }, log)
check('all repositories: records of both', (['=Formula', 'Other repo'] - by_record(rows).keys).empty?, by_record(rows).keys.inspect)
rows, = report('multiple_thumbnails')
check('one repository: the other left out', !by_record(rows).key?('Other repo'), by_record(rows).keys.inspect)

puts @failures.zero? ? 'ALL PASSED' : "#{@failures} FAILED"
exit(@failures.zero? ? 0 : 1)
