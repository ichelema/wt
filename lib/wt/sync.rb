# frozen_string_literal: true

module Wt
  # `wt sync`: one pair from a linked worktree, every pair from the main worktree or with --all
  # (WT_PLAN.md, sections 3, 6, 7 and 8). Phase 3 has no merge: a conflict is found and reported.
  #
  # Everything runs under the lock, and everything is read again under it: the worktrees, the
  # configuration and the pairs. The functions below assume the lock.
  class Sync
    # The reasons of a skipped path that mean a conflict, as Unison 2.54.0 prints them (section 14,
    # E3, E30, E32 and E46): changes on both sides, delete/modify and a change of type, permissions
    # changed on both sides, a symbolic link with a different target on each side. Any other reason
    # is an error: an unknown reason is never taken as a conflict or as a success (section 3).
    CONFLICT_REASONS = ["contents changed on both sides", "conflicting updates", "properties changed on both sides",
      "symbolic links changed on both sides"].freeze

    # What the merge helper found in the replicas at its last look, as the reason of a failed path.
    MEANWHILE = {MergeRun::CHANGED => Unison::CHANGED, MergeRun::DELETED => "deleted during the merge; run 'wt sync' again"}.freeze

    # Every command that reads the state of wt says the same when there is none (also `wt list`).
    NOT_INITIALIZED = "wt is not initialized in this repository: run 'wt init'"

    # One pair after one run. +outcome+ is "ok", "pending" (simulation), "changed", "conflict" or "error".
    # +conflicts+ and +errors+ hold [path, reason]; an error of the whole pair has a nil path. The
    # outcome is "changed" when every error is a file that changed meanwhile (Unison::CHANGED).
    # +pending+ holds [path, change] with change "create", "update" or "delete". +registered+ says
    # that this run created the pair; +would_register+ that a simulation found a worktree to register.
    # +merged+ holds the paths of the clean merges, +changes+ the number of items that Unison
    # transferred, +files+ and +resolved+ the names of History::Entry, all for the history. +ran+ says
    # that Unison ran, and may have changed the replicas.
    PairReport = Data.define(:worktree, :id, :registered, :would_register, :conflicts, :errors, :pending, :merged, :changes,
      :files, :resolved, :ran) do
      def initialize(worktree:, id:, registered:, would_register:, conflicts:, errors:, pending:, merged: [], changes: 0,
        files: nil, resolved: [], ran: false)
        super
      end

      def outcome
        if errors.any? { |_, reason| reason != Unison::CHANGED } then "error"
        elsif conflicts.any? then "conflict"
        elsif errors.any? then "changed"
        elsif pending.any? then "pending"
        else "ok"
        end
      end

      # The exit code that the result of this pair alone gives (WT_PLAN.md, section 3).
      def code = {"error" => EXIT_ERROR, "conflict" => EXIT_CONFLICT, "changed" => EXIT_NOT_CONVERGED}.fetch(outcome, EXIT_OK)
    end

    # What one run of Unison found: its Unison::Result, the records of the merge helper by path, and what
    # they say of every path, as in PairReport.
    Attempt = Data.define(:result, :records, :conflicts, :errors, :pending)

    # A worktree without a pair whose shared files differ from the hub: wt leaves it alone (D14).
    # +paths+ differ in type, content or presence; +permissions+ differ only in their permissions.
    Unregistered = Data.define(:worktree, :paths, :permissions)

    # +passes+ and +converged+ are nil for one pair and for a simulation. +message+ explains a code
    # other than 0. +deleted+ holds the Pairs::Deleted of the stale pairs that the command deleted;
    # +orphans+ the pairs that a simulation found without a worktree, which the next wt sync deletes.
    # +leftovers+ holds the Leftovers::Leftover of an interrupted merge that the command moved out of
    # the replicas, or that a simulation found there. +warnings+ says what went wrong without an effect
    # on the synchronization or on its code: a history, or a version, that wt cannot write.
    Report = Data.define(:main, :all, :dry_run, :pairs, :unregistered, :skipped, :passes, :converged, :code, :message,
      :deleted, :orphans, :leftovers, :warnings) do
      def initialize(main:, all:, dry_run:, pairs:, unregistered:, skipped:, passes:, converged:, code:, message:, deleted:,
        orphans:, leftovers:, warnings: [])
        super
      end
    end

    # Runs the block under the lock with the repository and the configuration, both read again under
    # it. The same lock for `wt sync` and `wt status`: neither reads the state while the other writes it.
    # First it removes the copies that a killed simulation left, and the runs of the merge helper that
    # a killed wt left, once their helpers are gone: a helper that outlived Unison may still write
    # NEW in the hub (decision of the user of 2026-12-15). Every command under the lock does. +dir+
    # names the repository; without it, the current directory (a hook of Claude Code passes its own).
    def self.locked(dir = nil)
      # Portable.pwd raises when the current directory was removed: it is read here, where the error is reported.
      dir ||= Portable.pwd
      repository = Repository.discover(dir)
      config = load_config(repository)
      Lock.hold(repository.lock_path, timeout: config.lock_timeout_seconds) do
        repository = Repository.discover(dir, runner: repository.runner)
        config = load_config(repository)
        pairs = Pairs.new(repository)
        pairs.remove_copies
        MergeRun.settle(pairs.pairs_dir, timeout: config.lock_timeout_seconds)
        yield repository, config
      end
    end

    def self.load_config(repository)
      unless File.file?(repository.config_path)
        raise Error, NOT_INITIALIZED
      end

      Config.load(repository.config_path)
    end

    private_class_method :load_config

    # +worktree+ names the one pair to run, whatever the current directory is (`wt status --worktree`).
    # +attach+ runs `wt attach` for +worktree+, or for the worktree of the current directory.
    # +pairs+ is the Pairs of a caller that already deleted the stale pairs (`wt remove`): the report
    # holds its deletions. +dir+ names the repository, as for Sync.locked.
    def initialize(all: false, dry_run: false, worktree: nil, attach: false, pairs: nil, dir: nil)
      @all = all
      @dry_run = dry_run
      @worktree = worktree
      @attach = attach
      @given_pairs = pairs
      @dir = dir
    end

    def run
      return main_report if @attach && attach_to_main?

      Sync.locked(@dir) { |repository, config| run_locked(repository, config) }
    rescue SystemCallError => e
      raise Error, "cannot synchronize: #{e.message}"
    end

    # The work of #run, for a caller that already holds the lock. A command that writes deletes the
    # stale pairs first, whatever pair it runs (WT_PLAN.md, section 8; decision of the user of
    # 2026-12-13); a simulation only lists the orphans. A deletion or a move of a leftover done before
    # an error stays in the report, as a warning does: no later command would show it.
    def run_locked(repository, config)
      @repository = repository
      @config = config
      @leftovers = []
      @warnings = []
      @pairs = @given_pairs || Pairs.new(repository)
      interrupted = Sync.interruption(repository, @pairs)
      raise Error, interrupted if interrupted

      @pairs.delete_stale unless @given_pairs || @dry_run
      @pairs.keep_bases(config.paths) unless @dry_run
      if @attach then attach(@worktree || repository.toplevel)
      elsif @worktree then one_pair(@worktree)
      elsif @all || repository.toplevel == repository.main_worktree then all_pairs
      else one_pair(repository.toplevel)
      end
    rescue Error => e
      raise if @pairs.nil? || (@pairs.deleted.empty? && @leftovers.empty? && @warnings.empty?)

      Report.new(main:, all: @all, dry_run: @dry_run, pairs: [], unregistered: [], skipped: [], passes: nil, converged: nil,
        code: e.exit_code, message: e.message, deleted: @pairs.deleted, orphans: [], leftovers: @leftovers, warnings: @warnings)
    end

    # The message that stops every synchronization while a `wt resolve` that wrote one replica waits
    # to be run again, or nil. The hub is shared by every pair: a merge of another pair would leave it
    # in a third state, and the resolution could no longer be completed (decision of the user of
    # 2026-12-18). The journal of a pair without a usable worktree stops nothing: nothing could
    # complete it, and the hub holds one of its two versions. A registry that wt cannot read stops
    # nothing here, as before: the run reports that it cannot record its conflicts.
    def self.interruption(repository, pairs)
      registry = ConflictRegistry.new(repository)
      entries = begin
        registry.interrupted
      rescue Error
        []
      end
      return if entries.empty?

      current = Status.current_pairs(repository, pairs, pairs.all)
      entry = entries.find { current.key?(it.pair) }
      entry && Resolve.interrupted_message(repository, entry, registry.journal(entry.id))
    end

    # The checks of a synchronization of +pair+ before Unison, which `wt resolve` runs before it
    # writes the replicas: the rules of the allowlist in both replicas, and no Git repository inside
    # a shared path. Raises Error. Nothing moves: the leftovers stay for the synchronization after it.
    def check_pair(repository, config, pair)
      @repository = repository
      @config = config
      checked([main, pair.worktree], false)
      nil
    end

    # Whether the hub and +worktree+ hold the same shared files, twice in a row: [state, message],
    # with state as #compare gives it and the message of the exit code 11. For `wt remove`.
    def compare_with_hub(worktree)
      state = compare([worktree])
      message = case state
      when :changed then "a replica changed while wt compared it with the hub: #{differing}"
      when :different then "the worktree and the hub still differ: #{differing}"
      end
      [state, message]
    end

    private

    def main = @repository.main_worktree

    def paths = @config.paths

    def one_pair(worktree)
      manifests, = begin
        check([main, worktree])
      rescue Error => e
        unread_report(worktree, e.message)
        raise
      end
      target = begin
        resolve(worktree, manifests)
      rescue Pairs::RecoveryNeeded => e
        # The [ERROR] line of the worktree, as for a pair in recovery and as `wt sync --all` reports it.
        return finish(pairs: [unread_report(worktree, e.message)], unregistered: [], skipped: [])
      end
      return finish(pairs: [], unregistered: [target], skipped: []) if target.is_a?(Unregistered)

      report = target.is_a?(PairReport) ? target : sync_pair(*target.first(2))
      finish(pairs: [report], unregistered: [], skipped: [])
    end

    # The main worktree has no pair: `wt attach` there takes no lock and writes nothing, also where
    # wt init never ran. Portable.pwd raises when the current directory was removed.
    def attach_to_main?
      @repository = Repository.discover(Portable.pwd)
      target = @worktree || @repository.toplevel
      File.realpath(target.b).b == main.b
    rescue SystemCallError
      # A path that does not exist is not the main worktree: the check under the lock reports it.
      false
    end

    def main_report
      Report.new(main:, all: false, dry_run: false, pairs: [], unregistered: [], skipped: [], passes: nil,
        converged: nil, code: EXIT_OK, message: "the main worktree has no pair: nothing to attach", deleted: [], orphans: [],
        leftovers: [])
    end

    # `wt attach` (WT_PLAN.md, sections 3, 7 and 8): the explicit registration, without the check of
    # D14. A pair whose archives are the ones its last run left is kept and synchronized; any other
    # instance gets a new generation, whose first run is a union: nothing is deleted, a file on one
    # side only is copied, a file that differs stays as it is and is a conflict. The generation it
    # replaces, in recovery or not, is deleted at once (Pairs#register; decision of the user of
    # 2026-12-13): no generation reads the archives of another.
    def attach(argument)
      worktree = @pairs.linked_worktree(argument)
      begin
        check([main, worktree])
      rescue Error => e
        unread_report(worktree, e.message)
        raise
      end
      pair = @pairs.find(worktree)
      verified = begin
        pair && @pairs.verified?(pair)
      rescue Error => e
        # A state directory that wt may not read: an error of the pair, recorded as wt sync does.
        return finish(pairs: [unread_report(worktree, e.message)], unregistered: [], skipped: [])
      end
      report = verified ? sync_pair(pair, false) : sync_pair(@pairs.register(worktree), true)
      finish(pairs: [report], unregistered: [], skipped: [])
    end

    # Section 6: passes over every pair, in series, until the replicas hold the same files and stay
    # so while wt compares them, or until max_passes. A conflict or an error ends the pass in course
    # and stops the passes: the transfers already done stay. A simulation makes one pass.
    def all_pairs
      usable, unusable = @repository.linked_worktrees.partition(&:usable?)
      worktrees = usable.map(&:path)
      manifests, unreadable = begin
        check([main, *worktrees], isolate: true)
      rescue Error => e
        # No pair ran: the refusal is the last result of every pair (decision of the user of 2026-12-13).
        worktrees.each { unread_report(it, e.message) }
        raise
      end
      # A worktree that wt cannot read, or whose pair it cannot verify (an unreadable marker), is an
      # error of its pair alone: the other pairs run.
      resolved = worktrees.map do |worktree|
        next unread_report(worktree, unreadable[worktree]) if unreadable.key?(worktree)

        begin
          resolve(worktree, manifests)
        rescue Error => e
          unread_report(worktree, e.message)
        end
      end
      unregistered, resolved = resolved.partition { it.is_a?(Unregistered) }
      targets = resolved.grep(Array)
      totals = {unregistered:, skipped: unusable.map(&:path), all: true}
      # A pair without a base runs first: D14 compared its worktree with the hub as it is now, before
      # another pair changes it. Its first run is a union with a worktree that has no file of its
      # own, so the hub stays as it is; the next pass brings it the changes of the other pairs.
      first = targets.select(&:last).to_h { |pair, registered, _| [pair.id, sync_pair(pair, registered)] }
      # In the order of Git; a simulation keeps the reports of the worktrees it would register.
      reports = resolved.map do |target|
        next target if target.is_a?(PairReport)

        first.fetch(target.first.id) { sync_pair(*target.first(2)) }
      end
      return finish(**totals, pairs: reports) if @dry_run

      passes = 1
      state = nil
      until reports.any? { it.errors.any? || it.conflicts.any? }
        state = compare(targets.map { it.first.worktree })
        break unless state == :different
        break if passes >= @config.max_passes

        passes += 1
        # What the checks read may be old by now: a later pass reads every replica again.
        @states = {}
        # The pass registers nothing: only the report of the command still names the new pair.
        reports = targets.map { |pair, registered, _| sync_pair(pair, false).with(registered:) }
      end
      finish(**totals, pairs: reports, passes:, state:)
    end

    # :same when the hub and +worktrees+ hold the same files twice in a row; :changed when they were
    # the same and a replica changed while wt read them again; :different otherwise. The paths
    # that differ, or that changed, stay in @differences for the message of the exit code 11.
    def compare(worktrees)
      roots = [main, *worktrees]
      first = roots.map { Manifest.of(it, paths) }
      unless first.uniq.size == 1
        @differences = differences(first)
        return :different
      end

      second = roots.map { Manifest.of(it, paths) }
      @differences = first.zip(second).flat_map { differences(it) }.uniq
      @differences.empty? ? :same : :changed
    end

    # The paths whose entry is not the same in every manifest of +manifests+.
    def differences(manifests)
      manifests.flat_map(&:keys).uniq.reject { |path| manifests.map { it[path] }.uniq.size == 1 }.map { utf8(it) }
    end

    # The checks before any write (sections 4 and 8): the rules of the allowlist in every replica,
    # no line break in the path of a replica, which Unison cannot keep in its archives (section 14,
    # E35), and no Git repository inside a shared path (decisions of the user of 2026-12-13).
    # Returns the manifests of the replicas by root, and the message of every linked worktree that
    # wt could not read or cannot synchronize: with +isolate+ that is an error of its pair alone,
    # the hub is always everybody's. After the checks, and before D14 compares the worktrees with
    # the hub, the leftovers of an interrupted merge leave the hub (WT_PLAN.md, section 7). Then wt
    # saves the changes made in the hub since the last version, before a worktree brings its own
    # (decision of the user of 2026-12-22). The manifests stay in @states for the runs of the pairs.
    def check(replicas, isolate: false)
      manifests, unreadable = checked(replicas, isolate)
      manifests = hub_leftovers(manifests)
      @states = manifests.dup
      save_version
      [manifests, unreadable]
    end

    # Saves the hub, from the last reading when nothing may have changed it since, with +worktree+ as the
    # origin of the changes; a simulation saves nothing.
    def save_version(worktree = nil)
      return if @dry_run

      warning = Versions.new(@repository).save(paths, worktree:, hub: (@hub if @states.key?(main)))
      @warnings |= [warning] if warning
    end

    def checked(replicas, isolate)
      Allowlist.validate!(paths, @repository, replicas:)
      unreadable = {}
      # The hub last: what an agent writes in it after this reading, and before the one of Unison, has no
      # version of its own. The problems come out in the order of +replicas+ all the same.
      manifests = replicas.rotate.filter_map do |root|
        Unison.check_root(root)
        [root, read(root)]
      rescue Error => e
        unreadable[root] = e.message
        nil
      end.to_h
      replicas.each do |root|
        raise Error, unreadable[root] if unreadable.key?(root) && (root == main || !isolate)

        nested = Manifest.git_entries(manifests.fetch(root, {})).first or next
        raise Error, "#{root}: #{utf8(nested)} is a Git repository inside a shared path; wt does not synchronize it"
      end
      [manifests, unreadable]
    end

    # Reads the replica at +root+: one reading gives the entries that the checks compare, the names of `wt log`
    # (#states) and, for the hub, what Versions compares, in @hub (ICH-894). A simulation needs the first alone.
    def read(root)
      return Manifest.of(root, paths) if @dry_run
      return Manifest.states(root, paths) unless root == main

      @hub = Manifest.states_and_blobs(root, paths)
      @hub.first
    end

    # Moves the leftovers of the hub, or lists them in a simulation, and returns +manifests+ with the
    # hub as wt sync leaves it before Unison: a leftover must not make a worktree look divergent,
    # nor reach it (D14), nor be a file that a simulation would copy.
    def hub_leftovers(manifests)
      if @dry_run
        found = Leftovers.list(@repository, main, paths)
        @leftovers.concat(found)
        return manifests.merge(main => manifests.fetch(main).reject { |path, _| found.any? { below?(path, it.path) } })
      end

      before = @leftovers.size
      Leftovers.move(@repository, main, paths) { @leftovers << it }
      (@leftovers.size > before) ? manifests.merge(main => read(main)) : manifests
    end

    # A simulation runs with the leftovers in place, which wt sync moves before Unison: what Unison
    # says about them, or about what is below a leftover directory, is not a pending change.
    def leftover?(pair, path)
      @dry_run && @leftovers.any? { |found| [main, pair.worktree].any? { it.b == found.root.b } && below?(path, found.path) }
    end

    # Whether +path+ is +top+ or below it, compared as bytes.
    def below?(path, top) = path.b == top.b || path.b.start_with?("#{top.b}/")

    # Before every run of Unison the leftovers of both replicas leave them (WT_PLAN.md, section 7):
    # Unison would propagate them as normal files. A simulation lists those of the worktree; the
    # check listed the ones of the hub.
    def leftovers(pair)
      return @leftovers.concat(Leftovers.list(@repository, pair.worktree, paths)) if @dry_run

      [main, pair.worktree].each do |root|
        Leftovers.move(@repository, root, paths) do |leftover|
          @leftovers << leftover
          @states.delete(root)
        end
      end
    end

    # A simulation lists the leftovers of a worktree whose pair it does not run as well: the ones of
    # a worktree that D14 leaves unregistered, which wt attach moves, and of one it would register.
    def unrun_leftovers(worktree)
      @leftovers.concat(Leftovers.list(@repository, worktree, paths)) if @dry_run
    end

    # The report of a pair that wt did not run: its shared files, or its pair, could not be read, or a
    # check stopped it before Unison. When the pair exists, that is its last result, as for a worktree
    # that --all could not read (decision of the user of 2026-12-13).
    def unread_report(worktree, message)
      pair = begin
        @pairs.find(worktree)
      rescue Error
        # The pair cannot be verified: its result cannot be recorded either.
        nil
      end
      report = PairReport.new(worktree:, id: pair&.id, registered: false, would_register: false, conflicts: [],
        errors: [[nil, message]], pending: [])
      save(pair, report) if pair
      report
    end

    # The one place that saves what a run did to +pair+; a simulation saves nothing. The history gets
    # an entry only for news: a change in a replica, a new pair, or a result that is not the last one
    # of the pair. The hooks run `wt sync --all` at every turn, and the same open conflict would push
    # every other entry out (decision of the user of 2026-12-22). The history comes first: a wt killed
    # in between writes the entry twice, never not at all.
    def save(pair, report)
      return if @dry_run

      result = {outcome: report.outcome, code: report.code, conflicts: report.conflicts, errors: report.errors}
      if report.registered || report.changes.positive? || report.merged.any? || news?(pair, report)
        warning = History.new(@repository).add(History::Entry.new(time: Pairs.now, pair: pair.id, worktree: pair.worktree,
          registered: report.registered, changes: report.changes, merged: report.merged, files: report.files,
          resolved: report.resolved, **result))
        @warnings |= [warning] if warning
      end
      @pairs.record(pair, **result)
    end

    def news?(pair, report)
      last = @pairs.results[pair.id]
      return true unless last.is_a?(Pairs::Result)

      # Compared as #record keeps them: without the id, with the reasons scrubbed.
      kept = ->(list) { list.map { |path, reason| [path&.b, reason.scrub.b] } }
      last.outcome != report.outcome || kept.call(last.conflicts) != kept.call(report.conflicts) ||
        kept.call(last.errors) != kept.call(report.errors)
    rescue Error
      true
    end

    # The pair of +worktree+, as [pair, registered, without a base]. A worktree without a pair is
    # registered only when every shared file it holds is in the hub as it is (D14); otherwise it
    # comes back as Unregistered and is not touched. A pair that never saved archives (registered,
    # then stopped before its first run) has no base either: it gets the same check. A simulation
    # registers nothing: it comes back as the PairReport of what the registration would copy. A
    # worktree with a marker but no pair had a base: D14 never registers it (Pairs#check_instance).
    def resolve(worktree, manifests)
      pair = @pairs.find(worktree)
      return [pair, false, false] if pair && @pairs.synchronized?(pair)

      @pairs.check_instance(worktree) unless pair

      paths, permissions = divergences(worktree, manifests.fetch(main), manifests.fetch(worktree))
      if paths.any? || permissions.any?
        unrun_leftovers(worktree)
        return Unregistered.new(worktree:, paths:, permissions:)
      end
      return [pair, false, true] if pair
      return would_register(worktree, manifests) if @dry_run

      [@pairs.register(worktree), true, true]
    end

    # The shared entries of the worktree that are not in the hub as they are: the ones that differ
    # in type, content or presence, and the ones that differ only in the permissions that Unison
    # compares (section 14, E32 and E50; decision of the user of 2026-12-13). A directory that the hub
    # does not have is not a difference: what it holds is checked on its own.
    def divergences(worktree, hub, tree)
      paths = []
      permissions = []
      tree.each do |path, entry|
        next if entry.first == "directory" && !hub.key?(path)

        if Manifest.content(hub[path]) != Manifest.content(entry) then paths << utf8(path)
        elsif !same_permissions?(worktree, path) then permissions << utf8(path)
        end
      end
      [paths, permissions]
    end

    def same_permissions?(worktree, path)
      [main, worktree].map { File.lstat(File.join(it.b, path)).mode & Unison::PERMISSIONS }.uniq.size == 1
    rescue SystemCallError
      false
    end

    # The entries the hub would copy into a worktree that a simulation found ready to register. A
    # directory is listed only when nothing is below it: the entries below one say it already.
    def would_register(worktree, manifests)
      unrun_leftovers(worktree)
      hub = manifests.fetch(main)
      tree = manifests.fetch(worktree)
      parents = hub.keys.to_h { [File.dirname(it), true] }
      pending = hub.filter_map do |path, entry|
        next if tree.key?(path) || (entry.first == "directory" && parents.key?(path))

        [utf8(path), "create"]
      end
      PairReport.new(worktree:, id: nil, registered: false, would_register: true, conflicts: [], errors: [], pending:)
    end

    # Runs Unison for +pair+ and saves the result for `wt status` and `wt log`; a simulation saves nothing.
    # An error of wt about the pair (archives to recover, for one) is an error of that pair only. A
    # merge helper that outlived the wait for its run is not: it may still write in the hub (section
    # 7), so no later pair of the command runs, and each one has the same error as its last result,
    # as for a refusal (decision of the user of 2026-12-13).
    def sync_pair(pair, registered)
      # Filled run after run: an error after a merge does not take the merge out of the history.
      done = {merged: [], changes: 0, files: {}, resolved: [], ran: false}
      report = begin
        raise @helper_running if @helper_running

        run_pair(pair, registered, done)
      rescue Error => e
        @helper_running = e if e.is_a?(MergeRun::HelperRunning)
        PairReport.new(worktree: pair.worktree, id: pair.id, registered:, would_register: false, conflicts: [],
          pending: [], errors: [[nil, e.message]], **done)
      end
      # Without a summary of Unison the number of changes says nothing: after an error the hub may hold them.
      # A pair that failed before Unison brought nothing.
      save_version(pair.worktree) if report.ran && (report.changes.positive? || report.errors.any?)
      save(pair, report)
      report
    end

    # A run with the merge helper keeps the copies of its records until the registry has them.
    def run_pair(pair, registered, done)
      runs = []
      repeated = []
      last = attempt(pair, runs, done)
      while (why = again(last)) && !repeated.include?(why)
        # A merge of the second try is not one of those that the run for the permissions already followed.
        repeated.delete(:merged) if why == :changed
        repeated << why
        last = attempt(pair, runs, done)
      end
      # Skipped and failed paths come in two lists: the report keeps the order of the paths.
      conflicts = last.conflicts.sort_by { it.first.b }
      ids = conflict_ids(pair, last.result, conflicts, last.errors, last.records, done)
      conflicts = conflicts.zip(ids).map { |(path, reason), id| [path, reason, id] }
      PairReport.new(worktree: pair.worktree, id: pair.id, registered:, would_register: false, conflicts:, errors: last.errors,
        pending: last.pending, **done)
    ensure
      runs&.each { it.close(timeout: @config.lock_timeout_seconds) }
    end

    # Why Unison runs again for a pair after +last+, once for each reason, or nil. A change comes at most
    # once and lets a merge count again: four runs at most.
    def again(last)
      # A replica that changed while Unison ran gets one more run, which reads the new version (decision
      # of the user of 2026-12-23, ICH-808). Only when nothing else went wrong: a file that was deleted
      # may be the first of a worktree that Git is removing (section 14, E52).
      if last.errors.any? && last.errors.all? { |_, reason| reason == Unison::CHANGED } then :changed
      # After a clean merge Unison leaves the permissions that changed on one side as they were until
      # the next run (section 14, E44): one more run propagates them, or finds them in conflict. Only
      # after a run that ended with an exit status: a Unison killed during a merge leaves a helper that
      # may still write, and the run again would move its leftovers (decision of the user of 2026-12-16).
      elsif last.result.finished? && last.records.each_value.any?(&:merged?) then :merged
      end
    end

    # One run of Unison for +pair+.
    def attempt(pair, runs, done)
      result, records = unison(pair, runs, done)
      conflicts = []
      errors = []
      pending = []
      result.skipped.each do |path, reason|
        next if leftover?(pair, path)

        if merge_pending?(pair, path, reason)
          pending << [path, "merge"]
        elsif CONFLICT_REASONS.include?(reason)
          conflicts << [path, reason]
        elsif @dry_run && reason.to_s.start_with?("would ")
          pending << [path, change(pair, path, reason)]
        else
          errors << [path, reason || "skipped by Unison"]
        end
      end
      # Unison exits with 2 for a conflict of the helper and for an error of transfer alike: only a
      # record of the helper in the same run makes a failed path a conflict (section 3).
      result.failed.each do |path, reason|
        record = records[path.b]
        if record&.conflict? then conflicts << [path, record.kind]
        else errors << [path, MEANWHILE[record&.kind] || reason || "failed"]
        end
      end
      problem = run_problem(result, errors)
      errors << [nil, problem] if problem
      Attempt.new(result:, records:, conflicts:, errors:, pending:)
    end

    # One run of Unison for +pair+, run again without confirmbigdel when it stopped only on shared
    # files that one side deleted. Returns the result and the records of the merge helper by path, and
    # adds to +done+ that Unison ran, the clean merges, the number of items that it transferred and their names.
    # The merge runs only when wt writes and auto_merge_text is true; a pair whose directory is gone
    # gets no run: Pairs#synchronize reports the recovery.
    def unison(pair, runs, done)
      leftovers(pair)
      before = states(pair) unless @dry_run
      # This run may change both replicas.
      [main, pair.worktree].each { @states.delete(it) }
      run = MergeRun.open(pair.dir).tap { runs << it } if !@dry_run && @config.auto_merge_text && File.directory?(pair.dir)
      merge = run&.dir
      result = @pairs.synchronize(pair, paths:, simulate: @dry_run, merge:) { done[:ran] = true }
      if emptied_files_only?(pair, result)
        result = @pairs.synchronize(pair, paths:, simulate: @dry_run, confirmbigdel: false, merge:)
      end
      records = run ? run.records : {}
      done[:changes] += result.transferred
      # A run that published a merge on one side only does not count what it copied.
      if result.transferred.positive? || result.one_sided? then name_files(pair, before, result, done)
      # Unison changed nothing: the next pair starts from the same hub.
      elsif before && result.success? then @states[main] = before.first
      end
      done[:merged] |= records.each_value.select(&:merged?).map(&:path) - result.failed.map(&:first)
      [result, records]
    end

    # The entries of the hub and of the worktree of +pair+, from the last reading when nothing may have
    # changed them since, or nil when wt cannot read them: the names of the files are for the history only,
    # and never stop a synchronization.
    def states(pair)
      [main, pair.worktree].map { @states[it] ||= read(it) }
    rescue Error
      nil
    end

    # Adds to +done+ the names of the files that a run of Unison changed since +before+: Unison names a new
    # directory alone, with all it holds (section 14, E61), and a merge not at all (E71). What it changed in its
    # place was in both replicas, also when +before+ is older and says otherwise. After a merge a second run may
    # change the permissions of the same file: the first change counts.
    def name_files(pair, before, result, done)
      after = states(pair) if before
      names = Manifest.changes(before, after) { result.transferred?(it) } if after
      names = names&.to_h { |path, change| [path, result.in_place?(path) ? "update" : change] }
      done[:files] = (names.merge(done[:files]) if names && done[:files])
    end

    # A simulation runs without the merge helper: a regular file changed on both sides is a merge
    # that wt sync will try, not a pending conflict (decision of the user of 2026-12-15). A name
    # longer than the merge takes stays a conflict, as in wt sync.
    def merge_pending?(pair, path, reason)
      return false unless @dry_run && @config.auto_merge_text && reason == "contents changed on both sides"
      return false if File.basename(path.b).bytesize > Unison::MERGE_NAME_MAX

      [main, pair.worktree].all? { entry(it, path)&.file? }
    end

    # The id in the registry of every conflict (WT_PLAN.md, section 5). Only a run that wt trusts to
    # name every path it skipped or failed writes the registry: it opens, updates and closes entries
    # (decisions of the user of 2026-12-14), with the copies of the base and of the candidate that
    # the merge helper left in +records+. A simulation, or a run that stopped or that wt cannot
    # read, shows the ids of the open entries and writes nothing. A run that published a merge on one side only
    # names its conflicts, but Unison did not save what it did: it closes no entry (ICH-808). A failed
    # write is an error of the pair.
    # The entries that it closed are the resolved files of +done+.
    def conflict_ids(pair, result, conflicts, errors, records, done)
      registry = (@registry ||= ConflictRegistry.new(@repository))
      trusted = !@dry_run && (result.finished? || result.one_sided?) && errors.none? { |path, _| path.nil? }
      return registry.open_ids(pair.id, conflicts) unless trusted

      looked_at = result.one_sided? ? [] : paths
      ids, failures, done[:resolved] = registry.update(pair, conflicts:, errors:, paths: looked_at, records:)
      errors.concat(failures)
      ids
    rescue Error, SystemCallError => e
      errors << [nil, "cannot record the conflicts in #{registry.dir}: #{ConflictRegistry.text(e.message)}"]
      conflicts.map { nil }
    end

    # confirmbigdel stops Unison also when a shared path that is a single file was deleted on one
    # side (section 14, E32), and it leaves the archives as they were. That deletion propagates
    # (decision of the user of 2026-12-13); an emptied directory keeps the protection.
    def emptied_files_only?(pair, result)
      return false unless result.aborted && result.emptied.any?

      roots = [main, pair.worktree]
      # A replica left without any shared path keeps the protection: `git clean -fdx` in a worktree
      # removes every ignored file at once (decision of the user of 2026-12-13).
      return false if roots.any? { |root| paths.none? { entry(root, it) } }

      result.emptied.all? do |path|
        entries = roots.map { entry(it, path) }
        entries.any? && entries.none? { it&.directory? }
      end
    end

    # The entry at +path+ under +root+, without following a link, or nil when there is none.
    def entry(root, path)
      File.lstat(File.join(root.b, path.b))
    rescue Errno::ENOENT
      nil
    end

    # What went wrong with the run as a whole, or nil. A run is fine only with status 0, with status
    # 1 and the skipped paths that explain it, or with status 2 and the failed paths that explain it.
    def run_problem(result, errors)
      detail = result.diagnostic.empty? ? "" : ": #{result.diagnostic}"
      if result.status.nil?
        "Unison was killed by a signal#{detail}"
      elsif result.aborted && result.diagnostic.include?("completely emptied")
        "Unison refused to empty a whole shared path in one replica (confirmbigdel); nothing was synchronized#{detail}"
      elsif result.aborted
        "Unison aborted#{detail}"
      elsif result.indeterminate
        "the output of Unison does not say which paths were synchronized#{detail}"
      elsif errors.empty? && !explained?(result)
        "Unison exited with #{result.status}#{detail}"
      end
    end

    # A run of Unison whose exit status the lines of its output explain. With the merge helper a run
    # whose only failures are conflicts of the helper exits with 2 and "Synchronization incomplete".
    def explained?(result)
      case result.status
      when 0 then result.complete
      when 1 then result.complete && result.skipped.any?
      when 2 then result.failed.any?
      else false
      end
    end

    # A simulation prints "would update" for a deletion too (section 14, E30): a path that is
    # missing on one side is a deletion.
    def change(pair, path, reason)
      return "create" if reason.start_with?("would create")

      present = [main, pair.worktree].all? do |root|
        full = File.join(root.b, path.b)
        File.exist?(full) || File.symlink?(full)
      end
      present ? "update" : "delete"
    end

    def finish(pairs:, unregistered:, skipped:, all: false, passes: nil, state: nil)
      failed = @pairs.deleted.find(&:error)
      changed = pairs.flat_map(&:errors).filter_map { |path, reason| path if reason == Unison::CHANGED }.uniq
      code, message = if pairs.any? { it.outcome == "error" }
        [EXIT_ERROR, "synchronization failed"]
      elsif failed
        [EXIT_ERROR, failed.error]
      elsif pairs.any? { it.conflicts.any? }
        [EXIT_CONFLICT, conflict_message(all && !@dry_run)]
      elsif unregistered.any?
        [EXIT_CONFLICT, unregistered_message(state)]
      elsif changed.any?
        [EXIT_NOT_CONVERGED, "a shared file changed during the synchronization: not converged: #{shown(changed)}; run 'wt sync' again"]
      elsif state == :changed
        [EXIT_NOT_CONVERGED, "a replica changed while wt compared the replicas: not converged: #{differing}"]
      elsif state == :different
        [EXIT_NOT_CONVERGED, "the replicas still differ after #{passes} passes (max_passes): #{differing}"]
      else
        [EXIT_OK, nil]
      end
      # For every --all that is not a simulation the answer is yes or no: a conflict or an error that
      # stopped the passes is a no, and so is a worktree left to attach, which holds other files.
      converged = (state == :same && unregistered.empty? if all && !@dry_run)
      orphans = @dry_run ? @pairs.orphans : []
      Report.new(main:, all:, dry_run: @dry_run, pairs:, unregistered:, skipped:, passes:, converged:, code:, message:,
        deleted: @pairs.deleted, orphans:, leftovers: @leftovers, warnings: @warnings)
    end

    # Exit code 10 wins over 11, but the pairs that did not converge stay in the message.
    def unregistered_message(state)
      message = "a worktree with its own shared files is not registered: run 'wt attach' for it"
      %i[different changed].include?(state) ? "#{message}; the replicas of the pairs still differ: #{differing}" : message
    end

    # The first paths that compare found different, so that the user knows where to look.
    def differing = shown(@differences)

    def shown(paths) = paths.first(5).join(", ") + ((paths.size > 5) ? " and #{paths.size - 5} more" : "")

    def conflict_message(all)
      message = "unresolved conflict: the conflicting paths were left as they are"
      all ? "#{message}; other worktrees may still have different versions" : message
    end

    def utf8(bytes) = bytes.dup.force_encoding(Encoding::UTF_8)
  end
end
