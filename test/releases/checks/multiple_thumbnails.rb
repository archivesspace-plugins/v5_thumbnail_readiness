# Scenarios 1 to 3: records showing several thumbnails or icons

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
