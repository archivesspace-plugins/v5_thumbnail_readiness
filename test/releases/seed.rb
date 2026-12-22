# Seeds the cases of the specification through the backend API of a fresh 3.4.0 .. 4.2.1 instance.
# Used by spec/release, and by run.sh try VERSION --seed (then it prints where the records are).
require 'net/http'
require 'json'
require 'csv'

BACKEND = URI(ENV.fetch('BACKEND_URL', 'http://localhost:8089'))

SESSION = {} # :id, shared by the seed and the specs
def request(req)
  req['X-ArchivesSpace-Session'] = SESSION[:id] if SESSION[:id]
  res = Net::HTTP.start(BACKEND.host, BACKEND.port, read_timeout: 300) { |http| http.request(req) }
  raise "#{req.method} #{req.path}: #{res.code} #{res.body[0, 400]}" unless res.is_a?(Net::HTTPSuccess)

  res.body
end

def call(method, path, body = nil)
  req = Net::HTTP.const_get(method).new(path, 'Content-Type' => 'application/json')
  req.body = body.to_json if body
  JSON.parse(request(req))
end

def login(user, password)
  SESSION[:id] = JSON.parse(Net::HTTP.post_form(URI("#{BACKEND}/users/#{user}/login"), password: password).body)['session']
end

login('admin', 'admin')
puts "ArchivesSpace #{call(:Get, '/')['archivesSpaceVersion']}"

# --- Seed

CODE = "V5TR#{rand(100_000)}".freeze
repo = call(:Post, '/repositories', repo_code: CODE, name: 'v5 thumbnail readiness test', publish: true)['id']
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

def dobj(title, file_versions = [], publish: true, suppressed: false, repo: R, subjects: [])
  uri = call(:Post, "#{repo}/digital_objects", 'title' => title, 'digital_object_id' => "#{title}-#{rand(1_000_000)}",
                                             'publish' => publish, 'file_versions' => file_versions,
                                             'subjects' => subjects.map { |s| {'ref' => s} })['uri']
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
U['Multi B'] = ao(main, 'Multi B', [inst(dobj('icon', [link(3)])), inst(dobj('image', [img(4)]))])
U['Single'] = ao(main, 'Single', [inst(dobj('single', [img(5)]))])
U['C1 data'] = ao(main, 'C1 data', [inst(dobj('c1', [fv(DATA)]), rep: true), inst(dobj('c1-other', [img(6)]))])
U['C3 link'] = ao(main, 'C3 link', [inst(dobj('c3', [link(7)]), rep: true), inst(dobj('c3-other', [img(8)]))])
U['C4 unpublished'] = ao(main, 'C4 unpublished', [inst(dobj('c4', [img(9, publish: false)]), rep: true), inst(dobj('c4-other', [img(10)]))])
U['Rep ok'] = ao(main, 'Rep ok', [inst(dobj('rep-ok', [img(11)]), rep: true), inst(dobj('rep-ok-other', [img(12)]))])
U['Mismatch rep'] = ao(main, 'Mismatch rep', [inst(dobj('mm-rep', [img(13)], publish: false), rep: true)])
subject = call(:Post, '/subjects', 'source' => 'local', 'vocabulary' => '/vocabularies/1',
                                  'terms' => [{'term' => "mm-subject #{rand(1_000_000)}", 'term_type' => 'topical', 'vocabulary' => '/vocabularies/1'}])['uri']
U['Mismatch older'] = ao(main, 'Mismatch older', [inst(dobj('mm-older', [img(14)], suppressed: true, subjects: [subject])),
                                                  inst(dobj('mm-older-2', [img(15)]))])
mm_do = dobj('mm-component')
parent = component(mm_do, 'mm-parent', [], suppressed: true)
U['mm-child'] = component(mm_do, 'mm-child', [img(16, rep: true)], parent: parent, publish: false)
U['mm-parent'] = parent
U['Mismatch component'] = ao(main, 'Mismatch component', [inst(mm_do, rep: true)])
U['mm-unpub'] = dobj('mm-unpub', [img(17, rep: true)], publish: false)
U['Mismatch unpublish'] = ao(main, 'Mismatch unpublish', [inst(U['mm-unpub'], rep: true), inst(dobj('mm-unpub-2', [img(18)]))])

U['Cover A'] = resource('Cover A', [inst(dobj('cover-a-own', [img(20)]))])
ao(U['Cover A'], 'Cover A child', [inst(dobj('cover-a-child', [img(21)]), rep: true)])
U['Cover B'] = resource('Cover B', [inst(dobj('cover-b-own', [fv(DATA)]), rep: true), inst(dobj('cover-b-other', [img(22)]))])
ao(U['Cover B'], 'Cover B child', [inst(dobj('cover-b-child', [img(23)]), rep: true)])
U['Cover Earlier'] = resource('Cover Earlier')
ao(U['Cover Earlier'], 'Earlier single', [inst(dobj('earlier', [img(24)]))])
ao(U['Cover Earlier'], 'Earlier cover', [inst(dobj('earlier-cover', [img(25)]), rep: true)])
# Not listed: v5 skips an instance that only gives a link and keeps the tree image
U['Cover icon'] = resource('Cover icon', [inst(dobj('cover-icon-own', [link(26)]))])
ao(U['Cover icon'], 'Cover icon child', [inst(dobj('cover-icon-child', [img(27)]), rep: true)])
U['Cover B link'] = resource('Cover B link', [inst(dobj('cover-b-link-own', [link(28)]), rep: true)])
ao(U['Cover B link'], 'Cover B link child', [inst(dobj('cover-b-link-child', [img(29)]), rep: true)])
U['Earlier icon'] = resource('Earlier icon')
ao(U['Earlier icon'], 'Earlier icon single', [inst(dobj('earlier-icon', [link(36)]))])
ao(U['Earlier icon'], 'Earlier icon cover', [inst(dobj('earlier-icon-cover', [img(37)]), rep: true)])

U['Two reps'] = accession('Two reps', [inst(dobj('acc-1', [img(30)]), rep: true), inst(dobj('acc-2', [img(31)]), rep: true),
                                       inst(dobj('acc-3', [img(32)]))])
U['One rep'] = accession('One rep', [inst(dobj('acc-4', [img(33)]), rep: true), inst(dobj('acc-5', [img(34)]))])
U['Mismatch accession'] = accession('Mismatch accession', [inst(dobj('mm-acc', [img(35)], publish: false), rep: true)])

# A second repository, for the all repositories scope
CODE2 = "V5TR2#{rand(100_000)}".freeze
R2 = "/repositories/#{call(:Post, '/repositories', repo_code: CODE2, name: 'v5 thumbnail readiness test 2', publish: true)['id']}".freeze
other = resource('Other collection', repo: R2)
U['Other repo'] = ao(other, 'Other repo', [inst(dobj('other-1', [img(40)], repo: R2)), inst(dobj('other-2', [img(41)], repo: R2))], repo: R2)
TITLE = U.invert

if $PROGRAM_NAME == __FILE__
  puts "Seeded repositories #{CODE} and #{CODE2} (the latter with 'Other repo' only)."
  puts 'Staff interface (admin / admin), public interface once indexed:'
  U.each do |title, uri|
    puts format('  %-20s http://localhost:8080/resolve/readonly?uri=%s  http://localhost:8081%s', title, uri, uri)
  end
end
