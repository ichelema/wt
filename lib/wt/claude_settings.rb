# frozen_string_literal: true

require "fileutils"
require "json"
require "securerandom"

module Wt
  # `wt hooks install [--local]`: writes the three hooks of Claude Code of the v1 into a settings file
  # of Claude Code, and finds them there for `wt doctor` (WT_PLAN.md, section 9; decisions of the user
  # of 2026-12-12 and 2026-12-18).
  module ClaudeSettings
    # The hooks of the v1: event, matcher (nil: none, the hook runs for every source) and command. The
    # command is `wt` from the PATH, without a path (D23).
    Hook = Data.define(:event, :matcher, :command)

    HOOKS = [
      Hook.new("SessionStart", nil, "wt hook session-start"),
      Hook.new("PreToolUse", "Bash", "wt hook pre-tool-use"),
      Hook.new("Stop", nil, "wt hook stop")
    ].freeze

    # The line of .git/info/exclude that hides the file of --local from `git status`.
    LOCAL_PATTERN = "/.claude/settings.local.json"

    LOCAL_FILE = ".claude/settings.local.json"
    private_constant :LOCAL_FILE

    # Claude Code reads a matcher made of these characters as a tool name or a list of names, and any
    # other matcher as a regular expression of JavaScript, which wt does not evaluate (hooks reference,
    # 2026-12-18).
    NAMES = /\A[A-Za-z0-9_\- ,|]+\z/
    private_constant :NAMES

    # +file+ is the settings file. +written+ says that the command wrote it. +hooks+ holds
    # [event, :added or :present] in the order of HOOKS. +exclude+ is nil without --local, otherwise
    # :added (LOCAL_PATTERN added to +exclude_file+), :ignored (Git ignores the file already),
    # :present (the line is there, and another rule of Git shows the file all the same) or :tracked
    # (Git tracks the file: git status shows it).
    Result = Data.define(:file, :written, :hooks, :exclude, :exclude_file)

    # Where a hook of HOOKS was found by `wt doctor`: +files+ lists the settings files that run it.
    Found = Data.define(:hook, :files)

    # Writes the missing hooks. Raises Error, and leaves the file as it is, when the file cannot be read
    # as the settings of Claude Code.
    def self.install(local:)
      repository = Repository.discover(current_directory) if local
      file = local ? local_file(repository) : global_file
      target, settings = load(file)
      exists = !settings.nil?
      settings ||= {}
      hooks = HOOKS.map do |hook|
        next [hook.event, :present] if present?(settings, hook)

        ((settings["hooks"] ||= {})[hook.event] ||= []) << group(hook)
        [hook.event, :added]
      end
      written = hooks.any? { it[1] == :added }
      # A file made read-only on purpose: the rename would replace it all the same.
      raise Error, "#{file} is not writable" if written && exists && !File.writable?(target)
      # The text first: a value that JSON cannot write back stops the command before any change.
      text = generate(file, settings) if written
      # Every run, also when the settings do not change: the line may be missing from an earlier run.
      exclude = exclude(repository) if local
      replace(file, target, text) if written
      Result.new(file:, written:, hooks:, exclude:, exclude_file: repository&.exclude_path)
    end

    # For `wt doctor`, without writing anything: the global settings file, then the local one of the
    # main worktree when +repository+ is not nil. Returns [Found per hook of HOOKS, problems], where
    # problems holds one message per file that cannot be read.
    def self.lookup(repository)
      problems = []
      files = []
      begin
        files << global_file
      rescue Error => e
        problems << e.message
      end
      files << local_file(repository) if repository
      read = files.filter_map do |file|
        settings = load(file)[1]
        [file, settings] if settings
      rescue Error => e
        problems << e.message
        nil
      end
      found = HOOKS.map { |hook| Found.new(hook:, files: read.filter_map { |file, settings| file if present?(settings, hook) }) }
      [found, problems]
    end

    # The file of --local, in the main worktree also when wt runs in a linked worktree.
    def self.local_file(repository) = File.join(repository.main_worktree, LOCAL_FILE)

    # Claude Code reads the settings of the user from $CLAUDE_CONFIG_DIR when it is set (decision of
    # the user of 2026-12-18). HOME and not Dir.home, which returns "" or "." for such a HOME.
    def self.global_file
      config = env("CLAUDE_CONFIG_DIR")
      return File.join(absolute("CLAUDE_CONFIG_DIR", config), "settings.json") unless config.empty?

      File.join(absolute("HOME", env("HOME")), ".claude", "settings.json")
    end

    # Under LC_ALL=C Ruby labels the variables as binary text: file names are UTF-8 bytes, as in exe/wt.
    def self.env(name) = ENV.fetch(name, "").dup.force_encoding(Encoding::UTF_8)

    def self.absolute(name, dir)
      return dir if File.absolute_path?(dir)

      raise Error, dir.empty? ? "#{name} is not set: wt cannot find the settings of Claude Code" : "#{name} is not an absolute path: #{dir}"
    end

    def self.current_directory
      Dir.pwd
    rescue SystemCallError => e
      raise Error, "cannot read the current directory: #{e.message}"
    end

    # Returns the file to read and write, which is the target of a symbolic link, and the settings,
    # nil when the file does not exist.
    def self.load(file)
      raise Error, "#{file} is a symbolic link to a missing file" if File.symlink?(file) && !File.exist?(file)
      return [file, nil] unless File.exist?(file)

      target = File.realpath(file).force_encoding(file.encoding)
      text = File.binread(target)
      # Without allow_duplicate_key the default gem json 2.18.0 keeps the last value of a repeated key
      # without a word (memory/ambiente.md).
      settings = JSON.parse(text.dup.force_encoding(Encoding::UTF_8), allow_duplicate_key: false)
      # json 2.18.0 also reads // and /* */ comments, whatever allow_comments says, and the file
      # written back would lose them; json 3 refuses them. Strict JSON has no slash outside a string.
      raise JSON::ParserError, "comments are not JSON" if text.gsub(/"(?:[^"\\]|\\.)*"/n, "").include?("/")
      check(file, settings)
      [target, settings]
    rescue JSON::ParserError => e
      raise Error, "#{file} is not valid JSON: #{e.message}"
    rescue SystemCallError => e
      raise Error, "cannot read #{file}: #{e.message}"
    end

    # The shape that wt reads and writes. Other events and keys are neither read nor changed.
    def self.check(file, settings)
      raise Error, "#{file}: the settings are not a JSON object" unless settings.is_a?(Hash)

      events = settings.fetch("hooks", {})
      raise Error, "#{file}: \"hooks\" is not a JSON object" unless events.is_a?(Hash)

      HOOKS.each do |hook|
        groups = events.fetch(hook.event, [])
        raise Error, "#{file}: \"hooks\".\"#{hook.event}\" is not a list" unless groups.is_a?(Array)
        next if groups.all? { it.is_a?(Hash) && it.fetch("hooks", []).is_a?(Array) }

        raise Error, "#{file}: a group of \"hooks\".\"#{hook.event}\" is not a JSON object with a list in \"hooks\""
      end
    end

    # A group whose matcher covers the event runs the exact command of the hook (decision of the user
    # of 2026-12-18): a command with a path or with more text is another command.
    def self.present?(settings, hook)
      settings.fetch("hooks", {}).fetch(hook.event, []).any? do |group|
        covers?(group["matcher"], hook) && group.fetch("hooks", []).any? do |entry|
          entry.is_a?(Hash) && entry["type"] == "command" && entry["command"].is_a?(String) &&
            entry["command"].scrub.strip == hook.command
        end
      end
    end

    def self.covers?(matcher, hook)
      return true if [nil, "", "*"].include?(matcher)
      return false unless hook.matcher && matcher.is_a?(String) && matcher.scrub.match?(NAMES)

      matcher.split(/[|,]/).map(&:strip).include?(hook.matcher)
    end

    def self.group(hook)
      group = {"hooks" => [{"type" => "command", "command" => hook.command}]}
      hook.matcher ? {"matcher" => hook.matcher, **group} : group
    end

    # A number out of range (1E400) or a string that is not UTF-8 is read but cannot be written back.
    def self.generate(file, settings)
      "#{JSON.pretty_generate(settings)}\n"
    rescue JSON::GeneratorError, EncodingError => e
      raise Error, "cannot write #{file}: #{e.message}"
    end

    def self.exclude(repository)
      return :tracked if repository.git("ls-files", "--error-unmatch", "--", LOCAL_FILE).success?
      return :ignored if repository.git("check-ignore", "-q", "--", LOCAL_FILE).success?

      Excludes.add(repository.exclude_path, [LOCAL_FILE]).empty? ? :present : :added
    rescue SystemCallError => e
      raise Error, "cannot write #{repository.exclude_path}: #{e.message}"
    end

    # A temporary file with a name of its own, then a rename over the target: Claude Code never reads
    # half a file, and the symbolic link that leads to the target stays a link.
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
        File.rename(temporary, target)
      ensure
        FileUtils.rm_f(temporary)
      end
    rescue SystemCallError => e
      raise Error, "cannot write #{file}: #{e.message}"
    end

    private_class_method :global_file, :env, :absolute, :current_directory, :load, :check, :present?, :covers?,
      :group, :generate, :exclude, :replace
  end
end
