require_relative 'test_helper'

class Migration185Test < Minitest::Test
  include Builders
  Migration185 = V5ThumbnailReadiness::Migration185

  def test_marks_the_only_shown_instance
    assert Migration185.marks?(ao([instance(digital_object([link]))]))
    assert Migration185.marks?(ao([instance(digital_object([fv(' DATA:image/png;base64,x ')]))]))
  end

  def test_leaves_records_with_several_or_a_representative_alone
    refute Migration185.marks?(ao([instance(digital_object([image])), instance(digital_object([image]))]))
    shared = digital_object([image])
    refute Migration185.marks?(ao([instance(shared), instance(shared)]))
    refute Migration185.marks?(ao([instance(digital_object([link]), rep: true)]))
  end

  def test_counts_only_published_unsuppressed_digital_objects_with_published_allowed_file_versions
    record = ao([instance(digital_object([image])), instance(digital_object([image], suppressed: true)),
                 instance(digital_object([image], publish: false)), instance(digital_object([image(publish: 0)])),
                 instance(digital_object([fv('javascript:alert(1)')]))])
    assert Migration185.marks?(record)
  end
end

class ReportsTest < Minitest::Test
  include Builders
  Reports = V5ThumbnailReadiness::Reports

  def other
    instance(digital_object([image]))
  end

  def test_multiple_case_a
    rows = Reports.multiple_thumbnails(ao([other, instance(digital_object([link]))]), 'REPO')
    assert_equal [Reports::NO_REPRESENTATIVE] * 2, rows.map { |r| r['case'] }
    assert_equal ['image', 'icon'], rows.map { |r| r['current_display'] }
    assert_equal Reports::COLUMNS[Reports::MULTIPLE_THUMBNAILS], rows.first.keys
  end

  def test_multiple_leaves_out_what_185_handles_and_single_cards
    assert_empty Reports.multiple_thumbnails(ao([other]), 'R')
    assert_empty Reports.multiple_thumbnails(ao([other, instance(digital_object([image], suppressed: true))]), 'R')
    assert_empty Reports.multiple_thumbnails(ao([instance(digital_object([image]), rep: true), other]), 'R')
  end

  def test_multiple_case_b_examples_1_to_3
    [[data_image], [link], [image(publish: 0)]].each do |fvs|
      rows = Reports.multiple_thumbnails(ao([instance(digital_object(fvs), rep: true), other]), 'R')
      assert_equal [Reports::REPRESENTATIVE_NOT_SHOWN] * 2, rows.map { |r| r['case'] }
      assert_equal ['Y', ''], rows.map { |r| r['current_representative'] }
    end
  end

  def test_multiple_case_b_ignores_cards_of_the_representative_digital_object
    shared = digital_object([data_image])
    assert_empty Reports.multiple_thumbnails(ao([instance(shared, rep: true), instance(shared)]), 'R')
  end

  def test_multiple_resource_with_tree_cover_is_not_listed
    res = resource([other, other])
    child = ao([instance(digital_object([image]), rep: true)])
    assert_empty Reports.multiple_thumbnails(res, 'R', tree: [child])
  end

  def test_instance_occurrence_counts_per_digital_object
    shared = digital_object([image])
    rows = Reports.multiple_thumbnails(ao([instance(shared), instance(shared)]), 'R')
    assert_equal %w[1 2], rows.map { |r| r['instance_occurrence'] }
  end

  def test_resource_cover_case_a_resource_itself
    res = resource([instance(digital_object([fv('https://example.org/own.jpg', show: 'new', format: 'jpeg')]))])
    cover = ao([instance(digital_object([image]), rep: true)])
    row = Reports.resource_cover(res, 'R', tree: [cover]).first
    assert_equal [Reports::UPGRADE_MARKS_COMPETING, res.uri, cover.uri], row.values_at('case', 'competing_record_uri', 'cover_from_record_uri')
  end

  def test_resource_cover_own_link_keeps_the_tree_image
    res = resource([instance(digital_object([link]))])
    cover = ao([instance(digital_object([image]), rep: true)])
    assert_empty Reports.resource_cover(res, 'R', tree: [cover])
  end

  def test_resource_cover_own_link_shows_when_the_tree_has_no_v5_image
    res = resource([instance(digital_object([link]))])
    cover = ao([instance(digital_object([image], publish: false), rep: true)])
    assert_equal res.uri, Reports.resource_cover(res, 'R', tree: [cover]).first['competing_record_uri']
  end

  def test_resource_cover_case_a_earlier_archival_object
    res = resource
    earlier = ao([instance(digital_object([image]))], position: 0)
    cover = ao([instance(digital_object([image]), rep: true)], position: 1)
    later = ao([instance(digital_object([image]))], position: 2)
    assert_equal earlier.uri, Reports.resource_cover(res, 'R', tree: [later, cover, earlier]).first['competing_record_uri']
    assert_empty Reports.resource_cover(res, 'R', tree: [later, cover])
  end

  def test_resource_cover_earlier_link_or_hidden_archival_object_is_skipped
    res = resource
    cover = ao([instance(digital_object([image]), rep: true)], position: 1)
    assert_empty Reports.resource_cover(res, 'R', tree: [ao([instance(digital_object([link]))], position: 0), cover])
    assert_empty Reports.resource_cover(res, 'R', tree: [ao([instance(digital_object([image]))], position: 0, suppressed: true), cover])
  end

  def test_resource_cover_case_b_with_a_link_keeps_the_tree_image
    res = resource([instance(digital_object([link]), rep: true)])
    cover = ao([instance(digital_object([image]), rep: true)])
    assert_empty Reports.resource_cover(res, 'R', tree: [cover])
    earlier = ao([instance(digital_object([image]))], position: -1)
    row = Reports.resource_cover(res, 'R', tree: [cover, earlier]).first
    assert_equal [Reports::UPGRADE_MARKS_COMPETING, earlier.uri], row.values_at('case', 'competing_record_uri')
  end

  def test_resource_cover_case_b_example_4
    res = resource([instance(digital_object([data_image]), rep: true), other])
    cover = ao([instance(digital_object([image]), rep: true)])
    row = Reports.resource_cover(res, 'R', tree: [cover]).first
    assert_equal [Reports::OWN_REPRESENTATIVE_NOT_SHOWN, ''], row.values_at('case', 'would_185_remark')
    res.instances.pop
    assert_equal 'Y', Reports.resource_cover(res, 'R', tree: [cover]).first['would_185_remark']
    res.instances.first.digital_object.file_versions = [fv('ftp://x/a.jpg', show: 'new', format: 'jpeg')]
    assert_equal '', Reports.resource_cover(res, 'R', tree: [cover]).first['would_185_remark']
  end

  def test_publication_mismatch_representative_and_older_paths
    rep = ao([instance(digital_object([image], publish: false, suppressed: true), rep: true)])
    rows = Reports.publication_mismatch(rep, 'R')
    assert_equal [['representative', 'digital_object', 'false', 'true']],
                 rows.map { |r| r.values_at('image_path', 'hidden_record_type', 'hidden_record_published', 'hidden_record_suppressed') }

    older = ao([instance(digital_object([image], suppressed: true)), other])
    assert_equal ['older'], Reports.publication_mismatch(older, 'R').map { |r| r['image_path'] }
    assert_empty Reports.publication_mismatch(ao([other, other]), 'R')
  end

  def test_publication_mismatch_component_chain
    parent = component([], position: 0, suppressed: true)
    child = component([image], parent: parent, position: 0, publish: false)
    record = ao([instance(digital_object([], components: [parent, child]), rep: true)])
    types = Reports.publication_mismatch(record, 'R').map { |r| r['hidden_record_uri'] }
    assert_equal ["/repositories/2/digital_object_components/#{child.id}", "/repositories/2/digital_object_components/#{parent.id}"], types
  end

  def test_publication_mismatch_file_version_owner_lock_version
    child = component([image], position: 0, publish: false)
    child.lock_version = 7
    record = ao([instance(digital_object([], components: [child], publish: false), rep: true)])
    assert_equal %w[7 7], Reports.publication_mismatch(record, 'R').map { |r| r['file_version_owner_lock_version'] }

    own = digital_object([image], suppressed: true)
    own.lock_version = 4
    assert_equal ['4'], Reports.publication_mismatch(ao([instance(own, rep: true)]), 'R').map { |r| r['file_version_owner_lock_version'] }
  end

  def test_publication_mismatch_tree_cover
    res = resource
    cover = ao([instance(digital_object([image], publish: false), rep: true)])
    assert_equal ['tree'], Reports.publication_mismatch(res, 'R', tree: [cover]).map { |r| r['image_path'] }
  end

  def test_accession_representatives
    acc = record(:accession, [instance(digital_object([image]), rep: true), instance(digital_object([link]), rep: true),
                              instance(digital_object([image]))])
    assert_equal ['Y', 'Y', ''], Reports.accession_representatives(acc, 'R').map { |r| r['current_representative'] }
    acc.instances[1].is_representative = false
    assert_empty Reports.accession_representatives(acc, 'R')
  end

  def test_long_and_data_uris_are_shortened
    assert_equal 123, Reports.short_uri("data:#{'x' * 500}").length
  end
end

class CsvFileTest < Minitest::Test
  CsvFile = V5ThumbnailReadiness::CsvFile

  def test_formula_cells_round_trip
    require 'tempfile'
    file = Tempfile.new(['t', '.csv'])
    CsvFile.write(file, %w[a b], [{'a' => '=HYPERLINK("x")', 'b' => "-1"}, {'a' => "plain, quoted", 'b' => "'kept"}])
    file.flush
    text = File.read(file.path)
    assert_includes text, %('=HYPERLINK(""x""))
    assert_equal [{'a' => '=HYPERLINK("x")', 'b' => '-1'}, {'a' => 'plain, quoted', 'b' => "'kept"}], CsvFile.read(file.path)
  ensure
    file.close!
  end

  def test_byte_order_mark
    require 'tempfile'
    file = Tempfile.new(['t', '.csv'])
    file.write("\xEF\xBB\xBFa,b\n1,2\n")
    file.flush
    assert_equal [{'a' => '1', 'b' => '2'}], CsvFile.read(file.path)
  ensure
    file.close!
  end
end
