require 'asciidoctor' unless defined? ::Asciidoctor::VERSION
require 'asciidoctor/extensions'
require 'digest'
require 'json'
require 'fileutils'
require 'pathname'
require_relative 'diagram_source.rb'
require_relative 'http/converter'
require_relative 'version'
require_relative 'util/java'
require_relative 'util/gif'
require_relative 'util/pdf'
require_relative 'util/png'
require_relative 'util/svg'

module Asciidoctor
  module Diagram
    # Mixin that provides the basic machinery for image generation.
    # When this module is included it will include the FormatRegistry into the singleton class of the target class.
    module DiagramProcessor
      include Asciidoctor::Logging

      module ClassMethods
        def use_converter(converter_type)
          config[:converter] = converter_type
        end
      end

      def self.included(host_class)
        host_class.use_dsl
        host_class.extend(ClassMethods)
      end

      IMAGE_PARAMS = {
          :svg => {
              :encoding => Encoding::UTF_8,
              :decoder => SVG
          },
          :gif => {
              :encoding => Encoding::ASCII_8BIT,
              :decoder => GIF
          },
          :png => {
              :encoding => Encoding::ASCII_8BIT,
              :decoder => PNG
          },
          :pdf => {
              :encoding => Encoding::ASCII_8BIT,
              :decoder => PDF
          }
      }

      TEXT_FORMATS = [:txt, :atxt, :utxt]

      # Processes the diagram block or block macro by converting it into an image or literal block.
      #
      # @param parent [Asciidoctor::AbstractBlock] the parent asciidoc block of the block or block macro being processed
      # @param reader_or_target [Asciidoctor::Reader, String] a reader that provides the contents of a block or the
      #        target value of a block macro
      # @param attributes [Hash] the attributes of the block or block macro
      # @return [Asciidoctor::AbstractBlock] a new block that replaces the original block or block macro

      def process(parent, reader_or_target, attributes)
        location = parent.document.reader.cursor_at_mark

        normalised_attributes = attributes.inject({}) { |h, (k, v)| h[normalise_attribute_name(k)] = v; h }
        pos_attr_index = config.fetch(:positional_attrs, []).length + 1
        until attributes[pos_attr_index].nil?
          normalised_attributes[attributes[pos_attr_index]] = 'true'
          pos_attr_index = pos_attr_index + 1
        end

        converter = config[:converter].new

        supported_formats = supported_formats(converter)

        source = create_source(parent, reader_or_target, normalised_attributes)
        # memorize current code here for error message to avoid calling wrapped source's code method later
        code = source.code

        begin
          source = converter.wrap_source(source)

          if /html/i =~ parent.document.attributes['backend']
            # Move PDF to the back of the list for the HTML backend
            if supported_formats.delete(:pdf)
              supported_formats << :pdf
            end
          end

          format = source.attributes.delete('format') || source.global_attr('format', supported_formats[0])
          format = format.to_sym if format.respond_to?(:to_sym)

          raise "Format undefined" unless format

          raise "#{self.class.name} does not support output format #{format}" unless supported_formats.include?(format)


          title = source.attributes.delete 'title'
          caption = source.attributes.delete 'caption'

          case format
          when *TEXT_FORMATS
            block = create_literal_block(parent, source, format, converter)
          else
            block = create_image_block(parent, source, format, converter)
          end

          block.title = title
          block.assign_caption(caption, 'figure')
          block
        rescue => e
          case source.global_attr('on-error', 'log')
          when 'abort'
            raise e
          else
            text = "Failed to generate image: #{e.message}"
            warn_msg = text.dup
            if $VERBOSE
              warn_msg << "\n" << e.backtrace.join("\n")
            end

            logger.error message_with_context warn_msg, source_location: location

            text << "\n"
            text << code
            Asciidoctor::Block.new parent, :listing, :source => text, :attributes => attributes
          end

        end
      end

      protected

      # Creates a DiagramSource object for the block or block macro being processed. Classes using this
      # mixin must implement this method.
      #
      # @param parent_block [Asciidoctor::AbstractBlock] the parent asciidoc block of the block or block macro being processed
      # @param reader_or_target [Asciidoctor::Reader, String] a reader that provides the contents of a block or the
      #        target value of a block macro
      # @param attributes [Hash] the attributes of the block or block macro
      #
      # @return [DiagramSource] an object that implements the interface described by DiagramSource
      #
      # @abstract
      def create_source(parent_block, reader_or_target, attributes)
        raise NotImplementedError.new
      end

      private

      def supported_formats(converter)
        converter.supported_formats
      end

      def normalise_attribute_name(k)
        case k
        when String
          k.downcase
        when Symbol
          k.to_s.downcase.to_sym
        else
          k
        end
      end

      DIGIT_CHAR_RANGE = ('0'.ord)..('9'.ord)

      def create_image_block(parent, source, format, converter)
        image_name = "#{source.image_name}.#{format}"

        image_file = parent.normalize_system_path(image_name, image_output_dir(parent))
        metadata_file = parent.normalize_system_path("#{image_name}.cache", cache_dir(source, parent))

        metadata = {}
        cached_image_file = image_file

        use_cache = !source.global_opt('nocache')
        if use_cache
          if File.exist?(metadata_file)
            metadata = File.open(metadata_file, 'r') { |f| JSON.load(f, nil, :symbolize_names => true, :create_additions => false) }
          end

          if source.global_opt('cache-images')
            cached_image_file = parent.normalize_system_path("#{image_name}", cache_dir(source, parent))
          end
        end

        image_attributes = source.attributes
        options = converter.collect_options(source)

        if format == :svg
          if image_attributes['inline-option']
            svg_type = 'inline'
          elsif image_attributes['interactive-option']
            svg_type = 'interactive'
          else
            svg_type = source.global_attr('svg-type')
          end
        end

        # In SAFE mode and above, the author of a document is not trusted to run scripts in the browser of its
        # readers, and neither is the tool or server that renders a diagram. We remove scripts from an SVG
        # - in SECURE mode and above, where Asciidoctor's HTML5 converter shows every SVG as a plain image, or
        # - in SAFE mode and above, unless the SVG is embedded as interactive.
        safe_mode = parent.document.safe
        remove_svg_scripts = format == :svg && (
          safe_mode >= ::Asciidoctor::SafeMode::SECURE ||
          (safe_mode >= ::Asciidoctor::SafeMode::SAFE && svg_type != 'interactive')
        )

        regenerate_image = !File.exist?(cached_image_file) || source.should_process?(cached_image_file, metadata) || options != metadata[:options] || metadata.fetch(:svg_scripts_removed, false) != remove_svg_scripts

        if regenerate_image
          params = IMAGE_PARAMS[format]

          server_url = source.global_attr('server-url')
          if server_url
            if server_url != source.trusted_global_attr('server-url')
              logger.warn "The 'server-url' attribute, which selects the server that renders diagrams, is not set through the API or the CLI. " \
                          "In SERVER safe mode and above, asciidoctor-diagram 4.0 will ignore it and render diagrams with the local tools instead."
            end
            server_type = source.global_attr('server-type')
            converter = HttpConverter.new(server_url, server_type.to_sym, converter)
          end

          options = converter.collect_options(source)
          result = converter.convert(source, format, options)
          if result.is_a? Hash
            image = result[:result]
            extra = result[:extra]
          else
            image = result
            extra = {}
          end
          image.force_encoding(params[:encoding])
          image = SVG.remove_scripts(image) if remove_svg_scripts

          metadata = source.create_image_metadata
          metadata[:options] = options
          metadata[:svg_scripts_removed] = remove_svg_scripts

          allow_image_optimisation = !source.global_opt('nooptimise')
          image, metadata[:width], metadata[:height] = params[:decoder].post_process_image(image, allow_image_optimisation)

          FileUtils.mkdir_p(File.dirname(cached_image_file)) unless Dir.exist?(File.dirname(cached_image_file))
          File.open(cached_image_file, 'wb') {|f| f.write image}

          extra.each do |name, data|
            File.open(cached_image_file + ".#{name}", 'wb') {|f| f.write data}
          end

          if use_cache
            FileUtils.mkdir_p(File.dirname(metadata_file)) unless Dir.exist?(File.dirname(metadata_file))
            File.open(metadata_file, 'w') { |f| JSON.dump(metadata, f) }
          else
            File.delete(metadata_file) if File.exist?(metadata_file)
          end
        end

        if cached_image_file != image_file && (!File.exist?(image_file) || regenerate_image)
          FileUtils.mkdir_p(File.dirname(image_file)) unless Dir.exist?(File.dirname(image_file))

          if Platform.os != :windows
            begin
              FileUtils.rm_f(image_file) if File.exist?(image_file)
              File.link(cached_image_file, image_file)
            rescue Errno::EXDEV
              FileUtils.cp(cached_image_file, image_file, preserve: true)
            end
          else
            FileUtils.cp(cached_image_file, image_file, preserve: true)
          end
        end

        scale = image_attributes['scale']
        if !converter.native_scaling? && scalematch = /([0-9]+(?:\.[0-9]+)?)/.match(scale)
          scale_factor = scalematch[1].to_f
        else
          scale_factor = 1.0
        end

        if /html/i =~ parent.document.attributes['backend']
          image_attributes.delete('scale')
          if metadata[:width] && !image_attributes['width']
            image_attributes['width'] = (metadata[:width] * scale_factor).to_i
          end
          if metadata[:height] && !image_attributes['height']
            image_attributes['height'] = (metadata[:height] * scale_factor).to_i
          end
        end

        parent.document.register(:images, image_name)

        node = Asciidoctor::Block.new parent, :image, :content_model => :empty, :attributes => image_attributes

        alt_text = node.attr('alt')
        alt_text ||= if title_text = image_attributes['title']
                       title_text
                     elsif target = image_attributes['target']
                       (File.basename(target, File.extname(target)) || '').tr '_-', ' '
                     else
                       'Diagram'
                     end
        alt_text = parent.sub_specialchars(alt_text)

        node.set_attr('alt', alt_text)

        if (scaledwidth = node.attr('scaledwidth'))
          # append % to scaledwidth if ends in number (no units present)
          if DIGIT_CHAR_RANGE.include?((scaledwidth[-1] || 0).ord)
            node.set_attr('scaledwidth', %(#{scaledwidth}%))
          end
        end

        use_absolute_path = source.attr('data-uri', nil, true)

        if format == :svg
          case svg_type
            when nil, 'static'
              # Nothing to do
            when 'inline'
              node.set_option(svg_type)
              use_absolute_path = true
            when 'interactive'
              node.set_option(svg_type)
            else
              raise "Unsupported SVG type: #{svg_type}"
          end
        end

        if use_absolute_path
          node.set_attr('target', image_file)
        else
          node.set_attr('target', image_name)

          if source.global_attr('autoimagesdir')
            image_path = Pathname.new(image_file)
            output_path = Pathname.new(parent.normalize_system_path(output_dir(parent)))

            imagesdir = image_path.relative_path_from(output_path).dirname.to_s
            node.set_attr('imagesdir', imagesdir)
          end
        end

        node
      end

      def scale(size, factor)
        if match = /(\d+)(.*)/.match(size)
          value = match[1].to_i
          unit = match[2]
          (value * factor).to_i.to_s + unit
        else
          size
        end
      end

      # Returns the image output directory as an absolute path
      def image_output_dir(parent)
        images_out_dir = parent.attr('imagesoutdir', nil, true)

        if images_out_dir
          resolve_path(parent, images_out_dir)
        else
          images_dir = parent.attr('imagesdir', nil, true)
          output_dir = output_dir(parent)
          resolve_path(parent, images_dir, output_dir)
        end
      end

      # Returns the cache directory as an absolute path
      def cache_dir(source, parent)
        cache_dir = source.global_attr('cachedir')
        if cache_dir
          resolve_path(parent, cache_dir)
        else
          output_dir = output_dir(parent)
          resolve_path(parent, '.asciidoctor/diagram', output_dir)
        end
      end

      # Returns the general output directory for Asciidoctor as an absolute path
      def output_dir(parent)
        resolve_path(parent, parent.attr('outdir', nil, true) || doc_option(parent.document, :to_dir))
      end

      def resolve_path(parent, path, base_dir = nil)
        if path.nil?
          # Resolve the base dir itself
          parent.document.path_resolver.system_path(base_dir)
        else
          # Resolve the path with respect to the base dir
          parent.document.path_resolver.system_path(path, base_dir)
        end
      end

      def create_literal_block(parent, source, format, converter)
        literal_attributes = source.attributes
        literal_attributes.delete('target')

        options = converter.collect_options(source)
        result = converter.convert(source, format, options)

        result.force_encoding(Encoding::UTF_8)
        Asciidoctor::Block.new parent, :literal, :source => result, :attributes => literal_attributes
      end

      def doc_option(document, key)
        if document.respond_to?(:options)
          value = document.options[key]
        else
          value = nil
        end

        if document.nested? && value.nil?
          doc_option(document.parent_document, key)
        else
          value
        end
      end
    end

    # Base class for diagram block processors.
    class DiagramBlockProcessor < Asciidoctor::Extensions::BlockProcessor
      include DiagramProcessor

      def self.inherited(subclass)
        subclass.use_dsl
        subclass.name_positional_attributes ['target', 'format']
        subclass.contexts [:listing, :literal, :open]
        subclass.content_model :simple
      end

      # Creates a ReaderSource from the given reader.
      #
      # @return [ReaderSource] a ReaderSource
      def create_source(parent_block, reader, attributes)
        ReaderSource.new(self, parent_block, reader, attributes)
      end
    end

    # Base class for diagram block macro processors.
    class DiagramBlockMacroProcessor < Asciidoctor::Extensions::BlockMacroProcessor
      include DiagramProcessor

      def self.inherited(subclass)
        subclass.use_dsl
        subclass.name_positional_attributes ['format']
      end

      def apply_target_subs(parent, target)
        if target
          parent.normalize_system_path(parent.sub_attributes(target, :attribute_missing => 'warn'))
        else
          nil
        end
      end

      # Creates a FileSource using target as the file name.
      #
      # @return [FileSource] a FileSource
      def create_source(parent, target, attributes)
        FileSource.new(self, parent, apply_target_subs(parent, target), attributes)
      end
    end

    # Base class for diagram inline macro processors.
    class DiagramInlineMacroProcessor < Asciidoctor::Extensions::InlineMacroProcessor
      include DiagramProcessor

      def self.inherited(subclass)
        subclass.name_positional_attributes ['format']
      end

      def apply_target_subs(parent, target)
        if target
          parent.normalize_system_path(parent.sub_attributes(target, :attribute_missing => 'warn'))
        else
          nil
        end
      end

      alias_method(:generate_block,:process)

      def process(parent, reader_or_target, attributes)
        block = generate_block(parent, reader_or_target, attributes)
        attrs = block.attributes.dup
        target = attrs.delete('target')

        # Don't let the asciidoctor try to apply substitutions.
        # The text of inline macros is nil which will cause an error
        attrs.delete('subs')

        if block.context == :image
          create_inline(parent, :image, nil, :type => 'image', :target => target, :attributes => attrs)
        else
          create_inline(parent, :quoted, block.source, :type => :monospaced, :attributes => attrs)
        end
      end

      def supported_formats(converter)
        converter.supported_formats.reject { |f| TEXT_FORMATS.include?(f) }
      end

      # Creates a FileSource using target as the file name.
      #
      # @return [FileSource] a FileSource
      def create_source(parent, target, attributes)
        FileSource.new(self, parent, apply_target_subs(parent, target), attributes)
      end
    end
  end
end
