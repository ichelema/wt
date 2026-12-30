# frozen_string_literal: true

require "json"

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
      # A binary made by Spinel runs without Ruby: RUBY_VERSION is a constant inside it.
      add("ruby", "ok", RUBY_VERSION) unless RUBY_ENGINE == "spinel"
      git = guard("git") { add("git", "ok", Dependencies.git_version(@runner)) }
      guard("unison") { check_unison }
      repository = guard("repository") { check_repository } if git
      state = repository && check_state(repository)
      config = guard("config") { check_config(repository) } if state
      guard("exclude") { check_excludes(repository, config) } if config
      # The hook depends on the repository and the state, not on the configuration.
      guard("hook") { check_hook(repository) } if state
      # Claude Code runs the hooks in every directory: without a repository the global file still counts.
      guard("claude hooks") { check_claude_hooks(repository) }
      guard("wt") { check_wt }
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
      # Portable.pwd raises when the current directory was removed: here the error becomes a failed check.
      repository = Repository.discover(Portable.pwd, runner: @runner)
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

    # Fails exactly when wt init would write info/exclude: both read the same plan.
    def check_excludes(repository, config)
      file = repository.exclude_path
      plan = Excludes.plan(file, config.paths)
      return add("exclude", "ok", file) unless plan.changed

      problems = []
      problems << "has no #{plan.added.join(", ")}" if plan.added.any?
      problems << "has lines that wt init removes: #{plan.removed.join(", ")}" if plan.removed.any?
      problems << "has no block of wt" if problems.empty?
      add("exclude", "failed", "#{file} #{problems.join("; ")}: run 'wt init'")
    end

    # A warning: without the hook a new worktree gets its pair at the next `wt sync --all`.
    def check_hook(repository)
      problem = Hook.problem(repository)
      problem ? add("hook", "warning", problem) : add("hook", "ok", Hook.hook_file(repository))
    end

    # A warning: wt works without the hooks of Claude Code, which are installed once for every project.
    def check_claude_hooks(repository)
      found, problems = ClaudeSettings.lookup(repository)
      missing = found.select { it.files.empty? }.map { it.hook.event }
      problems << "missing #{missing.join(", ")}: run 'wt hooks install'" if missing.any?
      return add("claude hooks", "warning", problems.join("; ")) if problems.any?

      where = found.group_by(&:files).map { |files, hooks| "#{hooks.map { it.hook.event }.join(", ")} in #{files.join(" and ")}" }
      local = ClaudeSettings.local_file(repository) if repository
      where << "a session started in a linked worktree may not read #{local}" if found.any? { it.files == [local] }
      add("claude hooks", "ok", where.join("; "))
    end

    # The hooks run the first wt of the PATH: another program with that name, such as worktrunk, exits
    # with 2 on a usage error, which would block every Bash command. The PATH of Claude Code may differ.
    def check_wt
      # An empty entry is the current directory, as for the shell.
      path = ENV.fetch("PATH", "").split(File::PATH_SEPARATOR, -1).map { File.join(it.empty? ? "." : it, "wt") }
        .find { File.file?(it) && File.executable?(it) }
      unless path
        return add("wt", "warning", "wt is not in the PATH: the hooks of Claude Code cannot run it; #{Hook::INSTALL}")
      end

      result = @runner.run(path, "version", "--json")
      return add("wt", "ok", "#{path}, version #{VERSION}") if result.success? && version_json?(result.stdout)

      why = result.success? ? "printed something else" : "exited with #{result.status || "a signal"}"
      add("wt", "warning", "#{path} is not wt #{VERSION}: 'version --json' #{why}, and the hooks of Claude Code run it")
    rescue Error => e
      add("wt", "warning", "#{path} is not wt #{VERSION}: #{e.message}")
    end

    def version_json?(text)
      JSON.parse(text) == {"version" => VERSION}
    rescue JSON::ParserError
      false
    end
  end
end
