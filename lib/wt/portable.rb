# frozen_string_literal: true

module Wt
  # What Ruby and a binary made by Spinel (https://github.com/matz/spinel) do in two ways.
  module Portable
    # Raises when the current directory was removed: Spinel returns "" there.
    def self.pwd
      dir = Dir.pwd
      raise Errno::ENOENT, "getcwd" if dir.empty?

      dir
    end

    # FileUtils.mkdir_p, also for a path that is not valid UTF-8, which the one of Spinel refuses.
    # Every directory that it creates gets +mode+, whatever the umask is.
    def self.mkdir_p(path, mode: nil)
      return if File.directory?(path)

      parent = File.dirname(path)
      mkdir_p(parent, mode:) unless parent == path
      begin
        Dir.mkdir(path, mode || 0o777)
        File.chmod(mode, path) if mode
      rescue SystemCallError
        raise unless File.directory?(path)
      end
    end
  end
end
