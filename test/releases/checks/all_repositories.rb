# Scenario 1 over all repositories, and one repository only

rows, _, log = report('multiple_thumbnails', scope: 'all')
check('[Scenario 1] all repositories: both repositories in the log', [CODE, CODE2].all? { |c| log[/repositories: .*\b#{c}\b/] }, log)
check('[Scenario 1] all repositories: records of both', (['=Formula', 'Other repo'] - by_record(rows).keys).empty?, by_record(rows).keys.inspect)
rows, = report('multiple_thumbnails')
check('[Scenario 1] one repository: the other left out', !by_record(rows).key?('Other repo'), by_record(rows).keys.inspect)
