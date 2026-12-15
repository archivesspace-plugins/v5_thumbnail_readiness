require_relative 'spec_helper'

# Scenarios of the ANW-3070 specification tested here:
#   1   Identify resources and archival objects fitting pre-Make Representative conditions to show
#       multiple thumbnails or icons from digital object instances
#   4   Identify resources which will show a different AO thumbnail/icon post-migration without
#       remediation
#   5   Identify resources which will show a resource thumbnail/icon instead of an AO thumbnail/icon
#       post-migration without remediation
#   6   Identify loss of thumbnails from unpublished or suppressed digital objects and digital
#       object components
#   9   Identify representative digital object instances on accessions
RSpec.describe V5ThumbnailReadiness::Reports do
  def other
    instance(digital_object([image]))
  end

  context 'Scenario 1: the report of resources and archival objects showing several thumbnails or icons' do
    it 'lists a record without a representative instance and several cards (no_representative)' do
      rows = described_class.multiple_thumbnails(ao([other, instance(digital_object([link]))]), 'REPO')
      expect(rows.map { |r| r['case'] }).to eq([described_class::NO_REPRESENTATIVE] * 2)
      expect(rows.map { |r| r['current_display'] }).to eq(%w[image icon])
      expect(rows.first.keys).to eq(described_class::COLUMNS[described_class::MULTIPLE_THUMBNAILS])
    end

    it 'leaves out what migration 185 handles and single cards' do
      expect(described_class.multiple_thumbnails(ao([other]), 'R')).to be_empty
      expect(described_class.multiple_thumbnails(ao([other, instance(digital_object([image], suppressed: true))]), 'R')).to be_empty
      expect(described_class.multiple_thumbnails(ao([instance(digital_object([image]), rep: true), other]), 'R')).to be_empty
    end

    it "lists a representative instance 4.2.1 cannot display (representative_not_shown, Martha's examples 1-3)" do
      [[data_image], [link], [image(publish: 0)]].each do |fvs|
        rows = described_class.multiple_thumbnails(ao([instance(digital_object(fvs), rep: true), other]), 'R')
        expect(rows.map { |r| r['case'] }).to eq([described_class::REPRESENTATIVE_NOT_SHOWN] * 2)
        expect(rows.map { |r| r['current_representative'] }).to eq(['Y', ''])
      end
    end

    it 'ignores cards of the representative digital object itself' do
      shared = digital_object([data_image])
      expect(described_class.multiple_thumbnails(ao([instance(shared, rep: true), instance(shared)]), 'R')).to be_empty
    end

    it 'leaves out a resource whose cover comes from its tree' do
      res = resource([other, other])
      child = ao([instance(digital_object([image]), rep: true)])
      expect(described_class.multiple_thumbnails(res, 'R', tree: [child])).to be_empty
    end

    it 'counts instance occurrences per digital object' do
      shared = digital_object([image])
      rows = described_class.multiple_thumbnails(ao([instance(shared), instance(shared)]), 'R')
      expect(rows.map { |r| r['instance_occurrence'] }).to eq(%w[1 2])
    end
  end

  let(:cover) { ao([instance(digital_object([image]), rep: true)], position: 1) }

  def cover_rows(res, tree)
    described_class.resource_cover(res, 'R', tree: tree)
  end

  context 'Scenario 4: the resource cover report, for resources whose v5 thumbnail comes from another archival object' do
    it 'lists an earlier archival object the upgrade marks' do
      earlier = ao([instance(digital_object([image]))], position: 0)
      later = ao([instance(digital_object([image]))], position: 2)
      expect(cover_rows(resource, [later, cover, earlier]).first.values_at('case', 'competing_record_uri'))
        .to eq([described_class::UPGRADE_MARKS_COMPETING, earlier.uri])
      expect(cover_rows(resource, [later, cover])).to be_empty
    end

    it 'skips an earlier archival object with only a link, or suppressed' do
      expect(cover_rows(resource, [ao([instance(digital_object([link]))], position: 0), cover])).to be_empty
      expect(cover_rows(resource, [ao([instance(digital_object([image]))], position: 0, suppressed: true), cover])).to be_empty
    end

    it 'lists an earlier archival object the upgrade marks when the own representative instance has only a link' do
      res = resource([instance(digital_object([link]), rep: true)])
      earlier = ao([instance(digital_object([image]))], position: 0)
      expect(cover_rows(res, [cover, earlier]).first.values_at('case', 'competing_record_uri'))
        .to eq([described_class::UPGRADE_MARKS_COMPETING, earlier.uri])
    end
  end

  context "Scenario 5: the resource cover report, for resources whose v5 thumbnail is their own instead of an archival object's" do
    it 'lists a resource whose own instance the upgrade marks and shows an image (upgrade_marks_competing)' do
      res = resource([instance(digital_object([fv('https://example.org/own.jpg', show: 'new', format: 'jpeg')]))])
      row = cover_rows(res, [cover]).first
      expect(row.values_at('case', 'competing_record_uri', 'cover_from_record_uri'))
        .to eq([described_class::UPGRADE_MARKS_COMPETING, res.uri, cover.uri])
    end

    it 'leaves out an own instance with only a link: v5 keeps the tree image' do
      expect(cover_rows(resource([instance(digital_object([link]))]), [cover])).to be_empty
      expect(cover_rows(resource([instance(digital_object([link]), rep: true)]), [cover])).to be_empty
    end

    it 'lists an own instance with only a link when the tree has no v5 image' do
      res = resource([instance(digital_object([link]))])
      hidden_cover = ao([instance(digital_object([image], publish: false), rep: true)])
      expect(cover_rows(res, [hidden_cover]).first['competing_record_uri']).to eq(res.uri)
    end

    it "lists an own representative instance that 4.2.1 cannot display (own_representative_not_shown, Martha's example 4)" do
      res = resource([instance(digital_object([data_image]), rep: true), instance(digital_object([image]))])
      expect(cover_rows(res, [cover]).first.values_at('case', 'would_185_remark'))
        .to eq([described_class::OWN_REPRESENTATIVE_NOT_SHOWN, ''])
      res.instances.pop
      expect(cover_rows(res, [cover]).first['would_185_remark']).to eq('Y')
      res.instances.first.digital_object.file_versions = [fv('ftp://x/a.jpg', show: 'new', format: 'jpeg')]
      expect(cover_rows(res, [cover]).first['would_185_remark']).to eq('')
    end
  end

  context 'Scenario 6: the publication report, for thumbnails lost to unpublished or suppressed digital objects and components' do
    it 'covers the representative and the older display paths' do
      rep = ao([instance(digital_object([image], publish: false, suppressed: true), rep: true)])
      rows = described_class.publication_mismatch(rep, 'R')
      expect(rows.map { |r| r.values_at('image_path', 'hidden_record_type', 'hidden_record_published', 'hidden_record_suppressed') })
        .to eq([%w[representative digital_object false true]])

      older = ao([instance(digital_object([image], suppressed: true)), other])
      expect(described_class.publication_mismatch(older, 'R').map { |r| r['image_path'] }).to eq(['older'])
      expect(described_class.publication_mismatch(ao([other, other]), 'R')).to be_empty
    end

    it 'has a row per hidden component of the chain' do
      parent = component([], position: 0, suppressed: true)
      child = component([image], parent: parent, position: 0, publish: false)
      record = ao([instance(digital_object([], components: [parent, child]), rep: true)])
      expect(described_class.publication_mismatch(record, 'R').map { |r| r['hidden_record_uri'] })
        .to eq(["/repositories/2/digital_object_components/#{child.id}", "/repositories/2/digital_object_components/#{parent.id}"])
    end

    it "gives the lock version of the file version's owner" do
      child = component([image], position: 0, publish: false)
      child.lock_version = 7
      record = ao([instance(digital_object([], components: [child], publish: false), rep: true)])
      expect(described_class.publication_mismatch(record, 'R').map { |r| r['file_version_owner_lock_version'] }).to eq(%w[7 7])

      own = digital_object([image], suppressed: true)
      own.lock_version = 4
      expect(described_class.publication_mismatch(ao([instance(own, rep: true)]), 'R').map { |r| r['file_version_owner_lock_version'] })
        .to eq(['4'])
    end

    it 'covers the resource tree cover' do
      hidden_cover = ao([instance(digital_object([image], publish: false), rep: true)])
      expect(described_class.publication_mismatch(resource, 'R', tree: [hidden_cover]).map { |r| r['image_path'] }).to eq(['tree'])
    end
  end

  context 'Scenario 9: the report of accessions with more than one representative instance' do
    it 'lists accessions with more than one representative instance' do
      acc = record(:accession, [instance(digital_object([image]), rep: true), instance(digital_object([link]), rep: true),
                                instance(digital_object([image]))])
      expect(described_class.accession_representatives(acc, 'R').map { |r| r['current_representative'] }).to eq(['Y', 'Y', ''])
      acc.instances[1].is_representative = false
      expect(described_class.accession_representatives(acc, 'R')).to be_empty
    end
  end

  it 'shortens long data URIs' do
    expect(described_class.short_uri("data:#{'x' * 500}").length).to eq(123)
  end
end
