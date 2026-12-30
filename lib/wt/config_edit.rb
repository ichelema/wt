# frozen_string_literal: true

require "digest"

module Wt
  # `wt config edit` (WT_PLAN.md, section 3; ICH-802): the one interactive command of wt. The editor of Git
  # opens a draft, a copy of config.yml, without the lock; the text becomes the configuration only when
  # `wt config validate` would accept it. Otherwise the configuration in use stays, and so does the
  # draft (decisions of the user of 2026-12-22).
  #
  # The name of a draft says which config.yml it started from: the next edit goes on with the draft of
  # the current one, also after a closed terminal, and never brings an older configuration back. A draft
  # that opens again counts only when the editor saves it, also without a change: an editor closed
  # without saving, or one that shows nothing, confirms no text (decision of the user of 2026-12-22).
  class ConfigEdit
    DRAFT = /\Aconfig\.draft-\h{12}\.yml\z/

    # The block receives the lines to show before the editor opens.
    def initialize(&say)
      @say = say
    end

    # The lines to show at the end.
    def run
      @repository = Repository.discover(Portable.pwd)
      @file = @repository.config_path
      raise Error, Sync::NOT_INITIALIZED unless File.file?(@file)

      @was = File.binread(@file)
      @draft = File.join(@repository.state_dir, "config.draft-#{Digest::SHA256.hexdigest(@was)[0, 12]}.yml")
      editor = git_editor
      earlier = open_draft
      before = stamp
      edit(editor, earlier)
      bytes = File.binread(@draft)
      finish(bytes, saved: bytes != earlier || stamp != before)
    rescue SystemCallError => e
      raise Error, "cannot edit the configuration: #{e.message}"
    end

    private

    # The editor of git commit, which Git runs with a shell (decision of the user of 2026-12-22).
    def git_editor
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
        @say.call("Save it to use it, also without a change")
        return File.binread(@draft)
      end

      File.open(@draft, File::WRONLY | File::CREAT | File::EXCL | File::BINARY, 0o600) { it.write(@was) }
      nil
    end

    # What changes when an editor saves the draft, in place or with a new file.
    def stamp = File.stat(@draft).then { [it.ino, it.mtime] }

    # Runs the editor with the terminal of wt. An editor that fails leaves the draft as it was before.
    # Ctrl-C belongs to the editor: a handler, and not IGNORE, which the editor would inherit. The shell needs
    # one too: dash waits for the editor, then would end on the same Ctrl-C, and wt would drop the draft.
    def edit(editor, earlier)
      previous = trap("INT") {}
      begin
        done = system("sh", "-c", "trap : INT\n#{editor} \"$@\"", editor, @draft)
        status = Process.last_status
      ensure
        trap("INT", previous)
      end
      return if done

      earlier ? File.binwrite(@draft, earlier) : File.unlink(@draft)
      how = status&.exitstatus ? "exited with #{status.exitstatus}" : "was stopped"
      raise Error, "the editor '#{editor}' #{how}: #{@file} did not change"
    end

    def finish(bytes, saved:)
      # As for git commit, an empty text means that the user gave up.
      return discard("the text is empty") if bytes.strip.empty?

      if bytes == @was
        lines = discard("nothing changed")
        check(bytes, @file)
        return lines
      end

      change = apply(bytes, saved:)
      unless change
        return ["#{@file} did not change: the editor did not save the draft. Your text is in #{@draft}: " \
                "run 'wt config edit' and save it to use it, or save an empty text to give up"]
      end

      File.unlink(@draft)
      ["Wrote #{@file}", "Shared paths: #{change.paths.join(", ")}", *change.lines]
    end

    def discard(why)
      File.unlink(@draft)
      ["#{@file} did not change: #{why}"]
    end

    # As `wt config validate`. The change checks again under the lock, whose timeout comes from here.
    def check(bytes, label) = Config.parse(bytes, label).tap { SharedPaths.validate!(it.paths, @repository) }

    # The Change, or nil for a valid text that the editor did not save.
    def apply(bytes, saved:)
      timeout = check(bytes, @draft).lock_timeout_seconds
      return unless saved

      Lock.hold(@repository.lock_path, timeout:) do
        repository = Repository.discover(@repository.toplevel, runner: @repository.runner)
        SharedPaths.new(repository).change(was: @was, bytes:, label: @draft)
      end
    rescue SharedPaths::Changed => e
      # Not this draft again: it would bring the older configuration back.
      raise e.class, "#{e.message}. Your text is in #{@draft}"
    rescue Error => e
      raise e.class, "#{e.message}\n#{@file} did not change. Your text is in #{@draft}: run 'wt config edit' to go on with it"
    end
  end
end
