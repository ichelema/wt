# frozen_string_literal: true

require "fileutils"
require "securerandom"

module Wt
  # Replaces a file that other programs read: they never see half a file.
  module AtomicFile
    # A temporary file with a name of its own, then a rename over +target+, the real path that +file+
    # leads to: a symbolic link that leads to the target stays a link, and the target keeps its mode.
    # The block, when given, runs just before the rename: when it returns false the target is left as
    # it is and the method returns false.
    def self.replace(file, target, text)
      dir = File.dirname(target)
      FileUtils.mkdir_p(dir)
      mode = File.exist?(target) ? File.stat(target).mode & 0o7777 : 0o666 & ~File.umask
      temporary = File.join(dir, ".#{File.basename(target)}.wt-#{Process.pid}-#{SecureRandom.hex(4)}.tmp")
      File.open(temporary, File::WRONLY | File::CREAT | File::EXCL, 0o600) do |io|
        io.write(text)
        io.flush
        io.fsync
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
  end
end
