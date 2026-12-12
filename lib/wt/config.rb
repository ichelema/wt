# frozen_string_literal: true

require "yaml"

module Wt
  # The configuration of a project: <git-common-dir>/unison/config.yml.
  class Config < Data.define(:version, :paths, :max_passes, :lock_timeout_seconds, :auto_merge_text)
    DEFAULT_PATHS = %w[CLAUDE.md handoff.md memory].freeze
    DEFAULTS = { max_passes: 5, lock_timeout_seconds: 30, auto_merge_text: true }.freeze

    # Every allowed key, with the requirement on its value.
    RULES = {
      version: ["must be 1", ->(value) { value.eql?(1) }],
      paths: ["must be a non-empty list of non-empty strings without NUL bytes", lambda { |value|
        value.is_a?(Array) && !value.empty? && value.all? { it.is_a?(String) && !it.empty? && !it.include?("\0") }
      }],
      max_passes: ["must be an integer greater than or equal to 1", ->(value) { value.is_a?(Integer) && value >= 1 }],
      # Infinity is a valid YAML float, but JSON cannot print it.
      lock_timeout_seconds: ["must be a number greater than or equal to 0", lambda { |value|
        (value.is_a?(Integer) || value.is_a?(Float)) && value.finite? && value >= 0
      }],
      auto_merge_text: ["must be true or false", ->(value) { [true, false].include?(value) }]
    }.freeze

    def self.default = new(version: 1, paths: DEFAULT_PATHS, **DEFAULTS)

    def self.load(path)
      data = read(path)
      raise Error, "#{path}: must be a YAML mapping" unless data.is_a?(Hash)

      unknown = data.keys - RULES.keys.map(&:to_s)
      raise Error, "#{path}: unknown key #{unknown.map(&:inspect).join(', ')}" unless unknown.empty?

      values = DEFAULTS.merge(data.transform_keys(&:to_sym))
      RULES.each do |key, (requirement, valid)|
        raise Error, "#{path}: #{key} #{requirement}" unless valid.call(values[key])
      end
      new(**values, paths: values[:paths].map { normalize(it) }.uniq.freeze)
    end

    # The safe loader accepts only basic types: no aliases, no symbols, no objects.
    def self.read(path)
      YAML.safe_load_file(path)
    rescue SystemCallError => e
      raise Error, "cannot read #{path}: #{e.message}"
    rescue Psych::Exception => e
      raise Error, "#{path}: invalid configuration: #{e.message}"
    end

    # "memory/", "./memory" and "memory//" become "memory". A ".." segment and a leading "/" stay,
    # and "./" becomes ".": the allowlist rejects them.
    def self.normalize(path)
      relative = path.split("/").reject { it.empty? || it == "." }.join("/")
      return "/#{relative}" if path.start_with?("/")

      relative.empty? ? "." : relative
    end

    private_class_method :read, :normalize
  end
end
