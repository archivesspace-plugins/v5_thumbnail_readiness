require_relative 'spec_helper'

RSpec.describe V5ThumbnailReadiness::V5Rules do
  def thumbnail(*file_versions)
    described_class.display_thumbnail(file_versions)
  end

  describe '.display_thumbnail' do
    it 'picks the tiers in order' do
      marked = fv('ftp://x/a.tif', show: 'new', rep: true)
      use = fv('https://x/b', show: 'new', use: 'image-thumbnail')
      embedded = image
      expect(thumbnail(embedded, use, marked)).to be(marked)
      expect(thumbnail(embedded, use)).to be(use)
      expect(thumbnail(link, embedded)).to be(embedded)
    end

    it 'falls back to the last embedded data: image, then a JPEG or GIF' do
      first_data = data_image
      last_data = data_image
      expect(thumbnail(first_data, last_data, fv('https://x/c.jpg', show: 'new', format: 'jpeg'))).to be(last_data)
      gif = fv('https://x/d.gif', show: 'new', format: 'gif')
      expect(thumbnail(link, gif)).to be(gif)
      expect(thumbnail(link, fv('data:image/png;base64,AA', show: 'new'))).to be_nil
      expect(thumbnail(image(publish: 0))).to be_nil
    end

    it 'does not take a IIIF manifest' do
      expect(thumbnail(fv('https://x/manifest.json', use: 'text-json', format: 'iiif'))).to be_nil
      expect(thumbnail(fv('https://x/manifest.json', use: 'text-json'))).not_to be_nil
    end
  end

  describe '.image?' do
    it 'needs a published, unsuppressed digital object' do
      expect(described_class.image?(digital_object([image]))).to be(true)
      expect(described_class.image?(digital_object([image], publish: false))).to be(false)
      expect(described_class.image?(digital_object([image], suppressed: true))).to be(false)
      expect(described_class.image?(digital_object([link]))).to be(false)
    end

    it 'takes the image of a shown component' do
      parent = component([], suppressed: true)
      child = component([image], parent: parent)
      expect(described_class.image?(digital_object([link], components: [parent, child]))).to be(false)
      parent.suppressed = false
      expect(described_class.image?(digital_object([link], components: [parent, child]))).to be(true)
    end
  end
end
