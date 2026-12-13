# frozen_string_literal: true

require "json"
require "shellwords"

module Wt
  # Writes results to stdout, as text or as JSON, and errors to stderr.
  class Output
    # The command that attaches +worktree+, written so that a shell reads the path back. A UTF-8 name
    # is escaped by characters: by bytes, "è" would become two escaped bytes that are not valid
    # UTF-8. Only a name that is not valid UTF-8 is escaped by bytes.
    def self.attach_command(worktree)
      escaped = worktree.valid_encoding? ? Shellwords.escape(worktree) : Shellwords.escape(worktree.b).force_encoding(Encoding::UTF_8)
      "wt attach #{escaped}"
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
