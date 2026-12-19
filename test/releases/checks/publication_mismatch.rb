# Scenarios 6 to 8: thumbnails from unpublished or suppressed digital objects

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
subjects_after = call(:Get, older_do)['subjects'].length
login('admin', 'admin')
check('[Scenario 7] mismatch: instance link unsuppressed for viewers', [links_before, links_after] == [1, 2], [links_before, links_after].inspect)
check('[Scenario 7] mismatch: subject link unsuppressed for viewers', subjects_after == 1, subjects_after)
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
unpublished = call(:Get, U['mm-unpub'])
check('[Scenario 7] mismatch: file version unpublished', result.first['result'] == 'changed' && unpublished['file_versions'].first['publish'] == false &&
      unpublished['file_versions'].first['is_representative'] == false, [result.first, unpublished['file_versions']].inspect)
saved = begin
  call(:Post, U['mm-unpub'], unpublished)
rescue RuntimeError => e
  e.message
end
check('mismatch: digital object still saves after the unpublish', saved.is_a?(Hash), saved)
check('[Scenario 7] mismatch: component published, parent left suppressed', call(:Get, U['mm-child'])['publish'] == true && call(:Get, U['mm-parent'])['suppressed'] == true)
check('[Scenario 7] mismatch: warning for the component image', log.include?("Warning: #{U['Mismatch component']}"), log)
again, = report('publication_mismatch')
check('[Scenario 7] mismatch: only the parent left', by_record(again).keys == ['Mismatch component'] && again.length == 1, by_record(again).inspect)
