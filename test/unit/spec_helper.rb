# Specs without ArchivesSpace: rspec test/unit
# "Scenario N": the numbered Use Cases/Behavior Scenarios of the ANW-3070 specification
require_relative '../../backend/lib/v5_thumbnail_readiness/reports'
require_relative '../../backend/lib/v5_thumbnail_readiness/csv_file'

# In-memory SQLite for the specs that read or write a database: needs the sequel and sqlite3 gems (jdbc-sqlite3
# on JRuby). Those specs are skipped without them.
SQLITE_URL = begin
  require 'sequel'
  url = RUBY_ENGINE == 'jruby' ? 'jdbc:sqlite::memory:' : 'sqlite:/'
  Sequel.connect(url).disconnect
  url
rescue LoadError, StandardError => e
  warn "Skipping the database specs: #{e.message}"
  nil
end

module Builders
  include V5ThumbnailReadiness

  def next_id
    @next_id = (@next_id || 0) + 1
  end

  def fv(uri, show: 'embed', publish: 1, rep: false, use: nil, format: nil)
    FileVersion.new(id: next_id, file_uri: uri, publish: publish, is_representative: rep, use_statement: use,
                    xlink_show: show, file_format_name: format)
  end

  def image(publish: 1, rep: false)
    fv("https://example.org/#{next_id}.jpg", publish: publish, rep: rep)
  end

  def link(publish: 1)
    fv("https://example.org/page/#{next_id}", show: 'new', publish: publish)
  end

  def data_image
    fv('data:image/png;base64,iVBORw0KGgo=')
  end

  def component(file_versions = [], parent: nil, position: 0, publish: true, suppressed: false)
    Component.new(id: next_id, parent_id: parent && parent.id, position: position, publish: publish,
                  suppressed: suppressed, lock_version: 0, file_versions: file_versions)
  end

  def digital_object(file_versions = [], components: [], publish: true, suppressed: false)
    DigitalObject.new(id: next_id, repo_id: 2, title: "DO #{@next_id}", publish: publish, suppressed: suppressed,
                      lock_version: 0, file_versions: file_versions, components: components)
  end

  def instance(digital_object, rep: false)
    Instance.new(id: next_id, is_representative: rep, digital_object: digital_object)
  end

  def record(type, instances = [], publish: true, suppressed: false, parent: nil, position: 0)
    Record.new(type: type, id: next_id, repo_id: 2, title: "#{type} #{@next_id}", identifier: '', publish: publish,
               suppressed: suppressed, lock_version: 3, parent_id: parent && parent.id, position: position,
               instances: instances)
  end

  def ao(instances = [], **opts)
    record(:archival_object, instances, **opts)
  end

  def resource(instances = [])
    record(:resource, instances)
  end
end

RSpec.configure do |config|
  config.include Builders
  config.disable_monkey_patching!
end
