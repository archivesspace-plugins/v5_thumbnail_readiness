module V5ThumbnailReadiness
  # Plain data read from the database, so the rules run without ArchivesSpace (spec/).
  # Flags are booleans, ids are integers, and lists are in the order ArchivesSpace reads them.

  # A file version of a digital object or of one of its components
  FileVersion = Struct.new(:id, :file_uri, :publish, :is_representative, :use_statement, :xlink_show, :file_format_name,
                           keyword_init: true)

  Component = Struct.new(:id, :parent_id, :position, :publish, :suppressed, :lock_version, :file_versions, keyword_init: true)

  DigitalObject = Struct.new(:id, :repo_id, :title, :publish, :suppressed, :lock_version, :file_versions, :components,
                             keyword_init: true) do
    def component(id)
      components.find { |c| c.id == id }
    end

    # The component and its ancestors, nearest first
    def component_chain(id)
      chain = []
      while (c = id && component(id))
        chain << c
        id = c.parent_id
      end
      chain
    end
  end

  # A digital object instance of a resource, archival object or accession
  Instance = Struct.new(:id, :is_representative, :digital_object, keyword_init: true)

  # type: :resource, :archival_object or :accession. instances: the digital object instances.
  # any_representative: an instance of any type is marked representative
  Record = Struct.new(:type, :id, :repo_id, :title, :identifier, :publish, :suppressed, :lock_version,
                      :parent_id, :position, :root_record_id, :instances, :any_representative, keyword_init: true) do
    def uri
      "/repositories/#{repo_id}/#{type}s/#{id}"
    end

    def representative_instance
      instances.find(&:is_representative)
    end
  end

  def self.digital_object_uri(digital_object)
    "/repositories/#{digital_object.repo_id}/digital_objects/#{digital_object.id}"
  end

  def self.component_uri(digital_object, component)
    "/repositories/#{digital_object.repo_id}/digital_object_components/#{component.id}"
  end
end
