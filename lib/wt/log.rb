# frozen_string_literal: true

module Wt
  # `wt log` (WT_PLAN.md, section 3): the history of the synchronizations of every pair, also from a
  # linked worktree: a file may change there for a merge of another pair (decision of the user of
  # 2026-12-22). Like `wt list` it only reads: no lock, no Unison, no write. It exits with 0 whatever the
  # entries say, and with 20 when the history, or one of its lines, cannot be read.
  #
  # `wt log <file>` shows the saved versions of a shared file instead (Versions, ICH-809).
  class Log
    Report = Data.define(:main, :entries, :errors, :code, :message)
    FileReport = Data.define(:main, :file, :versions, :code, :message)

    # +file+ is the path as `wt sync` prints it, relative to the root of the replicas, or a directory.
    def initialize(file = nil)
      return unless file

      @file = Config.normalize(file)
      return unless @file.start_with?("/") || @file.split("/").intersect?(%w[. ..])

      raise UsageError, "<file> must be a path relative to the root of the worktree: '#{ConflictRegistry.text(file)}'"
    end

    def run
      # Portable.pwd raises when the current directory was removed.
      repository = Repository.discover(Portable.pwd)
      raise Error, Sync::NOT_INITIALIZED unless File.file?(repository.config_path)

      if @file
        return FileReport.new(main: repository.main_worktree, file: @file, versions: Versions.new(repository).log(@file),
          code: EXIT_OK, message: nil)
      end

      entries, errors = History.new(repository).read
      Report.new(main: repository.main_worktree, entries:, errors:, code: errors.empty? ? EXIT_OK : EXIT_ERROR, message: errors.first)
    rescue SystemCallError => e
      raise Error, "cannot show the history: #{e.message}"
    end
  end
end
