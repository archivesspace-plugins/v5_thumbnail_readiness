# Remediation against an in-memory SQLite database with the columns it touches (SQLITE_URL in spec_helper)
require_relative 'spec_helper'

if SQLITE_URL
  require_relative '../../backend/lib/v5_thumbnail_readiness/remediation/publication_upload'
  require_relative '../../backend/lib/v5_thumbnail_readiness/remediation/representative_upload'
end

# Scenarios of the ANW-3070 specification tested here:
#   2   Successfully designate one digital object instance of impacted records as representative
#   3   Unsuccessfully designate one digital object instance of impacted records as representative
#   7   Publish/unsuppress digital objects and digital object components and unpublish/suppress file
#       versions
#   8   Publish/unsuppress digital objects and digital object components and unpublish/suppress file
#       versions failure
#   10  Remediate duplicative representative digital object instances on accessions
#   11  Remediate duplicative representative digital object instances on accessions failure
RSpec.describe 'V5ThumbnailReadiness::Remediation::Upload' do
  let(:reports) { V5ThumbnailReadiness::Reports }

  before(:all) { skip('sequel and sqlite3 gems missing') unless SQLITE_URL }

  before do
    @db = Sequel.connect(SQLITE_URL)
    mtimes = ->(t) { t.Integer :lock_version, default: 0; t.Time :system_mtime; t.Time :user_mtime; t.String :last_modified_by }
    %i[resource archival_object accession].each do |table|
      @db.create_table(table) { primary_key :id; Integer :repo_id; Integer :suppressed, default: 0; Integer :root_record_id; mtimes.(self) }
    end
    @db.create_table(:digital_object) { primary_key :id; Integer :repo_id; Integer :publish; Integer :suppressed, default: 0; mtimes.(self) }
    @db.create_table(:digital_object_component) do
      primary_key :id; Integer :repo_id; Integer :root_record_id; Integer :parent_id; Integer :publish; Integer :suppressed, default: 0
      mtimes.(self)
    end
    @db.create_table(:instance) { primary_key :id; Integer :resource_id; Integer :archival_object_id; Integer :accession_id; Integer :is_representative }
    @db.create_table(:instance_do_link_rlshp) { primary_key :id; Integer :instance_id; Integer :digital_object_id; Integer :suppressed, default: 0; Time :system_mtime }
    @db.create_table(:file_version) do
      primary_key :id; Integer :digital_object_id; Integer :digital_object_component_id; Integer :publish; Integer :is_representative
    end

    @resource = @db[:resource].insert(repo_id: 2, lock_version: 0)
    @ao = @db[:archival_object].insert(repo_id: 2, root_record_id: @resource, lock_version: 5)
    @do1 = digital_object_row
    @do2 = digital_object_row
    @i1 = instance_row(@ao, @do1, rep: true)
    @i2 = instance_row(@ao, @do2)
  end

  after { @db.disconnect }

  def digital_object_row(publish: 1, suppressed: 0)
    @db[:digital_object].insert(repo_id: 2, publish: publish, suppressed: suppressed, lock_version: 1)
  end

  def instance_row(ao_id, do_id, rep: false)
    id = @db[:instance].insert(archival_object_id: ao_id, is_representative: rep ? 1 : nil)
    @db[:instance_do_link_rlshp].insert(instance_id: id, digital_object_id: do_id)
    id
  end

  def ao_uri(id = @ao)
    "/repositories/2/archival_objects/#{id}"
  end

  def do_uri(id)
    "/repositories/2/digital_objects/#{id}"
  end

  def multiple_row(do_id, current: false, choose: false, record_uri: ao_uri, lock_version: 5)
    reports::COLUMNS[reports::MULTIPLE_THUMBNAILS].map { |c| [c, ''] }.to_h.merge(
      'report' => reports::MULTIPLE_THUMBNAILS, 'case' => reports::REPRESENTATIVE_NOT_SHOWN, 'record_type' => 'archival_object',
      'record_uri' => record_uri, 'record_lock_version' => lock_version.to_s, 'instance_occurrence' => '1',
      'digital_object_uri' => do_uri(do_id), 'current_representative' => current ? 'Y' : '',
      'make_representative' => choose ? 'Y' : ''
    )
  end

  def apply(rows, dry_run: false, canceled: nil)
    V5ThumbnailReadiness::Remediation::Upload.for(@db, rows, username: 'tester', dry_run: dry_run, canceled: canceled).run
  end

  def representatives
    @db[:instance].order(:id).select_map(:is_representative)
  end

  def statuses(remediation)
    remediation.results.map { |r| [r.status, r.message] }
  end

  describe 'Upload.for' do
    def upload(report)
      rows = [reports::COLUMNS.fetch(report, []).map { |c| [c, ''] }.to_h.merge('report' => report)]
      V5ThumbnailReadiness::Remediation::Upload.for(@db, rows, username: 'tester', dry_run: true)
    end

    it 'picks the upload of the report the file comes from' do
      expect(upload(reports::PUBLICATION_MISMATCH)).to be_a(V5ThumbnailReadiness::Remediation::PublicationUpload)
      expect(upload(reports::MULTIPLE_THUMBNAILS)).to be_a(V5ThumbnailReadiness::Remediation::RepresentativeUpload)
      expect(upload(reports::ACCESSION_REPRESENTATIVES).report).to eq(reports::ACCESSION_REPRESENTATIVES)
    end

    it 'refuses files it cannot apply' do
      expect { upload(reports::RESOURCE_COVER) }.to raise_error(ArgumentError, /nothing to apply/)
      expect { upload('other') }.to raise_error(ArgumentError, /not a report of this plugin/)
      expect { V5ThumbnailReadiness::Remediation::Upload.for(@db, [], username: 'tester', dry_run: true) }.to raise_error(ArgumentError, /no rows/)
    end
  end

  context 'Scenario 2: the archivist marks one instance per record in the several thumbnails report and uploads it' do
    it 'moves the representative flag' do
      result = apply([multiple_row(@do1, current: true), multiple_row(@do2, choose: true)])
      expect(representatives).to eq([nil, 1])
      expect(result.results.first.status).to eq('changed')
      expect(@db[:archival_object].where(id: @ao).get(:lock_version)).to eq(6)
      expect(@db[:archival_object].where(id: @ao).get(:last_modified_by)).to eq('tester')
    end

    it 'reads a mark as the CSV importers read a boolean' do
      %w[y Yes TRUE t 1].each do |mark|
        @db[:instance].update(is_representative: nil)
        @db[:instance].where(id: @i1).update(is_representative: 1)
        @db[:archival_object].where(id: @ao).update(lock_version: 5)
        apply([multiple_row(@do1, current: true), multiple_row(@do2).merge('make_representative' => mark)])
        expect([mark, representatives]).to eq([mark, [nil, 1]])
      end
      %w[n no false 0 x].each do |mark|
        result = apply([multiple_row(@do1, current: true), multiple_row(@do2).merge('make_representative' => mark)], dry_run: true)
        expect([mark, result.summary]).to eq([mark, 'unchanged' => 2])
      end
    end

    it 'accepts a file without the rows of other instances' do
      result = apply([multiple_row(@do2, choose: true)])
      expect(representatives).to eq([nil, 1])
      status, message = statuses(result).first
      expect(status).to eq('changed')
      expect(message).to include("instead of #{do_uri(@do1)}#1")
    end

    it 'writes nothing in a dry run, and says what it would replace' do
      result = apply([multiple_row(@do2, choose: true)], dry_run: true)
      expect(statuses(result).first).to eq(['would change', "would make #{do_uri(@do2)}#1 representative instead of #{do_uri(@do1)}#1"])
      expect(representatives).to eq([1, nil])
      expect(@db[:archival_object].where(id: @ao).get(:lock_version)).to eq(5)
    end
  end

  context 'Scenario 3: the archivist marks two instances on one record in the several thumbnails report' do
    it 'rejects more than one Y on a record' do
      result = apply([multiple_row(@do1, current: true, choose: true), multiple_row(@do2, choose: true)])
      expect(statuses(result).first).to eq(['error', 'more than one Y in make_representative'])
      expect(representatives).to eq([1, nil])
    end
  end

  describe 'rows that no longer fit the database' do
    it 'skips a record whose uploaded rows no longer match' do
      @db[:instance].update(is_representative: nil)
      @db[:instance].where(id: @i2).update(is_representative: 1)
      result = apply([multiple_row(@do1, current: true, choose: true), multiple_row(@do2)])
      expect(statuses(result).first).to eq(['skipped', 'representative instances changed since the report'])
      expect(representatives).to eq([nil, 1])
    end

    it 'skips a record changed since the report' do
      result = apply([multiple_row(@do2, choose: true, lock_version: 4)])
      status, message = statuses(result).first
      expect(status).to eq('skipped')
      expect(message).to include('lock version')
      expect(representatives).to eq([1, nil])
    end

    it 'rejects a record URI of another repository' do
      result = apply([multiple_row(@do2, choose: true, record_uri: "/repositories/3/archival_objects/#{@ao}")])
      status, message = statuses(result).first
      expect(status).to eq('error')
      expect(message).to include('not found in repository 3')
      expect(representatives).to eq([1, nil])
    end
  end

  describe 'accession representatives (scenarios 10 and 11)' do
    # [accession id, rows]. The rows' digital_object_uri tell the instances apart
    def accession_rows(currents, chosen)
      acc = @db[:accession].insert(repo_id: 2, lock_version: 3)
      dos = currents.map do |current|
        do_id = digital_object_row
        id = @db[:instance].insert(accession_id: acc, is_representative: current ? 1 : nil)
        @db[:instance_do_link_rlshp].insert(instance_id: id, digital_object_id: do_id)
        do_id
      end
      rows = dos.each_with_index.map do |do_id, n|
        multiple_row(do_id, current: currents[n], choose: chosen.include?(n), record_uri: "/repositories/2/accessions/#{acc}", lock_version: 3)
          .merge('report' => reports::ACCESSION_REPRESENTATIVES, 'case' => '', 'record_type' => 'accession')
      end
      [acc, rows]
    end

    def accession_representatives(acc)
      @db[:instance].where(accession_id: acc).order(:id).select_map(:is_representative)
    end

    context 'Scenario 10: the archivist marks one representative instance to keep on an accession' do
      it 'keeps only the chosen representative' do
        acc, rows = accession_rows([true, true, false], [1])
        result = apply(rows)
        expect(statuses(result).first)
          .to eq(['changed', "made #{rows[1]['digital_object_uri']}#1 representative instead of #{rows[0]['digital_object_uri']}#1"])
        expect(accession_representatives(acc)).to eq([nil, 1, nil])
        expect(@db[:accession].where(id: acc).get(:lock_version)).to eq(4)
      end
    end

    context 'Scenario 11: the archivist marks two representative instances to keep on an accession' do
      it 'rejects leaving two representatives' do
        acc, rows = accession_rows([true, true, false], [0, 1])
        expect(statuses(apply(rows)).first).to eq(['error', 'more than one Y in make_representative'])
        expect(accession_representatives(acc)).to eq([1, 1, nil])
      end
    end

    it 'refuses accession rows in the several thumbnails report' do
      _, rows = accession_rows([true, true], [1])
      rows = rows.map { |r| r.merge('report' => reports::MULTIPLE_THUMBNAILS) }
      expect(statuses(apply(rows)).first.first).to eq('error')
    end
  end

  describe 'publication mismatch (scenarios 7 and 8)' do
    def mismatch_row(hidden_do, fv_id, marks = {}, owner_lock_version: 1)
      reports::COLUMNS[reports::PUBLICATION_MISMATCH].map { |c| [c, ''] }.to_h.merge(
        'report' => reports::PUBLICATION_MISMATCH, 'record_type' => 'archival_object', 'record_uri' => ao_uri,
        'record_lock_version' => '5', 'image_path' => 'older', 'digital_object_uri' => do_uri(hidden_do),
        'file_version_id' => fv_id.to_s, 'file_version_owner_lock_version' => owner_lock_version.to_s,
        'hidden_record_uri' => do_uri(hidden_do), 'hidden_record_type' => 'digital_object',
        'hidden_record_lock_version' => @db[:digital_object].where(id: hidden_do).get(:lock_version).to_s,
        'hidden_record_published' => (@db[:digital_object].where(id: hidden_do).get(:publish) == 1).to_s,
        'hidden_record_suppressed' => (@db[:digital_object].where(id: hidden_do).get(:suppressed) == 1).to_s
      ).merge(marks)
    end

    def file_version_row(do_id, rep: false)
      @db[:file_version].insert(digital_object_id: do_id, publish: 1, is_representative: rep ? 1 : nil)
    end

    # ArchivesSpace's set_suppressed is not here: record the calls
    let(:unsuppressed) { [] }

    before do
      calls = unsuppressed
      allow_any_instance_of(V5ThumbnailReadiness::Remediation::Writer).to receive(:unsuppress!) do |writer, table, id|
        calls << [table, id]
        writer.db[table].where(id: id).update(suppressed: 0)
      end
    end

    def component_row(do_id, parent: nil, suppressed: 0)
      id = @db[:digital_object_component].insert(repo_id: 2, root_record_id: do_id, parent_id: parent, publish: 1, suppressed: suppressed, lock_version: 1)
      ["/repositories/2/digital_object_components/#{id}", id]
    end

    def component_hidden_row(do_id, fv_id, uri, marks = {})
      mismatch_row(do_id, fv_id, marks).merge('image_path' => 'representative', 'hidden_record_uri' => uri,
                                              'hidden_record_type' => 'digital_object_component', 'hidden_record_lock_version' => '1',
                                              'hidden_record_published' => 'true', 'hidden_record_suppressed' => 'true')
    end

    context 'Scenario 7: the archivist marks digital objects or components to publish or unsuppress, and file versions to unpublish' do
      it "unsuppresses through ArchivesSpace's own unsuppress" do
        hidden = digital_object_row(suppressed: 1)
        fv = file_version_row(hidden)
        result = apply([mismatch_row(hidden, fv, {'unsuppress' => 'Y'})])
        expect(statuses(result)).to eq([['changed', 'unsuppressed with its components and links']])
        expect(unsuppressed).to eq([[:digital_object, hidden]])
        expect(@db[:digital_object].where(id: hidden).get(:lock_version)).to eq(2)
      end

      it 'reads the TRUE and FALSE a spreadsheet saves' do
        hidden = digital_object_row(suppressed: 1)
        row = mismatch_row(hidden, file_version_row(hidden), {'unsuppress' => 'Y'})
        result = apply([row.merge('hidden_record_published' => 'TRUE', 'hidden_record_suppressed' => 'TRUE')])
        expect(statuses(result)).to eq([['changed', 'unsuppressed with its components and links']])
        expect(unsuppressed).to eq([[:digital_object, hidden]])
      end

      it 'does not unsuppress in a dry run' do
        hidden = digital_object_row(suppressed: 1)
        result = apply([mismatch_row(hidden, file_version_row(hidden), {'unsuppress' => 'Y'})], dry_run: true)
        expect(statuses(result)).to eq([['would change', 'would be unsuppressed with its components and links']])
        expect(unsuppressed).to be_empty
      end

      it 'unpublishes a representative file version and clears the flag' do
        hidden = digital_object_row(publish: 0)
        fv = file_version_row(hidden, rep: true)
        result = apply([mismatch_row(hidden, fv, {'unpublish_file_version' => 'Y'})])
        expect(statuses(result)).to eq([['changed', "file version #{fv} unpublished and no longer representative"]])
        expect(@db[:file_version].where(id: fv).select(:publish, :is_representative).first).to eq(publish: 0, is_representative: nil)
      end

      it 'counts a component as unsuppressed with its digital object or an ancestor' do
        hidden = digital_object_row(suppressed: 1)
        fv = file_version_row(hidden)
        parent_uri, parent = component_row(hidden, suppressed: 1)
        child_uri, = component_row(hidden, parent: parent, suppressed: 1)
        with_do = apply([mismatch_row(hidden, fv, {'unsuppress' => 'Y'}).merge('image_path' => 'representative'),
                         component_hidden_row(hidden, fv, child_uri), component_hidden_row(hidden, fv, parent_uri)], dry_run: true)
        expect(with_do.warnings).to be_empty
        only_child = apply([component_hidden_row(hidden, fv, child_uri, 'unsuppress' => 'Y'), component_hidden_row(hidden, fv, parent_uri)],
                           dry_run: true)
        expect(only_child.warnings.join).to include("still won't show in v5")
        only_parent = apply([component_hidden_row(hidden, fv, child_uri), component_hidden_row(hidden, fv, parent_uri, 'unsuppress' => 'Y')],
                            dry_run: true)
        expect(only_parent.warnings).to be_empty
        spreadsheet = ->(row) { row.merge('hidden_record_published' => 'TRUE', 'hidden_record_suppressed' => 'TRUE') }
        saved = apply([spreadsheet.call(component_hidden_row(hidden, fv, child_uri)),
                       spreadsheet.call(component_hidden_row(hidden, fv, parent_uri, 'unsuppress' => 'Y'))], dry_run: true)
        expect(saved.warnings).to be_empty
      end

      it 'warns only about rows still hidden after a spreadsheet saves FALSE' do
        hidden = digital_object_row(publish: 0, suppressed: 1)
        fv = file_version_row(hidden)
        uri, = component_row(hidden, suppressed: 0)
        shown = component_hidden_row(hidden, fv, uri).merge('hidden_record_published' => 'TRUE', 'hidden_record_suppressed' => 'FALSE')
        result = apply([mismatch_row(hidden, fv, {'unsuppress' => 'Y'}).merge('image_path' => 'representative', 'hidden_record_published' => 'FALSE',
                                                                              'hidden_record_suppressed' => 'TRUE', 'publish' => 'Y'), shown],
                       dry_run: true)
        expect(result.row_statuses[2].first).to eq('would change')
        expect(result.warnings).to be_empty
      end

      it 'publishes a digital object and unpublishes its file version in one row' do
        hidden = digital_object_row(publish: 0)
        fv = file_version_row(hidden)
        result = apply([mismatch_row(hidden, fv, {'publish' => 'Y', 'unpublish_file_version' => 'Y'})])
        expect(result.row_statuses).to eq(2 => ['changed', "published, and file version #{fv} unpublished"])
        expect(result.summary).to eq('changed' => 1)
        expect([@db[:digital_object].where(id: hidden).get(:publish), @db[:file_version].where(id: fv).get(:publish)]).to eq([1, 0])
      end

      it 'counts each row once' do
        hidden = digital_object_row(publish: 0)
        fv = file_version_row(hidden)
        other_fv = file_version_row(@do2)
        result = apply([mismatch_row(hidden, fv, {'unpublish_file_version' => 'Y'}), mismatch_row(hidden, other_fv, {'unpublish_file_version' => 'Y'}),
                        mismatch_row(@do1, 0)])
        expect(result.row_statuses.map { |n, (status, _)| [n, status] }.to_h).to eq(2 => 'changed', 3 => 'error', 4 => 'unchanged')
        expect(result.summary).to eq('changed' => 1, 'error' => 1, 'unchanged' => 1)
      end
    end

    context 'Scenario 8: a publication upload never leaves a record with two representative instances' do
      it 'leaves the representative instances as they are' do
        hidden = digital_object_row(publish: 0)
        fv = file_version_row(hidden)
        instance_row(@ao, hidden)
        result = apply([mismatch_row(hidden, fv, {'publish' => 'Y'})])
        expect(result.results.first.status).to eq('changed')
        expect(representatives).to eq([1, nil, nil])
      end
    end

    it 'rejects unpublishing a file version of another digital object' do
      other_fv = file_version_row(@do2)
      hidden = digital_object_row(publish: 0)
      result = apply([mismatch_row(hidden, other_fv, {'unpublish_file_version' => 'Y'})])
      status, message = statuses(result).last
      expect(status).to eq('error')
      expect(message).to include("does not belong to #{do_uri(hidden)}")
      expect(@db[:file_version].where(id: other_fv).get(:publish)).to eq(1)
    end

    it 'skips unpublishing when the owner changed since the report' do
      hidden = digital_object_row(publish: 0)
      fv = file_version_row(hidden)
      result = apply([mismatch_row(hidden, fv, {'unpublish_file_version' => 'Y'}, owner_lock_version: 0)])
      expect(result.results.last.status).to eq('skipped')
      expect(@db[:file_version].where(id: fv).get(:publish)).to eq(1)
    end

    it 'stops writing once the job is canceled' do
      first = digital_object_row(publish: 0)
      second = digital_object_row(publish: 0)
      checks = 0
      result = apply([mismatch_row(first, file_version_row(first), {'publish' => 'Y'}), mismatch_row(second, file_version_row(second), {'publish' => 'Y'})],
                     canceled: -> { (checks += 1) > 1 })
      expect(result.summary).to eq('changed' => 1, 'canceled' => 1)
      expect(@db[:digital_object].where(id: [first, second]).order(:id).select_map(:publish)).to eq([1, 0])
    end

    it 'shows the worse result of a row with two marks' do
      hidden = digital_object_row(publish: 0)
      fv = file_version_row(hidden)
      row = mismatch_row(hidden, fv, {'publish' => 'Y', 'unpublish_file_version' => 'Y'}).merge('hidden_record_published' => 'true')
      expect(apply([row]).row_statuses[2])
        .to eq(['skipped', "published or suppressed changed since the report, and file version #{fv} unpublished"])
    end
  end
end
