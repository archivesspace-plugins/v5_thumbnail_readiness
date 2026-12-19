require_relative 'spec_helper'

RSpec.describe V5ThumbnailReadiness::Legacy do
  def kinds(display)
    display.cards.map(&:kind)
  end

  describe 'older display' do
    it 'shows one card per instance without a representative instance' do
      record = ao([instance(digital_object([image])), instance(digital_object([link])),
                   instance(digital_object([image, link]))])
      display = described_class.display(record)
      expect(display.source).to eq(:older)
      expect(kinds(display)).to eq(%i[image icon linked_image])
    end

    it 'shows the same digital object linked twice as two cards' do
      shared = digital_object([image])
      expect(described_class.display(ao([instance(shared), instance(shared)])).cards.length).to eq(2)
    end

    it 'needs a published digital object and file version' do
      record = ao([instance(digital_object([image], publish: false)), instance(digital_object([image(publish: 0)])),
                   instance(digital_object([fv('ftp://example.org/a.jpg')]))])
      expect(described_class.display(record).source).to eq(:none)
    end

    it 'ignores suppression' do
      expect(kinds(described_class.display(ao([instance(digital_object([image], suppressed: true))])))).to eq([:image])
    end

    it 'does not exist for accessions' do
      acc = record(:accession, [instance(digital_object([image])), instance(digital_object([image]))])
      expect(described_class.display(acc).source).to eq(:none)
    end
  end

  describe 'representative image' do
    it 'takes an http image set to embed' do
      shown = image
      display = described_class.display(ao([instance(digital_object([shown]), rep: true), instance(digital_object([image]))]))
      expect(display.source).to eq(:representative)
      expect(display.image.file_version).to be(shown)
    end

    it 'ignores the publication of the digital object' do
      display = described_class.display(ao([instance(digital_object([image], publish: false, suppressed: true), rep: true)]))
      expect(display.source).to eq(:representative)
    end

    it 'picks file versions by tier' do
      thumb = fv('ftp://x/thumb', show: 'new', use: 'image-thumbnail')
      marked = fv('ftp://x/marked', show: 'new', rep: true)
      expect(described_class.representative_file_version([image, thumb, marked])).to be(marked)
      expect(described_class.representative_file_version([image, thumb])).to be(thumb)
      expect(described_class.representative_file_version([data_image, link, fv('https://x/a.jpg', show: 'new')])).to be_nil
      expect(described_class.representative_file_version([fv('https://x/a.jpg', publish: 0, rep: true)])).to be_nil
    end

    it 'takes a component image' do
      child = component([image], position: 0)
      display = described_class.display(ao([instance(digital_object([], components: [child]), rep: true)]))
      expect(display.source).to eq(:representative)
      expect(display.image.component).to be(child)
    end
  end

  # The D7 cases: a representative instance that 4.2.1 cannot display (checked on 4.2.1 -> 5.0.0-RC1)
  describe 'representative instance without an image' do
    it 'falls back to the older display' do
      other = instance(digital_object([image]))
      c1 = ao([instance(digital_object([data_image]), rep: true), other])
      c2 = ao([instance(digital_object([fv('https://x/a.jpg', show: 'new')]), rep: true), other])
      c3 = ao([instance(digital_object([link]), rep: true), other])
      c4 = ao([instance(digital_object([image(publish: 0)]), rep: true), other])
      c5 = ao([instance(digital_object([data_image], publish: false), rep: true), other])
      records = [c1, c2, c3, c4, c5]
      expect(records.map { |r| described_class.display(r).cards.length }).to eq([2, 2, 2, 1, 1])
      expect(records.map { |r| described_class.display(r).source }).to all(eq(:older))
    end

    it 'takes the first component even without an image (C6)' do
      a = component([link], position: 0)
      b = component([image], position: 1)
      record = ao([instance(digital_object([], components: [a, b]), rep: true), instance(digital_object([image]))])
      expect(described_class.component_fallback([a, b])).to be(a)
      expect(described_class.display(record).source).to eq(:older)
    end

    it 'prefers a component with a representative file version and counts unpublished ones' do
      a = component([fv('https://x/a', publish: 0, show: 'new')], position: 0)
      b = component([image(rep: true)], position: 1)
      expect(described_class.component_fallback([a, b])).to be(b)
      expect(described_class.component_fallback([a])).to be(a)
      expect(described_class.component_fallback([component([], position: 0)])).to be_nil
    end
  end

  describe 'resource cover from the tree' do
    it 'walks depth first by position' do
      res = resource([instance(digital_object([image])), instance(digital_object([image]))])
      first = ao([], parent: nil, position: 1)
      nested = ao([instance(digital_object([image]), rep: true)], parent: first, position: 0)
      later = ao([instance(digital_object([image]), rep: true)], parent: nil, position: 2)
      display = described_class.display(res, tree: [later, nested, first])
      expect(display.source).to eq(:tree)
      expect(display.cover_record).to be(nested)
    end

    it 'skips the subtree of an unpublished archival object but not a suppressed one' do
      res = resource
      hidden = ao([], publish: false, position: 0)
      under_hidden = ao([instance(digital_object([image]), rep: true)], parent: hidden)
      suppressed = ao([instance(digital_object([image]), rep: true)], position: 1, suppressed: true)
      expect(described_class.display(res, tree: [hidden, under_hidden, suppressed]).cover_record).to be(suppressed)
    end

    it 'is used when the own representative instance has no image (RES-B)' do
      res = resource([instance(digital_object([data_image]), rep: true), instance(digital_object([image]))])
      child = ao([instance(digital_object([image]), rep: true)])
      expect(described_class.display(res, tree: [child]).source).to eq(:tree)
    end

    it 'leaves the own cards when there is no tree cover (RES-C)' do
      res = resource([instance(digital_object([data_image]), rep: true), instance(digital_object([image]))])
      display = described_class.display(res)
      expect(display.source).to eq(:older)
      expect(display.cards.length).to eq(2)
    end

    it 'gives the resource its own cards when the first tree representative has no image' do
      res = resource([instance(digital_object([image])), instance(digital_object([image]))])
      child = ao([instance(digital_object([link]), rep: true)])
      expect(described_class.display(res, tree: [child]).source).to eq(:older)
    end
  end
end
