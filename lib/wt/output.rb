# frozen_string_literal: true

require "json"

module Wt
  # Writes results to stdout, as text or as JSON, and errors to stderr.
  class Output
    def initialize(stdout: $stdout, stderr: $stderr)
      @stdout = stdout
      @stderr = stderr
    end

    def text(message)
      write_stdout(message)
    end

    def json(data)
      write_stdout(JSON.generate(data))
    end

    def error(message, *details)
      @stderr.puts("wt: #{message}", *details)
    end

    private

    # Ruby ignores write errors when it flushes stdout at exit: flushing here turns them into exit code 20.
    def write_stdout(line)
      @stdout.puts(line)
      @stdout.flush
    rescue IOError, SystemCallError => e
      raise Error, "cannot write to stdout: #{e.message}"
    end
  end
end
