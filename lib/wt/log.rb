# frozen_string_literal: true

module Wt
  # `wt log` (WT_PLAN.md, section 3): the history of the synchronizations of every pair, also from a
  # linked worktree: a file may change there for a merge of another pair (decision of the user of
  # 2026-12-22). Like `wt list` it only reads: no lock, no Unison, no write. It exits with 0 whatever the
  # entries say, and with 20 when the history, or one of its lines, cannot be read.
  class Log
    Report = Data.define(:main, :entries, :errors, :code, :message)

    def run
      # Dir.pwd raises when the current directory was removed.
      repository = Repository.discover(Dir.pwd)
      raise Error, Sync::NOT_INITIALIZED unless File.file?(repository.config_path)

      entries, errors = History.new(repository).read
      Report.new(main: repository.main_worktree, entries:, errors:, code: errors.empty? ? EXIT_OK : EXIT_ERROR, message: errors.first)
    rescue SystemCallError => e
      raise Error, "cannot show the history: #{e.message}"
    end
  end
end
