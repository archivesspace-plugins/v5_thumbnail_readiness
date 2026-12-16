# On a database upgraded to v5 the report job fails with a clear message
require 'net/http'
require 'json'

BACKEND = URI(ENV.fetch('BACKEND_URL', 'http://localhost:8089'))
session = JSON.parse(Net::HTTP.post_form(URI("#{BACKEND}/users/admin/login"), password: 'admin').body)['session']
call = lambda do |method, path, body = nil|
  req = Net::HTTP.const_get(method).new(path, 'Content-Type' => 'application/json', 'X-ArchivesSpace-Session' => session)
  req.body = body.to_json if body
  res = Net::HTTP.start(BACKEND.host, BACKEND.port) { |http| http.request(req) }
  res.content_type == 'application/json' ? JSON.parse(res.body) : res.body
end
puts "ArchivesSpace #{call.(:Get, '/')['archivesSpaceVersion']}"
repo = call.(:Get, '/repositories').last['uri']
id = call.(:Post, "#{repo}/jobs", 'jsonmodel_type' => 'job',
                                    'job' => {'jsonmodel_type' => 'v5_thumbnail_readiness_report_job', 'report' => 'multiple_thumbnails'})['id']
status = nil
150.times { break if %w[completed failed].include?(status = call.(:Get, "#{repo}/jobs/#{id}")['status']); sleep 2 }
log = call.(:Get, "#{repo}/jobs/#{id}/log")
ok = status == 'failed' && log.include?('already upgraded to v5')
puts "#{ok ? 'PASS' : 'FAIL'} report job refuses on v5: #{status} #{log.lines.last(1).join.strip}"
exit(ok ? 0 : 1)
