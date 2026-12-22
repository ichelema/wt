# frozen_string_literal: true

require "digest"

module Wt
  # The shared files of one replica, read without changing anything: the type and the content of
  # every entry under the shared paths (WT_PLAN.md, sections 6 and 8). Two replicas hold the same
  # files when their manifests are equal; timestamps do not count.
  module Manifest
    # Returns { relative path => entry }, with the paths as bytes: a name may not be valid UTF-8.
    # An entry is ["file", SHA-256], ["directory"], ["link", target] or ["other"]. A shared path that
    # does not exist has no entry.
    def self.of(root, paths) = scan(root, paths, digest: true)

    # The same entries, with ["file"] for a file: only the names count, and no file is read.
    def self.names(root, paths) = scan(root, paths, digest: false)

    # The entries of .of, followed by the permissions that Unison compares (section 14, E50): what a
    # run of Unison can change.
    def self.states(root, paths) = scan(root, paths, digest: true, permissions: true)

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
      stat = File.lstat(full)
      entry = if stat.symlink? then ["link", File.readlink(full).b]
      elsif stat.directory? then ["directory"]
      elsif stat.file? then digest ? ["file", Digest::SHA256.file(full).hexdigest] : ["file"]
      else ["other"]
      end
      entry << (stat.mode & Unison::PERMISSIONS) if permissions && !stat.symlink?
      entries[relative] = entry
      Dir.children(full).sort.each { add(entries, root, File.join(relative, it.b), digest:, permissions:) } if stat.directory?
    rescue Errno::ENOENT, Errno::ENOTDIR
      # Removed while wt reads it: the next comparison sees the replica as it is then.
    rescue SystemCallError => e
      # The message of the system quotes the binary path: as it is, it does not mix with UTF-8 text.
      raise Error, "cannot read #{utf8(full)}: #{utf8(e.message)}"
    end

    def self.utf8(text) = text.dup.force_encoding(Encoding::UTF_8).scrub

    private_class_method :scan, :add, :utf8
  end
end
