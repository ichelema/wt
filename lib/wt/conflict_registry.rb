# frozen_string_literal: true

require "digest"
require "fileutils"
require "json"
require "securerandom"
require "stringio"

module Wt
  # The registry of the conflicts, in <state>/conflicts/ (WT_PLAN.md, sections 3 and 5, «Conflitti
  # persistenti»). One entry per conflict of a pair and a path: conflicts/<id>/metadata.json and the
  # copies of the versions in conflicts/<id>/files/<sha256>, each version once. A snapshot holds the
  # hub and the worktree as a run found them; a new one is added when a replica changed (decisions
  # of the user of 2026-12-14), and the old ones stay.
  #
  # #update writes, under the lock of the repository. #entries and #open_ids only read, without
  # it: a new entry appears with the rename of a whole directory, and metadata.json is replaced with
  # a rename, so a reader sees an entry whole, the old or the new one, or not at all. An entry that
  # `wt prune` deletes leaves with a rename too (#withdraw).
  class ConflictRegistry
    # +pair+ is the id of the pair; +worktree+ and +path+ are decoded; +snapshots+ as in metadata.json.
    # +analyzed+ is the index of the snapshot that `wt resolve --manual` showed last, or nil.
    Entry = Data.define(:id, :pair, :worktree, :path, :kind, :opened, :status, :resolved, :base, :snapshots, :analyzed)

    # An entry that wt cannot read: an error of that entry alone, which no command touches
    # (decision of the user of 2026-12-14).
    Invalid = Data.define(:dir, :message)

    ID = /\Ac-\h{8}\z/
    # A directory that no reader lists: an entry before it gets its id, or after it lost it.
    HIDDEN = ".new-"
    TYPES = %w[file missing directory symlink other].freeze
    METADATA = "metadata.json"
    # The journal of a `wt resolve` that writes the replicas, and its working copies (Resolve).
    JOURNAL = "journal.json"
    MANUAL = "manual"
    SHA256 = /\A\h{64}\z/
    # The working copies of --manual. The temporary file of a copy stays in the entry, out of manual/:
    # every other file of manual/ belongs to the agent.
    MANUAL_COPIES = %w[hub worktree base candidate].freeze
    MANUAL_TEMPORARY = ".manual-"
    # The longest name of a file, in bytes (NAME_MAX on Linux).
    NAME_MAX = 255

    def initialize(repository)
      @repository = repository
      @cleaned = false
    end

    def dir = File.join(@repository.state_dir, "conflicts")

    # The message of an error that names a path built as bytes, as UTF-8 text with the same bytes:
    # mixed with the UTF-8 text of a message, a binary path that is not ASCII raises
    # Encoding::CompatibilityError. The JSON output scrubs what is not valid.
    def self.text(message) = message.dup.force_encoding(Encoding::UTF_8)

    # Every entry, in the order of opening, and the ones that are not valid.
    def entries
      valid = []
      invalid = []
      Dir.children(dir).map(&:b).sort.each do |name|
        next unless name.match?(ID)

        entry = read_entry(name)
        next if entry.is_a?(Invalid) && gone?(name)

        (entry.is_a?(Invalid) ? invalid : valid) << entry
      end
      [valid.sort_by { [it.opened, it.id] }, invalid]
    rescue SystemCallError => e
      raise Error, "cannot read #{dir}: #{e.message}"
    end

    # The hidden directories, which a write or a `wt prune` that was interrupted left: their names.
    def hidden
      Dir.children(dir).map(&:b).select { it.start_with?(HIDDEN) }.sort
    rescue SystemCallError => e
      raise Error, "cannot read #{dir}: #{e.message}"
    end

    # Takes the entry +id+ out of the registry in one step, before its files are deleted: an interruption
    # leaves the whole entry or a hidden directory, never an entry without its metadata.json. Returns
    # the hidden directory.
    def withdraw(id)
      target = File.join(dir, "#{HIDDEN}#{SecureRandom.hex(8)}")
      File.rename(File.join(dir, id), target)
      target
    end

    # The id of the open entry of every [path, reason] of +conflicts+ of pair +pair_id+, or nil. For a
    # simulation and for a run that wt cannot trust: they show the id and write nothing.
    def open_ids(pair_id, conflicts)
      open = entries.first.select { it.pair == pair_id && it.status == "open" }
      conflicts.map { |path, _| open.find { same?(it.path, path) }&.id }
    rescue Error
      conflicts.map { nil }
    end

    # Records the run of Unison of +pair+ over +paths+: +conflicts+ and +errors+ as Sync gathers them,
    # [path, reason]. The run must be one whose output names every path it skipped or failed: only
    # then a path that it does not name is no longer in conflict. +records+ holds the records of the
    # merge helper by path as bytes (MergeRun::Record), with the copies of the base and of the
    # candidate. Returns the ids, in the order of +conflicts+ (nil where a new entry could not be
    # written), the errors of the writes as [path, message], and the paths of the entries it closed.
    def update(pair, conflicts:, errors:, paths:, records: {})
      valid = entries.first
      clean_leftovers(valid.map(&:id))
      failures = []
      open = valid.select { it.pair == pair.id && it.status == "open" }
      ids = conflicts.map do |path, reason|
        entry = open.find { same?(it.path, path) }
        merge = records[path.b]
        begin
          record(pair, path, reason, entry, (merge if merge&.conflict?))
        rescue Error, SystemCallError => e
          failures << [path, "cannot record the conflict in #{dir}: #{ConflictRegistry.text(e.message)}"]
          # A failed snapshot leaves the open entry as it was: the conflict is still that entry.
          entry&.id
        end
      end
      named = (conflicts + errors).map(&:first)
      closed = []
      open.each do |entry|
        next unless closable?(entry, named, paths)

        begin
          close(entry)
          closed << entry.path
        rescue Error, SystemCallError => e
          failures << [entry.path, "cannot close the conflict #{entry.id} in #{dir}: #{ConflictRegistry.text(e.message)}"]
        end
      end
      [ids, failures, closed]
    end

    # The entry +id+ (an Entry, or an Invalid one), read again.
    def entry(id) = read_entry(id.b)

    # The state of +path+ in the replica at +root+ now, as a snapshot keeps it without the copy.
    def state(root, path) = side_state(root, path)

    # Whether two states of a side, as #state and the snapshots hold them, are the same version.
    def self.same?(state, other) = state.values_at("type", "mode", "sha256") == other.values_at("type", "mode", "sha256")

    # Adds a snapshot of the replicas as they are now to the open +entry+ of +pair+, without a record of
    # the merge helper: a new snapshot has no base and no candidate, which the next wt sync brings again.
    def refresh(entry, pair) = add_snapshot(entry, pair, entry.path, entry.kind, nil)

    # Marks the last snapshot of +entry+ as the one that `wt resolve --manual` showed: the actions
    # that write accept only that one (decision of the user of 2026-12-18).
    def mark_analyzed(entry)
      path = File.join(dir, entry.id, METADATA)
      metadata = JSON.parse(File.read(path))
      metadata["analyzed"] = metadata["snapshots"].size - 1
      write_file(path, metadata)
    end

    # The file of entry +id+ that holds the content +sha+, or nil when it is missing or holds
    # something else: an agent may have changed it.
    def kept(id, sha)
      return unless sha.is_a?(String) && sha.match?(SHA256)

      file = File.join(dir, id, "files", sha)
      file if File.file?(file) && Digest::SHA256.file(file).hexdigest == sha
    end

    # Keeps +bytes+ (a merged file, the target of a link) in the files of entry +id+: {"size", "sha256"}.
    def keep_bytes(id, bytes) = copy(File.join(dir, id), StringIO.new(bytes.b))

    # Keeps the regular file at +path+ in the replica at +root+ in the files of entry +id+, and returns
    # its state; a side that is not a regular file is not copied.
    def keep_side(id, root, path) = side(File.join(dir, id), root, path)

    # Writes the working copies of `wt resolve --manual` in conflicts/<id>/manual/, named after the
    # versions with the extension of +path+, from +files+ (name => file of the registry), and returns
    # their paths by name. Only the copies of --manual are replaced: a version that the snapshot no
    # longer has loses its old copy, and any other file of the agent there stays.
    def write_manual(id, path, files)
      folder = File.join(dir, id, MANUAL)
      Dir.mkdir(folder, 0o700) unless File.directory?(folder)
      names = MANUAL_COPIES.to_h { [it, manual_name(it, File.extname(path.b))] }
      names.each_value { FileUtils.rm_f(File.join(folder, it)) }
      Dir.children(File.join(dir, id)).each { File.unlink(File.join(dir, id, it)) if it.b.start_with?(MANUAL_TEMPORARY) }
      files.to_h do |name, source|
        target = File.join(folder, names.fetch(name))
        temporary = File.join(dir, id, "#{MANUAL_TEMPORARY}#{SecureRandom.hex(8)}.tmp")
        begin
          File.open(source, File::RDONLY) do |from|
            File.open(temporary, File::WRONLY | File::CREAT | File::EXCL, 0o600) do |to|
              IO.copy_stream(from, to)
              to.fsync
            end
          end
          File.rename(temporary, target)
        ensure
          FileUtils.rm_f(temporary)
        end
        [name, target]
      end
    end

    # The journal of entry +id+, or nil. A journal that wt cannot read is an error: it may hold a
    # resolution written in one replica only.
    def journal(id)
      JSON.parse(File.read(File.join(dir, id, JOURNAL)))
    rescue Errno::ENOENT
      nil
    rescue JSON::ParserError
      raise Error, "#{File.join(dir, id, JOURNAL)} is not a valid journal"
    end

    def write_journal(id, data) = write_file(File.join(dir, id, JOURNAL), data)

    def remove_journal(id) = File.unlink(File.join(dir, id, JOURNAL))

    def journal?(id) = File.exist?(File.join(dir, id, JOURNAL))

    # The open entries whose `wt resolve` stopped with a journal. A registry that was never made has none.
    def interrupted
      return [] unless File.exist?(dir)

      entries.first.select { it.status == "open" && journal?(it.id) }
    end

    private

    # Whether the entry +name+ left after the list of the names: `wt prune` deleted it. A directory that is
    # there without its metadata.json is not: that entry is not valid.
    def gone?(name)
      File.lstat(File.join(dir, name))
      false
    rescue Errno::ENOENT
      true
    rescue SystemCallError
      false
    end

    # The name of the copy of +version+: with the extension of the file when it fits NAME_MAX.
    def manual_name(version, extension)
      name = "#{version}#{extension}".b
      (name.bytesize <= NAME_MAX) ? name : version
    end

    # A path that is still named, or whose directory or contents are named, stays open: for a
    # directory deleted or unreadable in one replica Unison names only the directory (section 14).
    # So does a path that Unison did not look at, out of the shared paths of the run (decision of
    # the user of 2026-12-14). An error of the whole pair (nil path) closes nothing.
    def closable?(entry, named, paths)
      return false if named.any?(&:nil?)
      return false unless paths.any? { inside?(entry.path, it) }

      named.none? { inside?(entry.path, it) || inside?(it, entry.path) }
    end

    # Whether +path+ is +top+ or below it, compared by segments and as bytes.
    def inside?(path, top) = path.b == top.b || path.b.start_with?("#{top.b}/")

    def same?(path, other) = path.b == other.b

    # The id of the entry of the conflict at +path+: +entry+, with a new snapshot when a replica
    # changed, or a new entry. +merge+ is the record of the merge helper for the path, or nil.
    def record(pair, path, reason, entry, merge)
      check_path(path)
      return add_snapshot(entry, pair, path, reason, merge) if entry

      create(pair, path, reason, merge)
    end

    # Unison prints paths relative to the roots. Anything else is not copied from anywhere.
    def check_path(path)
      segments = path.b.split("/", -1)
      return unless path.b.start_with?("/") || segments.empty? || segments.any? { ["", ".", ".."].include?(it) }

      raise Error, "Unison reported a path that wt does not record: #{path.inspect}"
    end

    # A new entry is built in a directory that no reader lists, then renamed to its id.
    def create(pair, path, reason, merge)
      building = File.join(dir, "#{HIDDEN}#{SecureRandom.hex(8)}")
      Dir.mkdir(building, 0o700)
      begin
        Dir.mkdir(File.join(building, "files"), 0o700)
        snapshot = snapshot(building, pair, path, reason, merge)
        # Under the lock no other process adds entries: a name that is free stays free.
        id = loop do
          candidate = "c-#{SecureRandom.hex(4)}"
          break candidate unless File.exist?(File.join(dir, candidate))
        end
        write_file(File.join(building, METADATA),
          {"version" => 1, "id" => id, "pair" => pair.id, "worktree" => encode(pair.worktree), "path" => encode(path),
           "kind" => reason, "opened" => snapshot["time"], "status" => "open", "resolved" => nil,
           "base" => {"available" => snapshot.key?("base")}, "snapshots" => [snapshot]})
        File.rename(building, File.join(dir, id))
        id
      ensure
        FileUtils.rm_rf(building) if File.exist?(building)
      end
    end

    # A new snapshot also when the merge helper brings another base or another candidate: a run
    # without a record changes neither, nor whether the entry has a base.
    def add_snapshot(entry, pair, path, reason, merge)
      folder = File.join(dir, entry.id)
      metadata = JSON.parse(File.read(File.join(folder, METADATA)))
      last = metadata["snapshots"].last
      current = {"hub" => side_state(@repository.main_worktree, path), "worktree" => side_state(pair.worktree, path)}
      changed = current.any? { |side, state| key(state) != key(last[side]) } ||
        (merge && merge_key(merge, current) != %w[base candidate].map { last.dig(it, "sha256") })
      return entry.id if !changed && metadata["kind"] == reason

      metadata["kind"] = reason
      if changed
        snapshot = snapshot(folder, pair, path, reason, merge)
        metadata["snapshots"] << snapshot
        metadata["base"] = {"available" => snapshot.key?("base")} if merge
      end
      write_file(File.join(folder, METADATA), metadata)
      entry.id
    end

    # What tells two versions of a side apart: the type, the permissions and the content.
    def key(state) = state.values_at("type", "mode", "sha256")

    # The SHA-256 of the base and of the candidate that a snapshot with +merge+ would keep.
    def merge_key(merge, sides)
      [merge.base && Digest::SHA256.file(merge.base).hexdigest,
        (Digest::SHA256.file(merge.candidate).hexdigest if candidate?(merge, sides))]
    end

    # The candidate belongs to the snapshot only when the helper merged the versions it holds: a
    # replica changed after the helper read it would make it the candidate of other versions.
    def candidate?(merge, sides) = merge.candidate && [merge.hub, merge.worktree] == sides.values_at("hub", "worktree").map { it["sha256"] }

    def close(entry)
      path = File.join(dir, entry.id, METADATA)
      metadata = JSON.parse(File.read(path))
      metadata["status"] = "resolved"
      metadata["resolved"] = now
      write_file(path, metadata)
    end

    # The hub and the worktree at +path+ now, with a copy of every regular file in +folder+/files,
    # and the base and the candidate of the merge helper when +merge+ has them.
    def snapshot(folder, pair, path, reason, merge = nil)
      snapshot = {"time" => now, "reason" => reason,
                  "hub" => side(folder, @repository.main_worktree, path), "worktree" => side(folder, pair.worktree, path)}
      return snapshot unless merge

      snapshot["base"] = keep(folder, merge.base) if merge.base
      snapshot["candidate"] = keep(folder, merge.candidate) if candidate?(merge, snapshot)
      snapshot
    end

    # Copies a file of the run of the merge helper into +folder+/files: {"size", "sha256"}.
    def keep(folder, file) = File.open(file, File::RDONLY | File::NOFOLLOW) { copy(folder, it) }

    # The state of +path+ in the replica at +root+, copied when it is a regular file. The SHA-256 of a
    # file is the one of the copy, so that it describes the bytes kept.
    def side(folder, root, path)
      full = File.join(root.b, path.b)
      file = begin
        File.open(full, File::RDONLY | File::NOFOLLOW | File::NONBLOCK)
      rescue Errno::ELOOP, Errno::ENXIO, Errno::EISDIR, Errno::EACCES, Errno::EPERM
        # A link, a socket, a directory or a file that wt may not open: the state says which.
        return side_state(root, path)
      rescue Errno::ENOENT, Errno::ENOTDIR
        return {"type" => "missing"}
      end
      begin
        stat = file.stat
        return side_state(root, path) unless stat.file?

        # Only the opening of the replica gives a state: an error of the copy is an error of the registry.
        copy(folder, file).merge("type" => "file", "mode" => mode(stat))
      ensure
        file.close
      end
    end

    # The state of +path+ in the replica at +root+, without a copy: the type, the permissions and a
    # SHA-256 of the content (a file), of the target (a link) or of the entries below (a directory).
    def side_state(root, path)
      full = File.join(root.b, path.b)
      stat = File.lstat(full)
      state = {"type" => type(stat), "mode" => mode(stat)}
      case state["type"]
      when "file"
        state["size"] = stat.size
        state["sha256"] = sha_of_file(full)
      when "symlink" then state["sha256"] = Digest::SHA256.hexdigest(File.readlink(full).b)
      when "directory" then state["sha256"] = fingerprint(Manifest.of(root, [path]))
      end
      state
    rescue Errno::ENOENT, Errno::ENOTDIR
      {"type" => "missing"}
    end

    def type(stat)
      if stat.symlink? then "symlink"
      elsif stat.directory? then "directory"
      elsif stat.file? then "file"
      else "other"
      end
    end

    def mode(stat) = format("%04o", stat.mode & 0o7777)

    # Opened as the copy is: a name that became a FIFO must not block a command under the lock.
    def sha_of_file(full)
      File.open(full, File::RDONLY | File::NOFOLLOW | File::NONBLOCK) do |file|
        digest = Digest::SHA256.new
        buffer = +""
        digest << buffer while file.read(1 << 20, buffer)
        digest.hexdigest
      end
    end

    # The entries of a directory, with their paths in Base64: the same content gives the same SHA-256.
    def fingerprint(manifest)
      Digest::SHA256.hexdigest(JSON.generate(manifest.sort.map { |path, entry| [encode(path), *entry.map { encode(it) }] }))
    end

    # Copies the open +file+ into +folder+/files under its SHA-256, once per content.
    def copy(folder, file)
      files = File.join(folder, "files")
      temporary = File.join(files, ".tmp-#{SecureRandom.hex(8)}")
      digest = Digest::SHA256.new
      size = 0
      File.open(temporary, File::WRONLY | File::CREAT | File::EXCL, 0o600) do |target|
        buffer = +""
        while file.read(1 << 20, buffer)
          digest << buffer
          size += buffer.bytesize
          target.write(buffer)
        end
        target.fsync
      end
      sha = digest.hexdigest
      # A content already kept stays as it is, unless it no longer holds that content (an agent
      # changed it); the ensure removes the temporary copy.
      File.rename(temporary, File.join(files, sha)) unless kept(File.basename(folder), sha)
      {"size" => size, "sha256" => sha}
    ensure
      File.unlink(temporary) if temporary && File.exist?(temporary)
    end

    # The parts that an interrupted write left: entries never renamed, and in the entries that wt reads
    # (+ids+) copies and metadata never renamed. An entry that is not valid is left as it is (decision
    # of the user of 2026-12-14), and a leftover that wt cannot remove harms nobody: no reader lists it.
    def clean_leftovers(ids)
      return if @cleaned

      Dir.children(dir).each { FileUtils.rm_rf(File.join(dir, it)) if it.b.start_with?(HIDDEN) }
      ids.each do |id|
        folder = File.join(dir, id)
        FileUtils.rm_f([File.join(folder, "#{METADATA}.tmp"), File.join(folder, "#{JOURNAL}.tmp")])
        Dir.children(File.join(folder, "files")).each do
          File.unlink(File.join(folder, "files", it)) if it.b.start_with?(".tmp-")
        end
      rescue SystemCallError
        # The entry reports its own error when wt writes it.
      end
      @cleaned = true
    end

    def read_entry(name)
      path = File.join(dir, name, METADATA)
      data = JSON.parse(File.read(path))
      raise ArgumentError unless valid?(data, name)

      Entry.new(id: name.dup.force_encoding(Encoding::UTF_8), pair: data["pair"], worktree: decode(data["worktree"]),
        path: decode(data["path"]), kind: data["kind"], opened: data["opened"], status: data["status"],
        resolved: data["resolved"], base: data["base"], snapshots: data["snapshots"], analyzed: data["analyzed"])
    rescue JSON::ParserError, ArgumentError, SystemCallError => e
      detail = e.is_a?(SystemCallError) ? e.message : "not a valid entry"
      Invalid.new(dir: File.join(dir, name), message: "#{path}: #{detail}; wt leaves it as it is")
    end

    def valid?(data, name)
      data.is_a?(Hash) && data["version"] == 1 && data["id"] == name &&
        [data["pair"], data["kind"]].all?(String) && base64?(data["worktree"]) && base64?(data["path"]) &&
        time?(data["opened"]) && valid_status?(data) && data["base"].is_a?(Hash) &&
        data["snapshots"].is_a?(Array) && !data["snapshots"].empty? && data["snapshots"].all? { snapshot?(it) } &&
        (data["analyzed"].nil? || (data["analyzed"].is_a?(Integer) && data["analyzed"].between?(0, data["snapshots"].size - 1)))
    end

    def valid_status?(data)
      (data["status"] == "open" && data["resolved"].nil?) || (data["status"] == "resolved" && time?(data["resolved"]))
    end

    def snapshot?(snapshot)
      snapshot.is_a?(Hash) && time?(snapshot["time"]) && snapshot["reason"].is_a?(String) &&
        %w[hub worktree].all? { snapshot[it].is_a?(Hash) && TYPES.include?(snapshot[it]["type"]) }
    end

    def time?(value) = value.is_a?(String) && value.match?(Pairs::TIME)

    def now = Pairs.now

    def write_file(path, data)
      temporary = "#{path}.tmp"
      File.open(temporary, File::WRONLY | File::CREAT | File::TRUNC, 0o600) do |file|
        file.write("#{JSON.pretty_generate(data)}\n")
        file.fsync
      end
      File.rename(temporary, path)
    end

    # Paths in Base64, like pairs.json.
    def encode(path) = Pairs.encode(path)

    def decode(text) = Pairs.decode(text)

    def base64?(text) = text.is_a?(String) && Pairs.base64?(text)
  end
end
