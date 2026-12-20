# frozen_string_literal: true

require "fileutils"
require "securerandom"

module Wt
  # Replaces a file that other programs read: they never see half a file.
  module AtomicFile
    # A temporary file with a name of its own, then a rename over +target+, the real path that +file+
    # leads to: a symbolic link that leads to the target stays a link, and the target keeps its mode,
    # its group and, for root, its owner. ACLs, extended attributes and hard links are not kept
    # (decision of the user of 2026-12-20).
    # The block, when given, runs just before the rename: when it returns false the target is left as
    # it is and the method returns false.
    def self.replace(file, target, text)
      dir = File.dirname(target)
      FileUtils.mkdir_p(dir)
      stat = File.stat(target) if File.exist?(target)
      mode = stat ? stat.mode & 0o7777 : 0o666 & ~File.umask
      temporary = File.join(dir, ".#{File.basename(target)}.wt-#{Process.pid}-#{SecureRandom.hex(4)}.tmp")
      File.open(temporary, File::WRONLY | File::CREAT | File::EXCL, 0o600) do |io|
        io.write(text)
        io.flush
        io.fsync
        # chown may clear the setuid and setgid bits: the mode comes after it.
        keep_owner(io, stat) if stat
        io.chmod(mode)
        return false if block_given? && !yield

        File.rename(temporary, target)
        true
      ensure
        FileUtils.rm_f(temporary)
      end
    rescue SystemCallError => e
      raise Error, "cannot write #{file}: #{e.message}"
    end

    # Only root gives a file to another user; any user gives it a group it belongs to. Otherwise the
    # file keeps the owner and the group of the process.
    def self.keep_owner(io, stat)
      io.chown(stat.uid, stat.gid)
    rescue Errno::EPERM
      begin
        io.chown(-1, stat.gid)
      rescue Errno::EPERM
        nil
      end
    end

    private_class_method :keep_owner
  end
end
