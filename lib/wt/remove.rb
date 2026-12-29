# frozen_string_literal: true

module Wt
  # `wt remove <path>` (WT_PLAN.md, sections 3 and 8, «Rimozione»). The shared files of a worktree are
  # ignored by Git, so `git worktree remove` deletes them without a word, changed or not. wt removes
  # the worktree only when the files of its pair are in the hub: it synchronizes that pair alone,
  # compares the worktree with the hub, then lets Git remove the worktree and deletes the pair. Every
  # step runs under one lock. Only the pair of the worktree decides: D9 is the rule of the hook,
  # which does not know the target (decisions of the user of 2026-12-13).
  class Remove
    # +sync+ is the Sync::Report of the pair (with every deletion of stale pairs), nil when the lock
    # did not arrive; +removed+ says that Git removed the worktree; +retired+ is the Pairs::Deleted of
    # its pair, or nil.
    Report = Data.define(:sync, :worktree, :removed, :retired, :code, :message)

    # The warning of a removal that did not run.
    UNSAFE = "the worktree was not removed: 'git worktree remove' deletes the shared files that are not synchronized"

    # A .git entry inside a linked worktree that Git would delete with it. +type+ is :worktree (a
    # gitdir line that names a worktree of this repository), :dangling (a gitdir line that leads to
    # no existing directory; +detail+ says why and +target+ is the resolved path) or :unreadable
    # (+detail+ is the error of wt). +outer+ is the visited worktree; +inner+ the folder that holds
    # the .git entry, or the entry that wt could not read. Paths inside +outer+ are bytes.
    Finding = Data.define(:type, :outer, :inner, :target, :detail)

    # The first finding of the visit of +linked+, a linked worktree of +repository+, nil when there
    # is none. The .git files whose Git directory is in <common dir>/worktrees of the repository
    # name a worktree that Git does not list at that path (another depth with relative paths, a
    # pruned worktree, an outer one moved by hand) and that `git worktree remove` would delete with
    # +linked+. Not a test of the path prefix: a submodule points under worktrees/<name>/modules. A
    # directory that wt cannot read is a finding too: it may hold such a worktree (decision of the
    # user of 2026-12-19, ICH-790).
    def self.scan(repository, linked)
      outer = linked.path
      top = outer.b
      walk(outer, top, top, File.join(repository.git_common_dir.b, "worktrees".b).b)
    end

    # Walks +dir+ as bytes, without following symbolic links except for a .git entry, and never
    # descends into a directory named .git (the Git directory of a nested repository).
    def self.walk(outer, top, dir, admin)
      names = begin
        Dir.children(dir)
      rescue SystemCallError => e
        return unreadable_finding(outer, dir, e)
      end
      names.map(&:b).sort.each do |name|
        entry = File.join(dir, name)
        if name == ".git".b
          next if dir == top

          finding = check_git_file(outer, entry, dir, admin)
          return finding if finding
          next
        end
        stat = begin
          File.lstat(entry)
        rescue SystemCallError => e
          return unreadable_finding(outer, entry, e)
        end
        if stat.directory?
          finding = walk(outer, top, entry, admin)
          return finding if finding
        end
      end
      nil
    end

    # A .git that is a regular file with a gitdir line names the Git directory of a worktree. A
    # directory is a nested repository; another Git directory (a submodule, another repository) is
    # not one of this repository. A target that does not exist may have been one: wt cannot tell
    # whether Git would delete it too.
    def self.check_git_file(outer, entry, dir, admin)
      stat = begin
        File.stat(entry)
      rescue SystemCallError => e
        return unreadable_finding(outer, entry, e)
      end
      return unless stat.file?

      line = begin
        File.open(entry, "rb") { it.gets }
      rescue SystemCallError => e
        return unreadable_finding(outer, entry, e)
      end
      text = line&.b&.chomp
      return unless text&.start_with?("gitdir: ")

      target = text.delete_prefix("gitdir: ")
      # No path holds a NUL, and Ruby refuses one in a file name: the target is shown escaped, as a
      # path that does not exist (finding 3 of the review of PR #16).
      shown = target.split("\0", -1).join("\\0")
      resolved = File.expand_path(shown.start_with?("/") ? shown : File.join(dir, shown)).b
      real = begin
        raise Errno::ENOENT if target.include?("\0")

        File.realpath(resolved).b
      rescue Errno::ENOENT, Errno::ENOTDIR
        return dangling_finding(outer, dir, resolved, "does not exist")
      rescue SystemCallError => e
        return unreadable_finding(outer, resolved, e)
      end
      # Git deletes the worktree whose Git directory lies in <common dir>/worktrees, whatever that
      # entry has become; any other target that is not a directory is no Git directory that wt knows
      # (finding 2 of the review of PR #16).
      return Finding.new(type: :worktree, outer:, inner: dir, target: nil, detail: nil) if File.dirname(real).b == admin
      return dangling_finding(outer, dir, resolved, "is not a directory") unless File.directory?(real)

      nil
    end

    def self.dangling_finding(outer, dir, target, why) = Finding.new(type: :dangling, outer:, inner: dir, target:, detail: why)

    def self.unreadable_finding(outer, path, error)
      Finding.new(type: :unreadable, outer:, inner: path, target: nil, detail: error.message)
    end

    private_class_method :walk, :check_git_file, :dangling_finding, :unreadable_finding

    def initialize(path)
      @path = path
    end

    def run
      Sync.locked { |repository, config| remove(repository, config) }
    rescue NotConvergedError => e
      # The lock of another wt process: #remove turns every error under the lock into a report, so
      # only the lock gets here. The removal is blocked as any other, before any synchronization.
      Report.new(sync: nil, worktree: @path, removed: false, retired: nil, code: e.exit_code, message: "#{e.message}; #{UNSAFE}")
    rescue SystemCallError => e
      raise Error, "cannot remove the worktree: #{e.message}"
    end

    private

    def remove(repository, config)
      @repository = repository
      @pairs = Pairs.new(repository)
      # The command deletes the stale pairs it finds, also when it then refuses the target.
      @pairs.delete_stale
      worktree = target(@path)
      sync = Sync.new(worktree:, pairs: @pairs)
      begin
        report = sync.run_locked(repository, config)
        code = target_code(report)
        return blocked(report, worktree, code, cause(report, worktree)) unless code == EXIT_OK

        state, message = sync.compare_with_hub(worktree)
        return blocked(report, worktree, EXIT_NOT_CONVERGED, message) unless state == :same
      rescue Error => e
        # A check that stopped the pair before Unison (a tracked shared path, a file wt cannot read)
        # blocks the removal as a failed synchronization does.
        return blocked(report || empty_report(repository), worktree, e.exit_code, e.message)
      end

      git_remove(report, worktree)
    rescue Error => e
      finish(report || empty_report(repository), worktree || @path, code: e.exit_code, message: e.message)
    end

    # The linked worktree that +argument+ names, by the rule of `wt status --worktree` (section 14,
    # E36). Git must list it as a usable worktree, and no other worktree may live inside it: Git would
    # delete that one too, with its shared files, when the inner one is ignored (decision of the user
    # of 2026-12-14). Git no longer lists a worktree that moved with its outer one or whose Git
    # directory was pruned at the old path: the .git files inside the directory name those worktrees
    # (decision of the user of 2026-12-19, ICH-790).
    def target(argument)
      given = Repository.real_path(argument.b)
      shown = argument.dup.force_encoding(Encoding::UTF_8)
      main = @repository.main_worktree
      raise Error, "the main worktree cannot be removed: #{shown}" if given == main.b

      linked = @repository.linked_worktrees.find { it.path.b == given } or
        raise Error, "not a linked worktree of #{main}: #{shown}"
      raise Error, "cannot remove #{linked.path}: #{unusable(linked)}" unless linked.usable?

      nested_worktree(@repository, linked.path)
      scan_git_files(linked)
      linked.path
    end

    # The worktree that Git lists inside +path+, if any: Git would delete it with +path+. The main
    # worktree comes first in the list of Git and has its own message.
    def nested_worktree(repository, path)
      prefix = "#{path.b}/".b
      inner = repository.worktrees.find { it.path.b != path.b && it.path.b.start_with?(prefix) } or return
      if inner.path.b == repository.main_worktree.b
        raise Error, "cannot remove #{utf8(path)}: the main worktree #{utf8(repository.main_worktree)} is inside it, " \
                     "and 'git worktree remove' would delete it too"
      end

      raise Error, "cannot remove #{utf8(path)}: the worktree #{utf8(inner.path)} is inside it, and " \
                   "'git worktree remove' would delete it too; remove that worktree first"
    end

    # The .git files inside +linked+ that `git worktree remove` would delete with it, with the
    # message of `wt remove` (ICH-790).
    def scan_git_files(linked)
      finding = Remove.scan(@repository, linked) or return
      case finding.type
      when :worktree
        raise Error, "cannot remove #{utf8(finding.outer)}: the worktree #{utf8(finding.inner)} is inside it, and " \
                     "'git worktree remove' would delete it too; remove that worktree first"
      when :dangling then cannot_tell(finding)
      else unreadable(finding)
      end
    end

    def cannot_tell(finding)
      dir = utf8(finding.inner)
      raise Error, "cannot remove #{utf8(finding.outer)}: wt cannot tell whether #{dir} is a worktree of this " \
                   "repository: its .git points to #{utf8(finding.target)}, which #{finding.detail}; move or delete " \
                   "#{dir}, or run 'git worktree repair'"
    end

    def unreadable(finding)
      raise Error, "cannot remove #{utf8(finding.outer)}: cannot read #{utf8(finding.inner)}: #{utf8(finding.detail)}; " \
                   "wt cannot tell whether a worktree is inside it"
    end

    def utf8(bytes) = bytes.dup.force_encoding(Encoding::UTF_8)

    # Why Git lists +worktree+ but wt cannot synchronize it, with the command that comes first.
    # The directory decides first: where it is still there, prune would drop a worktree that repair fixes.
    def unusable(worktree)
      if File.directory?(worktree.path)
        "its directory is not a worktree that Git can use: run 'git worktree repair' if you moved it"
      elsif worktree.locked
        "Git lists it as locked and its directory is gone: run 'git worktree unlock', then 'git worktree prune'"
      else
        "its directory is gone: run 'git worktree repair <new path>' if you moved it, 'git worktree prune' otherwise"
      end
    end

    # The exit code that the pair of the worktree alone gives: an error of the deletion of another
    # pair does not block the removal.
    def target_code(report)
      return EXIT_CONFLICT if report.unregistered.any?

      report.pairs.first&.code || report.code
    end

    # What stopped the pair of the worktree; the lines of the report give the paths.
    def cause(report, worktree)
      pair = report.pairs.first
      if report.unregistered.any?
        "the worktree has shared files of its own and no pair: run '#{Output.attach_command(worktree)}'"
      elsif pair.nil? then report.message
      # An error of the whole pair says why, and for a pair in recovery the way out: wt attach.
      elsif (whole = pair.errors.find { |path, _| path.nil? }) then whole.last
      elsif pair.outcome == "error" then "the synchronization of the worktree failed"
      elsif pair.outcome == "changed" then "a shared file changed during the synchronization"
      else "the worktree has an unresolved conflict"
      end
    end

    # Git removes the worktree, from the main worktree and with the absolute path, without --force.
    # The pair is deleted only when Git no longer lists the worktree: Git may stop with an error after
    # it removed the worktree from its list (a directory it cannot delete), and the pair is then an orphan.
    def git_remove(report, worktree)
      repository = Repository.discover(@repository.main_worktree, runner: @repository.runner)
      begin
        # A `git worktree move X A/x` during the synchronization: Git would delete X with A. The .git
        # files do not change (decision of the user of 2026-12-19, ICH-790).
        nested_worktree(repository, worktree)
      rescue Error => e
        return blocked(report, worktree, e.exit_code, e.message)
      end
      result = @repository.git("worktree", "remove", "--", worktree)
      listed = Repository.discover(@repository.main_worktree, runner: @repository.runner).listed?(worktree)
      if listed
        detail = result.success? ? "Git still lists it" : git_error(result)
        return finish(report, worktree, code: EXIT_ERROR, message: "git worktree remove failed: #{detail}; " \
          "the pair stays registered and synchronized")
      end

      retired = (id = report.pairs.first&.id) && @pairs.retire(id, worktree)
      message = removal_message(result, retired)
      finish(report, worktree, code: message ? EXIT_ERROR : EXIT_OK, message:, removed: true, retired:)
    end

    def removal_message(result, retired)
      return "the worktree was removed, but Git stopped with an error: #{git_error(result)}; some files may be left in its directory" unless result.success?
      return "the worktree was removed, but its pair was not deleted: #{retired.error}; the next wt sync deletes it" if retired&.error

      failed = @pairs.deleted.find(&:error)
      "the worktree was removed; #{failed.error}" if failed
    end

    # Every line of the error of Git: a refusal of a locked worktree has two.
    # Git prints the path as bytes, which may not be UTF-8: the text is made valid before anything
    # else, since String#strip raises on an invalid byte (as Runner::Result#failure does).
    def git_error(result)
      text = result.stderr.dup.force_encoding(Encoding::UTF_8).scrub.strip
      text.empty? ? "exit status #{result.status || "unknown: killed by a signal"}" : text
    end

    # A removal that does not run: the warning follows the cause. A deletion of another pair that
    # failed in the same command is an error, which wins as in `wt sync` (decision of the user of
    # 2026-12-14).
    def blocked(report, worktree, code, cause)
      failed = @pairs.deleted.find(&:error)
      return finish(report, worktree, code:, message: "#{cause}; #{UNSAFE}") unless failed

      finish(report, worktree, code: EXIT_ERROR, message: "#{cause}; #{UNSAFE}; #{failed.error}")
    end

    def finish(report, worktree, code:, message:, removed: false, retired: nil)
      Report.new(sync: report, worktree:, removed:, retired:, code:, message:)
    end

    # The report of a removal that stopped before the synchronization: only the deletions.
    def empty_report(repository)
      Sync::Report.new(main: repository.main_worktree, all: false, dry_run: false, pairs: [], unregistered: [], skipped: [],
        passes: nil, converged: nil, code: EXIT_OK, message: nil, deleted: @pairs.deleted, orphans: [], leftovers: [])
    end
  end
end
