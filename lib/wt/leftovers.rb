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
  module Leftovers
    PREFIX = ".unison.merge"

    # The names next to a shared path that is a file: Unison writes them outside the shared path,
    # where it never propagates them, but `git status` shows them (decision of the user of 2026-12-15).
    SIBLINGS = %w[1 2 arch new1 new2 newarch].freeze

    # +root+ is the replica, +path+ the leftover relative to it, +moved_to+ the folder that holds it
    # now, or nil when wt only found it.
    Leftover = Data.define(:root, :path, :moved_to)

    # The leftovers in the shared +paths+ of the replica at +root+: inside a shared directory every
    # entry whose name starts with .unison.merge, without following a link and without entering a
    # leftover directory; next to a shared file the names of SIBLINGS that Git does not track.
    # Returns relative paths as bytes.
    def self.find(repository, root, paths)
      inside = []
      siblings = []
      paths.each do |path|
        if lstat(File.join(root.b, path.b))&.directory?
          walk(root.b, path.b, inside)
        else
          siblings.concat(siblings_of(root.b, path.b))
        end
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

    def self.walk(root, relative, found)
      Dir.children(File.join(root, relative)).sort.each do |name|
        path = File.join(relative, name.b)
        if name.b.start_with?(PREFIX)
          found << path
        elsif lstat(File.join(root, path))&.directory?
          walk(root, path, found)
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
    def self.siblings_of(root, path)
      dir = File.dirname(path)
      present = Dir.children(File.join(root, dir)).map(&:b)
      SIBLINGS.filter_map do |kind|
        name = "#{PREFIX}#{kind}-#{File.basename(path)}".b
        next unless present.include?(name)

        (dir == ".") ? name : File.join(dir, name)
      end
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
      FileUtils.mkdir_p(parent, mode: 0o700)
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
    # copied and a link created again; anything else stays where it is.
    def self.transfer(source, target)
      File.rename(source, target)
      File.chmod(0o600, target) if File.lstat(target).file?
    rescue Errno::EXDEV
      stat = File.lstat(source)
      if stat.symlink? then File.symlink(File.readlink(source), target)
      elsif stat.file? then copy(source, target)
      else raise Errno::EXDEV, "#{utf8(source)} is not a regular file or a link"
      end
      File.unlink(source)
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

    private_class_method :lstat, :walk, :siblings_of, :untracked, :move_one, :transfer, :copy, :utf8
  end
end
