# frozen_string_literal: true

require "fileutils"
require "yaml"

module Wt
  # `wt init`: creates the shared state in <git-common-dir>/unison, the local Git exclusions and the
  # hook post-checkout (Hook). It is idempotent: an existing config.yml is never changed, and the block
  # of info/exclude follows the shared paths of config.yml (Excludes).
  class Init
    STATE_DIRS = %w[pairs conflicts state].freeze

    Result = Data.define(:state_dir, :created, :paths, :hook, :exclude_file, :removed)

    def run
      # Dir.pwd raises when the current directory was removed: it is read here, where the error is reported.
      dir = Dir.pwd
      repository = Repository.discover(dir)
      Dependencies.unison_version(repository.runner)
      # Everything is checked once before the first write, so a rejected path leaves no state behind,
      # and once more under the lock, which is the check the writes rely on: the worktrees are listed
      # again, because one may have been added while wt waited.
      config = checked_config(repository)
      private_dir(repository.state_dir)
      Lock.hold(repository.lock_path, timeout: config.lock_timeout_seconds) do
        repository = Repository.discover(dir, runner: repository.runner)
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
      # A block of info/exclude that wt cannot read stops wt init before the first write.
      Excludes.plan(repository.exclude_path, config.paths)
      config
    end

    def write_state(repository, config)
      STATE_DIRS.each { private_dir(File.join(repository.state_dir, it)) }
      created = write_config(repository.config_path, config)
      excludes = Excludes.update(repository.exclude_path, config.paths)
      keep_bases(repository, config)
      Result.new(state_dir: repository.state_dir, created:, paths: config.paths, hook: Hook.install(repository),
        exclude_file: repository.exclude_path, removed: shown(repository, excludes.removed))
    end

    # A path taken out of config.yml by hand leaves the pairs here too, also when no synchronization runs
    # before it comes back (ICH-803). A registry that wt cannot read stops every synchronization already.
    def keep_bases(repository, config)
      Pairs.new(repository).keep_bases(config.paths)
    rescue Error
      nil
    end

    # The lines that left the block whose paths Git no longer ignores: another line of info/exclude,
    # a .gitignore or core.excludesFile may still hide a path (decision of the user of 2026-12-20,
    # WT_PLAN.md section 14, E56). One call of Git for each path, after the write, read from its exit
    # code: -z needs --stdin, and without it Git quotes some names. check-ignore refuses
    # --literal-pathspecs and reads a leading ':' as pathspec magic: "./" keeps the name as it is.
    def shown(repository, removed)
      removed.uniq.reject do |line|
        path = Excludes.path(line)
        path.empty? || repository.git("check-ignore", "-q", "--no-index", "--", "./#{path}").success?
      end
    end

    # Writes config.yml only when it is missing.
    def write_config(path, config)
      return false if File.exist?(path)

      Hook.write(path, YAML.dump(config.to_h.transform_keys(&:to_s)).delete_prefix("---\n"), 0o600)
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
