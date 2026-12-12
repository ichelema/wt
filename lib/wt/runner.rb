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

    def run(*command, chdir: nil, env: {})
      program, *arguments = command
      options = chdir ? { chdir: } : {}
      # A lone string would be split into words, or handed to a shell: the [program, argv0] form never is.
      stdout, stderr, status = Open3.capture3(GIT_LOCAL_ENV.merge(env), [program, program], *arguments, **options)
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
