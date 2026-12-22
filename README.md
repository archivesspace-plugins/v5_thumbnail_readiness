# v5 Thumbnail Readiness

An ArchivesSpace plugin to run **before upgrading to v5**. It lists the records whose thumbnails or
icons the v5 upgrade changes in ways the upgrade cannot decide for you, and applies your choices.

Supported: ArchivesSpace **3.4.0 to 4.2.1**, MySQL. On a database already upgraded to v5 the jobs stop
with a message. Older than 3.4.0: upgrade to 4.2.1 first, run the plugin, then upgrade to v5.

## Do I need it?

In ArchivesSpace 4.2.1 and earlier, a resource or archival object page could show several thumbnails, one
for each digital object instance. It could also show thumbnails from digital objects or components that
were unpublished or suppressed. A resource without an image of its own took its thumbnail from an archival
object in its tree, and an accession could have more than one representative instance.

In v5, each resource, archival object or accession page shows at most one thumbnail, from a published and
unsuppressed digital object. That thumbnail comes from the record's representative instance or, for a
resource, from its tree, which can be a different archival object than before v5.

During the v5 upgrade, migration 185 marks a record's only shown digital object instance as representative, and migration 183 keeps the
first of an accession's representative instances. Other cases are left for the archivist to fix, and
ArchivesSpace itself has no way to find them before upgrading.

This plugin must be run before upgrading to v5. Its reports list the records whose thumbnails or icons change
in v5, the unpublished or suppressed digital objects that pages show today, and accessions with more than one
representative instance.

By editing the editable columns of the reports, you can mark the desired changes and use the plugin's "Apply Changes" to apply them.

If none of your records link more than one digital object, and all digital objects with images are
published and unsuppressed, you most likely have nothing to do. The reports of this plugin will tell you for sure.

## Install

1. Download the [latest release](https://github.com/archivesspace-plugins/v5_thumbnail_readiness/releases)
   (or clone this repository) into `plugins/v5_thumbnail_readiness`.
2. Add it to `config/config.rb`: `AppConfig[:plugins] = ['local', 'v5_thumbnail_readiness']`
3. Restart ArchivesSpace.

After the v5 upgrade, remove it from `AppConfig[:plugins]`.

The staff interface forms are in English, German, Spanish, French, Japanese and Ukrainian (the
languages users can choose in 3.4.0 to 4.2.1). The CSV columns, the job logs and the `Y` marks stay in English.

## Use

As a system administrator, in any repository: **Create > Background Job > v5 Thumbnail Readiness
Report**. Pick a report and whether to look at all repositories or this one. When the job completes,
download the CSV under **Files**. In the first two reports below its `case` column says why a record is
listed, and the job log counts the records of each case and explains it in one line.

Fill in the editable column(s), marked `(editable)` in the header, with `Y` (or any value ArchivesSpace's CSV
importers read as true: `yes`, `true`, `t` or `1`, in any case), save as CSV (UTF-8) and upload it with **Create > Background
Job > v5 Thumbnail Readiness Apply Changes**. Keep **Dry run** checked the first time: the job then
writes nothing, and its result CSV (the second file under Files) says for each row whether it would be
changed, left unchanged, skipped or rejected, and why. Then run it again without Dry run.

- A record edited since the report is skipped (its lock version changed). Run the report again for it.
- Rows without such a mark change nothing and may be deleted or cleared. Extra columns you add are ignored.
  A result CSV can be uploaded again, for example the dry run's for the real run.
- Changed records are reindexed. Changes are plain database writes that set only the flags shown in the
  report, like the v5 migrations do. Saving the whole record instead would rewrite all its fields and
  recreate its subrecords (instances, file versions, dates, notes) with new ids. Unsuppressing is the
  exception: it uses ArchivesSpace's own Unsuppress (below).
- Canceling the job stops it between records: the result CSV marks the rows not applied as `canceled`.
- Back up the database first, as for any batch change.

### Records showing several thumbnails or icons

Resources and archival objects whose page shows one thumbnail or icon per digital object instance,
where v5 will show only one. One row per digital object instance.

- `no_representative`: no representative instance, two or more thumbnails or icons. (Records with
  exactly one are marked representative by the upgrade itself and are not listed.)
- `representative_not_shown`: an instance is marked representative, but its digital object has no file
  version that this ArchivesSpace version can show as the representative image (for example its image is a data:
  URI, or it has only a link), so the page shows the other instances too. v5 shows only the
  representative one.

Editable: `make_representative`. Put `Y` on the instance to show in v5, at most one per record. For
`representative_not_shown` this moves the representative flag. Resources whose thumbnail comes from their tree are in the next
report instead.

Making an archival object's instance representative can change its resource's thumbnail right away, already
in this version: a resource without a representative image of its own takes the first published archival
object in its tree that has a representative instance, here and in v5 alike. A resource that then shows the
same thumbnail here and in v5 is no longer in the next report. So apply this report first, then run the
resource report (or run it again).

`current_representative` is not edited: it shows which instance is representative now (`Y`), for example the one
that `representative_not_shown` cannot display, or an accession's duplicates. The upload compares it with the
database and skips a record whose representative instances changed since the report (only the rows still in the
file count, so deleting rows is fine). `make_representative` is the only column the upload acts on: empty leaves
the record as it is, one mark sets that instance (on the current one: unchanged, or for an accession, keeps only
it), two marks on one record are an error. With a single column edited in place, "leave it" and "I chose this
one" would look the same, moving the flag would need the old `Y` removed by hand, and the check for changes since
the report would have nothing to compare.

### Resources whose thumbnail may change

Resources whose thumbnail comes from an archival object in their tree, where v5 shows another one. v5
takes a resource's thumbnail from its own representative instance if that shows an image, else from the
first archival object in the tree with one, else the resource's own icon. Images and icons count as v5 sees them
after the upgrade:

- `upgrade_marks_competing`: the upgrade marks a single instance representative on the resource itself
  or on an archival object in its tree (`competing_record_uri`), whose image v5 shows instead (for the
  resource: or its icon, when no archival object has an image). An instance that only gives a link does
  not change the thumbnail, so it is not listed.
- `own_representative_not_shown`: the resource has its own representative instance that this version
  cannot display, so it used the tree. v5 shows the resource's own image instead (or its icon, when no
  archival object has an image).

Nothing to upload. To keep the current thumbnail (`cover_from_record_uri`, `cover_digital_object_uri`):

- link that digital object to the resource as well and make that instance representative,
- `own_representative_not_shown`: clear the resource's representative instance (click the "Representative" label of the
  instance in the staff interface) or move it. If `would_185_remark` is `Y`, the resource then has a
  single instance that the upgrade marks representative again, so this does not help,
- or accept the new thumbnail. After the upgrade the same changes can be made in v5.

### Thumbnails from unpublished or suppressed digital objects

Records whose thumbnail or icon comes from a digital object or component that is unpublished or
suppressed. This version shows them, but v5 does not. One row per unpublished or suppressed record in the
image's chain: the digital object, and for an image from a component, the component and its parents.

Editable: `publish`, `unsuppress` (that row's digital object or component), `unpublish_file_version`
(the file version shown, to stop showing the image now too). Publishing sets only that record's own flag:
publishing a component does not publish its parents. Unsuppressing does what **Unsuppress** in the staff
interface does, as suppressing did: the record, its components and all its links (from records, to agents,
subjects and events). When a marked image would still not show in v5, the log says so.
A file version is unpublished only if it still belongs to the row's digital object and that digital
object (or component) is unchanged since the report. If it was representative, it no longer is, since
ArchivesSpace saves no unpublished representative file version. A row marked both ways gets both
messages, under the worse of the two results.

### Accessions with more than one representative instance

Possible only through the API. The upgrade keeps the first. To keep another, put `Y` in
`make_representative` on it (one per accession). The two representative columns work as described above.

## Testing

`test/unit/`: RSpec specs of the rules and the changes, without ArchivesSpace (any Ruby 2.5+ or JRuby 9.2+).
The changes and the loader run against an in-memory SQLite database, so the specs need the `sequel` and
`sqlite3` gems (`jdbc-sqlite3` on JRuby). Examples are grouped under the numbered scenarios of the ANW-3070
specification ("Scenario 1" to "Scenario 11"), and the release specs carry the same numbers:

    gem install rspec sequel sqlite3
    rspec test/unit

`test/releases/run.sh`: Docker. Seeds the cases of the specification (`seed.rb`) through the API of each
release, runs both jobs and checks the CSVs and records with RSpec (`spec/release`, one file per report, run in
order since each changes the records the next one sees). Then it upgrades the last database with v5
(`spec/v5`): the jobs must refuse it, and the test resources must show a new thumbnail exactly when the
resource cover report listed them.

    test/releases/run.sh                  # 3.4.1 3.5.1 4.0.0 4.2.1, then 5.0.0-RC1
    test/releases/run.sh 4.2.1            # one release
    test/releases/run.sh try 4.2.1        # leave it running: http://localhost:8080, admin / admin
    test/releases/run.sh try 4.2.1 --seed # the same, with the records of the specification, to test by hand
    test/releases/run.sh down             # remove containers and data

To run a second stack next to one left running, give it another name and ports:
`TEST_PROJECT=second BACKEND_PORT=28089 STAFF_PORT=28080 PUBLIC_PORT=28081 test/releases/run.sh 4.2.1`.

Specification: ANW-3070.
