# frozen_string_literal: true

require "fileutils"
require "json"
require "securerandom"

module Wt
  # The leftovers of an interrupted merge (WT_PLAN.md, section 7): the files that Unison writes next
  # to a file while the merge helper runs, .unison.merge1-<name> and the others. After a kill -9 of
  # Unison they stay in the replica, and the next run would propagate them as normal files (section
  # 14, E7 and E44). Before every run of Unison wt moves them to <state>/state/merge-leftovers/,
  # without deleting them; `wt status` and `wt sync --dry-run` only list them.
  #
  # So do the temporary files of a transfer that Unison did not finish, because the file changed
  # meanwhile or because Unison was killed (ICH-808). Unison never propagates them, but they would stay.
  module Leftovers
    PREFIX = ".unison.merge"

    # .unison.<name>.<hash>.unison.tmp, a file or a directory, where <hash> names the archive ar<hash> of
    # the pair for that replica (section 14, E67). Only the ones of the pairs of wt are leftovers:
    # the user may run a Unison of its own (decision of the user of 2026-12-23).
    TEMPORARY = /\A\.unison\..*\.(\h{32})\.unison\.tmp\z/mn

    # Unison cuts a name longer than this in the name of its temporary file (E67).
    NAME_KEPT = 50

    # The names next to a shared path that is a file: Unison writes them outside the shared path,
    # where it never propagates them, but `git status` shows them (decision of the user of 2026-12-15).
    SIBLINGS = %w[1 2 arch new1 new2 newarch].freeze

    # +root+ is the replica, +path+ the leftover relative to it, +moved_to+ the folder that holds it
    # now, or nil when wt only found it.
    Leftover = Data.define(:root, :path, :moved_to)

    # The leftovers in the shared +paths+ of the replica at +root+: inside a shared directory every
    # entry whose name starts with .unison.merge and every temporary file, without following a link
    # and without entering a leftover directory; next to a shared file the names of SIBLINGS, and next to
    # any shared path its temporary files, that Git does not track. Returns relative paths as bytes.
    def self.find(repository, root, paths)
      hashes = archive_hashes(repository)
      inside = []
      siblings = []
      paths.each do |path|
        directory = lstat(File.join(root.b, path.b))&.directory?
        walk(root.b, path.b, hashes, inside) if directory
        siblings.concat(siblings_of(root.b, path.b, directory ? [] : SIBLINGS, hashes))
      end
      inside + untracked(repository, root, siblings)
    end

    # Moves every leftover of +root+ into <state>/state/merge-leftovers/<time>-<hex>/, one folder each:
    # metadata.json with the replica and the path, then the leftover itself as +file+. Yields the
    # Leftover of each as soon as it moved, so that an error does not hide the ones before it. Raises
    # Error at the first one that wt cannot move: the run of Unison must not start, or it would
    # propagate it.
    def self.move(repository, root, paths)
      find(repository, root, paths).each do |path|
        yield Leftover.new(root:, path: utf8(path), moved_to: move_one(repository, root, path))
      end
    end

    # The leftovers that a command that writes would move, for `wt status` and `wt sync --dry-run`.
    def self.list(repository, root, paths)
      find(repository, root, paths).map { Leftover.new(root:, path: utf8(it), moved_to: nil) }
    end

    def self.lstat(full)
      File.lstat(full)
    rescue Errno::ENOENT, Errno::ENOTDIR
      nil
    end

    # The hashes in the names of the archives of every pair, as bytes. A pair that wt cannot read has none
    # here: its own synchronization reports it.
    def self.archive_hashes(repository)
      found = Dir.glob("*/ar*", base: File.join(repository.state_dir, "pairs"))
      found.map { File.basename(it) }.grep(Pairs::ARCHIVE) { it.delete_prefix("ar").b }
    end

    def self.temporary?(name, hashes) = hashes.include?(name[TEMPORARY, 1])

    def self.walk(root, relative, hashes, found)
      Dir.children(File.join(root, relative)).sort.each do |name|
        path = File.join(relative, name.b)
        if name.b.start_with?(PREFIX) || temporary?(name.b, hashes)
          found << path
        elsif lstat(File.join(root, path))&.directory?
          walk(root, path, hashes, found)
        end
      end
    rescue Errno::ENOENT, Errno::ENOTDIR
      # Removed while wt reads it: nothing left to move there.
    rescue SystemCallError => e
      raise Error, "cannot look for the leftovers of an interrupted merge in #{utf8(File.join(root, relative))}: #{utf8(e.message)}"
    end

    # The siblings are read from the directory of the shared file, never probed by name: a name too
    # long for the file system (the sibling of a long shared name) is simply not there, while a
    # directory that wt cannot read stops the search, as in walk.
    def self.siblings_of(root, path, kinds, hashes)
      dir, base = File.split(path)
      present = Dir.children(File.join(root, dir)).map(&:b).sort
      names = kinds.map { "#{PREFIX}#{it}-#{base}".b } & present
      kept = ".unison.#{base.byteslice(0, NAME_KEPT)}".b
      names += present.select { it.start_with?(kept) && temporary?(it, hashes) }
      names.map { (dir == ".") ? it : File.join(dir, it).b }
    rescue Errno::ENOENT, Errno::ENOTDIR
      # No directory, no sibling.
      []
    rescue SystemCallError => e
      raise Error, "cannot look for the leftovers of an interrupted merge in #{utf8(File.join(root, dir))}: #{utf8(e.message)}"
    end

    # The siblings that Git does not track: a tracked one, or a directory that holds a tracked file,
    # is code of the project, not a leftover. Git lists the files below a directory it is asked about.
    def self.untracked(repository, root, siblings)
      return [] if siblings.empty?

      result = repository.git("--literal-pathspecs", "ls-files", "-z", "--", *siblings, chdir: root)
      raise Error, result.failure("cannot list the files tracked by Git in #{root}") unless result.success?

      tracked = result.stdout.b.split("\0")
      siblings.reject { |sibling| tracked.any? { it == sibling || it.start_with?("#{sibling}/") } }
    end

    # The folder is written first: an interruption leaves at most a folder without its file, never a
    # leftover that is nowhere. Two leftovers never share a folder. A move that fails takes back its
    # folder, unless the leftover reached it: the next command would add a folder at every try.
    def self.move_one(repository, root, path)
      parent = File.join(repository.state_dir, "state", "merge-leftovers")
      Portable.mkdir_p(parent, mode: 0o700)
      folder = File.join(parent, "#{Time.now.utc.strftime("%Y%m%dT%H%M%SZ")}-#{SecureRandom.hex(4)}")
      Dir.mkdir(folder, 0o700)
      data = {"version" => 1, "root" => Pairs.encode(root), "path" => Pairs.encode(path), "time" => Pairs.now}
      File.write(File.join(folder, "metadata.json"), "#{JSON.pretty_generate(data)}\n", perm: 0o600)
      transfer(File.join(root.b, path), File.join(folder, "file"))
      folder
    rescue SystemCallError => e
      FileUtils.rm_rf(folder) if folder && !lstat(File.join(folder, "file"))
      raise Error, "cannot move the leftover of an interrupted merge #{utf8(File.join(root.b, path))} out of the " \
                   "replica: #{utf8(e.message)}; Unison did not run, or it would propagate it"
    end

    # A rename keeps the content and leaves no copy behind. Across file systems a regular file is
    # copied, a link created again and a directory, the temporary copy of a new one, copied with what it
    # holds; anything else stays where it is.
    def self.transfer(source, target)
      unlock(source) if lstat(source)&.directory?
      File.rename(source, target)
      File.chmod(0o600, target) if File.lstat(target).file?
    rescue Errno::EXDEV
      stat = File.lstat(source)
      if stat.symlink? then File.symlink(File.readlink(source), target)
      elsif stat.file? then copy(source, target)
      elsif stat.directory? then copy_directory(source, target)
      else raise Errno::EXDEV, "#{utf8(source)} is not a regular file, a link or a directory"
      end
      FileUtils.rm_r(source)
    end

    # The temporary copy of a directory has its permissions: without the write bit it cannot move, and
    # what it holds cannot be removed (E67). The names are joined as bytes: +dir+ is a path as bytes, and a
    # name as UTF-8 text would not join it when neither is ASCII. +dir+ must not be a link, which chmod
    # follows. For `wt prune` too.
    def self.unlock(dir)
      File.chmod(0o700, dir)
      Dir.children(dir).map { File.join(dir.b, it.b) }.each { unlock(it) if lstat(it)&.directory? }
    end

    def self.copy_directory(source, target)
      temporary = "#{target}.tmp"
      FileUtils.cp_r(source, temporary)
      File.rename(temporary, target)
    end

    # Opened without following a link and without blocking on a FIFO: under the lock nothing may wait.
    def self.copy(source, target)
      temporary = "#{target}.tmp"
      File.open(source, File::RDONLY | File::NOFOLLOW | File::NONBLOCK) do |input|
        File.open(temporary, File::WRONLY | File::CREAT | File::EXCL, 0o600) do |output|
          IO.copy_stream(input, output)
          output.fsync
        end
      end
      File.rename(temporary, target)
    end

    def self.utf8(bytes) = bytes.dup.force_encoding(Encoding::UTF_8)

    private_class_method :lstat, :archive_hashes, :temporary?, :walk, :siblings_of, :untracked, :move_one, :transfer, :copy,
      :copy_directory, :utf8
  end
end
