# frozen_string_literal: true

module Wt
  # Interprocess lock shared by every mutating wt operation (WT_PLAN.md, section 7).
  #
  # It is not reentrant: a second acquisition waits for the first one, even in the same process.
  # Only command entry points take it; the functions they call assume it is already held.
  module Lock
    POLL_SECONDS = 0.05

    # Runs the block while holding an exclusive flock on +path+ and returns the block's value.
    # Raises NotConvergedError when the lock does not arrive within +timeout+ seconds.
    #
    # The kernel drops the lock when the file is closed or the process dies, so an error or a signal
    # needs no cleanup. Ruby opens files close-on-exec: the programs wt starts never inherit the lock.
    def self.hold(path, timeout:)
      File.open(path, File::RDWR | File::CREAT, 0o600) do |file|
        deadline = monotonic_time + timeout
        until file.flock(File::LOCK_EX | File::LOCK_NB)
          remaining = deadline - monotonic_time
          if remaining <= 0
            raise NotConvergedError, "another wt process holds the lock #{path} (waited #{timeout} seconds)"
          end

          sleep [POLL_SECONDS, remaining].min
        end
        yield
      end
    end

    def self.monotonic_time
      Process.clock_gettime(Process::CLOCK_MONOTONIC)
    end
    private_class_method :monotonic_time
  end
end
