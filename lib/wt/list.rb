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
      # Portable.pwd raises when the current directory was removed.
      repository = Repository.discover(Portable.pwd)
      raise Error, Sync::NOT_INITIALIZED unless File.file?(repository.config_path)

      list(repository)
    rescue SystemCallError => e
      raise Error, "cannot list the worktrees: #{e.message}"
    end

    private

    # One read of the registry for every row. A marker that names an id the read does not hold
    # means that a registration ran in between (finding #2 of the review of PR #8): the list is read
    # once more, so that it shows one registry.
    def list(repository, again: true)
      @repository = repository
      @pairs = Pairs.new(repository)
      @newer = false
      # The registry right after Git: a worktree registered in between would look like an orphan.
      registered = @pairs.all
      orphans = @pairs.orphans(registered).map(&:id)
      errors = []
      results = begin
        @pairs.results
      rescue Error => e
        errors << e.message
        nil
      end
      current = []
      hub = repository.worktrees.first
      rows = [Row.new(kind: :hub, worktree: hub.path, head: head(hub), last: nil, detail: nil),
        *repository.linked_worktrees.map { row(it, registered, results, current) }]
      return list(repository, again: false) if @newer && again

      missing = Status.gone(registered, current, orphans, results || {})
      finish(rows, missing, errors, results)
    end

    # The row of a linked worktree. +current+ collects the ids of the pairs that have their row.
    def row(worktree, registered, results, current)
      shown = {worktree: worktree.path, head: head(worktree), last: nil, detail: nil}
      return unusable(worktree, shown) unless worktree.usable?

      known = registered.find { it.worktree.b == worktree.path.b }
      # Without an entry for its path the worktree has no pair in this read, whatever its marker says.
      return Row.new(kind: :not_registered, **shown) unless known

      id = begin
        @pairs.marker_id(worktree.path)
      rescue Error => e
        # A worktree removed while wt reads it is not an error: it is gone (decision of the user of 2026-12-14).
        return unusable(worktree, shown) unless worktree.usable?

        # The pair stays on this row, as in `wt status`: its worktree is there, only unverifiable.
        current << known.id
        return Row.new(kind: :error, **shown, detail: e.message)
      end
      # No marker: a worktree without a pair, or one whose marker went with it (finding #3).
      return unusable(worktree, shown) if id.nil? && !worktree.usable?

      @newer ||= !id.nil? && registered.none? { it.id == id }
      return Row.new(kind: :not_registered, **shown) unless known.id == id

      current << known.id
      Row.new(kind: :registered, **shown, last: results&.[](known.id))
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
