require_relative '../release_helper'

# Scenarios of the ANW-3070 specification tested here:
#   6   Identify loss of thumbnails from unpublished or suppressed digital objects and digital
#       object components
#   7   Publish/unsuppress digital objects and digital object components and unpublish/suppress file
#       versions
RSpec.describe 'Thumbnails from unpublished or suppressed digital objects (scenarios 6 to 8)' do
  data = {}
  as_viewer = lambda do |&block|
    login(data[:viewer], data[:password])
    block.call
  ensure
    login('admin', 'admin')
  end
  viewer_links = ->(title) { call(:Get, U.fetch(title))['instances'].count { |i| i['digital_object'] } }
  first_do = ->(title) { call(:Get, U.fetch(title))['instances'].first['digital_object']['ref'] }

  before(:all) do
    viewers = call(:Get, "#{R}/groups?group_code=repository-viewers").first['uri']
    data[:viewer] = "viewer#{rand(1_000_000)}"
    data[:password] = rand(36**16).to_s(36)
    call(:Post, "/users?password=#{data[:password]}&groups[]=#{viewers}", 'username' => data[:viewer], 'name' => data[:viewer])
    data[:links_before] = as_viewer.call { viewer_links.('Mismatch older') }
  end

  context 'Scenario 6: an administrator runs the report' do
    before(:all) { data[:rows], = report('publication_mismatch') }

    it 'lists one row per hidden record of each image' do
      hidden = by_record(data[:rows]).map { |title, list| [title, list.map { |r| [r['image_path'], TITLE[r['hidden_record_uri']] || r['hidden_record_type']] }] }.to_h
      expect(hidden).to eq('Mismatch rep' => [%w[representative digital_object]], 'Mismatch older' => [%w[older digital_object]],
                           'Mismatch component' => [%w[representative mm-child], %w[representative mm-parent]],
                           'Mismatch unpublish' => [%w[representative mm-unpub]],
                           'Mismatch accession' => [%w[representative digital_object]])
    end
  end

  context 'Scenario 7: the archivist marks digital objects and a component to publish or unsuppress, ' \
          'and a file version of another digital object to unpublish, saves the file in a spreadsheet and uploads it' do
    before(:all) do
      edit = data[:rows].map(&:dup)
      edit.each do |r|
        # spreadsheets save the report's true and false as TRUE and FALSE
        %w[hidden_record_published hidden_record_suppressed].each { |c| r[c] = r[c].upcase }
        r['publish'] = 'Y' if ['Mismatch rep', 'Mismatch accession'].include?(TITLE[r['record_uri']]) || TITLE[r['hidden_record_uri']] == 'mm-child'
        r['unsuppress'] = 'Y' if TITLE[r['record_uri']] == 'Mismatch older'
        next unless TITLE[r['record_uri']] == 'Mismatch unpublish'

        r['unpublish_file_version'] = 'Y'
        r['file_version_id'] = data[:rows].find { |o| TITLE[o['record_uri']] == 'Mismatch rep' }['file_version_id']
      end
      data[:result], data[:log] = remediate(edit, dry_run: false)
    end

    it 'publishes the digital objects' do
      expect(call(:Get, first_do.('Mismatch rep'))['publish']).to be(true)
      expect(call(:Get, first_do.('Mismatch accession'))['publish']).to be(true)
    end

    it 'unsuppresses the digital object, with its instance and subject links for viewers' do
      older = first_do.('Mismatch older')
      expect(call(:Get, older)['suppressed']).to be(false)
      links, subjects = as_viewer.call { [viewer_links.('Mismatch older'), call(:Get, older)['subjects'].length] }
      expect([data[:links_before], links, subjects]).to eq([1, 2, 1])
    end

    it 'publishes the component and leaves its parent suppressed, with a warning' do
      expect(call(:Get, U['mm-child'])['publish']).to be(true)
      expect(call(:Get, U['mm-parent'])['suppressed']).to be(true)
      expect(data[:log]).to include("Warning: #{U['Mismatch component']}")
    end

    it 'rejects a file version of another digital object, which stays published' do
      wrong = data[:result].find { |r| TITLE[r['record_uri']] == 'Mismatch unpublish' }
      expect([wrong['result'], wrong['message']]).to match(['error', a_string_including('does not belong')])
      expect(call(:Get, first_do.('Mismatch rep'))['file_versions'].first['publish']).to be(true)
    end
  end

  context 'Scenario 7: the archivist marks a file version to unpublish and uploads the file' do
    it 'is not applied when the digital object changed since the report' do
      call(:Post, U['mm-unpub'], call(:Get, U['mm-unpub']).merge('title' => 'mm-unpub edited'))
      stale = data[:rows].find { |r| TITLE[r['record_uri']] == 'Mismatch unpublish' }.merge('unpublish_file_version' => 'Y')
      result, = remediate([stale], dry_run: false)
      expect([result.first['result'], result.first['message']]).to match(['error', a_string_including('run the report again')])
    end

    it 'unpublishes it from a fresh report, and clears its representative flag' do
      fresh = report('publication_mismatch')[0].find { |r| TITLE[r['record_uri']] == 'Mismatch unpublish' }
      result, = remediate([fresh.merge('unpublish_file_version' => 'Y')], dry_run: false)
      expect(result.first['result']).to eq('changed')
      file_version = call(:Get, U['mm-unpub'])['file_versions'].first
      expect(file_version.values_at('publish', 'is_representative')).to eq([false, false])
    end

    it 'leaves a digital object that still saves' do
      expect { call(:Post, U['mm-unpub'], call(:Get, U['mm-unpub'])) }.not_to raise_error
    end
  end

  context 'Scenario 7: when the archivist runs the report again' do
    it 'lists only the component whose parent stays suppressed' do
      again, = report('publication_mismatch')
      expect(by_record(again).keys).to eq(['Mismatch component'])
      expect(again.length).to eq(1)
    end
  end
end
