# frozen_string_literal: true

require "digest"

module Wt
  # `wt config edit` (WT_PLAN.md, section 3; ICH-802): the one interactive command of wt. The editor of Git
  # opens a draft, a copy of config.yml, without the lock; the text becomes the configuration only when
  # `wt config validate` would accept it. Otherwise the configuration in use stays, and so does the
  # draft (decisions of the user of 2026-12-22).
  #
  # The name of a draft says which config.yml it started from: the next edit goes on with the draft of
  # the current one, also after a closed terminal, and never brings an older configuration back.
  class ConfigEdit
    DRAFT = /\Aconfig\.draft-\h{12}\.yml\z/

    # +change+ is the SharedPaths::Change, or nil when nothing was written; +note+ says why.
    Report = Data.define(:file, :change, :note)

    # The block receives the lines to show before the editor opens.
    def initialize(&say)
      @say = say
    end

    def run
      @repository = Repository.discover(Dir.pwd)
      @file = @repository.config_path
      raise Error, Sync::NOT_INITIALIZED unless File.file?(@file)

      @was = File.binread(@file)
      @draft = File.join(@repository.state_dir, "config.draft-#{Digest::SHA256.hexdigest(@was)[0, 12]}.yml")
      editor = editor()
      earlier = open_draft
      edit(editor, earlier)
      finish(File.binread(@draft))
    rescue SystemCallError => e
      raise Error, "cannot edit the configuration: #{e.message}"
    end

    private

    # The editor of git commit, which Git runs with a shell (decision of the user of 2026-12-22).
    def editor
      result = @repository.git("var", "GIT_EDITOR")
      return result.stdout.chomp if result.success?

      raise Error, result.failure("Git finds no editor: set GIT_EDITOR, core.editor, VISUAL or EDITOR")
    end

    # Makes the draft, unless one that started from the same config.yml is there: returns its content then.
    def open_draft
      Dir.children(@repository.state_dir).grep(DRAFT).map { File.join(@repository.state_dir, it) }.each do |path|
        # What a wt killed after it wrote config.yml left.
        next File.unlink(path) if File.binread(path) == @was

        @say.call("An older draft is in #{path}: config.yml changed after it. Delete it when you no longer need it") if path != @draft
      end
      if File.exist?(@draft)
        @say.call("Opening the draft of the last 'wt config edit': #{@draft}")
        return File.binread(@draft)
      end

      File.open(@draft, File::WRONLY | File::CREAT | File::EXCL | File::BINARY, 0o600) { it.write(@was) }
      nil
    end

    # Runs the editor with the terminal of wt. An editor that fails leaves the draft as it was before.
    # Ctrl-C belongs to the editor: a handler, and not IGNORE, which the editor would inherit.
    def edit(editor, earlier)
      previous = trap("INT") {}
      begin
        done = system("sh", "-c", "#{editor} \"$@\"", editor, @draft)
        status = Process.last_status
      ensure
        trap("INT", previous)
      end
      return if done

      earlier ? File.binwrite(@draft, earlier) : File.unlink(@draft)
      how = status&.exitstatus ? "exited with #{status.exitstatus}" : "was stopped"
      raise Error, "the editor '#{editor}' #{how}: #{@file} did not change"
    end

    def finish(bytes)
      # As for git commit, an empty text means that the user gave up.
      return discard("the text is empty") if bytes.strip.empty?

      File.unlink(@draft) if bytes == @was
      change = apply(bytes)
      return Report.new(file: @file, change: nil, note: "nothing changed") if bytes == @was

      File.unlink(@draft)
      Report.new(file: @file, change:, note: nil)
    rescue SharedPaths::Changed => e
      # Not this draft again: it would bring the older configuration back.
      raise e.class, "#{e.message}. Your text is in #{@draft}"
    rescue Error => e
      raise unless File.exist?(@draft)

      raise e.class, "#{e.message}\n#{@file} did not change. Your text is in #{@draft}: run 'wt config edit' to go on with it"
    end

    def discard(note)
      File.unlink(@draft)
      Report.new(file: @file, change: nil, note:)
    end

    # Checks the text before the lock too: its timeout comes from there.
    def apply(bytes)
      label = (bytes == @was) ? @file : @draft
      config = Config.parse(bytes, label)
      SharedPaths.validate!(config.paths, @repository)
      return if bytes == @was

      Lock.hold(@repository.lock_path, timeout: config.lock_timeout_seconds) do
        repository = Repository.discover(@repository.toplevel, runner: @repository.runner)
        SharedPaths.new(repository).change(was: @was, bytes:, label:)
      end
    end
  end
end
