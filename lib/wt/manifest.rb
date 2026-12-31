# frozen_string_literal: true

require "digest"

module Wt
  # The shared files of one replica, read without changing anything: the type and the content of
  # every entry under the shared paths (WT_PLAN.md, sections 6 and 8). Two replicas hold the same
  # files when their manifests are equal; timestamps do not count.
  module Manifest
    # The largest file that .sha256 reads in one piece.
    WHOLE = 1 << 20

    # Returns { relative path => entry }, with the paths as bytes: a name may not be valid UTF-8.
    # An entry is ["file", SHA-256], ["directory"], ["link", target] or ["other"]. A shared path that
    # does not exist has no entry.
    def self.of(root, paths) = scan(root, paths, digest: true)

    # The same entries, with ["file"] for a file: only the names count, and no file is read.
    def self.names(root, paths) = scan(root, paths, digest: false)

    # The entries of .of, followed by the permissions that Unison compares (section 14, E50): what a
    # run of Unison can change.
    def self.states(root, paths) = scan(root, paths, digest: true, permissions: true)

    # What a synchronization changed, from the manifests of its two replicas +before+ and +after+ it:
    # {path => "create", "update" or "delete"}. They are the entries that changed in a replica and that
    # are now the same in both; a file that an agent changed meanwhile in one replica is not. A
    # directory is there only when nothing below it is; in the place of a file it is no file.
    def self.changes(before, after)
      hub, worktree = after
      paths = [*before, *after].flat_map(&:keys).uniq.select do |path|
        hub[path] == worktree[path] && before.any? { it[path] != hub[path] }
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

    def self.add(entries, root, relative, digest:, permissions: false)
      # The temporary files of a transfer: Unison never propagates them (section 14, E32).
      name = File.basename(relative)
      return if name.start_with?(".unison.") && name.end_with?(".unison.tmp")

      full = File.join(root, relative)
      # Not File.lstat: in the binary every question to a File::Stat reads the entry from the disk again.
      type = File.ftype(full)
      entry = case type
      when "link" then ["link", File.readlink(full).b]
      when "directory" then ["directory"]
      when "file" then digest ? ["file", sha256(full)] : ["file"]
      else ["other"]
      end
      entry << (File.lstat(full).mode & Unison::PERMISSIONS) if permissions && type != "link"
      entries[relative] = entry
      Dir.children(full).sort.each { add(entries, root, File.join(relative, it.b), digest:, permissions:) } if type == "directory"
    rescue Errno::ENOENT, Errno::ENOTDIR
      # Removed while wt reads it: the next comparison sees the replica as it is then.
    rescue SystemCallError => e
      # The message of the system quotes the binary path: as it is, it does not mix with UTF-8 text.
      raise Error, "cannot read #{utf8(full)}: #{utf8(e.message)}"
    end

    # In the binary Digest::SHA256.file allocates twice 16 KB for the smallest file: with thousands of
    # files the garbage collector took longer than the reading.
    def self.sha256(full)
      File.open(full, "rb") do |file|
        next Digest::SHA256.file(full).hexdigest if file.size > WHOLE

        Digest::SHA256.hexdigest(file.read)
      end
    end

    def self.utf8(text) = text.dup.force_encoding(Encoding::UTF_8).scrub

    private_class_method :scan, :add, :sha256, :utf8
  end
end
