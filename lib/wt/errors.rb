# frozen_string_literal: true

module Wt
  # Exit codes of the wt wrapper (WT_PLAN.md, section 3). They are not Unison's exit codes.
  EXIT_OK = 0
  EXIT_CONFLICT = 10
  EXIT_NOT_CONVERGED = 11
  EXIT_ERROR = 20
  EXIT_USAGE = 64
  # 128 + SIGINT: the status a shell reports for a command that Ctrl-C ended.
  EXIT_INTERRUPTED = 130

  # I/O, transfer, dependency or invalid state error.
  class Error < StandardError
    def exit_code = EXIT_ERROR
  end

  # Unresolved conflict: the user or the agent has to act.
  class ConflictError < Error
    def exit_code = EXIT_CONFLICT
  end

  # Not converged, concurrent changes or lock timeout.
  class NotConvergedError < Error
    def exit_code = EXIT_NOT_CONVERGED
  end

  # Invalid command line.
  class UsageError < Error
    def exit_code = EXIT_USAGE
  end

  # The user interrupted the command with Ctrl-C.
  class InterruptedError < Error
    def exit_code = EXIT_INTERRUPTED
  end
end
