# frozen_string_literal: true

module Wt
  # `wt list` (WT_PLAN.md, section 3): every worktree that Git lists, in the order of Git, with its
  # branch, whether it is registered and the last result of its pair; then the registered pairs
  # without a usable worktree, as `wt status` shows them. It reads only what is written (decision
  # of the user of 2026-12-13): Git, the registry, the markers and the results. It never reads the
  # shared files, never runs Unison, never takes the lock and never writes: the registry and the
  # results are replaced with a rename, so a read without the lock sees a whole file.
  class List
    # One worktree that Git lists. +kind+ is :hub, :registered, :not_registered, :prunable,
    # :unusable or :error; +head+ the branch or the detached commit; +last+ the last result of a
    # registered pair (Pairs::Result, Pairs::InvalidResult or nil); +detail+ why a worktree is
    # unusable, or the error.
    Row = Data.define(:kind, :worktree, :head, :last, :detail)

    # +missing+ holds the Status::Missing of the pairs without a usable worktree; +results+ is false
    # when results.json cannot be read, and +errors+ then holds why. +message+ explains a code of 20.
    Report = Data.define(:main, :rows, :missing, :errors, :results, :code, :message)

    def run
      # Dir.pwd raises when the current directory was removed.
      repository = Repository.discover(Dir.pwd)
      raise Error, Sync::NOT_INITIALIZED unless File.file?(repository.config_path)

      list(repository)
    rescue SystemCallError => e
      raise Error, "cannot list the worktrees: #{e.message}"
    end

    private

    def list(repository)
      @repository = repository
      @pairs = Pairs.new(repository)
      # The registry right after Git: a worktree registered in between would look like an orphan.
      registered = @pairs.all
      orphans = @pairs.orphans.map(&:id)
      errors = []
      results = begin
        @pairs.results
      rescue Error => e
        errors << e.message
        nil
      end
      current = []
      rows = repository.worktrees.each_with_index.map do |worktree, index|
        next Row.new(kind: :hub, worktree: worktree.path, head: head(worktree), last: nil, detail: nil) if index.zero?

        row(worktree, registered, results, current)
      end
      missing = Status.gone(registered, current, orphans, results || {})
      finish(rows, missing, errors, results)
    end

    # The row of a linked worktree. +current+ collects the ids of the pairs that have their row.
    def row(worktree, registered, results, current)
      shown = {worktree: worktree.path, head: head(worktree), last: nil, detail: nil}
      return unusable(worktree, shown) unless worktree.usable?

      pair = begin
        @pairs.find(worktree.path)
      rescue Error => e
        # A worktree removed while wt reads it is not an error: it is gone (decision of the user of 2026-12-14).
        return unusable(worktree, shown) unless worktree.usable?

        # The pair stays on this row, as in `wt status`: its worktree is there, only unverifiable.
        known = registered.find { it.worktree.b == worktree.path.b }
        current << known.id if known
        return Row.new(kind: :error, **shown, detail: e.message)
      end
      return Row.new(kind: :not_registered, **shown) unless pair

      current << pair.id
      Row.new(kind: :registered, **shown, last: results&.[](pair.id))
    end

    # Git calls prunable a worktree without its .git file or its directory, unless it is locked.
    def unusable(worktree, shown)
      return Row.new(kind: :prunable, **shown) if worktree.prunable

      problem = File.directory?(worktree.path) ? "no .git file" : "directory missing"
      Row.new(kind: :unusable, **shown, detail: worktree.locked ? "locked, #{problem}" : problem)
    end

    # The branch without refs/heads/, or the first 7 characters of a detached commit. Git gives
    # neither for a HEAD that it cannot read.
    def head(worktree)
      if worktree.branch then worktree.branch.delete_prefix("refs/heads/")
      elsif worktree.detached then "detached #{worktree.head[0, 7]}"
      else "unknown HEAD"
      end
    end

    # 20 when a part could not be read: results.json, the result of a listed pair, a marker. A
    # conflict or an error of a last result is what the list shows, not an error of `wt list`.
    def finish(rows, missing, errors, results)
      invalid = rows.filter_map { it.last.message if it.last.is_a?(Pairs::InvalidResult) }
      failed = errors + invalid + rows.select { it.kind == :error }.map(&:detail)
      Report.new(main: @repository.main_worktree, rows:, missing:, errors:, results: !results.nil?,
        code: failed.empty? ? EXIT_OK : EXIT_ERROR, message: failed.first)
    end
  end
end
