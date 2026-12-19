# Scenarios 9 to 11: accessions with more than one representative instance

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
