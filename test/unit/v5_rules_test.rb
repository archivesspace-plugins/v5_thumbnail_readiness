require_relative 'test_helper'

class V5RulesTest < Minitest::Test
  include Builders

  def thumbnail(*file_versions)
    V5Rules.display_thumbnail(file_versions)
  end

  def test_display_thumbnail_tiers_in_order
    marked = fv('ftp://x/a.tif', show: 'new', rep: true)
    use = fv('https://x/b', show: 'new', use: 'image-thumbnail')
    embedded = image
    assert_same marked, thumbnail(embedded, use, marked)
    assert_same use, thumbnail(embedded, use)
    assert_same embedded, thumbnail(link, embedded)
  end

  def test_display_thumbnail_fallbacks
    first_data = data_image
    last_data = data_image
    assert_same last_data, thumbnail(first_data, last_data, fv('https://x/c.jpg', show: 'new', format: 'jpeg'))
    gif = fv('https://x/d.gif', show: 'new', format: 'gif')
    assert_same gif, thumbnail(link, gif)
    assert_nil thumbnail(link, fv('data:image/png;base64,AA', show: 'new'))
    assert_nil thumbnail(image(publish: 0))
  end

  def test_iiif_manifest_is_no_image
    assert_nil thumbnail(fv('https://x/manifest.json', use: 'text-json', format: 'iiif'))
    refute_nil thumbnail(fv('https://x/manifest.json', use: 'text-json'))
  end

  def test_image_needs_a_shown_digital_object
    assert V5Rules.image?(digital_object([image]))
    refute V5Rules.image?(digital_object([image], publish: false))
    refute V5Rules.image?(digital_object([image], suppressed: true))
    refute V5Rules.image?(digital_object([link]))
  end

  def test_image_from_a_shown_component
    parent = component([], suppressed: true)
    child = component([image], parent: parent)
    refute V5Rules.image?(digital_object([link], components: [parent, child]))
    parent.suppressed = false
    assert V5Rules.image?(digital_object([link], components: [parent, child]))
  end
end
