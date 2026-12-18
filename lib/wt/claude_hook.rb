# frozen_string_literal: true

require "json"
require_relative "errors"

module Wt
  # `wt hook <event>`: the hooks of Claude Code of the v1, which Claude Code runs with the JSON of the
  # hook on stdin (WT_PLAN.md, section 9). SessionStart synchronizes every pair and tells the model what
  # went wrong; PreToolUse on Bash synchronizes before `git worktree remove` and blocks it when the
  # synchronization fails, because Git deletes the ignored shared files (section 14, E40).
  #
  # PreToolUse runs for every Bash command: exe/wt loads this file alone, and the rest of wt only for
  # a removal that it recognized or for SessionStart (decision of the user of 2026-12-18).
  module ClaudeHook
    EVENTS = %w[session-start pre-tool-use].freeze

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
      (event == "pre-tool-use") ? pre_tool_use(input, stderr, env) : session_start(input, stdout, env)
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

      lines = begin
        outcome = synchronize(cwd, env)
        return EXIT_OK if outcome.nil? || outcome.code == EXIT_OK

        ["wt: blocked this command: 'wt sync --all' exited with #{outcome.code} in #{outcome.root}, and " \
         "'git worktree remove' would delete the shared files that are not synchronized.",
          "Next: #{next_step(outcome.code)}",
          "Do not remove the worktree in another way (rm, git worktree prune, --force); ask the user if you cannot fix it.",
          *outcome.lines]
      rescue Exception => e # rubocop:disable Lint/RescueException
        # After a removal is recognized, any status but 2 lets Git run it without a synchronization:
        # every failure blocks (decision of the user of 2026-12-18).
        ["wt: blocked this command: wt could not synchronize the shared files before 'git worktree remove': #{e.message}",
          "Next: run 'wt sync --all' and read its output; ask the user if you cannot fix it."]
      end
      write(stderr, lines)
      EXIT_BLOCK
    end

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

    def self.limit(lines)
      size = 0
      kept = lines.take_while { (size += it.bytesize + 1) <= REPORT_LIMIT }
      (kept.size == lines.size) ? kept : [*kept, "... #{lines.size - kept.size} more lines: run 'wt status'"]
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

    private_class_method :read, :pre_tool_use, :session_start, :fields, :session_dir, :synchronize, :common_dir,
      :limit, :next_step, :write
  end
end
