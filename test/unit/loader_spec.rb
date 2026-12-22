require_relative 'spec_helper'
require_relative '../../backend/lib/v5_thumbnail_readiness/loader'
require 'logger'
require 'stringio'

RSpec.describe V5ThumbnailReadiness::Loader do
  before(:all) { skip('sequel and sqlite3 gems missing') unless SQLITE_URL }

  before do
    @db = Sequel.connect(SQLITE_URL)
    @db.create_table(:repository) { primary_key :id; String :repo_code }
    @db.create_table(:enumeration_value) { primary_key :id; String :value }
    @db.create_table(:archival_object) do
      primary_key :id; Integer :repo_id; Integer :publish; Integer :suppressed; Integer :lock_version
      String :display_string; String :title; String :component_id; String :ref_id; Integer :parent_id; Integer :position
      Integer :root_record_id
    end
    @db.create_table(:digital_object) { primary_key :id; Integer :repo_id; String :title; Integer :publish; Integer :suppressed; Integer :lock_version }
    @db.create_table(:digital_object_component) do
      primary_key :id; Integer :root_record_id; Integer :parent_id; Integer :position; Integer :publish; Integer :suppressed; Integer :lock_version
    end
    @db.create_table(:instance) { primary_key :id; Integer :archival_object_id; Integer :is_representative }
    @db.create_table(:instance_do_link_rlshp) { primary_key :id; Integer :instance_id; Integer :digital_object_id }
    @db.create_table(:file_version) do
      primary_key :id; Integer :digital_object_id; Integer :digital_object_component_id; Integer :publish; Integer :is_representative
      Integer :use_statement_id; Integer :xlink_show_attribute_id; Integer :file_format_name_id; String :file_uri
    end
    @db[:repository].insert(id: 2, repo_code: 'R')
    @sql = StringIO.new
    @db.loggers << Logger.new(@sql)
  end

  after { @db.disconnect }

  def digital_object_row(n)
    id = @db[:digital_object].insert(repo_id: 2, title: "DO #{n}", publish: 1, suppressed: 0, lock_version: 0)
    @db[:file_version].insert(digital_object_id: id, publish: 1, file_uri: "https://example.org/#{n}.jpg")
    id
  end

  def ao_row(do_id)
    ao = @db[:archival_object].insert(repo_id: 2, publish: 1, suppressed: 0, lock_version: 0, title: "AO for #{do_id}", position: 0)
    @db[:instance_do_link_rlshp].insert(instance_id: @db[:instance].insert(archival_object_id: ao), digital_object_id: do_id)
    ao
  end

  # Queries of the digital_object table itself (not its components or file versions) since the last call
  def digital_object_reads
    count = @sql.string.lines.count { |l| l =~ /SELECT .* FROM [`"]?digital_object[`"]? /i }
    @sql.truncate(0)
    @sql.rewind
    count
  end

  def file_uri(record)
    record.instances.first.digital_object.file_versions.first.file_uri
  end

  def cached(loader)
    loader.instance_variable_get(:@digital_objects).keys
  end

  it 'keeps up to ten batches of digital objects by default' do
    expect(described_class::CACHE_LIMIT).to eq(10 * described_class::BATCH)
  end

  context 'while the cache holds no more than CACHE_LIMIT digital objects' do
    before { stub_const('V5ThumbnailReadiness::Loader::CACHE_LIMIT', 4) }

    it 'reads a digital object shared by several records once' do
      shared = digital_object_row(1)
      aos = Array.new(3) { ao_row(shared) }
      loader = described_class.new(@db)
      digital_object_reads
      records = aos.map { |ao| loader.records(:archival_object, [ao]).first }
      expect(records.map { |r| file_uri(r) }).to eq(['https://example.org/1.jpg'] * 3)
      expect(digital_object_reads).to eq(1)
    end

    it 'answers digital_object from the cache, without reading again' do
      dos = (1..4).map { |n| digital_object_row(n) }
      loader = described_class.new(@db)
      loader.records(:archival_object, dos.map { |d| ao_row(d) })
      digital_object_reads
      expect(dos.map { |d| loader.digital_object(d).title }).to eq(['DO 1', 'DO 2', 'DO 3', 'DO 4'])
      expect(digital_object_reads).to eq(0)
      expect(cached(loader)).to eq(dos)
    end
  end

  context 'once the cache holds more than CACHE_LIMIT digital objects' do
    before { stub_const('V5ThumbnailReadiness::Loader::CACHE_LIMIT', 2) }

    it 'empties it before the next batch, then keeps that batch' do
      dos = (1..5).map { |n| digital_object_row(n) }
      aos = dos.map { |d| ao_row(d) }
      loader = described_class.new(@db)
      loader.records(:archival_object, aos[0, 3])
      expect(cached(loader)).to eq(dos[0, 3])
      loader.records(:archival_object, aos[3, 2])
      expect(cached(loader)).to eq(dos[3, 2])
    end

    it 'reads a digital object again when a later batch needs it, with the same result' do
      dos = (1..3).map { |n| digital_object_row(n) }
      first = ao_row(dos[0])
      loader = described_class.new(@db)
      before = loader.records(:archival_object, [first] + dos[1, 2].map { |d| ao_row(d) }).first
      digital_object_reads
      again = loader.records(:archival_object, [ao_row(dos[0])]).first
      expect(digital_object_reads).to eq(1)
      expect(again.instances.first.digital_object).to eq(before.instances.first.digital_object)
    end

    it 'does not empty it in the middle of a batch' do
      dos = (1..5).map { |n| digital_object_row(n) }
      loader = described_class.new(@db)
      records = loader.records(:archival_object, dos.map { |d| ao_row(d) })
      expect(records.map { |r| file_uri(r) }).to eq((1..5).map { |n| "https://example.org/#{n}.jpg" })
      expect(cached(loader).size).to eq(5)
    end

    it 'empties it before digital_object reads one more' do
      dos = (1..4).map { |n| digital_object_row(n) }
      loader = described_class.new(@db)
      loader.records(:archival_object, dos[0, 3].map { |d| ao_row(d) })
      expect(loader.digital_object(dos[3]).title).to eq('DO 4')
      expect(cached(loader)).to eq([dos[3]])
    end
  end
end
