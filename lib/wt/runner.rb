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

    # Runs the block with the exceptions of the signals (INT, TERM, HUP) held back, then raises the
    # first one, once: a second Ctrl-C would come out later, with a backtrace. Inside another call
    # the outer one raises.
    def self.holding_signals
      return yield if Thread.current[:wt_holding_signals]

      begin
        Thread.current[:wt_holding_signals] = true
        first = nil
        result = Thread.handle_interrupt(Object => :never) do
          yield
        ensure
          while Thread.pending_interrupt?
            begin
              Thread.handle_interrupt(Object => :immediate) { Thread.pass }
            rescue Exception => e # only the held signals are pending here
              first ||= e
            end
          end
        end
        raise first if first

        result
      ensure
        Thread.current[:wt_holding_signals] = false
      end
    end

    # The Ctrl-C of a terminal reaches wt and the program together, and the program may still be
    # saving its state (Unison, section 14, E25); the timeout of a hook may stop wt alone. run waits
    # for the end of the program, then raises the signal. Leaving at once would close the pipes
    # under the threads that read them, and lose the status. The block, when given, writes the stdin of the
    # program; its error comes out after the end of the program too, and as it is: the program ran.
    def run(*command, chdir: nil, env: {}, &input)
      program, *arguments = command
      options = chdir ? {chdir:} : {}
      result, error = self.class.holding_signals do
        # A lone string would be split into words, or handed to a shell: the [program, argv0] form never is.
        Open3.popen3(GIT_LOCAL_ENV.merge(env), [program, program], *arguments, **options) do |stdin, stdout, stderr, process|
          readers = [stdout, stderr].map { |io| Thread.new { io.read } }
          error = feed(stdin, &input)
          status = process.value
          [Result.new(stdout: readers[0].value, stderr: readers[1].value, status: status.exitstatus), error]
        end
      end
    rescue Errno::ENOENT
      # A missing program and a missing directory raise the same error.
      raise Error, "#{chdir}: no such directory" if chdir && !File.directory?(chdir)

      raise Error, "#{program}: command not found"
    rescue SystemCallError => e
      raise Error, "cannot run #{program}: #{e.message}"
    else
      raise error if error

      result
    end

    private

    # Returns the error of the block, if any. A program that stops before the end of its input closes the
    # pipe: its status and its stderr say why.
    def feed(stdin)
      yield stdin.binmode if block_given?
      nil
    rescue Errno::EPIPE
      nil
    rescue => e
      e
    ensure
      stdin.close
    end
  end
end
