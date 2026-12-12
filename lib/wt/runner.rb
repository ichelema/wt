# frozen_string_literal: true

require "open3"

module Wt
  # Runs external programs with structured arguments, never through a shell.
  class Runner
    # status is the exit status, or nil when a signal killed the process.
    Result = Data.define(:stdout, :stderr, :status) do
      def success? = status == 0

      # +message+ followed by the first line of stderr, which says why the program failed.
      def failure(message)
        reason = stderr.scrub.lines.first.to_s.strip
        reason.empty? ? message : "#{message} (#{reason})"
      end
    end

    # Git reads the repository, the index and the work tree from these variables before it looks at
    # the directory. A hook, an alias and `git rebase --exec` set them: every Git command of wt
    # would then read another worktree. The names are the output of `git rev-parse --local-env-vars`.
    GIT_LOCAL_ENV = %w[
      GIT_ALTERNATE_OBJECT_DIRECTORIES GIT_CONFIG GIT_CONFIG_PARAMETERS GIT_CONFIG_COUNT GIT_OBJECT_DIRECTORY
      GIT_DIR GIT_WORK_TREE GIT_IMPLICIT_WORK_TREE GIT_GRAFT_FILE GIT_INDEX_FILE GIT_NO_REPLACE_OBJECTS
      GIT_REPLACE_REF_BASE GIT_PREFIX GIT_SHALLOW_FILE GIT_COMMON_DIR
    ].to_h { [it, nil] }.freeze

    # Raised by run after a Ctrl-C, once the program has ended, with the result of the program.
    class Interrupted < Interrupt
      attr_reader :result

      def initialize(result)
        super("interrupted")
        @result = result
      end
    end

    # The Ctrl-C of a terminal reaches wt and the program together, and the program may still be
    # saving its state (Unison, section 14, E25): run waits for its end, then raises Interrupted.
    # Leaving at once would close the pipes under the threads that read them, and lose the status.
    def run(*command, chdir: nil, env: {})
      program, *arguments = command
      options = chdir ? { chdir: } : {}
      # A lone string would be split into words, or handed to a shell: the [program, argv0] form never is.
      Open3.popen3(GIT_LOCAL_ENV.merge(env), [program, program], *arguments, **options) do |stdin, stdout, stderr, process|
        stdin.close
        readers = [stdout, stderr].map { |io| Thread.new { io.read } }
        interrupted = false
        status = begin
          process.value
        rescue Interrupt
          interrupted = true
          process.value
        end
        result = Result.new(stdout: readers[0].value, stderr: readers[1].value, status: status.exitstatus)
        raise Interrupted, result if interrupted

        result
      end
    rescue Errno::ENOENT
      # A missing program and a missing directory raise the same error.
      raise Error, "#{chdir}: no such directory" if chdir && !File.directory?(chdir)

      raise Error, "#{program}: command not found"
    rescue SystemCallError => e
      raise Error, "cannot run #{program}: #{e.message}"
    end
  end
end
