# frozen_string_literal: true

require "stringio"
require "yaml"

module Wt
  # The configuration of a project: <git-common-dir>/unison/config.yml.
  class Config < Data.define(:version, :paths, :max_passes, :lock_timeout_seconds, :auto_merge_text)
    DEFAULT_PATHS = %w[CLAUDE.md handoff.md memory].freeze
    DEFAULTS = {max_passes: 5, lock_timeout_seconds: 30, auto_merge_text: true}.freeze

    # Every allowed key, with the requirement on its value.
    RULES = {
      version: ["must be 1", ->(value) { value.eql?(1) }],
      paths: ["must be a non-empty list of non-empty strings: UTF-8 text without NUL bytes or line breaks",
        ->(value) { value.is_a?(Array) && !value.empty? && value.all? { Config.path?(it) } }],
      max_passes: ["must be an integer greater than or equal to 1", ->(value) { value.is_a?(Integer) && value >= 1 }],
      # Infinity is a valid YAML float, but JSON cannot print it.
      lock_timeout_seconds: ["must be a number greater than or equal to 0", lambda { |value|
        (value.is_a?(Integer) || value.is_a?(Float)) && value.finite? && value >= 0
      }],
      auto_merge_text: ["must be true or false", ->(value) { [true, false].include?(value) }]
    }.freeze

    def self.default = new(version: 1, paths: DEFAULT_PATHS, **DEFAULTS)

    def self.load(path) = parse(read(path), path)

    # The configuration in +bytes+, the content of a file; +path+ names it in the errors.
    def self.parse(bytes, path)
      data = data(bytes, path)

      unknown = data.keys - RULES.keys.map(&:to_s)
      raise Error, "#{path}: unknown key #{unknown.map(&:inspect).join(", ")}" unless unknown.empty?

      values = DEFAULTS.merge(data.transform_keys(&:to_sym))
      RULES.each do |key, (requirement, valid)|
        raise Error, "#{path}: #{key} #{requirement}#{invalid_paths(values[key]) if key == :paths}" unless valid.call(values[key])
      end
      new(**values, paths: outermost(values[:paths].map { normalize(it) }.uniq).freeze)
    end

    # "memory/sub" next to "memory" is the same synchronization: only "memory" stays
    # (WT_PLAN.md, section 4), so that no comparison of wt sees a file twice.
    def self.outermost(paths) = paths.reject { covered?(it, paths - [it]) }

    # Whether +path+ is one of +paths+ or lies inside one of them. A path that the allowlist rejects by its
    # shape (absolute, "..", ".git") neither absorbs nor is absorbed: "memory/../src" is not inside
    # "memory", and the error lists every rejected path.
    def self.covered?(path, paths) = paths.include?(path) || (plain?(path) && paths.any? { path.start_with?("#{it}/") })

    # As bytes: the path of a conflict may not be valid UTF-8.
    def self.plain?(path)
      !path.start_with?("/") && path.b.split("/").none? { it == ".." || it.casecmp?(".git") }
    end

    # What both lists cover: of "memory" in one and "memory/sub" in the other, "memory/sub".
    def self.common(paths, others) = (paths.select { covered?(it, others) } + others.select { covered?(it, paths) }).uniq

    def self.read(path)
      File.binread(path)
    rescue SystemCallError => e
      raise Error, "cannot read #{path}: #{e.message}"
    end

    # The keys and the values that +bytes+ hold, without the defaults. The safe loader accepts only basic
    # types: no aliases, no symbols, no objects.
    def self.data(bytes, path)
      text = text(bytes)
      raise Error, "#{path}: invalid configuration: the text is not valid #{text.encoding}" unless text.valid_encoding?

      text = text.encode(Encoding::UTF_8)
      data = load_yaml(text, path)
      raise Error, "#{path}: must be a YAML mapping" unless data.is_a?(Hash)

      check_structure(ConfigOutline.new(text), data, path)
      data
    rescue EncodingError => e
      raise Error, "#{path}: invalid configuration: #{e.message}"
    end

    # The loader raises more than Psych::Exception for a value that it cannot build, and the one of Spinel
    # does it for other values (a number over 64 bits, !!omap): the file is not valid, whatever the error is.
    def self.load_yaml(text, path)
      YAML.safe_load(text, filename: path)
    rescue StandardError, NotImplementedError => e
      raise Error, "#{path}: invalid configuration: #{e.message}"
    end

    # +bytes+ as UTF-8, or in the encoding of their byte order mark: data refuses the ones that are not valid.
    def self.text(bytes)
      io = StringIO.new(bytes.b)
      io.binmode
      io.set_encoding_by_bom || io.set_encoding(Encoding::UTF_8)
      io.read
    end

    # The loader keeps the last value of a repeated key, lets the merge key "<<" replace a key and
    # reads only the first document: in every case the list of paths in use would not be the one
    # the file seems to say. The outline must agree with the loaded +data+: see ConfigOutline.
    def self.check_structure(outline, data, path)
      raise Error, "#{path}: must contain one YAML document" if outline.documents > 1
      keys = outline.keys
      raise Error, "#{path}: the merge key '<<' is not allowed" if keys.include?("<<")

      repeated = keys.tally.select { |_, count| count > 1 }.keys
      raise Error, "#{path}: key #{repeated.map(&:inspect).join(", ")} appears more than once" unless repeated.empty?
      return if outline.known? && keys == data.keys

      raise Error, "#{path}: wt reads one form of this file: each \"key: value\" on a line of its own, without braces, tags " \
                   "or anchors on the keys; a list in brackets that goes on below is indented with spaces"
    end

    # The items of a list of paths that are not valid, all of them.
    def self.invalid_paths(value)
      invalid = value.is_a?(Array) ? value.reject { path?(it) } : []
      "; not valid: #{invalid.map(&:inspect).join(", ")}" if invalid.any?
    end

    # A path is UTF-8 text on one line: a NUL byte cannot reach a program, a line break splits the
    # line of info/exclude in two, and other bytes cannot be compared with the paths that Git prints.
    def self.path?(value)
      value.is_a?(String) && !value.empty? && value.encoding == Encoding::UTF_8 && value.valid_encoding? &&
        !value.match?(/[\0\r\n]/)
    end

    # "memory/", "./memory" and "memory//" become "memory". A ".." segment and a leading "/" stay,
    # and "./" becomes ".": the allowlist rejects them.
    def self.normalize(path)
      relative = path.split("/").reject { it.empty? || it == "." }.join("/")
      return "/#{relative}" if path.start_with?("/")

      relative.empty? ? "." : relative
    end

    private_class_method :check_structure, :load_yaml, :invalid_paths, :outermost, :plain?
  end
end
