# On the database of check.rb, upgraded to v5: the jobs refuse, and the resources of seed.rb whose
# thumbnail came from their tree show another one exactly when the resource cover report listed them
require 'net/http'
require 'json'

BACKEND = URI(ENV.fetch('BACKEND_URL', 'http://localhost:8089'))
session = JSON.parse(Net::HTTP.post_form(URI("#{BACKEND}/users/admin/login"), password: 'admin').body)['session']
call = lambda do |method, path, body = nil|
  req = Net::HTTP.const_get(method).new(path, 'Content-Type' => 'application/json', 'X-ArchivesSpace-Session' => session)
  req.body = body.to_json if body
  res = Net::HTTP.start(BACKEND.host, BACKEND.port, read_timeout: 300) { |http| http.request(req) }
  res.content_type == 'application/json' ? JSON.parse(res.body) : res.body
end
failures = 0
check = lambda do |label, ok, detail = ''|
  puts "#{ok ? 'PASS' : 'FAIL'} #{label}#{ok ? '' : ": #{detail}"}"
  failures += 1 unless ok
end
puts "ArchivesSpace #{call.(:Get, '/')['archivesSpaceVersion']}"
repos = call.(:Get, '/repositories').map { |r| r['uri'] }

id = call.(:Post, "#{repos.last}/jobs", 'jsonmodel_type' => 'job',
                                          'job' => {'jsonmodel_type' => 'v5_thumbnail_readiness_report_job', 'report' => 'multiple_thumbnails'})['id']
status = nil
150.times { break if %w[completed failed].include?(status = call.(:Get, "#{repos.last}/jobs/#{id}")['status']); sleep 2 }
log = call.(:Get, "#{repos.last}/jobs/#{id}/log")
check.('report job refuses on v5', status == 'failed' && log.include?('already upgraded to v5'), "#{status} #{log.lines.last(1).join.strip}")

# resource => [archival object whose image it showed before the upgrade, listed by the resource cover report, scenario]
COVERS = {
  'Cover A' => ['Cover A child', true, 5], 'Cover B' => ['Cover B child', true, 5], 'Cover Earlier' => ['Earlier cover', true, 4],
  'Cover icon' => ['Cover icon child', false, 5], 'Cover B link' => ['Cover B link child', false, 5],
  'Earlier icon' => ['Earlier icon cover', false, 4]
}.freeze
titled = lambda do |type|
  repos.flat_map { |r| call.(:Get, "#{r}/#{type}?all_ids=true").map { |i| call.(:Get, "#{r}/#{type}/#{i}") } }
       .to_h { |json| [json['title'], json] }
end
resources = titled.('resources')
aos = titled.('archival_objects')
COVERS.each do |title, (cover, listed, scenario)|
  image = resources.fetch(title).dig('thumbnail', 'image_url')
  before = aos.fetch(cover).dig('thumbnail', 'image_url')
  check.("[Scenario #{scenario}] v5 thumbnail of #{title} #{listed ? 'changed' : 'kept'}", !before.nil? && (image != before) == listed, "#{image.inspect} (was #{before.inspect})")
end
exit(failures.zero? ? 0 : 1)
