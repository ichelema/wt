# frozen_string_literal: true

require "digest"

module Wt
  # The shared files of one replica, read without changing anything: the type and the content of
  # every entry under the shared paths (WT_PLAN.md, sections 6 and 8). Two replicas hold the same
  # files when their manifests are equal; timestamps do not count.
  module Manifest
    # The largest file that wt reads in one piece, and the size of the pieces of a larger one. In the binary every
    # piece is a new allocation: with pieces of 1 MB `wt status` took 8 % longer on a file of 300 MB.
    WHOLE = 1 << 20
    PIECE = 1 << 16

    # Returns { relative path => entry }, with the paths as bytes: a name may not be valid UTF-8.
    # An entry is ["file", SHA-256], ["directory"], ["link", target] or ["other"]. A shared path that
    # does not exist has no entry.
    def self.of(root, paths) = scan(root, paths, digest: true)

    # The same entries, with ["file"] for a file: only the names count, and no file is read.
    def self.names(root, paths) = scan(root, paths, digest: false)

    # The entries of .of, followed by the permissions that Unison compares (section 14, E50): what a
    # run of Unison can change.
    def self.states(root, paths) = scan(root, paths, digest: true, permissions: true)

    # [the entries of .states, {path => SHA-1}] from one reading: the names that Git gives to the content of
    # every file and to the target of every link are for Versions.
    def self.states_and_blobs(root, paths)
      blobs = {}
      [scan(root, paths, digest: true, permissions: true, blobs:), blobs]
    end

    # An entry of .states without the permissions: the one of .of.
    def self.content(entry) = entry&.grep(String)

    # What a synchronization changed, from the manifests of its two replicas +before+ and +after+ it:
    # {path => "create", "update" or "delete"}. They are the entries that changed in a replica, that are now the
    # same in both and for which the block says that Unison transferred them: what an agent changed meanwhile is
    # not there. A directory is there only when nothing below it is; in the place of a file it is no file.
    def self.changes(before, after)
      hub, worktree = after
      paths = [*before, *after].flat_map(&:keys).uniq.select do |path|
        hub[path] == worktree[path] && before.any? { it[path] != hub[path] } && yield(path)
      end
      parents = paths.to_set { File.dirname(it) }
      paths.sort.each_with_object({}) do |path, changes|
        entries = [hub, *before].map { it[path] }
        files = entries.map { it unless it&.first == "directory" }
        next if files.none? && parents.include?(path)

        now, *was = files.any? ? files : entries
        changes[path] = if now.nil? then "delete"
        elsif was.any?(&:nil?) then "create"
        else "update"
        end
      end
    end

    def self.scan(root, paths, **options)
      entries = {}
      paths.each { add(entries, root.b, it.b, **options) }
      entries
    end

    # The entries named .git: a Git repository, or the .git file of a worktree or a submodule.
    def self.git_entries(manifest)
      manifest.keys.select { File.basename(it).casecmp?(".git") }
    end

    def self.add(entries, root, relative, digest:, permissions: false, blobs: nil)
      # The temporary files of a transfer: Unison never propagates them (section 14, E32).
      name = File.basename(relative)
      return if name.start_with?(".unison.") && name.end_with?(".unison.tmp")

      full = File.join(root, relative)
      # Not File.lstat: in the binary every question to a File::Stat reads the entry from the disk again.
      type = File.ftype(full)
      entry = case type
      when "link" then ["link", File.readlink(full).b]
      when "directory" then ["directory"]
      when "file" then digest ? file_entry(full, relative, permissions, blobs) : ["file"]
      else ["other"]
      end
      blobs[relative] = blob(entry.last) if blobs && type == "link"
      entry << (File.lstat(full).mode & Unison::PERMISSIONS) if permissions && type != "link" && type != "file"
      entries[relative] = entry
      Dir.children(full).sort.each { add(entries, root, File.join(relative, it.b), digest:, permissions:, blobs:) } if type == "directory"
    rescue Errno::ENOENT, Errno::ENOTDIR
      # Removed while wt reads it: the next comparison sees the replica as it is then.
    rescue SystemCallError => e
      # The message of the system quotes the binary path: as it is, it does not mix with UTF-8 text.
      raise Error, "cannot read #{utf8(full)}: #{utf8(e.message)}"
    end

    # What one opening of a file says of it: its entry and, in +blobs+, the name of its content.
    def self.file_entry(full, relative, permissions, blobs)
      File.open(full, "rb") do |file|
        sha256, name = digests(file, blobs)
        blobs[relative] = name if blobs
        entry = ["file", sha256]
        entry << (file.stat.mode & Unison::PERMISSIONS) if permissions
        entry
      end
    end

    # The SHA-256 of +file+ and, with +blobs+, its name for Git. A file up to WHOLE goes to each digest in one
    # call: in the binary every piece is a new allocation, and with thousands of files they took longer than the
    # reading. A larger one never enters the memory whole, and one update of Digest::SHA1 with 2**29 bytes or
    # more gives another digest (Ruby 4.0.7).
    def self.digests(file, blobs)
      if file.size <= WHOLE
        content = file.read
        return [Digest::SHA256.hexdigest(content), (blob(content) if blobs)]
      end

      sha256 = Digest::SHA256.new
      sha1 = Digest::SHA1.new << "blob #{file.size}\0" if blobs
      piece = +""
      while file.read(PIECE, piece)
        sha256 << piece
        sha1 << piece if sha1
      end
      [sha256.hexdigest, sha1&.hexdigest]
    end

    # The name that Git gives to +content+, the bytes of a file or the target of a link.
    def self.blob(content) = Digest::SHA1.hexdigest("blob #{content.bytesize}\0".b << content)

    def self.utf8(text) = text.dup.force_encoding(Encoding::UTF_8).scrub

    private_class_method :scan, :add, :file_entry, :digests, :blob, :utf8
  end
end
