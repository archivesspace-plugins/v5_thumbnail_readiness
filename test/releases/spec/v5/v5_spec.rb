require 'net/http'
require 'json'

module V5
  BACKEND = URI(ENV.fetch('BACKEND_URL', 'http://localhost:8089'))

  module_function

  def call(method, path, body = nil)
    @session ||= JSON.parse(Net::HTTP.post_form(URI("#{BACKEND}/users/admin/login"), password: 'admin').body)['session']
    req = Net::HTTP.const_get(method).new(path, 'Content-Type' => 'application/json', 'X-ArchivesSpace-Session' => @session)
    req.body = body.to_json if body
    res = Net::HTTP.start(BACKEND.host, BACKEND.port, read_timeout: 300) { |http| http.request(req) }
    res.content_type == 'application/json' ? JSON.parse(res.body) : res.body
  end

  def repositories
    @repositories ||= call(:Get, '/repositories').map { |r| r['uri'] }
  end

  # image of the archival object the resource showed before the upgrade, and the resource's image now
  def thumbnails(title, cover)
    [titled('archival_objects').fetch(cover).dig('thumbnail', 'image_url'),
     titled('resources').fetch(title).dig('thumbnail', 'image_url')]
  end

  def titled(type)
    (@titled ||= {})[type] ||= repositories.flat_map { |r| call(:Get, "#{r}/#{type}?all_ids=true").map { |i| call(:Get, "#{r}/#{type}/#{i}") } }
                .map { |json| [json['title'], json] }.to_h
  end
end

# Scenarios of the ANW-3070 specification tested here:
#   4   Identify resources which will show a different AO thumbnail/icon post-migration without
#       remediation
#   5   Identify resources which will show a resource thumbnail/icon instead of an AO thumbnail/icon
#       post-migration without remediation
RSpec.describe "#{V5.call(:Get, '/')['archivesSpaceVersion']} on an upgraded database" do
  context 'when an administrator runs a report on the upgraded database' do
    it 'refuses to run the job' do
      repo = V5.repositories.last
      id = V5.call(:Post, "#{repo}/jobs", 'jsonmodel_type' => 'job',
                                          'job' => {'jsonmodel_type' => 'v5_thumbnail_readiness_report_job', 'report' => 'multiple_thumbnails'})['id']
      status = nil
      150.times do
        status = V5.call(:Get, "#{repo}/jobs/#{id}")['status']
        break if %w[completed failed].include?(status)

        sleep 2
      end
      expect(status).to eq('failed')
      expect(V5.call(:Get, "#{repo}/jobs/#{id}/log")).to include('already upgraded to v5')
    end
  end

  shared_examples 'a changed thumbnail' do |title, cover|
    it "changes the thumbnail of #{title}" do
      before, after = V5.thumbnails(title, cover)
      expect(before).not_to be_nil
      expect(after).not_to eq(before)
    end
  end

  shared_examples 'an unchanged thumbnail' do |title, cover|
    it "keeps the thumbnail of #{title}" do
      before, after = V5.thumbnails(title, cover)
      expect(before).not_to be_nil
      expect(after).to eq(before)
    end
  end

  context 'Scenario 4: resources whose v5 thumbnail comes from an archival object that only the upgrade makes representative' do
    context 'when the report listed them' do
      include_examples 'a changed thumbnail', 'Cover Earlier', 'Earlier cover'
    end

    context 'when the report left them out, since the newly marked archival object only gives an icon' do
      include_examples 'an unchanged thumbnail', 'Earlier icon', 'Earlier icon cover'
    end
  end

  context "Scenario 5: resources whose v5 thumbnail is their own instead of an archival object's" do
    context 'when the report listed them' do
      include_examples 'a changed thumbnail', 'Cover A', 'Cover A child'
      include_examples 'a changed thumbnail', 'Cover B', 'Cover B child'
    end

    context 'when the report left them out, since their own instance only gives an icon or a link' do
      include_examples 'an unchanged thumbnail', 'Cover icon', 'Cover icon child'
      include_examples 'an unchanged thumbnail', 'Cover B link', 'Cover B link child'
    end
  end
end
