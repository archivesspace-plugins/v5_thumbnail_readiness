require_relative 'spec_helper'

RSpec.describe V5ThumbnailReadiness::Migration185 do
  it 'marks the only shown instance' do
    expect(described_class.marks?(ao([instance(digital_object([link]))]))).to be(true)
    expect(described_class.marks?(ao([instance(digital_object([fv(' DATA:image/png;base64,x ')]))]))).to be(true)
  end

  it 'leaves records with several instances or a representative one alone' do
    expect(described_class.marks?(ao([instance(digital_object([image])), instance(digital_object([image]))]))).to be(false)
    shared = digital_object([image])
    expect(described_class.marks?(ao([instance(shared), instance(shared)]))).to be(false)
    expect(described_class.marks?(ao([instance(digital_object([link]), rep: true)]))).to be(false)
    with_marked_container = ao([instance(digital_object([link]))])
    with_marked_container.any_representative = true
    expect(described_class.marks?(with_marked_container)).to be(false)
  end

  it 'counts only published, unsuppressed digital objects with a published http, https or data: file version' do
    record = ao([instance(digital_object([image])), instance(digital_object([image], suppressed: true)),
                 instance(digital_object([image], publish: false)), instance(digital_object([image(publish: 0)])),
                 instance(digital_object([fv('javascript:alert(1)')]))])
    expect(described_class.marks?(record)).to be(true)
  end
end
