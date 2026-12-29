# frozen_string_literal: true

module Wt
  # The lines of `wt config show`, `wt config validate` and `wt tracked` (WT_PLAN.md, section 3; ICH-802).
  # They only read, without the lock. A file that is not valid raises Error; a path that the rules of
  # the allowlist refuse stops validate alone: the others show it, so that the user can correct it.
  module ConfigReport
    # YAML that wt could read again: the file as a comment, then every value in use.
    def self.show
      load do |repository, config, bytes|
        given = Config.data(bytes, repository.config_path).keys
        values = config.to_h.transform_keys(&:to_s).map do |key, value|
          line = YAML.dump({key => value}, line_width: -1).delete_prefix("---\n").chomp
          given.include?(key) ? line : "#{line} # default"
        end
        ["# #{repository.config_path.b.gsub("\n", "\\n").force_encoding(Encoding::UTF_8)}", *values]
      end
    end

    def self.validate
      load do |repository, config, _bytes|
        SharedPaths.validate!(config.paths, repository)
        worktrees = repository.usable_worktrees.size
        ["#{repository.config_path} is valid. Shared paths: #{config.paths.size}, checked in #{worktrees} " \
         "#{(worktrees == 1) ? "worktree" : "worktrees"}"]
      end
    end

    def self.tracked = load { |_repository, config, _bytes| config.paths }

    # Portable.pwd raises when the current directory was removed.
    def self.load
      repository = Repository.discover(Portable.pwd)
      raise Error, Sync::NOT_INITIALIZED unless File.file?(repository.config_path)

      bytes = Config.read(repository.config_path)
      yield repository, Config.parse(bytes, repository.config_path), bytes
    rescue SystemCallError => e
      raise Error, "cannot read the configuration: #{e.message}"
    end

    private_class_method :load
  end
end
