# frozen_string_literal: true

require "test_helper"
require_relative "../support/git_sandbox"
require_relative "../support/wt_command"
require_relative "../support/hostile_paths"

# `wt config show`, `edit`, `validate` and `wt tracked` (ICH-802; WT_PLAN.md, sections 3 and 4) with real
# Git worktrees and the real Unison. The editor is a script of the test.
class ConfigCommandTest < Minitest::Test
  include GitSandbox
  include WtCommand
  include HostilePaths

  BACKTRACE = /\.rb:\d+:in /
  DEFAULT = "version: 1\npaths:\n- CLAUDE.md\n- handoff.md\n- memory\nmax_passes: 5\nlock_timeout_seconds: 30\nauto_merge_text: true\n"
  READERS = [%w[config show], %w[config validate], %w[tracked]].freeze

  def setup
    @main = create_repo("repo")
    assert_equal 0, wt("init", dir: @main).first
    @tree = add_worktree(@main, File.join(sandbox, "tree"), "--detach")
    @state = File.join(@main, ".git", "unison")
    @config = File.join(@state, "config.yml")
    @exclude = File.join(@main, ".git", "info", "exclude")
  end

  def configure(text) = File.write(@config, text)

  # `wt config edit` with an editor that runs +script+ on the draft, "$1".
  def edit(script, dir: @main, env: {})
    editor = write_file(sandbox, "editor.sh", "#!/bin/sh\n#{script}\n")
    File.chmod(0o755, editor)
    wt("config", "edit", dir:, env: {"GIT_EDITOR" => editor, **env})
  end

  def drafts = Dir.glob("config.draft-*", base: @state).map { File.join(@state, it) }

  def block = File.read(@exclude)[/^# BEGIN wt-sync.*?\n(.*)^# END wt-sync/m, 1]

  def assert_the_editor_handles_ctrl_c(env = {})
    assert_equal [0, ""], ctrl_c_in("trap 'echo \"# caught\" >> \"$1\"; exit 0' INT", env)
    assert_equal "#{DEFAULT}# caught\n", File.read(@config)
  end

  # Presses Ctrl-C while `wt config edit` waits for an editor that first runs the shell code +script+.
  # Returns [exit status, stderr] of wt.
  def ctrl_c_in(script, env = {})
    editor = write_file(sandbox, "editor.sh", "#!/bin/sh\n#{script}\ntouch '#{sandbox}/open'\nwhile :; do sleep 0.05; done\n")
    File.chmod(0o755, editor)
    err = File.join(sandbox, "err")
    pid = Process.spawn(clean_env.merge("GIT_EDITOR" => editor, **env), *wt_command("config", "edit"), chdir: @main,
      unsetenv_others: true, pgroup: true, out: File::NULL, err:)
    sleep 0.01 until File.exist?(File.join(sandbox, "open"))
    Process.kill(:INT, -pid)
    _, status = Process.wait2(pid)
    [status.exitstatus, File.read(err)]
  end

  def test_show_prints_the_values_in_use_and_marks_the_defaults
    configure("# mine\nversion: 1\npaths: [./memory/, memory/sub, 'a: b', docs è]\nmax_passes: 3\n")
    expected = "# #{@config}\nversion: 1\npaths:\n- memory\n- 'a: b'\n- docs è\nmax_passes: 3\nlock_timeout_seconds: 30 # default\nauto_merge_text: true # default\n"

    [@main, @tree].each { assert_equal [0, expected, ""], wt("config", "show", dir: it) }
    configure(expected)

    assert_equal [0, expected.gsub(" # default", ""), ""], wt("config", "show", dir: @main)
    assert_equal [0, "memory\na: b\ndocs è\n", ""], wt("tracked", dir: @tree)
  end

  def test_validate_lists_every_path_that_a_synchronization_would_refuse
    assert_equal [0, "#{@config} is valid. Shared paths: 3, checked in 2 worktrees\n", ""], wt("config", "validate", dir: @tree)
    # Tracked in the branch of the linked worktree alone; a Git repository inside a path; a link.
    write_file(@tree, "handoff.md", "h\n")
    git(@tree, "add", "-f", "handoff.md")
    git(sandbox, "init", "-q", File.join(@main, "memory", "nested"))
    File.symlink("CLAUDE.md", File.join(@main, "link"))
    configure("version: 1\npaths: [CLAUDE.md, handoff.md, memory, link, ../out, /abs, .git/x]\n")
    before = frozen
    expected = "wt: invalid shared paths:\n  handoff.md: is tracked by Git in #{@tree}\n  " \
               "memory: contains a Git repository (memory/nested/.git in #{@main})\n  link: is a symbolic link\n  " \
               "../out: has a '..' segment\n  /abs: is an absolute path\n  .git/x: has a '.git' segment\n"

    [@main, @tree].each { assert_equal [20, "", expected], wt("config", "validate", dir: it) }
    # The list is there to be corrected.
    assert_equal [0, "CLAUDE.md\nhandoff.md\nmemory\nlink\n../out\n/abs\n.git/x\n", ""], wt("tracked", dir: @main)
    assert_equal before, frozen
  end

  # ConfigOutline reads the file line by line beside the YAML loader: both must see the same list, in the
  # gem and in a binary, whose loader is another program (ICH-842).
  def test_every_command_reads_one_list_or_refuses_the_file
    list = "version: 1\npaths:\n  - memory\n"
    form = "wt reads one form of this file: each \"key: value\" on a line of its own, without braces, tags or anchors on the keys"
    twice = "key \"paths\" appears more than once"
    documents = "must contain one YAML document"
    {
      "#{list}# x\u2028paths: [evil]\n" => twice, "#{list}# x\u2029paths: [evil]\n" => twice, "#{list}# x\u0085paths: [evil]\n" => twice,
      "#{list}\"p\\x61ths\": [evil]\n" => twice, "#{list}<<: {paths: [evil]}\n" => "the merge key '<<' is not allowed",
      "#{list}---\n" => documents, "#{list}# x\u2028---\u2028paths: [evil]\n" => documents, "#{list}...\n---\n#{list}" => documents,
      "{version: 1, paths: [memory]}\n" => form, "{\n  \"version\": 1,\n  \"paths\": [\"memory\"]\n}\n" => form, "? version\n: 1\n? paths\n: [memory]\n" => form,
      "# unit\xE0\n#{list}".b => "invalid configuration: the text is not valid UTF-8", "\xFF\xFEv\x00\x00\xD8a\x00".b => "invalid configuration: ",
      "- memory\n" => "must be a YAML mapping"
    }.each do |text, problem|
      File.binwrite(@config, text)
      [*READERS, %w[status], %w[sync]].each do |command|
        code, out, err = wt(*command, dir: @main)

        assert_equal [20, ""], [code, out], [command, text].inspect
        assert_equal "wt: #{@config}: #{problem}", err.b[0, "wt: #{@config}: #{problem}".bytesize].force_encoding(Encoding::UTF_8), text.inspect
        refute_match BACKTRACE, err.b
      end
    end
    ["version: 1\npaths: [\n  memory\n]\n", "\uFEFF#{list}", list.gsub("\n", "\r\n"), list.tr("\n", "\r"), "%YAML 1.1\n---\n#{list}...\n# end\n"].each do |text|
      File.binwrite(@config, text)

      assert_equal [0, "memory\n", ""], wt("tracked", dir: @main), text.inspect
    end
  end

  # What the loader of a binary cannot build and the one of Ruby can, or refuses in another way: an exit code
  # of wt, never the error of the loader. A number over 64 bits is a valid timeout for the gem alone.
  def test_a_value_that_a_loader_cannot_build
    configure("version: 1\npaths: [memory]\nlock_timeout_seconds: 99999999999999999999\n")
    number = wt("tracked", dir: @main)
    loading = %w[tracked status doctor]
    ["version: 1\npaths: !!omap [a: 1]\n", "version: 1\npaths: !!set {a}\n", "version: 1\npaths: [a]\nmax_passes: !!float x\n",
      "!!str\nversion: 1\npaths: [a]\n", "version: 1\npaths:\n  - |\n    - 99999999999999999999\n"].each do |text|
      configure(text)
      loading.each do |command|
        code, out, err = wt(command, dir: @main)

        assert_equal 20, code, [command, text].inspect
        assert_includes "#{out}#{err}", "#{@config}: ", text
        refute_match(/\.rb:\d+:in [`']<|\((?:\w+::)*\w+Error\)$/, err, text)
      end
    end

    if Native::BINARY
      assert_equal [20, ""], number.first(2)
      assert_match(/\Awt: #{Regexp.escape(@config)}: invalid configuration: /, number.last)
    else
      assert_equal [0, "memory\n", ""], number
    end
  end

  def test_a_file_that_is_not_valid_stops_the_commands_that_read_it
    {
      "paths: [\n" => "invalid configuration: ",
      "version: 1\npaths: [a]\nmax_pases: 3\n" => "unknown key \"max_pases\"",
      "version: 1\npaths: [a]\npaths: [b]\n" => "key \"paths\" appears more than once",
      "version: 1\npaths: [a, 1, '', \"b\\nc\"]\n" => "line breaks; not valid: 1, \"\", \"b\\nc\"",
      "version: 1\npaths: [a]\nmax_passes: 0\n" => "max_passes must be an integer"
    }.each do |text, message|
      configure(text)
      READERS.each do |command|
        code, out, err = wt(*command, dir: @tree)

        assert_equal [20, ""], [code, out], text
        assert err.start_with?("wt: #{@config}: "), err
        assert_includes err, message
      end
    end
    File.chmod(0, @config)
    READERS.each { |command| assert_match(/\Awt: cannot read #{Regexp.escape(@config)}/, wt(*command, dir: @main)[2]) }
  end

  def test_edit_writes_a_valid_text_and_the_exclusions
    File.chmod(0o640, @config)
    code, out, err = edit(%(sed -i 's/^- memory$/- docs # new/' "$1"), dir: @tree)

    assert_equal [0, ""], [code, err]
    assert_equal "Wrote #{@config}\nShared paths: CLAUDE.md, handoff.md, docs\n" \
                 "Removed from #{@exclude}: /memory. Git shows these paths again\n", out
    assert_equal DEFAULT.sub("- memory\n", "- docs # new\n"), File.read(@config)
    assert_equal 0o640, File.stat(@config).mode & 0o777
    assert_equal "/CLAUDE.md\n/handoff.md\n/docs\n", block
    assert_empty drafts
    assert_equal 0, wt("doctor", dir: @main).first
  end

  # Decision of the user of 2026-12-22: the configuration in use stays, and the next edit goes on.
  def test_edit_keeps_a_text_that_is_not_valid_in_a_draft
    before = [File.read(@config), File.read(@exclude)]
    git(@main, "worktree", "add", "-q", "-b", "other", File.join(sandbox, "other"))
    commit_file(File.join(sandbox, "other"), "docs/a.md")
    {"echo 'max_pases: 3' >> \"$1\"" => "unknown key \"max_pases\"", "sed -i 's/max_pases/max_passes/; /^max_passes: 5/d; s/memory/docs/' \"$1\"" => "docs: contains files tracked by Git in"}
      .each do |script, message|
        code, out, err = edit(script)

        assert_equal 20, code
        assert_includes err, message
        assert_includes err, "#{@config} did not change. Your text is in #{drafts.first}: run 'wt config edit' to go on with it\n"
        assert_equal message.start_with?("docs"), out.start_with?("Opening the draft of the last 'wt config edit': #{drafts.first}\n")
        assert_equal before, [File.read(@config), File.read(@exclude)]
        assert_equal 0o600, File.stat(drafts.first).mode & 0o777
      end
    code, = edit(%(sed -i 's/docs/notes/' "$1"))

    assert_equal 0, code
    assert_equal DEFAULT.sub("max_passes: 5\n", "").sub("memory", "notes") + "max_passes: 3\n", File.read(@config)
    assert_empty drafts
  end

  # Decision of the user of 2026-12-22 (finding 4 of the review of PR #22): a draft that opens again becomes the
  # configuration only when the editor saves it, also without a change.
  def test_edit_uses_an_earlier_draft_only_when_the_editor_saves_it
    ["cat \"$1\" > \"$1.copy\"; cat \"$1.copy\" > \"$1\"; rm \"$1.copy\"", "cp \"$1\" \"$1.new\"; mv \"$1.new\" \"$1\""].each_with_index do |save, index|
      file = "docs#{index}/a.md"
      commit_file(@main, file)
      edit(%(sed -i '/^- memory$/a - docs#{index}' "$1"))
      draft = drafts.first
      before = [File.read(@config), File.read(@exclude), File.read(draft)]
      opening = "Opening the draft of the last 'wt config edit': #{draft}\nSave it to use it, also without a change\n"
      code, out, err = edit("true")

      assert_equal [20, opening], [code, out]
      assert_includes err, "docs#{index}: contains files tracked by Git"
      git(@main, "rm", "-q", "-r", "--cached", File.dirname(file))

      assert_equal [0, "#{opening}#{@config} did not change: the editor did not save the draft. Your text is in #{draft}: run 'wt config edit' " \
                       "and save it to use it, or save an empty text to give up\n", ""], edit("true")
      assert_equal before, [File.read(@config), File.read(@exclude), File.read(draft)]
      code, out, err = edit(save)

      assert_equal [0, ""], [code, err]
      assert_includes out, "Wrote #{@config}\n"
      assert_includes wt("tracked", dir: @main)[1], "docs#{index}\n"
      assert_empty drafts
    end
  end

  def test_edit_without_a_change
    before = frozen(@main).except(".git/unison", ".git/unison/sync.lock")

    assert_equal [0, "#{@config} did not change: nothing changed\n", ""], edit("true")
    assert_equal [0, "#{@config} did not change: the text is empty\n", ""], edit(': > "$1"')
    assert_equal before, frozen(@main).except(".git/unison", ".git/unison/sync.lock")
  end

  def test_edit_with_an_editor_that_fails_or_is_missing
    before = File.read(@config)
    code, out, err = edit(%(echo broken > "$1"; exit 3))

    assert_equal [20, ""], [code, out]
    assert_match(/\Awt: the editor '.*editor.sh' exited with 3: #{Regexp.escape(@config)} did not change\n\z/, err)
    assert_empty drafts
    code, _, err = wt("config", "edit", dir: @main, env: {"GIT_EDITOR" => "wt-no-such-editor"})

    assert_equal 20, code
    assert_includes err, "the editor 'wt-no-such-editor' exited with 127"
    code, _, err = wt("config", "edit", dir: @main, env: {"TERM" => "dumb"})

    assert_equal 20, code
    assert_includes err, "wt: Git finds no editor: set GIT_EDITOR, core.editor, VISUAL or EDITOR"
    # A draft that was there stays as it was.
    edit(%(echo broken > "$1"))
    edit(%(echo worse > "$1"; exit 1))

    assert_equal ["broken\n"], drafts.map { File.read(it) }
    assert_equal before, File.read(@config)
  end

  # The variables of Git and its configuration name the editor, which may have arguments.
  def test_edit_with_the_editor_of_git
    script = write_file(sandbox, "other editor.sh", "#!/bin/sh\nsed -i \"s/memory/$1/\" \"$2\"\n")
    File.chmod(0o755, script)
    git(@main, "config", "core.editor", "'#{script}' notes")

    assert_equal 0, wt("config", "edit", dir: @main, env: {"EDITOR" => "false"}).first
    assert_includes wt("tracked", dir: @main)[1], "notes\n"
  end

  def test_no_lock_while_the_editor_is_open
    write_file(@main, "memory/a.md", "a\n")
    command = wt_command("sync", "--all").map { "'#{it}'" }.join(" ")
    code, = edit("cd '#{@main}' && #{command} > '#{sandbox}/sync.out' 2>&1; echo $? > '#{sandbox}/sync.code'; echo '# end' >> \"$1\"")

    assert_equal 0, code
    assert_equal "0\n", File.read(File.join(sandbox, "sync.code")), File.read(File.join(sandbox, "sync.out"))
    assert_equal "a\n", File.read(File.join(@tree, "memory/a.md"))
  end

  # Another command, or the user, changed config.yml while the editor was open.
  def test_edit_never_overwrites_a_change_made_meanwhile
    code, _, err = edit("echo '# mine' >> \"$1\"; echo '# theirs' >> '#{@config}'")

    assert_equal 20, code
    assert_equal "wt: #{@config} changed meanwhile: wt did not overwrite it. Your text is in #{drafts.first}\n", err
    assert_equal "#{DEFAULT}# theirs\n", File.read(@config)
    old = drafts.first
    code, out, = edit("echo '# again' >> \"$1\"")

    assert_equal 0, code
    assert_includes out, "An older draft is in #{old}: config.yml changed after it."
    assert_equal "#{DEFAULT}# theirs\n# again\n", File.read(@config)
    assert_equal [old], drafts
  end

  # wt killed after it wrote config.yml, and before it deleted the draft.
  def test_a_draft_that_became_the_configuration_is_deleted
    File.write(File.join(@state, "config.draft-0123456789ab.yml"), DEFAULT)

    assert_equal [0, "#{@config} did not change: nothing changed\n", ""], edit("true")
    assert_empty drafts
  end

  def test_edit_opens_a_configuration_that_is_not_valid
    configure("version: 1\npaths: [\n")
    code, _, err = edit("true")

    assert_equal 20, code
    assert err.start_with?("wt: #{@config}: invalid configuration: "), err
    assert_empty drafts
    code, out, = edit(%(printf 'version: 1\\npaths: [docs]\\n' > "$1"))

    assert_equal 0, code
    assert_includes out, "Shared paths: docs\n"
    assert_equal "/docs\n", block
  end

  # The pairs say which paths were shared: the file that is not valid does not.
  def test_edit_of_a_broken_file_keeps_the_path_of_an_open_conflict
    write_file(@main, "memory/a.md", "hub\n")
    write_file(@tree, "memory/a.md", "tree\n")
    assert_equal 0, wt("attach", @tree, dir: @main).first - 10
    configure("version: 1\npaths: [\n")
    code, _, err = edit(%(printf 'version: 1\\npaths: [docs]\\n' > "$1"))

    assert_equal 20, code
    assert_match(/\Awt: there are open conflicts in a path that is no longer shared.*\n  memory\/a\.md \(c-\h{8}\): wt resolve/, err)
    assert_equal "version: 1\npaths: [\n", File.read(@config)
    assert_equal 0, edit(%(printf 'version: 1\\npaths: [docs, memory]\\n' > "$1")).first
  end

  def test_edit_stops_before_any_write
    File.write(@exclude, "# END wt-sync\n")
    code, _, err = edit("sed -i 's/memory/docs/' \"$1\"")

    assert_equal 20, code
    assert_includes err, "fix the file by hand"
    assert_equal [DEFAULT, "# END wt-sync\n"], [File.read(@config), File.read(@exclude)]
    # The lock of another wt, with the timeout of the new text.
    lock = File.join(@state, "sync.lock")
    holder = spawn("flock", lock, "-c", "echo > '#{sandbox}/held'; exec sleep 30", out: File::NULL)
    sleep 0.01 until File.exist?(File.join(sandbox, "held"))
    code, _, err = edit("sed -i 's/seconds: 30/seconds: 0/' \"$1\"")

    assert_equal 11, code
    assert_includes err, "another wt process holds the lock"
    assert_equal DEFAULT, File.read(@config)
    assert_equal 1, drafts.size
  ensure
    if holder
      Process.kill("TERM", holder)
      Process.wait(holder)
    end
  end

  # Ctrl-C reaches the whole group of the terminal: the editor decides what it means.
  def test_ctrl_c_belongs_to_the_editor = assert_the_editor_handles_ctrl_c

  # dash, the sh of Debian and Ubuntu, waits for the editor and then ends on the Ctrl-C that reached it too: the
  # text that the editor saved was lost. bash becomes the editor (ICH-845).
  def test_ctrl_c_belongs_to_the_editor_with_a_shell_that_waits_for_it
    shell = <<~SH
      command=$2
      shift 3
      trap caught=1 INT
      eval "$command"
      status=$?
      [ -z "$caught" ] || { trap - INT; kill -INT $$; }
      exit $status
    SH
    assert_the_editor_handles_ctrl_c("PATH" => path_with_fake("sh", shell))
  end

  def test_ctrl_c_that_ends_the_editor_changes_nothing
    code, err = ctrl_c_in("")

    assert_equal 20, code
    assert_includes err, "editor.sh' exited with 130: #{@config} did not change"
    assert_equal [DEFAULT, []], [File.read(@config), drafts]
  end

  def test_usage_errors_and_help
    {[] => "missing subcommand: show, edit or validate", %w[bogus] => "unknown subcommand 'bogus'", %w[show x] => "unexpected argument 'x'",
     %w[show --json] => "invalid option: --json"}.each do |args, message|
      code, out, err = wt("config", *args, dir: @main)

      assert_equal [64, ""], [code, out], args.inspect
      assert_includes err, "wt: #{message}\nUsage: wt config show | edit | validate\n"
    end
    assert_equal 64, wt("tracked", "x", dir: @main).first
    help = wt("help", dir: @main)[1]

    assert_match(/^  config show \| edit \| validate +Show, change or check the configuration of this repository$/, help)
    assert_match(/^  tracked +List the shared paths$/, help)
    assert_includes wt("help", "config", dir: @main)[1], "the next 'wt config edit' opens the draft again".split(" ", 2).last
    assert_includes wt("tracked", "--help", dir: @main)[1], "One path for each line"
  end

  def test_without_wt_init
    main = create_repo("alone")
    [*READERS, %w[config edit]].each do |command|
      assert_equal [20, "", "wt: wt is not initialized in this repository: run 'wt init'\n"], wt(*command, dir: main, env: {"GIT_EDITOR" => "true"})
    end
    assert_equal 20, wt("config", "show", dir: home).first
  end

  # Every hostile case (CLAUDE.md, «Ambiente ostile»; WtCommand starts wt with LC_ALL=C).
  HostilePaths::NAMES.each do |name|
    define_method(:"test_the_configuration_in_the_#{name}_case") do
      hostile = hostile_case(name)
      assert_equal 0, wt("init", dir: hostile.main).first
      File.write(File.join(hostile.main, ".git/unison/config.yml"), "version: 1\npaths: [memory, docs è]\n")
      editor = write_file(sandbox, "editor.sh", "#!/bin/sh\necho '  # end' >> \"$1\"\n")
      File.chmod(0o755, editor)
      git(hostile.main, "config", "core.editor", editor)

      [*READERS, %w[config edit]].each do |command|
        code, out, err = wt_in(hostile, *command)

        refute_match BACKTRACE, err.b
        if hostile.refusal
          assert_equal [20, ""], [code, out], command.inspect
          assert_includes err.b, hostile.refusal.b
        else
          assert_equal [0, ""], [code, err], command.inspect
          assert_includes out.b, "docs è".b if command != %w[config validate]
        end
      end
    end
  end

  def test_inherited_git_variables_change_nothing
    other = create_repo("other")
    env = {"GIT_DIR" => File.join(other, ".git"), "GIT_WORK_TREE" => other}

    assert_equal wt("config", "show", dir: @tree), wt("config", "show", dir: @tree, env:)
    assert_equal 0, edit("sed -i 's/memory/docs/' \"$1\"", env:).first
    assert_includes wt("tracked", dir: @main, env:)[1], "docs\n"
    refute_path_exists File.join(other, ".git", "unison")
  end
end
