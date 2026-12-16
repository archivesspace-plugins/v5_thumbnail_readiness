require_relative 'test_helper'

class LegacyTest < Minitest::Test
  include Builders
  Legacy = V5ThumbnailReadiness::Legacy

  def kinds(display)
    display.cards.map(&:kind)
  end

  def test_no_representative_instance_shows_one_card_per_instance
    record = ao([instance(digital_object([image])), instance(digital_object([link])),
                 instance(digital_object([image, link]))])
    display = Legacy.display(record)
    assert_equal :older, display.source
    assert_equal %i[image icon linked_image], kinds(display)
  end

  def test_same_digital_object_twice_is_two_cards
    shared = digital_object([image])
    assert_equal 2, Legacy.display(ao([instance(shared), instance(shared)])).cards.length
  end

  def test_older_display_needs_a_published_digital_object_and_file_version
    record = ao([instance(digital_object([image], publish: false)), instance(digital_object([image(publish: 0)])),
                 instance(digital_object([fv('ftp://example.org/a.jpg')]))])
    assert_equal :none, Legacy.display(record).source
  end

  def test_older_display_ignores_suppression
    assert_equal [:image], kinds(Legacy.display(ao([instance(digital_object([image], suppressed: true))])))
  end

  def test_representative_http_embed_image
    shown = image
    display = Legacy.display(ao([instance(digital_object([shown]), rep: true), instance(digital_object([image]))]))
    assert_equal :representative, display.source
    assert_same shown, display.image.file_version
  end

  def test_representative_path_ignores_digital_object_publication
    display = Legacy.display(ao([instance(digital_object([image], publish: false, suppressed: true), rep: true)]))
    assert_equal :representative, display.source
  end

  def test_file_version_tiers
    thumb = fv('ftp://x/thumb', show: 'new', use: 'image-thumbnail')
    marked = fv('ftp://x/marked', show: 'new', rep: true)
    assert_same marked, Legacy.representative_file_version([image, thumb, marked])
    assert_same thumb, Legacy.representative_file_version([image, thumb])
    assert_nil Legacy.representative_file_version([data_image, link, fv('https://x/a.jpg', show: 'new')])
    assert_nil Legacy.representative_file_version([fv('https://x/a.jpg', publish: 0, rep: true)])
  end

  # The D7 cases: a representative instance that 4.2.1 cannot display (checked on 4.2.1 -> 5.0.0-RC1)
  def test_d7_representative_without_image_falls_back_to_older_display
    other = instance(digital_object([image]))
    c1 = ao([instance(digital_object([data_image]), rep: true), other])
    c2 = ao([instance(digital_object([fv('https://x/a.jpg', show: 'new')]), rep: true), other])
    c3 = ao([instance(digital_object([link]), rep: true), other])
    c4 = ao([instance(digital_object([image(publish: 0)]), rep: true), other])
    c5 = ao([instance(digital_object([data_image], publish: false), rep: true), other])
    assert_equal [2, 2, 2, 1, 1], [c1, c2, c3, c4, c5].map { |r| Legacy.display(r).cards.length }
    assert([c1, c2, c3, c4, c5].all? { |r| Legacy.display(r).source == :older })
  end

  def test_d7_c6_component_fallback_picks_the_first_component_even_without_an_image
    a = component([link], position: 0)
    b = component([image], position: 1)
    record = ao([instance(digital_object([], components: [a, b]), rep: true), instance(digital_object([image]))])
    assert_same a, Legacy.component_fallback([a, b])
    assert_equal :older, Legacy.display(record).source
  end

  def test_component_fallback_prefers_a_representative_file_version_and_counts_unpublished_ones
    a = component([fv('https://x/a', publish: 0, show: 'new')], position: 0)
    b = component([image(rep: true)], position: 1)
    assert_same b, Legacy.component_fallback([a, b])
    assert_same a, Legacy.component_fallback([a])
    assert_nil Legacy.component_fallback([component([], position: 0)])
  end

  def test_component_image
    child = component([image], position: 0)
    display = Legacy.display(ao([instance(digital_object([], components: [child]), rep: true)]))
    assert_equal :representative, display.source
    assert_same child, display.image.component
  end

  def test_resource_cover_from_tree_depth_first_by_position
    res = resource([instance(digital_object([image])), instance(digital_object([image]))])
    first = ao([], parent: nil, position: 1)
    nested = ao([instance(digital_object([image]), rep: true)], parent: first, position: 0)
    later = ao([instance(digital_object([image]), rep: true)], parent: nil, position: 2)
    display = Legacy.display(res, tree: [later, nested, first])
    assert_equal :tree, display.source
    assert_same nested, display.cover_record
  end

  def test_unpublished_archival_object_hides_its_subtree_but_suppressed_does_not
    res = resource
    hidden = ao([], publish: false, position: 0)
    under_hidden = ao([instance(digital_object([image]), rep: true)], parent: hidden)
    suppressed = ao([instance(digital_object([image]), rep: true)], position: 1)
    suppressed.suppressed = true
    assert_same suppressed, Legacy.display(res, tree: [hidden, under_hidden, suppressed]).cover_record
  end

  def test_res_b_own_representative_without_image_uses_the_tree
    res = resource([instance(digital_object([data_image]), rep: true), instance(digital_object([image]))])
    child = ao([instance(digital_object([image]), rep: true)])
    assert_equal :tree, Legacy.display(res, tree: [child]).source
  end

  def test_res_c_own_representative_without_image_and_no_tree_cover
    res = resource([instance(digital_object([data_image]), rep: true), instance(digital_object([image]))])
    display = Legacy.display(res)
    assert_equal :older, display.source
    assert_equal 2, display.cards.length
  end

  def test_first_tree_representative_without_image_gives_the_resource_its_own_cards
    res = resource([instance(digital_object([image])), instance(digital_object([image]))])
    child = ao([instance(digital_object([link]), rep: true)])
    assert_equal :older, Legacy.display(res, tree: [child]).source
  end

  def test_accessions_have_no_older_display
    acc = record(:accession, [instance(digital_object([image])), instance(digital_object([image]))])
    assert_equal :none, Legacy.display(acc).source
  end
end
