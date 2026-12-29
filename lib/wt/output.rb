# frozen_string_literal: true

require "json"
require "shellwords"

module Wt
  # Writes results to stdout, as text or as JSON, and errors to stderr.
  class Output
    # The command that attaches +worktree+, written so that a shell reads the path back. A UTF-8 name
    # is escaped by characters: by bytes, "è" would become two escaped bytes that are not valid
    # UTF-8. Only a name that is not valid UTF-8 is escaped by bytes.
    def self.attach_command(worktree) = "wt attach #{escape(worktree)}"

    # The command `wt resolve` for the conflict at +path+ of the pair of +worktree+.
    def self.resolve_command(...) = conflict_command("resolve", ...)

    # The command +name+ for the conflict at +path+ of the pair of +worktree+, with +options+;
    # +placeholder+ (such as <merged-file>) follows them as it is. The worktree is its absolute path:
    # --worktree reads a relative one from the current directory (decision of the user of 2026-12-18).
    # A path that begins with "-" would read as an option: it comes last, after "--".
    def self.conflict_command(name, path, worktree, *options, placeholder: nil)
      words = ["--worktree", escape(worktree), *options.map { escape(it) }, *(placeholder ? [*placeholder] : [])]
      words = path.b.start_with?("-") ? [*words, "--", escape(path)] : [escape(path), *words]
      ["wt #{name}", *words].join(" ")
    end

    def self.escape(word)
      word.valid_encoding? ? Shellwords.escape(word) : Shellwords.escape(word.b).force_encoding(Encoding::UTF_8)
    end

    def initialize(stdout: $stdout, stderr: $stderr)
      @stdout = stdout
      @stderr = stderr
    end

    def text(message)
      write_stdout(message)
    end

    def json(data)
      write_stdout(JSON.generate(utf8(data)))
    end

    def error(message, *details)
      @stderr.puts("wt: #{message}", *details)
    end

    private

    # JSON text is UTF-8, and Linux file names are bytes: a name with other bytes gets U+FFFD in
    # their place. Without this JSON.generate raises, and the command ends with a backtrace.
    def utf8(value)
      case value
      when String then value.dup.force_encoding(Encoding::UTF_8).scrub
      when Array then value.map { utf8(it) }
      when Hash then value.transform_values { utf8(it) }
      else value
      end
    end

    # Ruby ignores write errors when it flushes stdout at exit: flushing here turns them into exit code 20.
    def write_stdout(line)
      @stdout.puts(line)
      @stdout.flush
    rescue IOError, SystemCallError => e
      raise Error, "cannot write to stdout: #{e.message}"
    end
  end
end
