# Scenarios 4 and 5: resources whose thumbnail changes in v5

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
