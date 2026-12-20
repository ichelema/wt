# frozen_string_literal: true

require "json"
require_relative "errors"

module Wt
  # `wt hook <event>`: the hooks of Claude Code of the v1, which Claude Code runs with the JSON of the
  # hook on stdin (WT_PLAN.md, section 9). SessionStart synchronizes every pair and tells the model what
  # went wrong; PreToolUse on Bash synchronizes before `git worktree remove` and blocks it when the
  # synchronization fails, because Git deletes the ignored shared files (section 14, E40); Stop
  # synchronizes at the end of a turn and stops it once for each session and each new conflict of
  # its scope (StopHook).
  #
  # PreToolUse runs for every Bash command: exe/wt loads this file alone, and the rest of wt only for
  # a removal that it recognized, for SessionStart and for Stop (decision of the user of 2026-12-18).
  module ClaudeHook
    EVENTS = %w[session-start pre-tool-use stop].freeze

    # Claude Code blocks the tool call when a PreToolUse hook exits with 2 and shows its stderr to the
    # model; any other status lets the call run.
    EXIT_BLOCK = 2

    # Git, then later `worktree remove`, in a text without quotes and line continuations: also through
    # `git -C <dir>`, inside a chain, `bash -c` or a loop. A text that only quotes the command matches
    # too, and an alias does not (decisions of the user of 2026-12-18).
    REMOVAL = /\bgit\b.*?\bworktree\s+remove\b/m

    # Claude Code cuts the output of a hook after 10,000 characters: the lines of the report stop
    # before, after the heading and the next step.
    REPORT_LIMIT = 8000

    # A longer line, such as the paths of a worktree to attach, is cut: whole, it would leave out
    # every line after it, and with them the command of its entry.
    LINE_LIMIT = 2000
    ACTION = "  action: "

    NEXT = {
      EXIT_CONFLICT => "run the 'action:' command of each line below ('wt resolve ... --manual' for a conflict, " \
                       "'wt attach' for a worktree to attach); 'wt conflicts' lists the open conflicts. " \
                       "Ask the user when the resolution is unclear.",
      EXIT_NOT_CONVERGED => "another wt command holds the lock, or a replica changed during the synchronization: " \
                            "run the command again.",
      EXIT_ERROR => "fix the errors below. A pair that needs recovery: run the 'wt attach' command that its line names. " \
                    "A shared path that Git tracks in a worktree: remove it from the index of that worktree, or ask " \
                    "the user to remove that worktree in a terminal.",
      EXIT_INTERRUPTED => "the synchronization was interrupted: run the command again."
    }.freeze

    # The escapes of a JSON string that can hide the words of a command.
    JSON_ESCAPES = {"n" => "\n", "r" => "\r", "t" => "\t", '"' => '"', "\\" => "\\", "/" => "/"}.freeze

    # The lines of a block that a worktree inside another would be deleted with (ICH-791).
    DO_NOT = "Do not remove the worktree in another way (rm, git worktree prune, --force); ask the user if you cannot fix it."
    DELETE_ONLY = "Delete that folder only if the user asks."
    REMOVE_NOW = "To remove a worktree now, run 'wt remove <path>': this hook does not stop it, and it has its own checks. " \
                 "A command that only quotes 'git worktree remove' (a commit message, a search) is blocked too: write that " \
                 "text in another way."

    # The result of `wt sync --all` in +root+, the main worktree or the directory of the session.
    Outcome = Data.define(:code, :root, :lines)

    def self.main(args, stdin: $stdin, stdout: $stdout, stderr: $stderr, env: ENV)
      event = args.first
      problem = if event.nil? then "missing hook event"
      elsif !EVENTS.include?(event) then "unknown hook event '#{event}'"
      elsif args.size > 1 then "unexpected argument '#{args[1]}'"
      end
      if problem
        write(stderr, ["wt: #{problem}", "Usage: wt hook <#{EVENTS.join("|")}>"])
        return EXIT_USAGE
      end

      input = read(stdin)
      case event
      when "pre-tool-use" then pre_tool_use(input, stderr, env)
      when "session-start" then session_start(input, stdout, env)
      else stop(input, stdout, stderr, env)
      end
    end

    # The bytes of stdin as UTF-8 text. Without stdin there is no command to look at.
    def self.read(stdin)
      stdin.binmode.read.force_encoding(Encoding::UTF_8)
    rescue IOError, SystemCallError
      +""
    end

    def self.pre_tool_use(input, stderr, env)
      command, cwd = fields(input)
      return EXIT_OK unless command && removal?(command)

      outcome = begin
        synchronize(cwd, env)
      rescue Exception => e # rubocop:disable Lint/RescueException
        # After a removal is recognized, any status but 2 lets Git run it without a synchronization:
        # every failure blocks (decision of the user of 2026-12-18).
        write(stderr, ["wt: blocked this command: wt could not synchronize the shared files before 'git worktree remove': #{e.message}",
          "Next: run 'wt sync --all' and read its output; ask the user if you cannot fix it."])
        return EXIT_BLOCK
      end
      return EXIT_OK if outcome.nil?

      if outcome.code == EXIT_OK
        lines = nested_lines(outcome.root)
        return EXIT_OK unless lines

        write(stderr, lines)
        return EXIT_BLOCK
      end

      write(stderr, ["wt: blocked this command: 'wt sync --all' exited with #{outcome.code} in #{outcome.root}, and " \
       "'git worktree remove' would delete the shared files that are not synchronized.",
        "Next: #{next_step(outcome.code)}", DO_NOT, *outcome.lines])
      EXIT_BLOCK
    end

    # The message that blocks a removal for a worktree inside a linked worktree, or for the main
    # worktree inside one, after a synchronization that succeeded; nil when there is none. The Git
    # list is read again outside the lock (decision of the user of 2026-12-20). The main worktree is
    # not visited: its .git is a directory, which the visit does not see.
    def self.nested_lines(root)
      repository = Repository.discover(root)
      main = repository.main_worktree
      repository.linked_worktrees.select(&:usable?).each do |linked|
        outer = linked.path
        return main_lines(main, outer) if main.b.start_with?(outer.b + "/".b)

        finding = Remove.scan(repository, linked)
        return finding_lines(repository, finding) if finding
      end
      nil
    rescue Exception => e # rubocop:disable Lint/RescueException
      [bytes("wt: blocked this command: wt could not look for a worktree inside another before 'git worktree remove': ", e.message),
        "Next: run the command again; ask the user if it fails again."]
    end

    # The lines of a finding of the visit of a linked worktree.
    def self.finding_lines(repository, finding)
      outer = finding.outer
      inner = finding.inner
      case finding.type
      when :worktree then worktree_lines(repository, outer, inner)
      when :dangling
        [bytes("wt: blocked this command: wt cannot tell whether ", inner, ", inside the worktree ", outer,
          ", is a worktree of this repository: its .git points to ", finding.target, ", which ", finding.detail,
          "; 'git worktree remove' of ", outer, " would delete it with its files."),
          bytes("Next: move ", inner, " out of ", outer, ". ", DELETE_ONLY, " ", REMOVE_NOW), DO_NOT]
      else
        [bytes("wt: blocked this command: wt cannot read ", inner, " inside the worktree ", outer, ": ", finding.detail,
          "; it may hold a worktree that 'git worktree remove' of ", outer, " would delete."),
          bytes("Next: run the command again if a program was changing that folder; otherwise make it readable. ",
            DELETE_ONLY, " ", REMOVE_NOW), DO_NOT]
      end
    end

    # The lines for a worktree of this repository inside +outer+: the way out depends on whether Git
    # lists it at the path it is at now.
    def self.worktree_lines(repository, outer, inner)
      cause = bytes("wt: blocked this command: the worktree ", inner, " is inside the worktree ", outer,
        ", and 'git worktree remove' of ", outer, " would delete it with its shared files.")
      if listed_at?(repository, inner)
        [cause, bytes("Next: run 'wt remove ", inner, "' first. ", DELETE_ONLY, " ", REMOVE_NOW), DO_NOT]
      else
        [bytes(cause, " Git lists it at another path."),
          bytes("Next: run 'git worktree repair ", inner, "', then 'wt attach ", inner, "' and 'wt remove ", inner,
            "'. ", DELETE_ONLY, " ", REMOVE_NOW), DO_NOT]
      end
    end

    def self.main_lines(main, outer)
      [bytes("wt: blocked this command: the main worktree ", main, " is inside the worktree ", outer,
        ", and 'git worktree remove' of ", outer, " would delete the whole repository."),
        bytes("Next: move the main worktree out of ", outer, ", then run 'git worktree repair'. ", REMOVE_NOW), DO_NOT]
    end

    # Whether Git lists a worktree at +inner+, compared as bytes, also through Repository.real_path.
    def self.listed_at?(repository, inner)
      paths = repository.worktrees.map { it.path.b }
      paths.include?(inner.b) || paths.include?(Repository.real_path(inner).b)
    end

    # Bytes, as a path that is not UTF-8 cannot join UTF-8 text.
    def self.bytes(*parts) = parts.map(&:b).join

    # SessionStart never blocks: the model reads stdout, and only a failure writes there (decision of
    # the user of 2026-12-18).
    def self.session_start(input, stdout, env)
      outcome = synchronize(fields(input).last, env)
      return EXIT_OK if outcome.nil? || outcome.code == EXIT_OK

      write(stdout, ["wt: 'wt sync --all' exited with #{outcome.code} in #{outcome.root} at the start of the session.",
        "Next: #{next_step(outcome.code)}", *outcome.lines])
      EXIT_OK
    rescue Exception => e # rubocop:disable Lint/RescueException
      write(stdout, ["wt: the session-start hook could not synchronize the shared files: #{e.message}",
        "Next: run 'wt sync --all' and read its output."])
      EXIT_OK
    end

    # Stop stops the end of the turn once for each session and each new entry of its scope, and
    # tells the user, never the model, what stays open (decisions of the user of 2026-12-18 and
    # 2026-12-19). Only one place exits with 2, after the registry of the hook kept the entries:
    # any other exit would let a failure stop every turn (readings approved with the plan of
    # ICH-779, R8). Without a directory, a repository or wt init there is nothing to say.
    def self.stop(input, stdout, stderr, env)
      session, cwd = stop_fields(input)
      dir = session_dir(cwd, env)
      return EXIT_OK unless dir

      require_relative "../wt"
      return EXIT_OK unless common_dir(dir)

      result = StopHook.new(dir:, session:).run
      if result.fresh.any? && result.unsent.nil?
        write(stderr, ["wt: the shared files have #{result.fresh.size} open #{plural(result.fresh.size, "entry", "entries")} " \
                       "that this session was not told about ('wt sync --all' exited with #{result.code} in #{result.main}).",
          "Next: #{next_step(EXIT_CONFLICT)} wt stops the turn once for each of them.",
          *limit(result.fresh.flat_map(&:lines), more: commands(result.fresh))])
        return EXIT_BLOCK
      end

      remind(stdout, reminder(result))
      EXIT_OK
    rescue Interrupt
      EXIT_OK
    rescue Error => e
      # The lock held by another wt is routine; any other failure is for the user (decision of the
      # user of 2026-12-19).
      remind(stdout, ["wt: 'wt sync --all' exited with #{e.exit_code} at the end of the turn: #{e.message}; run 'wt status'."]) if e.exit_code == EXIT_ERROR
      EXIT_OK
    rescue Exception => e # rubocop:disable Lint/RescueException
      remind(stdout, ["wt: the Stop hook could not synchronize the shared files: #{e.message}; run 'wt sync --all'."])
      EXIT_OK
    end

    # The reminder for the user: what the session was told and is still open, what it could not be
    # told, and a synchronization that failed.
    def self.reminder(result)
      parts = []
      told = result.known + (result.unsent ? result.fresh : [])
      if told.any?
        names = told.first(3).map(&:name).join(", ")
        names += " and #{told.size - 3} more" if told.size > 3
        parts << "wt: #{told.size} open #{plural(told.size, "entry", "entries")} in the shared files: #{names}; run #{commands(told)}."
      end
      parts << "wt could not tell the model: #{result.unsent}." if result.unsent
      if result.code == EXIT_ERROR
        parts << "wt: 'wt sync --all' exited with 20 at the end of the turn: #{result.message}; run 'wt status'."
      end
      parts
    end

    # One line of JSON on stdout: Claude Code shows systemMessage to the user, and the model never
    # reads it (section 14, E49). JSON text is UTF-8: other bytes of a name become U+FFFD.
    def self.remind(stdout, parts)
      return if parts.empty?

      text = parts.join(" ").dup.force_encoding(Encoding::UTF_8).scrub
      write(stdout, [JSON.generate("systemMessage" => text)])
    end

    def self.plural(count, one, many) = (count == 1) ? one : many

    # The commands that list +items+, quoted.
    def self.commands(items) = items.map(&:command).uniq.map { "'#{it}'" }.join(" and ")

    # [session_id, cwd] of the input of Stop, nil when missing. Without a session_id the hook never
    # stops the turn (R13).
    def self.stop_fields(input)
      data = JSON.parse(input)
      return [nil, nil] unless data.is_a?(Hash)

      session, cwd = data.values_at("session_id", "cwd")
      [(session if session.is_a?(String) && !session.empty?), (cwd if cwd.is_a?(String))]
    rescue JSON::ParserError, EncodingError
      [nil, nil]
    end

    # [command, cwd] of the input of a hook, nil when missing. A valid JSON without tool_input.command
    # is another tool. Text that is not JSON gets the recognition as a whole, with the escapes of JSON
    # decoded, and no cwd (decision of the user of 2026-12-18).
    def self.fields(input)
      data = JSON.parse(input)
      return [nil, nil] unless data.is_a?(Hash)

      tool_input = data["tool_input"]
      command = tool_input["command"] if tool_input.is_a?(Hash)
      cwd = data["cwd"]
      [(command if command.is_a?(String)), (cwd if cwd.is_a?(String))]
    rescue JSON::ParserError
      [input.scrub.gsub(/\\(["\\\/nrt])/) { JSON_ESCAPES.fetch(Regexp.last_match(1)) }, nil]
    end

    # Quotes and line continuations do not stop the shell from running the command: they go first.
    def self.removal?(text) = REMOVAL.match?(text.scrub.gsub(/\\\r?\n/, "").delete(%("')))

    # The directory of the session: the cwd that Claude Code passes, which follows its cd; then the
    # directory where the session started; then the one of this process (decision of the user of
    # 2026-12-18). A name that is not UTF-8 cannot travel in JSON: its cwd names no directory.
    def self.session_dir(cwd, env)
      current = begin
        Dir.pwd
      rescue SystemCallError
        nil
      end
      [cwd, env["CLAUDE_PROJECT_DIR"], current].find { it && !it.empty? && File.directory?(it) }
    end

    # Runs `wt sync --all` from the directory of the session. nil when the directory is not in a Git
    # repository or wt is not initialized there: the hook has nothing to protect. A failure before the
    # synchronization raises: the callers report it as such.
    def self.synchronize(cwd, env)
      dir = session_dir(cwd, env)
      raise Error, "cannot find the directory of the session" unless dir

      require_relative "../wt"
      common = common_dir(dir)
      return unless common

      # Without a report the root is the main worktree that holds the Git directory as .git, not the
      # directory of the session.
      root = File.dirname(common)
      report = begin
        Sync.new(all: true, dir:).run
      rescue Error => e
        return Outcome.new(code: e.exit_code, root:, lines: [e.message])
      rescue Interrupt
        return Outcome.new(code: EXIT_INTERRUPTED, root:, lines: ["interrupted"])
      end
      lines = SyncReport.lines(report, quiet: true)
      lines << report.message if report.message
      Outcome.new(code: report.code, root: report.main, lines: limit(lines))
    end

    # The common Git directory of +dir+ when wt is initialized there, the same answer as Sync.locked
    # (a Git repository with config.yml); otherwise nil. A git that cannot run raises.
    def self.common_dir(dir)
      result = Runner.new.run("git", "rev-parse", "--path-format=absolute", "--git-common-dir", chdir: dir)
      common = result.stdout.delete_suffix("\n")
      common if result.success? && File.file?(File.join(common, "unison", "config.yml"))
    end

    # +line+ as a report shows it: cut after LINE_LIMIT bytes, but for an action line, a command to
    # run that a cut would break. StopHook counts the lines with it.
    def self.cut(line) = (line.bytesize > LINE_LIMIT && !line.start_with?(ACTION)) ? "#{line.byteslice(0, LINE_LIMIT)}... (#{line.bytesize - LINE_LIMIT} more bytes)" : line

    def self.limit(lines, more: "'wt status'")
      lines = lines.map { cut(it) }
      size = 0
      kept = lines.take_while { (size += it.bytesize + 1) <= REPORT_LIMIT }
      (kept.size == lines.size) ? kept : [*kept, "... #{lines.size - kept.size} more lines: run #{more}"]
    end

    def self.next_step(code) = NEXT.fetch(code, "run 'wt sync --all' and read its output.")

    # Bytes, one line at a time: a path that is not UTF-8 cannot join UTF-8 text. A closed pipe leaves
    # the exit status as the only answer.
    def self.write(io, lines)
      lines.each { io.write(it.b, "\n") }
      io.flush
    rescue IOError, SystemCallError
      nil
    end

    private_class_method :read, :pre_tool_use, :session_start, :stop, :reminder, :remind, :plural, :commands, :stop_fields, :fields, :session_dir, :synchronize, :common_dir,
      :limit, :next_step, :write, :nested_lines, :finding_lines, :worktree_lines, :main_lines, :listed_at?, :bytes
  end
end
