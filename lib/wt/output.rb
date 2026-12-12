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
      @stdout.puts(message)
    end

    def json(data)
      @stdout.puts(JSON.generate(data))
    end

    def error(message, *details)
      @stderr.puts("wt: #{message}", *details)
    end
  end
end
