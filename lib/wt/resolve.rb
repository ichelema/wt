# frozen_string_literal: true

require "digest"
require "securerandom"

module Wt
  # `wt resolve <file>` (WT_PLAN.md, sections 3 and 5, «Risoluzione da parte dell'agente»): shows an
  # open conflict of the registry, gives the agent its versions (--manual), and writes one version in
  # both replicas (--apply, --root, --local). It is never interactive: every action is an option.
  #
  # An action that writes runs under the lock, and writes only when the replicas are still the
  # versions that the last --manual showed (decision of the user of 2026-12-18). Every version that
  # it replaces is in conflicts/<id>/files before the first write. A journal in the entry holds the
  # writes: a resolution that stopped after it wrote one replica stops every synchronization until
  # the same command completes it (decisions of the user of 2026-12-14 and 2026-12-18). Then the
  # command synchronizes the pair and every pair, as `wt sync --all`, and exits with the worst code.
  class Resolve
    # +action+ is nil (show), :manual, :apply, :root or :local; +interrupted+ the command that completes
    # an interrupted resolution. +copies+ holds the working copies of --manual by version, +links+ the targets of the
    # sides that are links. +syncs+ are the reports of the synchronization of the pair, then of every pair, after the writes;
    # +closed+ whether the entry is resolved after it (nil when nothing was written).
    Report = Data.define(:main, :entry, :action, :interrupted, :copies, :links, :notes, :syncs, :closed, :code, :message)

    ACTIONS = %w[apply root local].freeze
    SIDES = %w[hub worktree].freeze

    # The lines of a conflict marker of git merge-file, compared without a final CR.
    MARKERS = ["<<<<<<< ", ">>>>>>> ", "||||||| "].map(&:b).freeze
    SEPARATOR = "=======".b

    # The temporary file of a write, next to the file: Unison never propagates such a name (section
    # 14, E32), and `wt` takes no other name out of a journal.
    TEMPORARY = /\A\.unison\.wt-\h{16}\.unison\.tmp\z/

    # From the best to the worst exit code, as `wt sync --all` ranks them.
    RANK = [EXIT_OK, EXIT_NOT_CONVERGED, EXIT_CONFLICT, EXIT_ERROR].freeze

    # A replica is no longer the version that the snapshot holds.
    class Changed < StandardError; end

    # Why every synchronization waits, and the command that completes the resolution of +entry+.
    def self.interrupted_message(repository, entry, journal)
      "the resolution of #{text(entry.path)} in #{text(entry.worktree)} (#{entry.id}) stopped before it finished writing the replicas, " \
        "and every synchronization waits for it: run '#{repeat_command(repository, entry, journal)}' again"
    end

    # The same command again. The merged file of --apply is the copy that the journal names.
    def self.repeat_command(repository, entry, journal)
      action = journal["action"] if journal.is_a?(Hash)
      return Output.resolve_command(entry.path, entry.worktree, "--<the same action>") unless ACTIONS.include?(action)

      options = ["--#{action}"]
      if action == "apply"
        options << File.join(repository.state_dir, "conflicts", entry.id, "files", journal.dig("target", "sha256").to_s)
      end
      Output.resolve_command(entry.path, entry.worktree, *options)
    end

    def self.text(value) = value.to_s.dup.force_encoding(Encoding::UTF_8)

    # +file+ is the path as `wt sync` prints it, relative to the root of the replicas (decision of the
    # user of 2026-12-18); +merged+ the file of --apply. +deliver+ prints the report of --manual
    # under the lock, before the snapshot is marked as analyzed.
    def initialize(file, worktree: nil, action: nil, merged: nil, deliver: nil)
      @file = file
      @worktree = worktree
      @action = action
      @merged = merged
      @deliver = deliver
    end

    def run
      return Sync.locked { |repository, config| locked(repository, config) } if @action

      # Dir.pwd raises when the current directory was removed. The plain form only reads, without the lock.
      setup(Repository.discover(Dir.pwd))
      raise Error, Sync::NOT_INITIALIZED unless File.file?(@repository.config_path)

      entry, = select
      journal = @registry.journal(entry.id)
      report(entry, interrupted: (Resolve.repeat_command(@repository, entry, journal) if journal))
    rescue SystemCallError => e
      raise Error, "cannot resolve #{text(@file)}: #{text(e.message)}"
    end

    private

    def setup(repository, config = nil)
      @repository = repository
      @config = config
      @registry = ConflictRegistry.new(repository)
      @pairs = Pairs.new(repository)
    end

    def main = @repository.main_worktree

    def root(side) = (side == "hub") ? main : @pair.worktree

    def text(value) = Resolve.text(value)

    def locked(repository, config)
      setup(repository, config)
      entry, @pair = select
      journal = @registry.journal(entry.id)
      return manual(entry, journal) if @action == :manual
      return recover(entry, journal) if journal

      resolve(entry)
    end

    # The open entry of the file in the pair that the command names, and the pair (criterion 1): the
    # pair of the current worktree, or of --worktree as `wt status --worktree` reads it. The main
    # worktree has no pair: there the worktree must be named. An entry whose pair has no usable
    # worktree cannot be resolved.
    def select
      entries, invalid = @registry.entries
      mine = entries.select { it.path.b == @file.b }
      open = mine.select { it.status == "open" }
      registered = @pairs.all
      current = Status.current_pairs(@repository, @pairs, registered)
      live = open.select { current.key?(it.pair) }
      scope = if @worktree then Status.target(@repository, @worktree, registered).first
      elsif @repository.toplevel.b != main.b then @repository.toplevel
      end
      unless scope
        raise Error, gone(open.first) if live.empty? && open.any?
        raise Error, absent(mine, invalid, "") if live.empty?

        commands = live.map { "  #{Output.resolve_command(@file, it.worktree)}" }
        raise UsageError, ["#{text(@file)} is in conflict in a linked worktree: name it with --worktree", *commands].join("\n")
      end
      entry = live.find { current[it.pair].b == scope.b }
      return [entry, pair_of(entry)] if entry

      missing = open.find { it.worktree.b == scope.b }
      raise Error, gone(missing) if missing

      if live.any?
        raise Error, "no open conflict for #{text(@file)} in #{text(scope)}; it is open in " \
                     "#{live.map { text(it.worktree) }.join(", ")}: name that worktree with --worktree"
      end
      raise Error, absent(mine, invalid, " in #{text(scope)}")
    end

    # An open entry whose pair has no usable worktree, which no action can resolve.
    def gone(entry)
      "the conflict of #{text(@file)} (#{entry.id}) belongs to pair #{entry.pair}, which has no usable " \
        "worktree (removed, prunable, moved or created again)"
    end

    def pair_of(entry)
      @pairs.find(entry.worktree) or raise Error, "#{text(entry.worktree)} is no longer the worktree of pair #{entry.pair}"
    end

    def absent(mine, invalid, where)
      message = if mine.any? { it.status == "resolved" } then "the conflict of #{text(@file)}#{where} is already resolved"
      else "no open conflict for #{text(@file)}#{where}"
      end
      invalid.any? ? "#{message}; 'wt conflicts' lists entries that wt cannot read" : message
    end

    def reread(entry)
      fresh = @registry.entry(entry.id)
      raise Error, fresh.message if fresh.is_a?(ConflictRegistry::Invalid)

      fresh
    end

    def report(entry, interrupted: nil, copies: {}, links: {}, notes: [], syncs: [], closed: nil, code: EXIT_OK, message: nil)
      Report.new(main:, entry:, action: @action, interrupted:, copies:, links:, notes:, syncs:, closed:, code:, message:)
    end

    # Whether both replicas are the versions of the last snapshot of +entry+.
    def current?(entry)
      snapshot = entry.snapshots.last
      SIDES.all? { ConflictRegistry.same?(@registry.state(root(it), entry.path), snapshot[it]) }
    end

    # --manual: a snapshot of the replicas as they are now, marked as the one the agent analyzes, and
    # working copies of its versions in conflicts/<id>/manual/ (decisions of the user of 2026-12-18).
    def manual(entry, journal)
      raise Error, Resolve.interrupted_message(@repository, entry, journal) if journal

      notes = []
      unless current?(entry)
        @registry.refresh(entry, @pair)
        entry = reread(entry)
        notes << "a replica changed after the last synchronization: wt added a snapshot of the replicas as they are, " \
                 "without the base and the candidate of the merge; run 'wt sync' to merge them again"
      end
      snapshot = entry.snapshots.last
      files = {}
      links = {}
      SIDES.each do |side|
        case snapshot.dig(side, "type")
        when "file" then files[side] = side_file(entry, side, snapshot[side])
        when "symlink" then links[side] = File.readlink(File.join(root(side).b, entry.path.b))
        end
      end
      %w[base candidate].each { files[it] = kept!(entry, it, snapshot[it]) if snapshot[it] }
      copies = @registry.write_manual(entry.id, entry.path, files)
      fresh = reread(entry)
      shown = report(fresh.with(analyzed: fresh.snapshots.size - 1), copies:, links:, notes:)
      # Marked only once the agent has the copies and the output that names them: a --manual that
      # fails, also when it cannot print, allows no action.
      @deliver&.call(shown)
      begin
        @registry.mark_analyzed(fresh)
      rescue SystemCallError => e
        raise Error, "the copies of #{text(entry.path)} are written, but wt could not mark the snapshot as analyzed " \
                     "(#{text(e.message)}): an action needs 'wt resolve --manual' again"
      end
      shown
    rescue Changed
      raise Error, "#{text(entry.path)} changed while wt copied it: run the command again"
    end

    # The copy of the registry of the file +state+ of +side+, kept again from the replica when it is
    # missing or was changed. Raises Changed when the replica no longer holds it either.
    def side_file(entry, side, state)
      @registry.kept(entry.id, state["sha256"]) || begin
        @registry.keep_side(entry.id, root(side), entry.path)
        @registry.kept(entry.id, state["sha256"]) or raise Changed
      end
    end

    def kept!(entry, name, state)
      @registry.kept(entry.id, state["sha256"]) or
        raise Error, "the copy of the #{name} of #{entry.id} in #{@registry.dir} was changed: wt cannot use it"
    end

    # --apply, --root and --local.
    def resolve(entry)
      check(entry)
      raise Changed unless current?(entry)
      unless entry.analyzed == entry.snapshots.size - 1
        return report(entry, code: EXIT_CONFLICT,
          message: "an action writes only the versions that 'wt resolve --manual' showed last: run " \
                   "'#{Output.resolve_command(entry.path, entry.worktree, "--manual")}' first; wt wrote nothing")
      end

      snapshot = entry.snapshots.last
      target = target(entry, snapshot)
      sides = SIDES.to_h { [it, plan(entry, it, snapshot[it], target)] }
      backup(entry, sides)
      @registry.keep_bytes(entry.id, target.delete("content")) unless target["type"] == "missing"
      journal = {"version" => 1, "action" => @action.to_s, "time" => Pairs.now, "target" => target, "sides" => sides}
      write(entry, journal)
      finish(entry)
    rescue Changed
      @registry.refresh(entry, @pair)
      report(reread(entry), code: EXIT_CONFLICT,
        message: "a replica changed after the snapshot that --manual showed: wt wrote nothing and added a snapshot; " \
                 "run 'wt sync', then '#{Output.resolve_command(entry.path, entry.worktree, "--manual")}', and analyze again")
    end

    # What stops a resolution before any write: a path that is no longer shared, an interrupted
    # resolution of another conflict, the checks of wt sync, a pair whose archives need recovery
    # (decisions of the user of 2026-12-18).
    def check(entry)
      shared!(entry)
      interrupted = Sync.interruption(@repository, @pairs)
      raise Error, interrupted if interrupted

      Sync.new.check_pair(@repository, @config, @pair)
      return if @pairs.verified?(@pair)

      raise Error, "the archives of the pair of #{text(@pair.worktree)} need recovery: run " \
                   "'#{Output.attach_command(@pair.worktree)}', then resolve the conflict"
    end

    # A6: wt writes only a path that is still shared, also when it completes an interrupted resolution.
    def shared!(entry)
      return if @config.paths.any? { inside?(entry.path, it) }

      raise Error, "#{text(entry.path)} is no longer a shared path in #{@repository.config_path}: wt does not write it"
    end

    def inside?(path, top) = path.b == top.b || path.b.start_with?("#{top.b}/")

    # The version to write: {"type", "mode", "sha256", "content"}, where "content" is the bytes of a
    # file or the target of a link; {"type" => "missing"} deletes. A side that is a directory or a
    # special file has no copy: the agent makes the replicas the same by hand (decision of the user of
    # 2026-12-18), and the next wt sync closes the entry.
    def target(entry, snapshot)
      return merged_target(entry, snapshot) if @action == :apply

      chosen, other = (@action == :root) ? SIDES : SIDES.reverse
      writable!(entry, snapshot, [chosen, other])
      state = snapshot[chosen]
      case state["type"]
      when "missing" then {"type" => "missing"}
      when "file" then state.slice("type", "mode", "sha256").merge("content" => File.binread(side_file(entry, chosen, state)))
      else
        if @config.paths.any? { it.b == entry.path.b }
          raise Error, "#{text(entry.path)} is a shared path: wt does not make it a symbolic link, which wt sync refuses"
        end

        state.slice("type", "mode", "sha256").merge("content" => link_target(entry, chosen, state))
      end
    end

    # The target of the link of +side+, which must still be the one of +state+.
    def link_target(entry, side, state)
      link = File.readlink(File.join(root(side).b, entry.path.b)).b
      raise Changed unless Digest::SHA256.hexdigest(link) == state["sha256"]

      link
    end

    def writable!(entry, snapshot, sides)
      side = sides.find { %w[directory other].include?(snapshot.dig(it, "type")) }
      return unless side

      what = (snapshot.dig(side, "type") == "directory") ? "a directory" : "a special file"
      raise Error, "#{text(entry.path)} is #{what} in the #{side}: wt resolve writes files and links only; make the " \
                   "two replicas the same by hand, then run 'wt sync'"
    end

    # The merged file of --apply, checked before anything is written (criterion 5): no marker line
    # that neither version had, and valid JSON or YAML when the versions were. An empty file writes
    # an empty file, without the syntax check (decision of the user of 2026-12-18). The permissions are
    # the ones of the hub, else of the worktree, else of a new file (decision of the user of 2026-12-18).
    def merged_target(entry, snapshot)
      writable!(entry, snapshot, SIDES)
      content = merged_content
      versions = versions(entry, snapshot)
      extra = markers(content) - versions.values_at("hub", "worktree").compact.flat_map { markers(it) }
      if extra.any?
        raise Error, "#{text(@merged)} holds a conflict marker that neither version has (#{text(extra.first)}): wt wrote nothing"
      end

      syntax!(entry, versions, content)
      file = SIDES.find { snapshot.dig(it, "type") == "file" }
      mode = file ? snapshot.dig(file, "mode") : format("%04o", 0o666 & ~File.umask)
      {"type" => "file", "mode" => mode, "sha256" => Digest::SHA256.hexdigest(content), "content" => content}
    end

    def merged_content
      File.open(@merged, File::RDONLY | File::NONBLOCK) do |file|
        raise Error, "#{text(@merged)} is not a regular file" unless file.stat.file?

        file.read.b
      end
    rescue SystemCallError => e
      raise Error, "cannot read #{text(@merged)}: #{text(e.message)}"
    end

    # The files of the hub, of the worktree and of the base of +snapshot+, by name (nil when absent).
    def versions(entry, snapshot)
      sides = SIDES.to_h do |side|
        state = snapshot[side]
        [side, (File.binread(side_file(entry, side, state)) if state["type"] == "file")]
      end
      sides.merge("base" => (File.binread(kept!(entry, "base", snapshot["base"])) if snapshot["base"]))
    end

    def markers(content)
      content.b.split("\n").map { it.delete_suffix("\r") }.select { |line| line == SEPARATOR || MARKERS.any? { line.start_with?(it) } }
    end

    # The syntax check of the merge helper, only when every version present passes it (ICH-740).
    def syntax!(entry, versions, content)
      kind = MergeHelper::SYNTAX[File.extname(entry.path.b)]
      return if kind.nil? || content.empty?
      return unless versions.values.compact.all? { MergeHelper.valid?(kind, it) }
      return if MergeHelper.valid?(kind, content)

      raise Error, "#{text(@merged)} is not valid #{(kind == :json) ? "JSON" : "YAML"}: wt wrote nothing"
    end

    # The writes of one side: its state before and after, whether it changes, the name of its
    # temporary file and the directories above the file that wt creates, in Base64.
    def plan(entry, side, before, target)
      after = target.slice("type", "mode", "sha256")
      write = !ConflictRegistry.same?(before, after)
      directories = write ? directories(root(side), entry.path) : []
      {"before" => before.slice("type", "mode", "sha256"), "after" => after, "write" => write,
       "temporary" => (temporary if write && target["type"] != "missing"),
       "directories" => (target["type"] == "missing") ? [] : directories.map { Pairs.encode(it) }}
    end

    def temporary = ".unison.wt-#{SecureRandom.hex(8)}.unison.tmp"

    # The directories above +path+ in the replica at +root+ that are missing, as relative paths. Every
    # one that exists must be a directory, not a link: wt writes only inside the replica.
    def directories(root, path)
      segments = path.b.split("/")[0...-1]
      missing = []
      segments.each_index do |index|
        relative = segments[0..index].join("/")
        next missing << relative if missing.any?

        begin
          next if File.lstat(File.join(root.b, relative)).directory?
        rescue Errno::ENOENT
          next missing << relative
        end
        raise Error, "#{text(File.join(root.b, relative))} is not a directory: wt does not write through it"
      end
      missing
    end

    # Every version that a write replaces is kept in the registry first (criterion 7): a file was
    # copied with its snapshot, and is copied again if that copy changed; a link keeps its target.
    def backup(entry, sides)
      sides.each do |side, data|
        next unless data["write"]

        before = data["before"]
        case before["type"]
        when "file" then side_file(entry, side, before)
        when "symlink" then @registry.keep_bytes(entry.id, link_target(entry, side, before))
        end
      end
    end

    def writes(journal) = SIDES.select { journal.dig("sides", it, "write") }

    # The journal, the temporary files, then the two renames. Until the first rename a refusal or an
    # error takes everything back: nothing was written. After it the journal stays, and the same
    # command completes the writes (criterion 9).
    def write(entry, journal)
      @registry.write_journal(entry.id, journal)
      written = false
      done = false
      begin
        prepare(entry, journal)
        raise Changed unless SIDES.all? { ConflictRegistry.same?(@registry.state(root(it), entry.path), journal.dig("sides", it, "before")) }

        Runner.holding_signals do
          writes(journal).each do |side|
            replace(entry, journal, side)
            written = true
          end
          settled!(entry, journal, writes(journal).last)
          @registry.remove_journal(entry.id)
        end
        done = true
      rescue Changed, Error, SystemCallError => e
        raise unless written

        raise interrupted(entry, journal, e)
      ensure
        discard(entry, journal) unless done || written
      end
    end

    # The error of a resolution that stopped after a write: the journal stays.
    def interrupted(entry, journal, error)
      why = error.is_a?(Changed) ? "a replica changed while wt wrote it" : text(error.message)
      Error.new("#{why}; #{Resolve.interrupted_message(@repository, entry, journal)}")
    end

    # The directories above the file and a temporary file with the new version, next to the file.
    def prepare(entry, journal, sides = writes(journal))
      target = journal["target"]
      content = File.binread(kept!(entry, "version to write", target)) unless target["type"] == "missing"
      sides.each do |side|
        data = journal.dig("sides", side)
        # The journal lists every directory that wt creates, also the ones that an earlier attempt made.
        missing = directories(root(side), entry.path).map(&:b)
        data["directories"].map { Pairs.decode(it).b }.each { make_directory(side, it) if missing.include?(it) }
        next unless content

        temporary = File.join(root(side).b, File.dirname(entry.path.b), data["temporary"])
        if target["type"] == "symlink"
          File.symlink(content, temporary)
        else
          File.open(temporary, File::WRONLY | File::CREAT | File::EXCL | File::NOFOLLOW, 0o600) do |file|
            file.write(content)
            file.fsync
          end
          File.chmod(target["mode"].to_i(8), temporary)
          raise Error, "#{text(temporary)} does not hold the version to write" unless Digest::SHA256.file(temporary).hexdigest == target["sha256"]
        end
      end
    end

    # A directory gets the permissions of the same directory in the other replica, so that Unison
    # finds them equal; else the ones of a new directory.
    def make_directory(side, relative)
      other = root(SIDES.find { it != side })
      mode = begin
        stat = File.lstat(File.join(other.b, relative.b))
        stat.directory? ? stat.mode & 0o7777 : nil
      rescue SystemCallError
        nil
      end
      full = File.join(root(side).b, relative.b)
      Dir.mkdir(full, 0o700)
      File.chmod(mode || (0o777 & ~File.umask), full)
    end

    # One replica, after a last check that it is still the version before.
    def replace(entry, journal, side)
      data = journal.dig("sides", side)
      raise Changed unless ConflictRegistry.same?(@registry.state(root(side), entry.path), data["before"])

      full = File.join(root(side).b, entry.path.b)
      if journal.dig("target", "type") == "missing"
        File.unlink(full)
      else
        File.rename(File.join(File.dirname(full), data["temporary"]), full)
      end
    end

    # After the last rename, of side +last+, every other side must still be the version after: replace
    # read +last+ for a while, and with the journal gone the synchronization would spread a version
    # never checked (A7).
    def settled!(entry, journal, last)
      raise Changed unless (SIDES - [last]).all? { ConflictRegistry.same?(@registry.state(root(it), entry.path), journal.dig("sides", it, "after")) }
    end

    # Removes the temporary file +name+ of +side+, when it is a name that wt gives.
    def remove_temporary(entry, side, name)
      return unless name.is_a?(String) && name.match?(TEMPORARY)

      file = File.join(root(side).b, File.dirname(entry.path.b), name)
      File.unlink(file) if File.symlink?(file) || File.exist?(file)
    end

    # Takes back what a resolution that wrote no replica left: its temporary files, the directories
    # it created when they are still empty, and the journal.
    def discard(entry, journal)
      writes(journal).each do |side|
        data = journal.dig("sides", side)
        remove_temporary(entry, side, data["temporary"])
        Array(data["directories"]).reverse_each do |encoded|
          relative = Pairs.decode(encoded).b
          next unless entry.path.b.start_with?("#{relative}/")

          begin
            Dir.rmdir(File.join(root(side).b, relative))
          rescue SystemCallError
            # Not empty any more, or already gone: it stays as it is.
          end
        end
      end
      @registry.remove_journal(entry.id)
    rescue SystemCallError
      # The journal stays: with nothing written, the next wt resolve takes it back.
    end

    # The same command after an interruption (criterion 9). Each side that changes must be the version
    # before or the version after: the ones before are written, then the command goes on as after
    # the writes. A journal with nothing written is taken back, and the command runs anew. A side in a
    # third state is kept in the registry and left as it is.
    def recover(entry, journal)
      valid_journal!(entry, journal)
      phases = SIDES.to_h { [it, phase(journal.dig("sides", it), @registry.state(root(it), entry.path))] }
      if writes(journal).all? { phases[it] == :before }
        discard(entry, journal)
        return resolve(reread(entry))
      end
      shared!(entry)
      raise Error, Resolve.interrupted_message(@repository, entry, journal) unless same_action?(journal)

      third = SIDES.find { phases[it] == :other }
      third_state!(entry, journal, third) if third

      complete(entry, journal, phases)
    end

    # The command again: the same action, and for --apply a merged file with the same content.
    def same_action?(journal)
      return false unless journal["action"] == @action.to_s

      @action != :apply || Digest::SHA256.hexdigest(merged_content) == journal.dig("target", "sha256")
    end

    def phase(data, state)
      if ConflictRegistry.same?(state, data["after"]) then :after
      elsif ConflictRegistry.same?(state, data["before"]) then :before
      else :other
      end
    end

    def third_state!(entry, journal, side)
      kept = case @registry.state(root(side), entry.path)["type"]
      when "file" then @registry.keep_side(entry.id, root(side), entry.path)["sha256"]
      when "symlink" then @registry.keep_bytes(entry.id, File.readlink(File.join(root(side).b, entry.path.b)))["sha256"]
      end
      files = File.join(@registry.dir, entry.id, "files")
      versions = %w[before after].map do |name|
        sha = journal.dig("sides", side, name, "sha256")
        sha ? File.join(files, sha) : "no file"
      end
      raise Error, "#{text(File.join(root(side).b, entry.path.b))} is neither the version before the resolution nor the one " \
                   "after it#{" (wt kept it in #{File.join(files, kept)})" if kept}: put back #{versions.join(" or ")} by hand, " \
                   "then run '#{Resolve.repeat_command(@repository, entry, journal)}' again"
    end

    # Writes the sides that are still the version before, with new temporary files. The journal keeps
    # the plan of the first command ("write"): a second interruption leaves the same state to complete.
    def complete(entry, journal, phases)
      pending = writes(journal).select { phases[it] == :before }
      missing = journal.dig("target", "type") == "missing"
      sides = journal["sides"].to_h do |side, data|
        remove_temporary(entry, side, data["temporary"])
        write = pending.include?(side)
        # The directories that an earlier attempt created stay in the plan: discard removes them.
        created = (write && !missing) ? directories(root(side), entry.path).map { Pairs.encode(it) } : []
        directories = (data["directories"] | created).sort_by { Pairs.decode(it).bytesize }
        [side, data.merge("temporary" => (temporary if write && !missing), "directories" => directories)]
      end
      journal = journal.merge("sides" => sides)
      @registry.write_journal(entry.id, journal)
      begin
        prepare(entry, journal, pending)
        # Preparing a large file takes time: the side already written must still be the version after.
        expected = SIDES.to_h { [it, pending.include?(it) ? "before" : "after"] }
        raise Changed unless SIDES.all? { ConflictRegistry.same?(@registry.state(root(it), entry.path), journal.dig("sides", it, expected[it])) }

        Runner.holding_signals do
          pending.each { replace(entry, journal, it) }
          settled!(entry, journal, pending.last)
          @registry.remove_journal(entry.id)
        end
      rescue Changed, Error, SystemCallError => e
        pending.each { remove_temporary(entry, it, journal.dig("sides", it, "temporary")) }
        raise interrupted(entry, journal, e)
      end
      finish(entry)
    end

    def valid_journal!(entry, journal)
      target = journal["target"] if journal.is_a?(Hash)
      sides = journal["sides"] if journal.is_a?(Hash)
      valid = journal.is_a?(Hash) && journal["version"] == 1 && ACTIONS.include?(journal["action"]) &&
        target.is_a?(Hash) && %w[file symlink missing].include?(target["type"]) &&
        (target["type"] == "missing" || target["sha256"].to_s.match?(ConflictRegistry::SHA256)) &&
        sides.is_a?(Hash) && SIDES.all? { valid_side?(sides[it]) }
      raise Error, "#{File.join(@registry.dir, entry.id, ConflictRegistry::JOURNAL)} is not a valid journal: wt leaves it as it is" unless valid
    end

    def valid_side?(data)
      data.is_a?(Hash) && data["before"].is_a?(Hash) && data["after"].is_a?(Hash) && [true, false].include?(data["write"]) &&
        (data["temporary"].nil? || data["temporary"].to_s.match?(TEMPORARY)) &&
        data["directories"].is_a?(Array) && data["directories"].all? { it.is_a?(String) && Pairs.base64?(it) }
    end

    # The synchronization after the writes: the pair, then every pair as `wt sync --all`, under the
    # same lock (criterion 10). The entry is resolved only when the run of its pair no longer finds
    # the conflict. An error of a synchronization is in the report: the output always says whether
    # the entry is closed (criterion 11).
    def finish(entry)
      reports = []
      runs = [Sync.new(worktree: @pair.worktree), Sync.new(all: true)].map do |sync|
        sync.run_locked(@repository, @config).tap { reports << it }.then { [it.code, it.message] }
      rescue Error => e
        [e.exit_code, e.message]
      end
      # The code and the message of the worst run, then the cause of every other run that failed
      # with an error, once each; both reports stay, with what each run did.
      code, message = runs.max_by { |run, _| RANK.index(run) || RANK.size }
      causes = [message, *runs.filter_map { |run, cause| cause if run == EXIT_ERROR }].compact.uniq
      message = causes.join("; ") if causes.any?
      fresh = @registry.entry(entry.id)
      fresh = entry if fresh.is_a?(ConflictRegistry::Invalid)
      report(fresh, syncs: reports, closed: fresh.status == "resolved", code:, message:)
    end
  end
end
