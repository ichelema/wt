# frozen_string_literal: true

require "fileutils"
require "yaml"

module Wt
  # `wt init`: creates the shared state in <git-common-dir>/unison and the local Git exclusions.
  # It is idempotent: an existing config.yml is never changed.
  class Init
    STATE_DIRS = %w[pairs conflicts state].freeze

    Result = Data.define(:state_dir, :created, :paths)

    def initialize(dir: nil, runner: Runner.new)
      @dir = dir
      @runner = runner
    end

    def run
      # Dir.pwd raises when the current directory was removed: it is read here, where the error is reported.
      repository = Repository.discover(@dir || Dir.pwd, runner: @runner)
      Dependencies.unison_version(@runner)
      # Everything is checked once before the first write, so a rejected path leaves no state behind,
      # and once more under the lock, which is the check the writes rely on.
      config = checked_config(repository)
      private_dir(repository.state_dir)
      Lock.hold(repository.lock_path, timeout: config.lock_timeout_seconds) do
        write_state(repository, checked_config(repository))
      end
    rescue SystemCallError => e
      raise Error, "cannot initialize wt: #{e.message}"
    end

    private

    def checked_config(repository)
      path = repository.config_path
      config = File.exist?(path) ? Config.load(path) : Config.default
      Allowlist.validate!(config.paths, repository)
      config
    end

    def write_state(repository, config)
      STATE_DIRS.each { private_dir(File.join(repository.state_dir, it)) }
      created = write_config(repository.config_path, config)
      Excludes.add(repository.exclude_path, config.paths)
      Result.new(state_dir: repository.state_dir, created:, paths: config.paths)
    end

    # Writes config.yml only when it is missing. The rename makes the file appear complete or not at all.
    def write_config(path, config)
      return false if File.exist?(path)

      temporary = "#{path}.tmp"
      File.write(temporary, YAML.dump(config.to_h.transform_keys(&:to_s)).delete_prefix("---\n"), perm: 0o600)
      File.chmod(0o600, temporary)
      File.rename(temporary, path)
      true
    end

    # The mode of mkdir and of File.write applies only to what they create: a directory or a
    # temporary file left by an earlier attempt keeps its own, so the mode is set again.
    def private_dir(path)
      FileUtils.mkdir_p(path)
      File.chmod(0o700, path)
    end
  end
end
