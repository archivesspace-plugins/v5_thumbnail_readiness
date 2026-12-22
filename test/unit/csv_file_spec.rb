require_relative 'spec_helper'
require 'tempfile'

RSpec.describe V5ThumbnailReadiness::CsvFile do
  let(:file) { Tempfile.new(['t', '.csv']) }

  after { file.close! }

  it 'writes cells as they are and reads them back' do
    described_class.write(file, %w[a b], [{'a' => '=x', 'b' => nil}, {'a' => 'plain, quoted', 'b' => "'kept"}])
    file.flush
    expect(described_class.read(file.path)).to eq([{'a' => '=x', 'b' => ''}, {'a' => 'plain, quoted', 'b' => "'kept"}])
  end

  it 'marks the editable columns in the header and reads them back without the mark' do
    described_class.write(file, %w[record_uri make_representative], [{'record_uri' => '/r/1', 'make_representative' => 'Y'}],
                          editable: %w[make_representative])
    file.flush
    expect(File.readlines(file.path).first.chomp).to eq('record_uri,make_representative (editable)')
    expect(described_class.read(file.path)).to eq([{'record_uri' => '/r/1', 'make_representative' => 'Y'}])
  end

  it 'reads a header with or without the editable mark' do
    file.write("record_uri,Make_Representative (Editable),publish\n/r/1,Y,\n")
    file.flush
    expect(described_class.read(file.path).first.keys).to eq(%w[record_uri Make_Representative publish])
  end

  it 'leaves out empty rows' do
    file.write("a,b\n1,2\n,\n\n3,\n")
    file.flush
    expect(described_class.read(file.path)).to eq([{'a' => '1', 'b' => '2'}, {'a' => '3', 'b' => ''}])
  end

  it 'reads a file with a byte order mark' do
    file.write("\xEF\xBB\xBFa,b\n1,2\n")
    file.flush
    expect(described_class.read(file.path)).to eq([{'a' => '1', 'b' => '2'}])
  end
end
