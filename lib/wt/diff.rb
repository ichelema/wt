# frozen_string_literal: true

require "digest"

module Wt
  # `wt diff <file>` (WT_PLAN.md, sections 3 and 5): what the hub and the worktree changed in an open
  # conflict since their common base, from the copies of the last snapshot of the registry (decision
  # of the user of 2026-12-22). Like `wt conflicts` it only reads: no lock, no Unison, no write, and it
  # does not count as the analysis that the actions of `wt resolve` ask for.
  class Diff
    # +parts+ holds the comparisons and +details+ the lines about what they do not show: a file that
    # changed later, a side without a text file, the base that is missing, the permissions that differ.
    # +interrupted+ is the command that completes a `wt resolve` that stopped after one write, or nil.
    Report = Data.define(:main, :entry, :details, :parts, :interrupted, :code, :message)

    # The comparison of the versions +from+ and +to+; +hunks+ is nil when their content is the same.
    Part = Data.define(:from, :to, :hunks)

    # One version of the snapshot: +file+ is its copy when it is a text file, +detail+ what it is.
    Version = Data.define(:name, :sha, :file, :detail)

    # Nothing of the user's Git changes the output: no configuration, no attributes, no external
    # diff (section 14, E60). core.autocrlf alone would hide a change of the line ends. GIT_DIR names
    # no repository, so that the one of the current directory brings no configuration either.
    GIT_ENV = {"GIT_DIR" => "/dev/null", "GIT_CONFIG_GLOBAL" => "/dev/null", "GIT_CONFIG_NOSYSTEM" => "1",
               "GIT_ATTR_NOSYSTEM" => "1", "GIT_ATTR_SOURCE" => nil, "GIT_DIFF_OPTS" => nil,
               "GIT_EXTERNAL_DIFF" => nil}.freeze
    GIT_DIFF = ["git", "-c", "core.attributesFile=/dev/null", "diff", "--no-index", "--no-ext-diff", "--no-textconv",
      "--no-color", "--text", "--unified=3", "--"].freeze

    def initialize(file, worktree: nil)
      @file = file
      @worktree = worktree
    end

    def run
      # Dir.pwd raises when the current directory was removed.
      @repository = Repository.discover(Dir.pwd)
      raise Error, Sync::NOT_INITIALIZED unless File.file?(@repository.config_path)

      @registry = ConflictRegistry.new(@repository)
      entry, @pair = ConflictChoice.new(@repository, @registry, Pairs.new(@repository), @file, worktree: @worktree, command: "diff").select
      report(entry)
    rescue SystemCallError => e
      raise Error, "cannot show the conflict of #{text(@file)}: #{text(e.message)}"
    end

    private

    def text(value) = ConflictRegistry.text(value)

    def roots = {"hub" => @repository.main_worktree, "worktree" => @pair.worktree}

    def report(entry)
      snapshot = entry.snapshots.last
      hub, worktree = roots.map { |side, root| version(entry, side, snapshot[side], root) }
      base = file_version(entry, "base", snapshot["base"]) if snapshot["base"]
      # Without a base that is text the two sides are compared with each other.
      pairs = base&.file ? [[base, hub], [base, worktree]] : [[hub, worktree]]
      parts = pairs.select { |pair| pair.all?(&:file) }.map { |from, to| Part.new(from:, to:, hunks: hunks(from, to)) }
      shown = parts.flat_map { [it.from, it.to] }
      journal = @registry.journal(entry.id)
      # While a resolution is interrupted 'wt sync' does not run: its note would lead nowhere.
      details = [*(note(entry, snapshot) unless journal)]
      details.concat([hub, worktree, base].compact.reject { shown.include?(it) }.map { "#{it.name}: #{it.detail}" })
      details << "base: none, wt has no common version of the file" unless base
      details.concat(modes(snapshot))
      Report.new(main: @repository.main_worktree, entry:, details:, parts:,
        interrupted: (Resolve.repeat_command(@repository, entry, journal) if journal), code: EXIT_OK, message: nil)
    end

    # The version +name+ of the snapshot, whose +state+ is the one of the registry. The registry has
    # no copy of a link: its target is read from the replica at +root+, while it is still that one.
    def version(entry, name, state, root)
      detail = case state["type"]
      when "file" then return file_version(entry, name, state)
      when "missing" then "no file (deleted, or never there)"
      when "symlink" then link_detail(entry, state, root)
      when "directory" then "a directory"
      else "a special file"
      end
      Version.new(name:, sha: nil, file: nil, detail:)
    end

    # Text as the automatic merge takes it: valid UTF-8 without NUL bytes. Any other content is
    # only described, so that its bytes do not reach the terminal.
    def file_version(entry, name, state)
      file = @registry.kept(entry.id, state["sha256"]) or
        raise Error, "the copy of the #{name} of #{entry.id} in #{text(@registry.dir)} is missing or was changed: wt cannot show it"

      content = File.binread(file)
      text = MergeHelper.text?(content)
      Version.new(name:, sha: state["sha256"], file: (file if text),
        detail: "#{text ? "a text file" : "not a text file"}, #{content.bytesize} bytes")
    end

    def link_detail(entry, state, root)
      link = begin
        File.readlink(File.join(root.b, entry.path.b))
      rescue SystemCallError
        nil
      end
      return "a symbolic link to #{text(link)}" if link && Digest::SHA256.hexdigest(link.b) == state["sha256"]

      "a symbolic link, whose target changed after wt recorded the conflict"
    end

    # Two files with the same content may be in conflict for their permissions, which no diff shows.
    def modes(snapshot)
      hub, worktree = snapshot.values_at("hub", "worktree")
      return [] unless hub["type"] == worktree["type"] && hub["mode"] != worktree["mode"]

      ["permissions: hub #{hub["mode"]}, worktree #{worktree["mode"]}"]
    end

    # Why the versions are not the ones to resolve now, or nil.
    def note(entry, snapshot)
      changed = roots.reject { |side, root| unchanged?(root, entry.path, snapshot[side]) }.keys
      if changed.any?
        "note: the file changed in the #{changed.join(" and in the ")} after wt recorded these versions: run 'wt sync', then 'wt diff' again"
      elsif !snapshot["base"] && merges_again?(entry, snapshot)
        "note: run 'wt sync' to record the base again"
      end
    end

    # Whether the replica at +root+ still holds the version +state+. One that wt cannot read does not:
    # the copies of the registry show the conflict without it.
    def unchanged?(root, path, state)
      ConflictRegistry.same?(@registry.state(root, path), state)
    rescue Error, SystemCallError
      false
    end

    # Whether the next wt sync runs the merge helper with a base, which it then records: after
    # `wt resolve --manual` added a snapshot without one. entry.base only says that a base was there once:
    # no sync brings it back for a side that is no longer a file, for a path that is no longer shared,
    # or with auto_merge_text off. A configuration that wt cannot read stops wt sync too.
    def merges_again?(entry, snapshot)
      return false unless MergeHelper::KINDS.except(:no_base).value?(entry.kind)
      return false unless snapshot.values_at("hub", "worktree").all? { it["type"] == "file" }

      config = Config.load(@repository.config_path)
      config.auto_merge_text && config.paths.any? { entry.path.b == it.b || entry.path.b.start_with?("#{it}/".b) }
    rescue Error
      false
    end

    # The hunks of the difference, or nil when the two versions are the same. Git exits with 1 for two
    # files that differ and also for a file that it cannot read (section 14, E60): only the hunks tell
    # the first case. The lines before them name the copies of the registry: DiffReport writes its own.
    def hunks(from, to)
      return if from.sha == to.sha

      # A directory that always exists: the current one may have been removed.
      result = @repository.runner.run(*GIT_DIFF, from.file, to.file, chdir: "/", env: GIT_ENV)
      output = result.stdout.b
      start = output.index("\n@@ ".b)
      raise Error, result.failure("cannot compare the #{from.name} with the #{to.name}") unless result.status == 1 && start

      text(output[(start + 1)..])
    end
  end
end
