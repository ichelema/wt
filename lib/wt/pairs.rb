# frozen_string_literal: true

require "digest"
require "fileutils"
require "json"
require "securerandom"

module Wt
  # The registry of the pair generations, in <state>/state/pairs.json (WT_PLAN.md, sections 2 and 8).
  #
  # A registration creates a new generation: a new id, a new directory pairs/<id>/ and the marker
  # wt-pair-id in the private Git directory of the worktree. A worktree is the registered instance
  # only when its marker holds the id that the registry gives to its path: a worktree created again
  # on the same path has no marker, so it never reuses the archives of the old one (section 14, E6c).
  #
  # Every method assumes that the caller holds the lock of the repository. `wt list` alone calls
  # #all, #orphans, #find and #results without it: they only read, and #write_file replaces the
  # registry and the results with a rename, so a reader sees a whole file, the old or the new one.
  class Pairs
    Pair = Data.define(:id, :worktree, :dir)

    # The archives of a pair are not the ones its last run left: only `wt attach` starts a new base
    # (WT_PLAN.md, section 7; decision of the user of 2026-12-13).
    class RecoveryNeeded < Error; end

    # The last result of a pair, as #record saved it: +time+ in UTC, +outcome+ one of OUTCOMES,
    # +conflicts+ and +errors+ as [path, reason] with a nil path for the whole pair.
    OUTCOMES = %w[ok conflict error changed].freeze
    Result = Data.define(:time, :outcome, :conflicts, :errors)

    # An entry of results.json that is not what #record writes: an error of its pair only (decision
    # of the user of 2026-12-13). The next #record leaves it out of the file.
    InvalidResult = Data.define(:message)

    # The time of a result, as #record writes it.
    TIME = /\A\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z\z/

    # The state of a pair that wt deleted, or failed to delete (+error+): an orphan, whose worktree Git
    # no longer lists; a generation retired by a new registration on its path; a directory of pairs/
    # that no entry names (+worktree+ nil); the pair of a worktree that `wt remove` removed. +kept+
    # holds the hub paths whose copies wt moved to state/kept/<id>/ under +kept_dir+, for a deletion
    # that did not come from `wt remove` (ICH-738).
    Deleted = Data.define(:id, :worktree, :reason, :error, :kept, :kept_dir) do
      def initialize(id:, worktree:, reason:, error:, kept: [], kept_dir: nil) = super

      # The absolute path of the kept copy of +path+.
      def copy(path) = File.join(kept_dir.b, path.b).force_encoding(Encoding::UTF_8)
    end

    MARKER = "wt-pair-id"
    ARCHIVE = /\Aar\h{32}\z/
    HUB_DELETIONS = "hub-deletions.json"
    # The deletions that `wt remove` has already checked against the worktree are not kept (A2).
    KEEP_REASONS = %w[orphan retired unnamed].freeze

    # The id of a generation, as #register makes it (SecureRandom.hex(8)). A directory is deleted only
    # under such a name: an id of a damaged registry such as ".." would lead out of pairs/.
    ID = /\A\h{16}\z/

    # Every deletion of this instance, in order, for the report of the command.
    attr_reader :deleted

    def initialize(repository, unison: Unison.new(runner: repository.runner))
      @repository = repository
      @unison = unison
      @deleted = []
    end

    # JSON text is UTF-8, and a Linux path is bytes: the state of wt keeps paths in Base64, here and
    # in the registry of the conflicts.
    def self.encode(path) = [path.b].pack("m0")

    def self.decode(text) = text.unpack1("m0").force_encoding(Encoding::UTF_8)

    def self.base64?(text)
      text.unpack1("m0")
      true
    rescue ArgumentError
      false
    end

    # The time of a write of the state, in UTC: it matches TIME.
    def self.now = time(Time.now)

    def self.time(at) = at.utc.strftime("%Y-%m-%dT%H:%M:%SZ")

    def registry_path = File.join(@repository.state_dir, "state", "pairs.json")

    def pairs_dir = File.join(@repository.state_dir, "pairs")

    # The last result of every pair, for `wt status` (WT_PLAN.md, section 3).
    def results_path = File.join(@repository.state_dir, "state", "results.json")

    # The copies of the archives that a simulation runs on (decision of the user of 2026-12-13).
    def copies_dir = File.join(@repository.state_dir, "tmp")

    # Every registered generation, in the order of the registry.
    def all = read.map { pair(it) }

    # The last result of every pair by id: a Result, or an InvalidResult for an entry that is not
    # what #record writes. Raises Error when the file itself is not: `wt status` must not report as
    # fine what it cannot read.
    def results
      data = JSON.parse(File.read(results_path))
      entries = data["pairs"] if data.is_a?(Hash) && data["version"] == 1
      raise ArgumentError unless entries.is_a?(Hash)

      entries.to_h do |id, entry|
        [id, begin
          result(entry)
        rescue ArgumentError, KeyError
          InvalidResult.new(message: "#{results_path}: the last result of pair #{id} is not valid; the next wt sync writes it again")
        end]
      end
    rescue Errno::ENOENT
      # Only a file that is not there is an empty state; File.exist? says false also when wt cannot
      # enter state/, and an unreadable state would pass for a state without results.
      {}
    rescue JSON::ParserError, ArgumentError, KeyError
      raise Error, "#{results_path}: invalid results; the next wt sync writes it again"
    rescue SystemCallError => e
      raise Error, "cannot read #{results_path}: #{e.message}"
    end

    # Removes the copies that a simulation killed without its cleanup left behind (kill -9): nothing
    # reads them again. Called under the lock, where no other simulation runs.
    def remove_copies
      FileUtils.rm_rf(copies_dir)
    end

    # The pairs whose worktree Git no longer lists (WT_PLAN.md, section 8, «Rimozione» point 6). A
    # worktree that Git lists, prunable, locked or moved by hand, is not an orphan. Nor is a pair that
    # the marker of a worktree that Git knows still names: the worktree moved (`git worktree move`, a
    # moved hub, a link changed above it) and waits for `wt attach`, or its directory is gone and may
    # come back (ICH-732). A marker that wt cannot read may name any pair: none is an orphan.
    # +registered+: the pairs of one read of the registry, which `wt list` uses for every row.
    def orphans(registered = all)
      kept = markers or return []
      registered.reject { @repository.listed?(it.worktree) || kept.include?(it.id.b) }
    end

    # The ids of the directories of pairs/ that no entry of the registry names: an interrupted
    # registration, a generation retired before wt deleted them. A directory whose id is in the
    # marker of a worktree that Git knows stays: without the registry every directory would have no
    # entry (decision of the user of 2026-12-14).
    def unnamed_dirs
      registered = read.map { it["id"] }
      candidates = Dir.children(pairs_dir).map(&:b).select do |name|
        name.match?(ID) && File.lstat(File.join(pairs_dir, name)).directory? && !registered.include?(name)
      end
      return [] if candidates.empty?

      # A marker that wt cannot read may name any directory: none is deleted. Its pair reports the error.
      ids = markers or return []
      candidates - ids
    rescue Errno::ENOENT
      []
    rescue SystemCallError => e
      raise Error, "cannot read #{pairs_dir}: #{e.message}"
    end

    # Deletes the orphans and the directories without an entry (ICH-729), and the results that name
    # no pair of the registry. A deletion that fails is in #deleted with its error; the others go on.
    def delete_stale
      orphans.each { discard(it.id, it.worktree, "orphan") }
      unnamed_dirs.each { discard(it.dup.force_encoding(Encoding::UTF_8), nil, "unnamed") }
      forget_results
    end

    # Deletes the state of pair +id+, whose worktree `wt remove` removed, and returns its Deleted.
    def retire(id, worktree) = discard(id, worktree, "removed")

    # The pair of +worktree+, or nil when the worktree is not the registered instance.
    def find(worktree)
      worktree = linked_worktree(worktree)
      entry = read.find { it["worktree"] == encode(worktree) }
      pair(entry) if entry && marker(worktree) == "#{entry["id"]}\n"
    end

    # The id in the marker of the linked worktree at +dir+, or nil when it has none. `wt list`
    # compares it with its one read of the registry, as #find does with a read of its own.
    def marker_id(dir) = marker(linked_worktree(dir))&.chomp

    # Raises RecoveryNeeded when +worktree+, which #find gives no pair, has a marker: it had a base,
    # which its first run as a new generation would not have. The worktree moved (Unison finds no
    # archive for the new root and starts from scratch, section 14, E51), the registry was lost, or
    # the marker is not the one wt wrote. Only `wt attach` starts a new base there, never D14
    # (WT_PLAN.md, sections 7 and 8; decisions of the user of 2026-12-19).
    def check_instance(worktree)
      worktree = linked_worktree(worktree)
      content = marker(worktree) or return
      id = content.b.chomp
      problem = if !id.match?(ID)
        "the marker of the worktree names no pair"
      elsif (entry = read.find { it["id"].b == id }).nil?
        "the marker of the worktree names pair #{id}, which the registry does not hold"
      elsif entry["worktree"] == encode(worktree)
        "pair #{id} (#{worktree}): the marker of its worktree is not the one wt wrote"
      else
        "pair #{id} (#{decode(entry["worktree"])}): its worktree moved to #{worktree} since the last synchronization"
      end
      raise recovery_error(problem, worktree)
    end

    # Whether a run of Unison with an exit status saved the archives of +pair+. Without them the
    # next run is a first synchronization: a union with no base (section 14, E6d).
    def synchronized?(pair)
      entry = read.find { it["id"] == pair.id }
      !entry.nil? && !(entry["archives"] || {}).empty?
    end

    # Limits the paths whose base every pair still trusts to +paths+, the shared ones (ICH-803): Unison
    # keeps what it knew about a path that is no longer shared, so when the path comes back the files
    # deleted meanwhile would be deleted in every replica (section 14, E59). Every pair, also one that
    # does not run now. The pair of an earlier wt has no list yet: its base holds for +paths+.
    def keep_bases(paths)
      entries = read
      kept = entries.map { it.merge("paths" => Config.common(it["paths"] || paths, paths)) }
      write(kept) unless kept == entries
    end

    # The paths whose base at least one pair trusts.
    def trusted = read.flat_map { it["paths"] || [] }.uniq

    # Whether the archives of +pair+ are the ones its last run left, as #synchronize checks them. A
    # pair that never ran has no archive to differ. An error that is not a recovery (a state directory
    # that wt may not read) raises.
    def verified?(pair)
      check_archives(pair)
      true
    rescue RecoveryNeeded
      false
    end

    # Registers a new generation for +worktree+ and returns its pair. The writes go in this order:
    # the directory, the registry, the marker. A failed write takes back the directory and the
    # entry; an interruption leaves at most a directory that no entry names, never a generation
    # that a new instance reuses. The generations it replaces are deleted after it (decision of the
    # user of 2026-12-13): the one registered on its path, and the one its old marker named (a moved
    # worktree, a lost registry: ICH-732). A failure there leaves a directory without an entry, which
    # the next command deletes. A generation that the marker of another worktree names keeps its
    # directory: it is the base of that worktree, which waits for `wt attach` (section 8, «Rimozione»
    # point 5). A marker that is not the id of a pair names nothing.
    def register(worktree)
      worktree = linked_worktree(worktree)
      raise Error, "wt is not initialized in this repository: run 'wt init'" unless File.directory?(pairs_dir)

      previous = read
      # Read before #new_generation writes the new id in the marker.
      named = marker(worktree)&.b&.chomp
      pair = new_generation(worktree, previous)
      # The id of every generation to retire => the worktree of its line in the report.
      same_path = previous.select { it["worktree"] == encode(worktree) }.map { it["id"].b }
      replaced = same_path.to_h { [it, worktree] }
      if named&.match?(ID) && !replaced.key?(named)
        old = previous.find { it["id"].b == named }
        replaced[named] = old ? decode(old["worktree"]) : worktree
      end
      kept = markers || replaced.keys
      replaced.each do |id, path|
        next if kept.include?(id)

        # #new_generation already dropped the entries of the same path.
        discard(id.dup.force_encoding(Encoding::UTF_8), path, "retired", entry: !same_path.include?(id))
      end
      pair
    end

    # Runs Unison for +pair+ and returns its result. Unison starts from scratch, without a word of
    # warning and with exit status 0, when its archives are missing or unreadable: the deletions
    # since the last synchronization would come back (section 14, E20 and E21). So the archives must
    # be the ones the last run left, and their fingerprint is saved after every run that ended with
    # an exit status. A simulation runs on a copy of the archives (section 14, E34): the archives,
    # their fingerprint and the registry stay as they are, so the base does not move. It never runs
    # the merge helper. +merge+ is the folder of the run of the helper (MergeRun), or nil. Yields once
    # Unison ran, before an error of wt about its archives.
    #
    # A path whose base the pair does not trust, new or shared again, waits until the others ran and
    # stopped for nothing: a replica that lost every shared file must still look like that to
    # confirmbigdel. Then #bring_back runs for it, and Unison again with the old base, for the changes
    # (decision of the user of 2026-12-22; section 14, E64).
    def synchronize(pair, paths:, simulate: false, confirmbigdel: true, merge: nil)
      # A worktree that Git is removing can still have .git when a pass starts, and lose it before
      # the next run of Unison: Unison would propagate the files Git deleted as deletions of the
      # worktree (ICH-738). Check before every run, a simulation included: it would show the files
      # that Git deleted as changes to come (finding 4 of the review of PR #16).
      check_worktree(pair)
      return simulation(pair, paths:, confirmbigdel:) if simulate

      check_archives(pair)
      trusted, returning = trusted_paths(pair, paths)
      # Unison saves its archives also when a signal makes it stop with 3 (E25): a signal to wt waits
      # for the end of Unison and for the fingerprint of the archives it saved.
      Runner.holding_signals do
        ran = -> { yield if block_given? }
        result = run(pair, trusted, trusted, confirmbigdel:, merge:, &ran) if trusted.any?
        next result if returning.empty? || (result && !result.finished?)

        brought = bring_back(pair, returning, &ran)
        result = result ? result.join(brought) : brought
        # A path that #bring_back could not finish is a failed one: with the old base it would lose files.
        back = returning - brought.failed.map(&:first)
        next result if back.empty?

        check_worktree(pair)
        result.join(run(pair, back, trusted + back, merge:, &ran))
      end
    end

    # Saves the result of the last synchronization of +pair+: +outcome+ is one of OUTCOMES,
    # +conflicts+ and +errors+ hold [path, reason] pairs, with a nil path for an error of the whole
    # pair. The paths are kept in Base64, like the worktrees of the registry. The file only
    # reports: an unreadable one is written again from scratch, it never blocks a synchronization,
    # and an entry that is not valid is left out (InvalidResult).
    def record(pair, outcome:, code:, conflicts:, errors:)
      results = (stored_results || {}).select { |_, entry| valid_result?(entry) }
      results[pair.id] = {
        "worktree" => encode(pair.worktree), "time" => Pairs.now,
        "outcome" => outcome, "code" => code,
        # A reason may quote a file name that is not valid UTF-8, and JSON text is UTF-8.
        "conflicts" => conflicts.map { |path, reason| {"path" => encode(path), "reason" => reason.scrub} },
        "errors" => errors.map { |path, reason| {"path" => path && encode(path), "reason" => reason.scrub} }
      }
      write_file(results_path, "#{JSON.pretty_generate("version" => 1, "pairs" => results)}\n")
    end

    # The path that Git lists for the linked worktree at +dir+. A symbolic link or a final slash is
    # another spelling of the same worktree: compared as written, the main worktree would get a pair
    # and one worktree two entries. Compared as bytes: a name may not be valid UTF-8. A prunable
    # worktree is refused: if its directory was created again, Git answers there for the main worktree.
    def linked_worktree(dir)
      # Git paths are UTF-8 text; an argument may be binary, and the two do not mix in a message.
      dir = dir.dup.force_encoding(Encoding::UTF_8)
      real = File.realpath(dir).b
      raise Error, "the main worktree has no pair: #{dir}" if real == @repository.main_worktree.b

      @repository.linked_worktrees.find { it.usable? && it.path.b == real }&.path or
        raise Error, "not a usable linked worktree of #{@repository.main_worktree}: #{dir}"
    rescue SystemCallError => e
      raise Error, "not a usable linked worktree of #{@repository.main_worktree}: #{e.message}"
    end

    private

    # The shared +paths+ in two lists: the ones whose base +pair+ trusts, and the ones that are new to
    # it or shared again. A pair without archives, or with the ones of an earlier wt, trusts them all.
    def trusted_paths(pair, paths)
      entry = read.find { it["id"] == pair.id } || {}
      return [paths, []] if entry["paths"].nil? || (entry["archives"] || {}).empty?

      [Config.common(entry["paths"], paths), paths.reject { Config.covered?(it, entry["paths"]) }]
    end

    # One run of Unison on the archives of +pair+ over +paths+. After it the pair trusts +trusted+.
    def run(pair, paths, trusted, merge:, confirmbigdel: true)
      log = File.join(pair.dir, "unison.log")
      size = File.size?(log).to_i
      before = hub_files(paths)
      result = @unison.sync(pair_dir: pair.dir, roots: roots(pair), paths:, confirmbigdel:, merge:)
      yield
      settle(pair, result.status, trusted, started: File.size?(log).to_i > size)
      record_deletions(pair, before - hub_files(paths))
      result
    end

    def roots(pair) = [@repository.main_worktree, pair.worktree]

    # Copies what is missing on one side of each of the +returning+ paths. With empty archives of its own
    # Unison never deletes nor overwrites a file: what differs stays as it is, for the run with the old
    # base. Its result has only the number of the copies and the paths that must not run with that
    # base, as failed ones: Unison did not finish them, or a directory of one side is a file of the
    # other, and the files in it would be deleted.
    def bring_back(pair, returning)
      results = returning.map do |path|
        check_worktree(pair)
        archives = empty_archives
        result = @unison.sync(pair_dir: archives, roots: roots(pair), paths: [path])
        yield
        brought(result, path, unfinished(pair, path, result))
      ensure
        remove_copies
      end
      results.reduce(:join)
    end

    def brought(result, path, problem)
      result.with(status: problem ? 2 : 0, complete: !problem, aborted: false, indeterminate: false, skipped: [],
        failed: problem ? [[path, problem]] : [], diagnostic: "", emptied: [])
    end

    # Why the path that comes back cannot run with the old base after +result+, or nil.
    def unfinished(pair, path, result)
      errors = [*result.failed, *result.skipped.reject { |_, reason| Sync::CONFLICT_REASONS.include?(reason) }]
      if !result.finished? || result.indeterminate || errors.any?
        why = errors.map { |name, reason| [name, reason].compact.join(": ") }
        why << result.diagnostic if why.empty?
        return "Unison did not finish its first run since it is shared again (#{why.join("; ")})"
      end

      mixed = result.skipped.map(&:first).select { |name| roots(pair).map { directory?(it, name) }.uniq.size > 1 }
      return if mixed.empty?

      "#{mixed.sort.join(", ")}: a directory in one worktree and not in the other; make them the same by hand"
    end

    def directory?(root, path)
      File.lstat(File.join(root.b, path.b)).directory?
    rescue SystemCallError
      false
    end

    # A directory for the archives of one run, in the one that every command under the lock empties.
    def empty_archives
      Dir.mkdir(copies_dir, 0o700) unless File.directory?(copies_dir)
      dir = File.join(copies_dir, SecureRandom.hex(8))
      Dir.mkdir(dir, 0o700)
      Dir.mkdir(File.join(dir, "backup"), 0o700)
      dir
    end

    # The writes of #register.
    def new_generation(worktree, previous)
      marker = marker_path(worktree)
      id = SecureRandom.hex(8)
      dir = File.join(pairs_dir, id)
      Dir.mkdir(dir, 0o700)
      done = false
      begin
        Dir.mkdir(File.join(dir, "backup"), 0o700)
        entries = previous.reject { it["worktree"] == encode(worktree) }
        write(entries << {"id" => id, "worktree" => encode(worktree), "archives" => nil})
        written = true
        write_file(marker, "#{id}\n")
        done = true
      ensure
        # Any failure, a Ctrl-C included: the previous generation stays the registered one.
        unless done
          FileUtils.rm_rf(dir)
          write(previous) if written
        end
      end
      Pair.new(id:, worktree:, dir:)
    rescue SystemCallError => e
      raise Error, "cannot register the worktree #{worktree}: #{e.message}"
    end

    # Deletes the state of pair +id+ and returns the Deleted that it records in #deleted, with the
    # error if any. The order is the directory, the registry entry, the result: a directory that
    # cannot be deleted keeps its entry, and an interruption leaves at most an entry without a
    # directory for a pair that is not active, which the next command finds again. +entry+ false:
    # #register already replaced it. Before deleting, the copies of the files that the last run
    # with hub deletions deleted and that the hub still lacks leave the backup for state/kept/<id>/
    # (ICH-738, decisions A2 and A5): the hub is not changed.
    def discard(id, worktree, reason, entry: true)
      dir = File.join(pairs_dir, id)
      kept = []
      kept_dir = nil
      raise Error, "#{dir}: not the id of a pair; wt leaves it as it is" unless id.b.match?(ID)

      if KEEP_REASONS.include?(reason)
        kept_dir = File.join(@repository.state_dir, "state", "kept", id)
        keep_copies(dir, id, kept, kept_dir)
      end
      begin
        FileUtils.rm_r(dir)
      rescue Errno::ENOENT
        # Already gone: an interrupted deletion, or a pair in recovery whose directory disappeared.
      end
      write(read.reject { it["id"] == id }) if entry
      forget_results
      (@deleted << Deleted.new(id:, worktree:, reason:, error: nil, kept:, kept_dir: (kept_dir if kept.any?))).last
    rescue Error, SystemCallError => e
      message = e.is_a?(Error) ? e.message : "cannot delete #{dir}: #{e.message}"
      (@deleted << Deleted.new(id:, worktree:, reason:, error: message, kept:, kept_dir: (kept_dir if kept.any?))).last
    end

    # The files of the hub under +paths+ that are not directories, as bytes: the files that a run
    # of Unison deletes in the hub are the ones present before it and missing after it.
    def hub_files(paths)
      Manifest.names(@repository.main_worktree, paths).filter_map { |path, entry| path unless entry == ["directory"] }
    end

    # A worktree that lost .git or its marker is no longer the one Git lists for +pair+: Unison must
    # not run on it, or it would propagate the files that Git is deleting (ICH-738).
    def check_worktree(pair)
      usable = File.exist?(File.join(pair.worktree.b, ".git")) &&
        begin
          marker(pair.worktree) == "#{pair.id}\n"
        rescue Error
          false
        end
      return if usable

      raise Error, "pair #{pair.id} (#{pair.worktree}): the worktree is no longer one that Git can use " \
                   "(it may be being removed); Unison did not start"
    end

    # Notes the files that the hub lost in the last run of Unison: only a run that deleted something
    # writes the note, so that a later run with nothing to do does not erase it (ICH-738, A1). The
    # list is written after the fingerprint of the archives, so a write error is an error of the
    # pair alone and the pair stays recoverable (A4).
    def record_deletions(pair, deleted)
      return if deleted.empty?

      data = {"version" => 1, "paths" => deleted.map { encode(it) }}
      write_file(File.join(pair.dir, HUB_DELETIONS), "#{JSON.pretty_generate(data)}\n")
    end

    # The paths of the files deleted in the hub by the last run with deletions of the pair at +dir+.
    # Raises Error when the note is not what #record_deletions writes: the pair is not deleted.
    def hub_deletions(dir)
      path = File.join(dir, HUB_DELETIONS)
      data = JSON.parse(File.read(path))
      entries = data["paths"] if data.is_a?(Hash) && data["version"] == 1
      paths = entries.map { decode(it) } if entries.is_a?(Array) && entries.all? { it.is_a?(String) && base64?(it) }
      unless paths&.all? { relative_path?(it) }
        raise Error, "#{path}: invalid hub deletions; the pair is left as it is"
      end

      paths
    rescue Errno::ENOENT
      []
    rescue JSON::ParserError, ArgumentError
      raise Error, "#{path}: invalid hub deletions; the pair is left as it is"
    rescue SystemCallError => e
      raise Error, "cannot read #{path}: #{e.message}"
    end

    def relative_path?(path)
      bytes = path.b
      !bytes.empty? && !bytes.start_with?("/") && !bytes.include?("\0") &&
        bytes.split("/").none? { it.empty? || it == "." || it == ".." }
    end

    # Moves the backup of every annotated path that is still missing in the hub to
    # state/kept/<id>/<path>. An interruption after some moves leaves the rest for the next command:
    # a backup that is no longer there is skipped (A5).
    def keep_copies(dir, id, kept, kept_dir)
      hub_deletions(dir).each do |path|
        next if present?(File.join(@repository.main_worktree.b, path.b))

        backup = File.join(dir.b, "backup", path.b)
        next unless present?(backup)

        target = File.join(kept_dir.b, path.b)
        Portable.mkdir_p(File.dirname(target), mode: 0o700)
        File.rename(backup, target)
        kept << path
      end
    rescue SystemCallError => e
      raise Error, "cannot keep the copies of pair #{id}: #{e.message}"
    end

    # A parent that is not a directory leaves no entry at +path+ either (ENOTDIR), as Manifest reads it.
    def present?(path)
      File.lstat(path)
      true
    rescue Errno::ENOENT, Errno::ENOTDIR
      false
    end

    # Writes results.json without the results of the pairs that are not in the registry. A file that
    # is not valid is written again, as #record does.
    def forget_results
      return unless File.exist?(results_path)

      results = stored_results
      kept = (results || {}).slice(*read.map { it["id"] })
      return if results && kept.size == results.size

      write_file(results_path, "#{JSON.pretty_generate("version" => 1, "pairs" => kept)}\n")
    end

    # The entries of results.json to write again, or nil when the file is missing, is not what
    # #record writes or cannot be read: the file only reports, and it never blocks a command that writes.
    def stored_results
      data = JSON.parse(File.read(results_path))
      data["pairs"] if data.is_a?(Hash) && data["pairs"].is_a?(Hash)
    rescue JSON::ParserError, SystemCallError
      nil
    end

    # The ids that the markers of the worktrees that Git knows hold, one per private Git directory, or
    # nil when wt cannot read one of them.
    def markers
      admin = File.join(@repository.git_common_dir.b, "worktrees")
      Dir.children(admin).filter_map do |name|
        File.read(File.join(admin, name.b, MARKER)).b.chomp
      rescue Errno::ENOENT, Errno::ENOTDIR
        nil
      end
    rescue Errno::ENOENT
      []
    rescue SystemCallError
      nil
    end

    def pair(entry)
      Pair.new(id: entry["id"], worktree: decode(entry["worktree"]), dir: File.join(pairs_dir, entry["id"]))
    end

    # An entry of results.json as #record writes it; anything else raises ArgumentError or KeyError.
    def result(entry)
      raise ArgumentError unless entry.is_a?(Hash)

      outcome = entry.fetch("outcome")
      time = entry.fetch("time")
      raise ArgumentError unless OUTCOMES.include?(outcome) && time.is_a?(String) && time.match?(TIME)

      Result.new(time:, outcome:, conflicts: reasons(entry.fetch("conflicts"), whole_pair: false),
        errors: reasons(entry.fetch("errors"), whole_pair: true))
    end

    def valid_result?(entry)
      result(entry)
      true
    rescue ArgumentError, KeyError
      false
    end

    # [path, reason] pairs; a nil path, for the whole pair, only where +whole_pair+ allows it.
    def reasons(list, whole_pair:)
      raise ArgumentError unless list.is_a?(Array)

      list.map do |item|
        raise ArgumentError unless item.is_a?(Hash)

        path = item.fetch("path")
        reason = item.fetch("reason")
        valid_path = path.is_a?(String) || (path.nil? && whole_pair)
        raise ArgumentError unless reason.is_a?(String) && valid_path

        [path && decode(path), reason]
      end
    end

    # Copies the archives of +pair+ into a new directory under tmp/, checks the fingerprint of the
    # copy, runs the simulation on it and removes it. Unison needs only the archives there (E34).
    # The fingerprint is the one of the copy: archives saved between a check of the originals and
    # the copy (a Unison that outlived a killed wt) would go unseen. Signals wait for the cleanup; a
    # kill -9 leaves the copy to remove_copies.
    def simulation(pair, paths:, confirmbigdel:)
      Runner.holding_signals do
        copy = copy_archives(pair)
        check_archives(pair, dir: copy)
        trusted, returning = trusted_paths(pair, paths)
        results = trusted.any? ? [simulate(pair, copy, trusted, confirmbigdel:)] : []
        results.concat(returning.map { simulate_back(pair, copy, it) }).reduce(:join)
      ensure
        remove_copies
      end
    end

    def simulate(pair, dir, paths, confirmbigdel: true)
      @unison.sync(pair_dir: dir, roots: roots(pair), paths:, simulate: true, confirmbigdel:)
    end

    # What #synchronize would do with a +path+ that comes back: #bring_back copies what one side misses,
    # which the old base, in +copy+, calls a deletion; then only what both sides hold can change.
    def simulate_back(pair, copy, path)
      first = simulate(pair, empty_archives, [path])
      copies, others = first.skipped.partition { |_, reason| reason.start_with?("would ") }
      problem = unfinished(pair, path, first.with(skipped: others))
      return brought(first, path, problem) if problem

      changes = simulate(pair, copy, [path], confirmbigdel: false)
      changes.with(skipped: copies + changes.skipped.select { |name, _| roots(pair).all? { exist?(it, name) } })
    end

    def exist?(root, path)
      File.lstat(File.join(root.b, path.b))
      true
    rescue SystemCallError
      false
    end

    def copy_archives(pair)
      raise recovery(pair, "the state directory of the pair disappeared") unless File.directory?(pair.dir)

      copy = empty_archives
      Dir.children(pair.dir).grep(ARCHIVE).each do |name|
        File.open(File.join(copy, name), File::WRONLY | File::CREAT | File::EXCL, 0o600) do |target|
          File.open(File.join(pair.dir, name), "rb") { IO.copy_stream(it, target) }
        end
      end
      copy
    rescue SystemCallError => e
      raise Error, "pair #{pair.id} (#{pair.worktree}): cannot copy the archives for the simulation: #{e.message}"
    end

    # Unison names its archives after the two roots and the host name: for another main worktree it
    # finds none and starts from scratch (E26). So the hub must be the one of the saved fingerprint.
    # +dir+ holds the archives to check: the directory of the pair, or the copy of a simulation.
    def check_archives(pair, dir: pair.dir)
      entry = read.find { it["id"] == pair.id } || {}
      moved = entry.key?("hub") && entry["hub"] != encode(@repository.main_worktree)
      return if !moved && !entry["unverified"] && archives(pair, dir) == (entry["archives"] || {})

      reason = if entry["unverified"] then "the last run of Unison was killed without an exit status"
      elsif moved then "the main worktree moved since the last synchronization"
      else "the Unison archives changed or disappeared since the last synchronization"
      end
      raise recovery(pair, reason)
    end

    # The message names the way out and what it costs: without a base the union cannot tell a change
    # made on one side from a conflict (section 14, E30).
    def recovery(pair, reason) = recovery_error("pair #{pair.id} (#{pair.worktree}): #{reason}", pair.worktree)

    def recovery_error(problem, worktree)
      RecoveryNeeded.new("#{problem}; recovery needed, nothing was synchronized; " \
        "'#{Output.attach_command(worktree)}' starts a new base: a union, where a file deleted since the last " \
        "synchronization comes back and a file changed on one side only becomes a conflict")
    end

    # After a run with an exit status the archives are the ones Unison saved: their fingerprint is
    # the new reference. A process killed by a signal, without one, may have written the archives
    # halfway or the replicas without the archives: the pair stays to recovery, whatever the
    # fingerprint says. Only a Unison killed before the first line of its log, which it writes before
    # it reads the replicas, left everything as it was (section 14, E28). +trusted+ are the paths whose
    # base is now the one of the archives.
    def settle(pair, status, trusted, started:)
      entries = read
      entry = entries.find { it["id"] == pair.id } or return
      if status
        entry.merge!("archives" => archives(pair), "hub" => encode(@repository.main_worktree), "paths" => trusted)
          .delete("unverified")
      elsif started || archives(pair) != (entry["archives"] || {})
        entry["unverified"] = true
      else
        return
      end
      write(entries)
    end

    # The SHA-256 of every archive of the pair in +dir+, by file name.
    def archives(pair, dir = pair.dir)
      Dir.children(dir).grep(ARCHIVE).sort.to_h { [it, Digest::SHA256.file(File.join(dir, it)).hexdigest] }
    rescue SystemCallError => e
      # Archives that disappeared with their directory are archives that disappeared.
      if e.is_a?(Errno::ENOENT) && dir == pair.dir && !File.exist?(dir)
        raise recovery(pair, "the state directory of the pair disappeared")
      end

      raise Error, "pair #{pair.id} (#{pair.worktree}): cannot read the state directory: #{e.message}; recovery needed"
    end

    # The private Git directory of a linked worktree: .git/worktrees/<name>. In a plain directory
    # inside another worktree Git answers for the outer one (a locked worktree whose directory was
    # created again, E17): the directory must be the top of the worktree that Git finds there.
    def marker_path(worktree)
      top = git_path(worktree, "--show-toplevel")
      raise Error, "#{worktree} is not the top of a worktree: Git finds #{top} there" unless top.b == worktree.b

      # The only file of wt outside .git/unison belongs in .git/worktrees/<name> (decision D4).
      git_dir = git_path(worktree, "--absolute-git-dir")
      unless git_dir.b.start_with?(File.join(@repository.git_common_dir, "worktrees", "").b)
        raise Error, "the Git directory of #{worktree} is not one of a linked worktree: #{git_dir}"
      end

      File.join(git_dir, MARKER)
    end

    # The canonical path that `git rev-parse <option>` prints in +worktree+.
    def git_path(worktree, option)
      result = @repository.git("rev-parse", option, chdir: worktree)
      raise Error, result.failure("cannot ask Git about #{worktree}") unless result.success?

      File.realpath(result.stdout.delete_suffix("\n")).force_encoding(Encoding::UTF_8)
    end

    # The content of the marker, or nil when the worktree has none.
    def marker(worktree)
      File.read(marker_path(worktree))
    rescue Errno::ENOENT
      nil
    rescue SystemCallError => e
      raise Error, "cannot read the marker of #{worktree}: #{e.message}"
    end

    def read
      data = JSON.parse(File.read(registry_path))
      entries = data["pairs"] if data.is_a?(Hash) && data["version"] == 1
      unless entries.is_a?(Array) && entries.all? { entry?(it) }
        raise Error, "#{registry_path}: invalid registry; recovery needed"
      end

      entries
    rescue Errno::ENOENT
      # As for results: a registry that wt cannot read is an error, not a registry without pairs.
      []
    rescue JSON::ParserError => e
      raise Error, "#{registry_path}: invalid registry (#{e.message}); recovery needed"
    rescue SystemCallError => e
      raise Error, "cannot read #{registry_path}: #{e.message}"
    end

    # An entry as write leaves it: a String id and Base64 worktree, archives null or file names with
    # their SHA-256, and the Base64 hub once a run saved its fingerprint, with the shared paths of that
    # base, which config.yml keeps as text. The worktree must decode:
    # #decode raises ArgumentError on text that is not strict Base64.
    def entry?(entry)
      entry.is_a?(Hash) && entry["id"].is_a?(String) && entry["worktree"].is_a?(String) && base64?(entry["worktree"]) &&
        (entry["archives"].nil? || (entry["archives"].is_a?(Hash) && entry["archives"].values.all?(String))) &&
        (!entry.key?("hub") || entry["hub"].is_a?(String)) && (!entry.key?("unverified") || entry["unverified"] == true) &&
        (!entry.key?("paths") || (entry["paths"].is_a?(Array) && entry["paths"].all?(String)))
    end

    def write(entries)
      write_file(registry_path, "#{JSON.pretty_generate("version" => 1, "pairs" => entries)}\n")
    end

    # The rename makes the file appear complete or not at all.
    def write_file(path, content)
      temporary = "#{path}.tmp"
      File.open(temporary, File::WRONLY | File::CREAT | File::TRUNC, 0o600) do |file|
        file.chmod(0o600)
        file.write(content)
        file.flush
        file.fsync
      end
      File.rename(temporary, path)
    rescue SystemCallError => e
      raise Error, "cannot write #{path}: #{e.message}"
    end

    def encode(path) = Pairs.encode(path)

    def decode(text) = Pairs.decode(text)

    def base64?(text) = Pairs.base64?(text)
  end
end
