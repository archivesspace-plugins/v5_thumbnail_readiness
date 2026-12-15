require_relative 'model'

module V5ThumbnailReadiness
  # What a resource, archival object or accession page shows in 3.4.0 .. 4.2.1. Ported from 4.2.1:
  # backend mixins/representative_file_version.rb (representative image) and public
  # concerns/result_info.rb + views/shared/_digital.html.erb (the older display, one card per instance).
  # The display rules did not change between 3.4.0 and 4.2.1.
  module Legacy
    # source: :representative (the record's representative instance), :tree (a resource's cover from an
    # archival object), :older (one card per instance) or :none
    Display = Struct.new(:source, :image, :cover_record, :cards, keyword_init: true)

    # The representative image: file_version of digital_object, or of component when it came from the
    # digital object's components
    Image = Struct.new(:digital_object, :component, :file_version, keyword_init: true)

    # kind: :image, :linked_image or :icon. image_file_version / link_file_version: what the card shows
    Card = Struct.new(:instance, :kind, :image_file_version, :link_file_version, keyword_init: true)

    module_function

    # tree: the resource's archival objects (Records with parent_id, position, publish and instances),
    # only needed for resources
    def display(record, tree: [])
      image = representative_image(record)
      return Display.new(source: :representative, image: image, cards: []) if image

      if record.type == :resource
        cover_record, image = tree_image(tree)
        return Display.new(source: :tree, image: image, cover_record: cover_record, cards: []) if image
      end

      return Display.new(source: :none, cards: []) if record.type == :accession

      cards = older_display_cards(record)
      Display.new(source: cards.empty? ? :none : :older, cards: cards)
    end

    def representative_image(record)
      instance = record.representative_instance
      instance && digital_object_image(instance.digital_object)
    end

    # A resource with no representative image of its own: the first published archival object, depth
    # first by position, that has a representative instance. Its digital object may give no image.
    # Unpublished archival objects hide their subtree; suppression is not checked.
    def tree_image(tree)
      walk_order(tree).each do |ao|
        if (instance = ao.representative_instance)
          return [ao, digital_object_image(instance.digital_object)]
        end
      end
      [nil, nil]
    end

    # Published archival objects reachable from the resource, depth first by position
    def walk_order(tree)
      children = tree.select(&:publish).group_by(&:parent_id)
      order = []
      stack = (children[nil] || []).sort_by(&:position)
      until stack.empty?
        ao = stack.shift
        order << ao
        stack.unshift(*(children[ao.id] || []).sort_by(&:position))
      end
      order
    end

    # The digital object's own representative file version, else one from its components
    def digital_object_image(digital_object)
      if (fv = representative_file_version(digital_object.file_versions))
        return Image.new(digital_object: digital_object, file_version: fv)
      end

      component = component_fallback(digital_object.components.sort_by { |c| [c.position, c.id] })
      fv = component && representative_file_version(component.file_versions)
      fv && Image.new(digital_object: digital_object, component: component, file_version: fv)
    end

    # Published file versions, first match wins: marked representative, else use statement
    # image-thumbnail, else an http link set to embed. The file version after the chosen one is its link.
    def representative_file_version(file_versions)
      picks = []
      file_versions.each do |fv|
        next unless published?(fv)

        if picks[0].nil? && fv.is_representative
          picks[0] = fv
        elsif picks[1].nil? && fv.use_statement == 'image-thumbnail'
          picks[1] = fv
        elsif picks[2].nil? && fv.file_uri.to_s.start_with?('http') && fv.xlink_show == 'embed'
          picks[2] = fv
        end
      end
      picks.compact.first
    end

    # 4.2.1 find_representative_in_digital_object_tree, row for row: a component appears once per file
    # version (or once without one), siblings by position. A component with a published representative
    # file version wins; otherwise the last one put in the pocket, so the result may show no image.
    # The raw publish column is tested for nil only, so an unpublished file version counts too.
    def component_fallback(components)
      rows = components.flat_map do |c|
        c.file_versions.empty? ? [[c, nil]] : c.file_versions.sort_by(&:id).map { |fv| [c, fv] }
      end
      component_fallback_rows(rows, nil, [])
    end

    def component_fallback_rows(rows, parent_id, pocket)
      return nil if rows.empty?

      siblings = rows.select { |c, _| c.parent_id == parent_id }
      return nil if siblings.empty?

      siblings.each do |component, fv|
        if fv && !fv.publish.nil?
          if fv.is_representative
            return component
          elsif pocket.length < 2 && fv.use_statement == 'image-thumbnail'
            pocket << component
          elsif pocket.empty?
            pocket << component
          end
        end
        found = component_fallback_rows(rows, component.id, pocket)
        return found if found
      end
      pocket.last
    end

    # One card per digital object instance whose digital object is published (suppression not checked)
    # and has a published http.../data: file version: the last embedded one is the image, the last
    # other one the link.
    def older_display_cards(record)
      record.instances.map { |instance| older_display_card(instance) }.compact
    end

    def older_display_card(instance)
      digital_object = instance.digital_object
      return nil unless digital_object.publish

      image = link = nil
      digital_object.file_versions.each do |fv|
        uri = fv.file_uri.to_s.strip
        next unless published?(fv) && (uri.start_with?('http') || uri.start_with?('data:'))

        if fv.xlink_show == 'embed'
          image = fv
        else
          link = fv
        end
      end
      return nil unless image || link

      kind = if image && link then :linked_image
             elsif image then :image
             else :icon
             end
      Card.new(instance: instance, kind: kind, image_file_version: image, link_file_version: link)
    end

    def published?(file_version)
      file_version.publish == 1
    end
  end
end
