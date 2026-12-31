# frozen_string_literal: true

require "digest"
require "fileutils"
require "json"
require "securerandom"
require "stringio"

module Wt
  # The saved versions of the shared files, in <state>/history.git (ICH-809; WT_PLAN.md, sections 2, 3
  # and 7): a private bare Git repository with one line of commits, which `wt log <file>` shows and
  # `wt compact` compacts. Each commit holds the shared files of the hub as a synchronization found
  # them, or left them; its message names the linked worktree that brought the change.
  #
  # The repository of the project is never touched, and nothing of the Git of the user counts:
  # `git fast-import` takes the bytes that wt read, while `git add` would apply the .gitattributes of
  # the project to them (section 14, E62). Git keeps only the executable bit and no empty directory.
  #
  # #save, #compact and #clear assume the lock of the repository; #log takes none.
  class Versions
    REF = "refs/heads/main"

    # core.protect* refuse names that are legal here, such as "git~1". The automatic maintenance of Git
    # runs in the background, out of the lock of wt. gc writes no commit-graph: the lock that a killed
    # one leaves stops every later gc (section 14, E63).
    CONFIG = {"core.attributesFile" => "/dev/null", "core.fsync" => "all", "core.protectNTFS" => "false",
              "core.protectHFS" => "false", "core.quotePath" => "false", "gc.auto" => "0", "gc.writeCommitGraph" => "false",
              "maintenance.auto" => "false"}.flat_map { |key, value| ["-c", "#{key}=#{value}"] }.freeze

    # The locks that a killed Git leaves, and that stop every later save or compaction.
    # A large file never enters the memory whole.
    PIECE = 1 << 20

    LOCKS = ["#{REF}.lock", "packed-refs.lock"].freeze

    # The changes that one save found in the files under a path: +worktree+ is nil for the changes made
    # in the main worktree, +patch+ is in the unified format, without the bytes of what is not text.
    Version = Data.define(:time, :worktree, :patch)

    def initialize(repository)
      @repository = repository
    end

    def dir = File.join(@repository.state_dir, "history.git")

    # Saves the files of the hub under the shared +paths+, when they are not the ones of the last
    # version. A path that is no longer shared keeps its versions: it is not a deletion. +worktree+ is
    # the linked worktree that brought the changes. Returns nil, or why wt could not save them.
    def save(paths, worktree: nil)
      create unless File.exist?(dir)
      remove_locks
      changed, deleted = changes(paths)
      commit(dir, changed:, deleted:, worktree:) if changed.any? || deleted.any?
      nil
    rescue => e
      # Any error, as in History#add: the files are, or will be, synchronized all the same.
      "cannot save the shared files in #{dir}: #{ConflictRegistry.text(e.message)}"
    end

    # The versions of the file at +path+, or of the files of a directory, from the oldest.
    def log(path)
      return [] unless File.exist?(dir)

      result = git(dir, "--literal-pathspecs", "log", "--reverse", "--no-renames", "--no-ext-diff", "--no-textconv", "--no-color",
        "--unified=3", "--format=format:%x01%ct %s", "--patch", REF, "--", path)
      raise Error, result.failure("cannot read the saved versions in #{dir}") unless result.success?

      # Every line of a patch starts with a character of Git: only a commit starts with \x01.
      result.stdout.b.split(/^(?=\x01)/n).map { version(it) }
    end

    # Packs the saved versions: [size before, size after] in bytes, or nil when there are none. gc keeps
    # for two weeks what no version names: a Git that outlived a killed wt may still need it.
    def compact
      return unless File.exist?(dir)

      remove_locks
      # Without its last version gc would take every other one for garbage.
      tree
      before = size
      result = git(dir, "gc", "--quiet")
      raise Error, result.failure("cannot compact #{dir}") unless result.success?

      [before, size]
    end

    # Deletes every saved version: their size in bytes, or nil when there are none. The directory
    # leaves its place first: an interrupted deletion ends with the next command (Pairs#remove_copies).
    def clear
      return unless File.exist?(dir)

      bytes = size
      gone = temporary
      File.rename(dir, gone)
      FileUtils.rm_r(File.dirname(gone))
      bytes
    end

    private

    def git(dir, *args, &input)
      # A directory that always exists: the current one may have been removed.
      # LOCKS are the ones of the format "files". The variable and not --ref-format, which an older Git refuses.
      env = Diff::GIT_ENV.merge("GIT_DIR" => dir, "GIT_DEFAULT_REF_FORMAT" => "files")
      @repository.runner.run("git", *CONFIG, *args, chdir: "/", env:, &input)
    end

    # A new path in the directory that every command under the lock empties (Pairs#remove_copies): no
    # simulation, which keeps its copies there, runs at the same time.
    def temporary
      parent = Pairs.new(@repository).copies_dir
      Portable.mkdir_p(parent, mode: 0o700)
      File.join(parent, "history-#{SecureRandom.hex(8)}")
    end

    # The repository appears in its place whole, with a first commit without files: a missing branch
    # is then always a damage, and never a repository without versions.
    def create
      building = temporary
      Dir.mkdir(building, 0o700)
      result = git(building, "init", "--quiet", "--bare", "--template=", "--object-format=sha1", "--initial-branch=main", building)
      raise Error, result.failure("git init failed") unless result.success?

      commit(building, first: true)
      File.rename(building, dir)
    ensure
      FileUtils.rm_rf(File.dirname(building)) if building
    end

    # Under the lock of wt no other Git works here, but one that outlived a killed wt: at worst the
    # version that it was saving is lost, and the hub still holds it.
    def remove_locks = LOCKS.each { FileUtils.rm_f(File.join(dir, it)) }

    # The files of the last version under +paths+, or all of them: {path as bytes => [mode, SHA-1 of the blob]}.
    def tree(paths = [])
      result = git(dir, "--literal-pathspecs", "ls-tree", "-r", "-z", REF, "--", *paths)
      raise Error, result.failure("cannot read the last version in #{dir}") unless result.success?

      result.stdout.b.split("\0").to_h do |line|
        entry, path = line.split("\t", 2)
        [path, entry.split.values_at(0, 2)]
      end
    end

    # The files of the hub that are not in the last version as they are, {path => target of the link, or
    # nil for a file}, and the paths that the hub no longer has. The leftovers of a killed merge are not
    # shared files: the next synchronization moves them out of the hub.
    def changes(paths)
      saved = tree(paths)
      changed = {}
      Manifest.names(@repository.main_worktree, paths).each do |path, (type, target)|
        next if path.include?("/#{Leftovers::PREFIX}")

        entry = case type
        when "link" then ["120000", blob(StringIO.new(target), target.bytesize)]
        when "file" then open_file(path) { |file, size, mode| [mode, blob(file, size)] }
        end
        changed[path] = target if entry && saved.delete(path) != entry
      end
      [changed, saved.keys]
    end

    # The name that Git gives to the +size+ bytes of +io+. In pieces also because one update of
    # Digest::SHA1 with 2**29 bytes or more gives another digest (Ruby 4.0.7). A piece is no longer than
    # the file: the binary allocates all of it at every read. Never 0: such a read has no end of the file.
    def blob(io, size)
      digest = Digest::SHA1.new << "blob #{size}\0"
      piece = +""
      length = size.clamp(1, PIECE)
      digest << piece while io.read(length, piece)
      digest.hexdigest
    end

    # Yields a file of the hub, open, with its size and its mode for Git, and returns the value of the
    # block; nil when the file is no longer there. An agent may put a link or a pipe in its place at any
    # time: wt follows no link and waits for no pipe.
    def open_file(path)
      File.open(File.join(@repository.main_worktree.b, path), File::RDONLY | File::NOFOLLOW | File::NONBLOCK) do |file|
        stat = file.stat
        yield file.binmode, stat.size, (stat.mode.anybits?(0o100) ? "100755" : "100644") if stat.file?
      end
    rescue Errno::ENOENT, Errno::ENOTDIR
      nil
    end

    # One commit after the last one. The deletions come first: a file that is now a directory would
    # take the new files with it. "feature done" refuses a stream that wt did not finish.
    def commit(dir, changed: {}, deleted: [], worktree: nil, first: false)
      message = JSON.generate("version" => 1, "worktree" => worktree && Pairs.encode(worktree))
      result = git(dir, "fast-import", "--quiet") do |stdin|
        stdin << "feature done\ncommit #{REF}\ncommitter wt <wt@localhost> #{Time.now.to_i} +0000\ndata #{message.bytesize}\n#{message}\n"
        stdin << "from #{REF}^0\n" unless first
        deleted.each { stdin << "D #{quote(it)}\n" }
        stdin << "done\n" if changed.all? { |path, target| modify(stdin, path, target) }
      end
      return if result.success?

      # The report of the failure, which nothing would delete.
      Dir.glob("fast_import_crash_*", base: dir).each { FileUtils.rm_f(File.join(dir, it)) }
      raise Error, result.failure("git fast-import failed")
    end

    # Sends one file, and returns whether all of it went: an agent may cut it meanwhile, and the stream is
    # then no longer valid. A file that is gone is left out: the next save sees the deletion.
    def modify(stdin, path, target)
      send = lambda do |io, size, mode|
        stdin << "M #{mode} inline #{quote(path)}\ndata #{size}\n"
        IO.copy_stream(io, stdin, size) == size && stdin << "\n"
      end
      return send.call(StringIO.new(target), target.bytesize, "120000") if target

      open_file(path, &send) != false
    end

    # A path in the quotes of C, which hold any byte: as it is, a line break in a name would end the
    # command, and the rest of the name would be the next one.
    def quote(path) = "\"#{path.b.gsub(/[^\x20-\x21\x23-\x5b\x5d-\x7e]/n) { format("\\%03o", it.ord) }}\"".b

    def version(commit)
      # Git writes an empty line between two commits, and no patch ends with one. Never chomp, which
      # takes a carriage return of the file with the line break.
      commit = commit.delete_suffix("\n") if commit.end_with?("\n\n")
      header, patch = commit.split("\n", 2)
      seconds, message = header.delete_prefix("\x01").split(" ", 2)
      Version.new(time: Pairs.time(Time.at(seconds.to_i)), worktree: origin(message),
        patch: patch.to_s.split(/^(?=diff --git )/n).map { file_patch(it) }.join)
    end

    # The linked worktree that the +message+ of #commit names, or nil for the main worktree.
    def origin(message)
      case JSON.parse(message.to_s, symbolize_names: true)
      in {version: 1, worktree: nil} then nil
      in {version: 1, worktree: String => encoded} if Pairs.base64?(encoded) then Pairs.decode(encoded)
      end
    rescue JSON::ParserError, NoMatchingPatternError
      raise Error, "#{dir}: a saved version is not one that wt wrote"
    end

    # The patch of one file. The two names say everything about the first lines of Git, but for the
    # permissions; a file without them (empty, or with other permissions only) keeps the first line.
    def file_patch(patch)
      head, mark, hunks = patch.delete_suffix("\n").partition("\n@@ ".b)
      lines = head.split("\n")
      binary = lines.reject! { it.start_with?("Binary files ") }
      lines.reject! { it.start_with?("index ") }
      lines.shift unless mark.empty?
      body = "#{mark}#{hunks}".b
      body = "\nnot a text file: its content is not shown".b if binary || !MergeHelper.text?(body)
      ConflictRegistry.text("#{lines.join("\n")}#{body}\n")
    end

    # The space on the disk, as du counts it: most versions are files smaller than a block.
    def size = Dir.glob("**/*", File::FNM_DOTMATCH, base: dir).sum { File.lstat(File.join(dir, it)).blocks * 512 }
  end
end
