# frozen_string_literal: true

require "open3"

module Wt
  # Runs external programs with structured arguments, never through a shell.
  class Runner
    # status is the exit status, or nil when a signal killed the process.
    Result = Data.define(:stdout, :stderr, :status) do
      def success? = status == 0
    end

    def run(*command, chdir: nil, env: {})
      program, *arguments = command
      options = chdir ? { chdir: } : {}
      # A lone string would be split into words, or handed to a shell: the [program, argv0] form never is.
      stdout, stderr, status = Open3.capture3(env, [program, program], *arguments, **options)
      Result.new(stdout:, stderr:, status: status.exitstatus)
    rescue Errno::ENOENT
      # A missing program and a missing directory raise the same error.
      raise Error, "#{chdir}: no such directory" if chdir && !File.directory?(chdir)

      raise Error, "#{program}: command not found"
    rescue SystemCallError => e
      raise Error, "cannot run #{program}: #{e.message}"
    end
  end
end
