# frozen_string_literal: true

require "optparse"

module Wt
  # Parses the command line, runs the command and returns the exit code. It never calls exit.
  class CLI
    Command = Data.define(:name, :arguments, :summary) do
      def synopsis = "#{name} #{arguments}".rstrip
    end

    # Public commands only: internal commands (merge-helper, hook) never appear here.
    COMMANDS = [
      Command.new("init", "", "Set up wt in this repository"),
      Command.new("doctor", "[--json]", "Check the dependencies, the configuration and the state"),
      Command.new("config", "show | edit | validate", "Show, change or check the configuration of this repository"),
      Command.new("tracked", "", "List the shared paths"),
      Command.new("track", "<path>", "Add a path to the shared paths"),
      Command.new("untrack", "<path>", "Take a path out of the shared paths, and keep its files"),
      Command.new("sync", "[--all] [--dry-run] [--json] [--quiet]", "Synchronize the shared files with the main worktree"),
      Command.new("status", "[--worktree <path>] [--json] [--quiet]",
        "Show the last results, the pending changes and the worktrees to attach"),
      Command.new("attach", "[<path>]", "Register a linked worktree and synchronize it with the main worktree"),
      Command.new("remove", "<path> [--json] [--quiet]", "Synchronize a linked worktree, then remove it with Git"),
      Command.new("list", "", "List the worktrees, whether they are registered and their last results"),
      Command.new("log", "[<file>]", "Show the history of the synchronizations, or the saved versions of a shared file"),
      Command.new("compact", "[--clear]", "Reduce the space of the saved versions of the shared files"),
      Command.new("prune", "[--dry-run] [--json]", "Delete the closed conflicts and the copies that wt set aside"),
      Command.new("conflicts", "[--all] [--worktree <path>] [--json]", "List the open conflicts with their id, worktree and file"),
      Command.new("diff", "<file> [--worktree <path>]", "Show what the main worktree and a linked worktree changed in a conflict"),
      Command.new("resolve", "<file> [--worktree <path>] [--manual | --apply <merged-file> | --root | --local] [--json]",
        "Show a conflict, prepare its versions or write one version in both replicas"),
      Command.new("hooks", "install [--local]", "Write the hooks of Claude Code that run wt"),
      Command.new("help", "[command]", "Show help for wt or for a command"),
      Command.new("version", "[--json]", "Show the version of wt")
    ].to_h { [it.name, it] }.freeze

    JSON_HELP = {"doctor" => "Print the checks as JSON", "sync" => "Print the result as JSON",
                 "status" => "Print the status as JSON", "remove" => "Print the result as JSON", "prune" => "Print the result as JSON", "conflicts" => "Print the conflicts as JSON", "resolve" => "Print the result as JSON",
                 "version" => "Print the version as JSON"}.freeze

    # The simulation compares every linked worktree with the main worktree, one pair at a time
    # (decision of the user of 2026-12-13).
    SIMULATION_NOTE = ["Pending changes are simulated one pair at a time, against the main worktree: two",
      "linked worktrees that changed the same file show two pending updates, and the conflict",
      "between them shows only in 'wt sync --all'."].freeze

    # The first synchronization of a new pair is a union (WT_PLAN.md, sections 7 and 8).
    ATTACH_NOTE = ["<path> is a linked worktree of the repository of the current directory; without it, the",
      "worktree of the current directory. A worktree without a pair, created again on the same path,",
      "moved, or whose pair needs recovery gets a new pair, and its first synchronization is a union:",
      "a file on one side only is copied, a file that differs stays as it is and is a conflict, nothing",
      "is deleted. A registered pair is synchronized as 'wt sync' does.",
      "In the main worktree it does nothing."].freeze

    # The removal is safe only for the shared files that wt synchronizes (WT_PLAN.md, section 8).
    REMOVE_NOTE = ["<path> is a linked worktree of the repository of the current directory. wt synchronizes its",
      "pair alone, checks that the worktree and the main worktree hold the same shared files, then runs",
      "'git worktree remove' without --force and deletes the pair. A conflict or an error of the pair, a",
      "worktree with shared files of its own, or another worktree inside it stops the removal. Git refuses",
      "a worktree with changed or untracked files, a locked worktree or one with submodules."].freeze

    # `wt list` shows only the written state (decision of the user of 2026-12-13).
    LIST_NOTE = ["wt list reads Git and the state of wt, never the shared files, and takes no lock. It exits",
      "with 0 also when the last synchronization of a pair ended with a conflict or an error. 'wt status'",
      "tells whether a worktree that is not registered needs 'wt attach'."].freeze

    # `wt log` and `wt compact` (WT_PLAN.md, section 3; decisions of the user of 2026-12-22).
    LOG_NOTE = ["wt log shows the synchronizations of every worktree, also of the removed ones, from the oldest;",
      "the times are UTC. A synchronization is there only when it brought news: a file copied, deleted or",
      "merged, a new pair, or a result that is not the last one of the pair. So a conflict that stays",
      "open is there once, and a synchronization with nothing to do is not there. The number of changes",
      "is the one of Unison: a new directory is one change, with all its files, which have a line each. The",
      "history keeps the last #{History::LIMIT} entries. wt log reads .git/unison/state/history.jsonl and takes no",
      "lock. It exits with 0 also when an entry is a conflict or an error.",
      "",
      "With <file>, wt log shows every saved version of a shared file, or of the files of a directory, from",
      "the oldest: when wt saved it, the worktree that brought the change, and the difference from the version",
      "before. <file> is the path that 'wt sync' prints, relative to the root of the worktree. wt saves the",
      "shared files of the main worktree in .git/unison/history.git at every synchronization: first the",
      "changes made there, then the ones that each linked worktree brings. A synchronization that changes",
      "nothing saves nothing. 'wt compact' reduces the space.",
      "",
      "Known limits: a synchronization interrupted by a signal, for example with Ctrl-C, may have copied or",
      "merged files without an entry; the entry of one that Unison did not finish may not name every file;",
      "a change made in the main worktree during a synchronization may have a linked worktree as its",
      "origin, and one that a linked worktree brought in a synchronization interrupted by a signal the main",
      "worktree; of the permissions only the executable bit is saved, and an empty directory is not."].freeze

    COMPACT_NOTE = ["wt saves the shared files in .git/unison/history.git at every synchronization that finds a change;",
      "'wt log <file>' shows the versions. wt compact packs them, without losing any, and prints the space",
      "before and after. wt never compacts by itself. It takes the lock, and exits with 11 when another wt",
      "holds it.",
      "",
      "--clear deletes every saved version, for example to forget a text that must not stay there, or to start",
      "again from a damaged history.git; the next synchronization saves the files as they are. The entries of",
      "'wt log' stay. Copies of the text may also be in the backups of Unison (.git/unison/pairs), in the",
      "conflicts (.git/unison/conflicts) and in .git/unison/state: --clear does not delete them, and 'wt prune'",
      "deletes the ones of the closed conflicts and of .git/unison/state."].freeze

    # `wt prune` (WT_PLAN.md, section 3; ICH-883; decisions of the user of 2026-12-30).
    PRUNE_NOTE = ["wt prune deletes the copies of shared files that wt keeps in .git/unison and that no other command",
      "deletes: the closed conflicts, with the working copies of 'wt resolve --manual'; the files of removed",
      "worktrees and the leftovers of interrupted merges (state/kept and state/merge-leftovers); what an",
      "interrupted command left in conflicts. It works on the whole repository, from every worktree. wt never",
      "prunes by itself.",
      "",
      "A deleted copy may be the only one left: run 'wt prune --dry-run' first. It prints the same list and",
      "deletes nothing of it.",
      "",
      "An open conflict stays, also when its worktree is gone, and so does an entry that wt cannot read or that",
      "holds an interrupted 'wt resolve': they are [SKIPPED], and the exit code is still 0. wt prune exits with",
      "20 when it cannot delete something, after it tried the rest, and with 11 when another wt holds the lock.",
      "",
      "To forget a text, run 'wt sync --all' first, which may move copies of a removed worktree to state/kept,",
      "then 'wt prune' and 'wt compact --clear'. Copies of the text may still be in the backups of Unison",
      "(.git/unison/pairs) and in the open conflicts.",
      "",
      "Known limits: a wt prune that was interrupted may have deleted something that it did not list; run it",
      "again for the rest. A file written in the directory of a deleted conflict makes an entry that is not",
      "valid: delete that directory by hand."].freeze

    # `wt config` (WT_PLAN.md, sections 3 and 4; decisions of the user of 2026-12-22).
    CONFIG_NOTE = ["The configuration is .git/unison/config.yml, one for every worktree of the repository.",
      "",
      "show prints it with the values in use: '# default' marks the ones that the file does not hold.",
      "validate checks the file and, in the main worktree and in every linked one, the rules on the shared",
      "paths. It lists every path that is not valid, takes no lock and writes nothing.",
      "edit opens a draft in the editor of Git (GIT_EDITOR, core.editor, VISUAL, EDITOR, then vi). When",
      "'wt config validate' would accept the text, it becomes the configuration, and the lines of wt in",
      ".git/info/exclude follow it. Otherwise the configuration does not change, wt exits with 20, and the",
      "next 'wt config edit' opens the draft again: save it to use it, also without a change, or save an",
      "empty text to give up. A path with an open conflict cannot leave, as in 'wt untrack'. wt holds no",
      "lock while the editor is open."].freeze

    # `wt tracked` (WT_PLAN.md, section 3).
    TRACKED_NOTE = ["One path for each line, relative to the root of the repository, as 'wt sync' uses them: 'memory/'",
      "is memory, and a path inside another one is not listed. 'wt config validate' checks them."].freeze

    # `wt track` and `wt untrack` (WT_PLAN.md, sections 3 and 4; decisions of the user of 2026-12-22).
    TRACK_NOTE = ["<path> is relative to the root of the repository; it may not exist yet. wt checks it in the main",
      "worktree and in every linked one, as 'wt config validate' does, and writes nothing when it refuses",
      "it. A path that Git tracks is refused: take it out of Git first ('git rm --cached'). A path inside",
      "a shared one is shared already; one that contains shared paths takes their place. wt track changes",
      "config.yml, where it keeps your comments, and .git/info/exclude; then run 'wt sync --all'.",
      "",
      "A path that was shared before deletes nothing when it comes back: a file that one worktree lost",
      "meanwhile comes back too, and the changes go on with the common version of before."].freeze

    UNTRACK_NOTE = ["<path> is one of the paths that 'wt tracked' lists. Its files stay in every worktree, as they are: wt",
      "names the ones that are not the same. Git shows them again, and 'git worktree remove' refuses a",
      "worktree that holds them. The last shared path cannot leave, nor a path with an open conflict that",
      "'wt resolve' can still close. wt untrack changes config.yml, where it keeps your comments, and",
      ".git/info/exclude; then 'wt sync --all' synchronizes the paths that stay."].freeze

    # The registry of the conflicts (WT_PLAN.md, section 5).
    CONFLICTS_NOTE = ["In a linked worktree wt conflicts lists the open conflicts of its pair; in the main worktree,",
      "or with --all, the open conflicts of every pair. A conflict whose pair has no usable worktree is",
      "[MISSING]. It reads the registry in .git/unison/conflicts and takes no lock. It exits with 0 also",
      "when conflicts are open: 'wt sync' and 'wt status' exit with 10."].freeze

    # `wt diff` (WT_PLAN.md, sections 3 and 5; decisions of the user of 2026-12-22).
    DIFF_NOTE = ["<file> is the path that 'wt sync' and 'wt conflicts' print, relative to the root of the",
      "worktree; in the main worktree --worktree names the pair. wt diff compares the versions that the",
      "last 'wt sync' recorded: the base with the main worktree (hub) and with the linked worktree, or the",
      "two sides with each other when wt has no base. It says when a file changed after that. It only",
      "reads and takes no lock. Prepare a merged file from the copies of 'wt resolve --manual', not from",
      "this output: only --manual marks the versions as analyzed. It exits with 0 when it shows the",
      "conflict."].freeze

    # `wt resolve` (WT_PLAN.md, section 5; decisions of the user of 2026-12-14 and 2026-12-18).
    RESOLVE_NOTE = ["<file> is the path that 'wt sync' and 'wt conflicts' print, relative to the root of the",
      "worktree; in the main worktree --worktree names the pair. Without an action wt resolve shows the",
      "conflict and writes nothing. --manual writes working copies of the versions in",
      ".git/unison/conflicts/<id>/manual and marks them as analyzed. --apply, --root and --local write both",
      "replicas only while they are still those versions; otherwise they exit with 10 and write nothing.",
      "--apply refuses a conflict marker that neither the hub nor the worktree version had, and invalid",
      "JSON or YAML when every version present is valid and the file is not empty. --root and --local",
      "copy the version of one side, and delete the file when that side has none. Every replaced version",
      "stays in .git/unison/conflicts/<id>. Then wt synchronizes every pair and exits with the worst code.",
      "A resolution that stopped after one write stops every synchronization until the same command runs again."].freeze

    # The hooks of Claude Code (WT_PLAN.md, section 9; decisions of the user of 2026-12-18).
    HOOKS_NOTE = ["wt hooks install writes three hooks, which run 'wt hook <event>' from the PATH: SessionStart",
      "synchronizes every pair when a session starts, PreToolUse on Bash synchronizes before 'git worktree",
      "remove' and blocks it when the synchronization fails, when a linked worktree contains another",
      "worktree, or when it contains the main worktree; Stop synchronizes at the end of a turn and",
      "stops it once for each session and each new conflict of the worktree of the session (of every",
      "worktree from the main worktree); a conflict still open is then only a line for the user. It",
      "writes $CLAUDE_CONFIG_DIR/settings.json, or ~/.claude/settings.json without it; with --local",
      ".claude/settings.local.json of the main worktree, which it adds to .git/info/exclude when Git",
      "neither tracks nor ignores it. It keeps every other setting and hook, and leaves the settings",
      "file as it is when the hooks are already there; with --local it still adds that line when it",
      "is missing.",
      "",
      "Known limits: a session started in a linked worktree may not read the file of --local; nothing",
      "removes the hooks but an edit by hand; a hook that fails, for example without wt in the PATH,",
      "does not block the command, so 'git worktree remove' runs without a synchronization; Claude",
      "Code may write the same file at the same time, and one of the two changes is lost."].freeze

    # What `wt help <command>` says after the options.
    NOTES = {
      "sync" => SIMULATION_NOTE, "status" => SIMULATION_NOTE, "attach" => ATTACH_NOTE, "remove" => REMOVE_NOTE, "list" => LIST_NOTE, "log" => LOG_NOTE,
      "compact" => COMPACT_NOTE, "prune" => PRUNE_NOTE, "config" => CONFIG_NOTE, "tracked" => TRACKED_NOTE, "track" => TRACK_NOTE,
      "untrack" => UNTRACK_NOTE, "conflicts" => CONFLICTS_NOTE, "diff" => DIFF_NOTE, "resolve" => RESOLVE_NOTE,
      "hooks" => HOOKS_NOTE
    }.freeze

    MAIN_USAGE = "wt <command> [options]"

    def self.run(argv, stdout: $stdout, stderr: $stderr)
      new(Output.new(stdout:, stderr:)).run(argv)
    end

    def initialize(output)
      @output = output
    end

    def run(argv)
      # Unison runs the merge helper with a path, which no option parser may read (WT_PLAN.md, section 5).
      return MergeHelper.new(output: @output).run(argv.drop(1)) if argv.first == "merge-helper"

      # OptionParser matches arguments with UTF-8 regexps and raises ArgumentError on invalid bytes.
      # Binary strings keep the bytes, which are legal in Linux file names.
      args = argv.map { it.valid_encoding? ? it : it.b }
      options = {}
      parser(nil, options).order!(args)
      return show(main_help) if options[:help]
      raise UsageError, "missing command" if args.empty?

      @command = find_command(args.shift)
      command_parser = parser(@command, options)
      command_parser.parse!(args)
      return show(command_parser.help) if options[:help]

      send(:"run_#{@command.name}", args, options)
    rescue OptionParser::ParseError => e
      report(UsageError.new(e.message))
    rescue Error => e
      report(e)
    rescue Interrupt
      # One line instead of a Ruby backtrace. The ensure blocks of the command have already run.
      report(InterruptedError.new("interrupted"))
    end

    private

    def run_help(args, _options)
      raise UsageError, "too many arguments" if args.size > 1
      return show(main_help) if args.empty?

      show(parser(find_command(args.first)).help)
    end

    def run_init(args, _options)
      no_arguments!(args)
      result = Init.new.run
      @output.text("#{result.created ? "Initialized wt in" : "wt is already initialized in"} #{result.state_dir}")
      @output.text("Shared paths: #{result.paths.join(", ")}")
      SharedPaths.removed_line(result.exclude_file, result.removed)&.then { @output.text(it) }
      hook_lines(result.hook).each { @output.text(it) }
      EXIT_OK
    end

    def run_config(args, _options)
      raise UsageError, "missing subcommand: show, edit or validate" if args.empty?
      raise UsageError, "unknown subcommand '#{args.first}'" unless %w[show edit validate].include?(args.first)
      raise UsageError, "unexpected argument '#{args[1]}'" if args.size > 1

      return show_lines(ConfigEdit.new { @output.text(it) }.run) if args.first == "edit"

      show_lines(ConfigReport.public_send(args.first))
    end

    def run_tracked(args, _options)
      no_arguments!(args)
      show_lines(ConfigReport.tracked)
    end

    def run_track(args, _options) = change_paths(Track, args)

    def run_untrack(args, _options) = change_paths(Untrack, args)

    def change_paths(command, args)
      raise UsageError, "missing <path>" if args.empty?
      raise UsageError, "unexpected argument '#{args[1]}'" if args.size > 1

      show_lines(command.new(args.first).run)
    end

    def show_lines(lines)
      lines.each { @output.text(it) }
      EXIT_OK
    end

    # A hook that wt does not own, or the folder of core.hooksPath, gets the line by hand (decisions
    # of the user of 2026-12-13).
    def hook_lines(hook)
      case hook.state
      when :installed then return ["Installed the post-checkout hook: #{hook.file}"]
      when :present then return ["The post-checkout hook runs wt: #{hook.file}"]
      end
      why = (hook.state == :hooks_path) ? "core.hooksPath is set: wt did not write a hook." : "#{hook.file} is not the hook of wt: wt left it as it is."
      ["#{why} To attach new worktrees, #{hook.action}", ("  #{hook.line}" if hook.line)].compact
    end

    def run_doctor(args, options)
      no_arguments!(args)
      checks = Doctor.new.run
      failed = checks.any?(&:failed?)
      if options[:json]
        @output.json(ok: !failed, checks: checks.map(&:to_h))
      else
        checks.each { @output.text("#{it.status.ljust(8)} #{it.name}: #{it.message}") }
      end
      failed ? EXIT_ERROR : EXIT_OK
    end

    def run_sync(args, options)
      no_arguments!(args)
      print_report(SyncReport, options) do
        Sync.new(all: options.fetch(:all, false), dry_run: options.fetch(:dry_run, false)).run
      end
    end

    def run_status(args, options)
      no_arguments!(args)
      print_report(StatusReport, options) { Status.new(worktree: options[:worktree]).run }
    end

    def run_attach(args, options)
      raise UsageError, "unexpected argument '#{args[1]}'" if args.size > 1

      print_report(SyncReport, options) { Sync.new(attach: true, worktree: args.first).run }
    end

    def run_remove(args, options)
      raise UsageError, "missing <path>" if args.empty?
      raise UsageError, "unexpected argument '#{args[1]}'" if args.size > 1

      print_report(RemoveReport, options) { Remove.new(args.first).run }
    end

    def run_conflicts(args, options)
      no_arguments!(args)
      raise UsageError, "--all and --worktree cannot be used together" if options[:all] && options[:worktree]

      print_report(ConflictsReport, options) { Conflicts.new(all: options.fetch(:all, false), worktree: options[:worktree]).run }
    end

    def run_diff(args, options)
      raise UsageError, "missing <file>" if args.empty?
      raise UsageError, "unexpected argument '#{args[1]}'" if args.size > 1

      print_report(DiffReport, options) { Diff.new(args.first, worktree: options[:worktree]).run }
    end

    # The actions exclude each other: wt resolve is never interactive (criterion 13).
    def run_resolve(args, options)
      raise UsageError, "missing <file>" if args.empty?
      raise UsageError, "unexpected argument '#{args[1]}'" if args.size > 1

      actions = options.fetch(:actions, [])
      raise UsageError, "#{actions.map { "--#{it}" }.join(" and ")} cannot be used together" if actions.size > 1

      print_report(ResolveReport, options) do |deliver|
        Resolve.new(args.first, worktree: options[:worktree], action: actions.first, merged: options[:merged], deliver:).run
      end
    end

    def run_list(args, options)
      no_arguments!(args)
      print_report(ListReport, options) { List.new.run }
    end

    def run_log(args, options)
      raise UsageError, "unexpected argument '#{args[1]}'" if args.size > 1

      print_report(LogReport, options) { Log.new(args.first).run }
    end

    def run_compact(args, options)
      no_arguments!(args)
      print_report(CompactReport, options) { Compact.new(clear: options.fetch(:clear, false)).run }
    end

    def run_prune(args, options)
      no_arguments!(args)
      print_report(PruneReport, options) { Prune.new(dry_run: options.fetch(:dry_run, false)).run }
    end

    def run_hooks(args, options)
      raise UsageError, "missing subcommand 'install'" if args.empty?
      raise UsageError, "unknown subcommand '#{args.first}'" unless args.first == "install"
      raise UsageError, "unexpected argument '#{args[1]}'" if args.size > 1

      result = ClaudeSettings.install(local: options.fetch(:local, false))
      @output.text(result.written ? "Wrote #{result.file}" : "#{result.file} already runs the hooks of wt: nothing to write")
      result.hooks.each { |event, state| @output.text("  #{event}: #{(state == :added) ? "added" : "already present"}") }
      case result.exclude
      when :added then @output.text("Added #{ClaudeSettings::LOCAL_PATTERN} to #{result.exclude_file}: git status does not show it")
      when :tracked then @output.text("Git tracks #{result.file}: git status shows its changes")
      end
      EXIT_OK
    end

    # Prints the report that the block returns with +format+ (SyncReport, StatusReport), as lines or
    # as JSON, and returns its exit code. The block may print its report earlier with the function that
    # it receives (wt resolve --manual); an error after that goes to stderr alone: stdout holds one document.
    def print_report(format, options)
      delivered = nil
      report = begin
        yield(lambda do |early|
          emit(format, early, options)
          delivered = early
        end)
      rescue Error => e
        raise unless options[:json] && !delivered

        # A hook that asked for JSON reads stdout: an error before the report is a document too.
        @output.json(ok: false, code: e.exit_code, message: e.message)
        return e.exit_code
      end
      emit(format, report, options) unless report.equal?(delivered)
      report.code
    end

    def emit(format, report, options)
      if options[:json]
        @output.json(format.json(report))
      else
        format.lines(report, quiet: options[:quiet]).each { @output.text(it) }
        @output.error(report.message) if report.message
      end
    end

    def run_version(args, options)
      no_arguments!(args)
      if options[:json]
        @output.json(version: VERSION)
      else
        @output.text("wt #{VERSION}")
      end
      EXIT_OK
    end

    def parser(command, options = {})
      OptionParser.new do |p|
        p.banner = "Usage: #{usage(command)}"
        p.require_exact = true
        if command
          p.separator ""
          p.separator "#{command.summary}."
          p.separator ""
          p.separator "Options:"
        end
        if command&.name == "sync"
          p.on("--all", "Synchronize every worktree, until they converge") { options[:all] = true }
          p.on("--dry-run", "Show the pending changes without changing any file") { options[:dry_run] = true }
        end
        p.on("--all", "List the conflicts of every pair") { options[:all] = true } if command&.name == "conflicts"
        p.on("--worktree PATH", "Show only the pair of this linked worktree") { options[:worktree] = it } if %w[status conflicts].include?(command&.name)
        p.on("--worktree PATH", "Show the conflict of the pair of this linked worktree") { options[:worktree] = it } if command&.name == "diff"
        if command&.name == "resolve"
          p.on("--worktree PATH", "Resolve the conflict of the pair of this linked worktree") { options[:worktree] = it }
          action = ->(name) { (options[:actions] ||= []) << name }
          p.on("--manual", "Write working copies of the versions and mark them as analyzed") { action.call(:manual) }
          p.on("--apply MERGED_FILE", "Write the merged file in both replicas") do
            action.call(:apply)
            options[:merged] = it
          end
          p.on("--root", "Write the version of the main worktree in both replicas") { action.call(:root) }
          p.on("--local", "Write the version of the linked worktree in both replicas") { action.call(:local) }
        end
        if %w[sync status remove].include?(command&.name)
          p.on("--quiet", "Show only conflicts and errors") { options[:quiet] = true }
        end
        p.on("--dry-run", "Show what wt prune would delete, and delete nothing") { options[:dry_run] = true } if command&.name == "prune"
        p.on("--clear", "Delete every saved version") { options[:clear] = true } if command&.name == "compact"
        p.on("--local", "Write .claude/settings.local.json of the main worktree") { options[:local] = true } if command&.name == "hooks"
        p.on("--json", JSON_HELP[command.name]) { options[:json] = true } if JSON_HELP.key?(command&.name)
        p.on("-h", "--help", "Show this help") { options[:help] = true }
        ["", *NOTES[command.name]].each { p.separator(it) } if NOTES.key?(command&.name)
        # OptionParser adds its own --help, --version and completion switches, which call exit.
        p.base.long.clear
      end
    end

    def find_command(name)
      COMMANDS.fetch(name) { raise UsageError, "unknown command '#{name}'" }
    end

    def no_arguments!(args)
      raise UsageError, "unexpected argument '#{args.first}'" unless args.empty?
    end

    def main_help
      entries = COMMANDS.each_value.map { [it.synopsis, it.summary] }
      width = entries.map { |synopsis, _| synopsis.length }.max
      lines = entries.map { |synopsis, summary| "  #{synopsis.ljust(width)}  #{summary}" }
      ["Usage: #{MAIN_USAGE}", "", "Commands:", *lines, "",
        "Run 'wt help <command>' for more information on a command."].join("\n")
    end

    def usage(command)
      command ? "wt #{command.synopsis}" : MAIN_USAGE
    end

    def show(text)
      @output.text(text)
      EXIT_OK
    end

    def report(error)
      details = []
      details << "Usage: #{usage(@command)}" << "Run 'wt help' for more information." if error.is_a?(UsageError)
      begin
        @output.error(error.message, *details)
      rescue IOError, SystemCallError
        # stderr is not writable: the exit code is the only report left.
      end
      error.exit_code
    end
  end
end
