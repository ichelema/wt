# frozen_string_literal: true

module Wt
  # `wt doctor`: read-only checks of the dependencies, the repository, the state and the configuration.
  # It takes no lock, because taking the lock creates sync.lock. A check that depends on a failed
  # check is not run: without a repository there is no configuration to check.
  class Doctor
    Check = Data.define(:name, :status, :message) do
      def failed? = status == "failed"
    end

    # Returns the checks in the order they ran.
    def run
      @checks = []
      @runner = Runner.new
      add("ruby", "ok", RUBY_VERSION)
      git = guard("git") { add("git", "ok", Dependencies.git_version(@runner)) }
      guard("unison") { check_unison }
      repository = guard("repository") { check_repository } if git
      state = repository && check_state(repository)
      config = guard("config") { check_config(repository) } if state
      guard("exclude") { check_excludes(repository, config) } if config
      # The hook depends on the repository and the state, not on the configuration.
      guard("hook") { check_hook(repository) } if state
      @checks
    end

    private

    def add(name, status, message)
      @checks << Check.new(name:, status:, message:)
    end

    # Records an error raised by a check as a failed check and returns nil.
    def guard(name)
      yield
    rescue Error, SystemCallError => e
      add(name, "failed", e.message)
      nil
    end

    def check_unison
      version = Dependencies.unison_version(@runner)
      return add("unison", "ok", version) if version == Dependencies::TESTED_UNISON

      add("unison", "warning", "#{version} (wt is tested with Unison #{Dependencies::TESTED_UNISON})")
    end

    def check_repository
      # Dir.pwd raises when the current directory was removed: here the error becomes a failed check.
      repository = Repository.discover(Dir.pwd, runner: @runner)
      add("repository", "ok", "main worktree #{repository.main_worktree}, Git directory #{repository.git_common_dir}")
      repository
    end

    # Returns true when config.yml exists, so that the configuration can be checked.
    def check_state(repository)
      state_dir = repository.state_dir
      config = File.file?(repository.config_path)
      missing = Init::STATE_DIRS.reject { File.directory?(File.join(state_dir, it)) }
      missing.unshift("config.yml") unless config
      if !File.directory?(state_dir)
        add("state", "failed", "#{state_dir} does not exist: run 'wt init'")
      elsif missing.any?
        add("state", "failed", "#{state_dir} has no #{missing.join(", ")}: run 'wt init'")
      else
        add("state", "ok", state_dir)
      end
      config
    end

    def check_config(repository)
      config = Config.load(repository.config_path)
      problems = Allowlist.problems(config.paths, repository)
      raise Error, "invalid shared paths: #{problems.join("; ")}" if problems.any?

      add("config", "ok", "shared paths: #{config.paths.join(", ")}")
      config
    end

    def check_excludes(repository, config)
      missing = Excludes.missing(repository.exclude_path, config.paths)
      if missing.empty?
        add("exclude", "ok", repository.exclude_path)
      else
        add("exclude", "failed", "#{repository.exclude_path} has no #{missing.join(", ")}: run 'wt init'")
      end
    end

    # A warning: without the hook a new worktree gets its pair at the next `wt sync --all`.
    def check_hook(repository)
      problem = Hook.problem(repository)
      problem ? add("hook", "warning", problem) : add("hook", "ok", Hook.hook_file(repository))
    end
  end
end
