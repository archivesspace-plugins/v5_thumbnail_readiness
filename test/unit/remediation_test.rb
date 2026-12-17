# Remediation against an in-memory SQLite database with the columns it touches (needs the sequel and sqlite3 gems,
# jdbc-sqlite3 on JRuby; skipped without them)
begin
  require 'sequel'
  DB_URL = RUBY_ENGINE == 'jruby' ? 'jdbc:sqlite::memory:' : 'sqlite:/'
  Sequel.connect(DB_URL).disconnect
rescue LoadError, Sequel::AdapterNotFound, Sequel::DatabaseConnectionError => e
  warn "Skipping remediation tests: #{e.message}"
  return
end
require_relative 'test_helper'
require_relative '../../backend/lib/v5_thumbnail_readiness/remediation'

class RemediationTest < Minitest::Test
  Reports = V5ThumbnailReadiness::Reports

  def setup
    @db = Sequel.connect(DB_URL)
    mtimes = ->(t) { t.Integer :lock_version, default: 0; t.Time :system_mtime; t.Time :user_mtime; t.String :last_modified_by }
    %i[resource archival_object accession].each do |table|
      @db.create_table(table) { primary_key :id; Integer :repo_id; Integer :suppressed, default: 0; Integer :root_record_id; mtimes.(self) }
    end
    @db.create_table(:digital_object) { primary_key :id; Integer :repo_id; Integer :publish; Integer :suppressed, default: 0; mtimes.(self) }
    @db.create_table(:digital_object_component) do
      primary_key :id; Integer :repo_id; Integer :root_record_id; Integer :publish; Integer :suppressed, default: 0; mtimes.(self)
    end
    @db.create_table(:instance) { primary_key :id; Integer :resource_id; Integer :archival_object_id; Integer :accession_id; Integer :is_representative }
    @db.create_table(:instance_do_link_rlshp) { primary_key :id; Integer :instance_id; Integer :digital_object_id; Integer :suppressed, default: 0; Time :system_mtime }
    @db.create_table(:file_version) { primary_key :id; Integer :digital_object_id; Integer :digital_object_component_id; Integer :publish }

    @resource = @db[:resource].insert(repo_id: 2, lock_version: 0)
    @ao = @db[:archival_object].insert(repo_id: 2, root_record_id: @resource, lock_version: 5)
    @do1 = digital_object
    @do2 = digital_object
    @i1 = instance(@ao, @do1, rep: true)
    @i2 = instance(@ao, @do2)
  end

  def teardown
    @db.disconnect
  end

  def digital_object(publish: 1, suppressed: 0)
    @db[:digital_object].insert(repo_id: 2, publish: publish, suppressed: suppressed, lock_version: 1)
  end

  def instance(ao_id, do_id, rep: false)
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
    Reports::COLUMNS[Reports::MULTIPLE_THUMBNAILS].map { |c| [c, ''] }.to_h.merge(
      'report' => Reports::MULTIPLE_THUMBNAILS, 'case' => Reports::REPRESENTATIVE_NOT_SHOWN, 'record_type' => 'archival_object',
      'record_uri' => record_uri, 'record_lock_version' => lock_version.to_s, 'instance_occurrence' => '1',
      'digital_object_uri' => do_uri(do_id), 'current_representative' => current ? 'Y' : '',
      'make_representative' => choose ? 'Y' : ''
    )
  end

  def apply(rows, dry_run: false)
    V5ThumbnailReadiness::Remediation.new(@db, rows, username: 'tester', dry_run: dry_run).run
  end

  def representatives
    @db[:instance].order(:id).select_map(:is_representative)
  end

  def statuses(remediation)
    remediation.results.map { |r| [r.status, r.message] }
  end

  def test_moves_the_representative_flag
    result = apply([multiple_row(@do1, current: true), multiple_row(@do2, choose: true)])
    assert_equal [nil, 1], representatives
    assert_equal 'changed', result.results.first.status
    assert_equal 6, @db[:archival_object].where(id: @ao).get(:lock_version)
    assert_equal 'tester', @db[:archival_object].where(id: @ao).get(:last_modified_by)
  end

  def test_rows_of_other_instances_may_be_deleted
    result = apply([multiple_row(@do2, choose: true)])
    assert_equal [nil, 1], representatives
    status, message = statuses(result).first
    assert_equal 'changed', status
    assert_includes message, "instead of #{do_uri(@do1)}#1"
  end

  def test_skips_when_an_uploaded_row_no_longer_matches
    @db[:instance].update(is_representative: nil)
    @db[:instance].where(id: @i2).update(is_representative: 1)
    result = apply([multiple_row(@do1, current: true, choose: true), multiple_row(@do2)])
    assert_equal ['skipped', 'representative instances changed since the report'], statuses(result).first
    assert_equal [nil, 1], representatives
  end

  def test_skips_when_the_record_changed_since_the_report
    result = apply([multiple_row(@do2, choose: true, lock_version: 4)])
    status, message = statuses(result).first
    assert_equal 'skipped', status
    assert_includes message, 'lock version'
    assert_equal [1, nil], representatives
  end

  def test_dry_run_writes_nothing
    result = apply([multiple_row(@do2, choose: true)], dry_run: true)
    assert_equal ['would change', "would make #{do_uri(@do2)}#1 representative instead of #{do_uri(@do1)}#1"], statuses(result).first
    assert_equal [1, nil], representatives
    assert_equal 5, @db[:archival_object].where(id: @ao).get(:lock_version)
  end

  def test_rejects_a_record_uri_of_another_repository
    result = apply([multiple_row(@do2, choose: true, record_uri: "/repositories/3/archival_objects/#{@ao}")])
    status, message = statuses(result).first
    assert_equal 'error', status
    assert_includes message, 'not found in repository 3'
    assert_equal [1, nil], representatives
  end

  def test_more_than_one_y_is_an_error
    result = apply([multiple_row(@do1, current: true, choose: true), multiple_row(@do2, choose: true)])
    assert_equal ['error', 'more than one Y in make_representative'], statuses(result).first
  end

  # Accession representatives

  # [accession id, rows]; the rows' digital_object_uri tell the instances apart
  def accession_rows(currents, chosen)
    acc = @db[:accession].insert(repo_id: 2, lock_version: 3)
    dos = currents.map do |current|
      do_id = digital_object
      id = @db[:instance].insert(accession_id: acc, is_representative: current ? 1 : nil)
      @db[:instance_do_link_rlshp].insert(instance_id: id, digital_object_id: do_id)
      do_id
    end
    rows = dos.each_with_index.map do |do_id, n|
      multiple_row(do_id, current: currents[n], choose: chosen.include?(n), record_uri: "/repositories/2/accessions/#{acc}", lock_version: 3)
        .merge('report' => Reports::ACCESSION_REPRESENTATIVES, 'case' => '', 'record_type' => 'accession')
    end
    [acc, rows]
  end

  def accession_representatives(acc)
    @db[:instance].where(accession_id: acc).order(:id).select_map(:is_representative)
  end

  def test_accession_keeps_only_the_chosen_representative
    acc, rows = accession_rows([true, true, false], [1])
    result = apply(rows)
    assert_equal ['changed', "made #{rows[1]['digital_object_uri']}#1 representative instead of #{rows[0]['digital_object_uri']}#1"], statuses(result).first
    assert_equal [nil, 1, nil], accession_representatives(acc)
    assert_equal 4, @db[:accession].where(id: acc).get(:lock_version)
  end

  def test_accession_left_with_two_representatives_is_an_error
    acc, rows = accession_rows([true, true, false], [0, 1])
    assert_equal ['error', 'more than one Y in make_representative'], statuses(apply(rows)).first
    assert_equal [1, 1, nil], accession_representatives(acc)
  end

  def test_accession_rows_are_refused_in_the_multiple_thumbnails_report
    _, rows = accession_rows([true, true], [1])
    rows = rows.map { |r| r.merge('report' => Reports::MULTIPLE_THUMBNAILS) }
    assert_equal 'error', statuses(apply(rows)).first.first
  end

  # Publication mismatch

  def mismatch_row(hidden_do, fv_id, marks = {}, owner_lock_version: 1)
    Reports::COLUMNS[Reports::PUBLICATION_MISMATCH].map { |c| [c, ''] }.to_h.merge(
      'report' => Reports::PUBLICATION_MISMATCH, 'record_type' => 'archival_object', 'record_uri' => ao_uri,
      'record_lock_version' => '5', 'image_path' => 'older', 'digital_object_uri' => do_uri(hidden_do),
      'file_version_id' => fv_id.to_s, 'file_version_owner_lock_version' => owner_lock_version.to_s,
      'hidden_record_uri' => do_uri(hidden_do), 'hidden_record_type' => 'digital_object',
      'hidden_record_lock_version' => @db[:digital_object].where(id: hidden_do).get(:lock_version).to_s,
      'hidden_record_published' => (@db[:digital_object].where(id: hidden_do).get(:publish) == 1).to_s,
      'hidden_record_suppressed' => (@db[:digital_object].where(id: hidden_do).get(:suppressed) == 1).to_s
    ).merge(marks)
  end

  def test_unsuppress_restores_links_of_unsuppressed_records
    hidden = digital_object(suppressed: 1)
    fv = @db[:file_version].insert(digital_object_id: hidden, publish: 1)
    instance(@ao, hidden)
    suppressed_ao = @db[:archival_object].insert(repo_id: 2, root_record_id: @resource, suppressed: 1)
    instance(suppressed_ao, hidden)
    @db[:instance_do_link_rlshp].where(digital_object_id: hidden).update(suppressed: 1)

    result = apply([mismatch_row(hidden, fv, {'unsuppress' => 'Y'})])
    assert_equal 'changed', result.results.first.status
    assert_equal 0, @db[:digital_object].where(id: hidden).get(:suppressed)
    links = @db[:instance_do_link_rlshp].join(:instance, id: :instance_id).where(digital_object_id: hidden)
    link_suppressed = links.select(:archival_object_id, Sequel.qualify(:instance_do_link_rlshp, :suppressed).as(:link_suppressed))
    assert_equal({@ao => 0, suppressed_ao => 1}, link_suppressed.to_hash(:archival_object_id, :link_suppressed))
  end

  def test_unpublish_rejects_a_file_version_of_another_digital_object
    other_fv = @db[:file_version].insert(digital_object_id: @do2, publish: 1)
    hidden = digital_object(publish: 0)
    result = apply([mismatch_row(hidden, other_fv, {'unpublish_file_version' => 'Y'})])
    status, message = statuses(result).last
    assert_equal 'error', status
    assert_includes message, "does not belong to #{do_uri(hidden)}"
    assert_equal 1, @db[:file_version].where(id: other_fv).get(:publish)
  end

  def test_unpublish_skips_when_the_owner_changed
    hidden = digital_object(publish: 0)
    fv = @db[:file_version].insert(digital_object_id: hidden, publish: 1)
    result = apply([mismatch_row(hidden, fv, {'unpublish_file_version' => 'Y'}, owner_lock_version: 0)])
    assert_equal 'skipped', result.results.last.status
    assert_equal 1, @db[:file_version].where(id: fv).get(:publish)
  end

  def test_unpublish_after_publishing_the_same_digital_object
    hidden = digital_object(publish: 0)
    fv = @db[:file_version].insert(digital_object_id: hidden, publish: 1)
    result = apply([mismatch_row(hidden, fv, {'publish' => 'Y', 'unpublish_file_version' => 'Y'})])
    assert_equal({2 => ['changed', "published; file version #{fv} unpublished"]}, result.row_statuses)
    assert_equal({'changed' => 1}, result.summary)
    assert_equal [1, 0], [@db[:digital_object].where(id: hidden).get(:publish), @db[:file_version].where(id: fv).get(:publish)]
  end

  def test_each_row_is_counted_once
    hidden = digital_object(publish: 0)
    fv = @db[:file_version].insert(digital_object_id: hidden, publish: 1)
    other_fv = @db[:file_version].insert(digital_object_id: @do2, publish: 1)
    result = apply([mismatch_row(hidden, fv, {'unpublish_file_version' => 'Y'}), mismatch_row(hidden, other_fv, {'unpublish_file_version' => 'Y'}),
                    mismatch_row(@do1, 0)])
    assert_equal({2 => 'changed', 3 => 'error', 4 => 'unchanged'}, result.row_statuses.map { |n, (status, _)| [n, status] }.to_h)
    assert_equal({'changed' => 1, 'error' => 1, 'unchanged' => 1}, result.summary)
  end

  def test_a_row_shows_its_worst_result
    hidden = digital_object(publish: 0)
    fv = @db[:file_version].insert(digital_object_id: hidden, publish: 1)
    row = mismatch_row(hidden, fv, {'publish' => 'Y', 'unpublish_file_version' => 'Y'}).merge('hidden_record_published' => 'true')
    status, message = apply([row]).row_statuses[2]
    assert_equal 'skipped', status
    assert_equal "published or suppressed changed since the report; file version #{fv} unpublished", message
  end
end
