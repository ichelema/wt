# Ambiente

Fatti controllati il 2026-12-12 sulla macchina di sviluppo (Arch Linux). Le versioni cambiano:
controllale di nuovo prima di usarle in una decisione.

## Progetto

- Cartella: `/mnt/data/Sviluppo/Progetti/Personali/20261212_wt`.
- Repository Git creato il 2026-12-12: branch `master`, remote `origin`
  `https://github.com/ichelema/wt.git`. Il repository su GitHub `ichelema/wt` è privato (decisione
  dell'utente). Git traccia anche i file di Claude, tranne `.claude/settings.local.json` e
  `.claude/worktrees/`, che sono in `.gitignore`.
- Il primo progetto che userà `wt` è notcursesruby
  (`/mnt/data/Sviluppo/Progetti/Personali/20261027_notcursesruby`): i suoi worktree stanno in
  `.claude/worktrees/`, e i comandi del workflow Trinity li creano con `git worktree add` dal tool
  Bash.

## Ruby

- Ruby 4.0.7 è la versione globale di mise (`~/.config/mise/config.toml`), con RubyGems 4.0.20.
  mise ha anche Ruby 3.1.7, 3.2.11, 3.3.13 e 3.4.12. Il progetto fissa Ruby 4.0.7 in `mise.toml`.
- Suite completa con la coverage, divisa in 4 processi, e RuboCop, dalla radice del progetto o di
  un worktree (la prima volta serve `mise exec -- bundle install`):

  ```sh
  mise exec -- bin/ptest --coverage
  mise exec -- bundle exec rubocop
  ```

  `bin/ptest` divide `test/**/*_test.rb` in 4 processi (`-j N`) con i tempi di
  `test/support/test_times.tsv`, dove un file senza tempo conta 1 s: circa 20 s invece dei 54 della
  suite in un processo. Tutti i processi usano un solo seme, stampato all'inizio e alla fine: se
  un processo fallisce, ripeti la corsa con `--seed N` e non con un seme nuovo, oppure solo quel
  processo con il comando che lo script stampa. Exit 0 verde, 1 test rossi, 2 coverage sotto la
  soglia o uso sbagliato, 137 timeout di un processo (`--timeout S`, default 600). Dopo un lotto
  che aggiunge o rallenta molti test riscrivi i tempi con `mise exec -- bin/ptest --write-times`.

  `--coverage` misura righe e branch di `lib/` con SimpleCov (`test/support/coverage.rb`), anche
  nei processi `exe/wt` dei test di integrazione (`test/support/coverage_child.rb`), e controlla
  le soglie sul risultato unito di tutti i processi: sotto il 98 % delle righe, o sotto il 90 % in
  un file, esce con 2. Elenca i file sotto il 100 % con le righe scoperte; report HTML in
  `coverage/index.html`. La suite in un solo processo resta
  `COVERAGE=1 mise exec -- bundle exec rake`; senza `COVERAGE` gira uguale, senza misura.
- `gem build` firma la gem quando esiste `~/.gem/gem-private_key.pem` (c'è dal 2026-12-19) e chiede
  la passphrase; senza terminale fallisce con `Could not parse PKey`. `GemInstallTest` e la ricetta
  di `.claude/skills/verify/` costruiscono con una `HOME` temporanea (lotto 6c).
- La sandbox dei test è `/tmp/wt-test<data>-<pid>-<rand>`: la sua lunghezza cambia con le cifre del
  PID. Un test che conta i byte di un output con i percorsi (il taglio a 8.000 byte del report di
  un hook) non deve stare a pochi byte dal limite: provalo con `TMPDIR` di lunghezze diverse (lotto
  6c, `StopHookTest`).
- `bundle install` toglie la piattaforma `ruby` dalla sezione `PLATFORMS` di `Gemfile.lock`
  (2026-12-13, aggiungendo le gem di RuboCop e SimpleCov): rimettila con
  `mise exec -- bundle lock --add-platform ruby --local`.
- Default gem di Ruby 4.0.7, cioè librerie consegnate dentro Ruby, da non dichiarare: `optparse`
  0.8.1, `yaml` 0.4.0, `psych` 5.3.1, `json` 2.18.0, `open3` 0.2.1, `fileutils` 1.8.0, `digest`
  3.2.1, `tempfile` 0.3.1, `shellwords` 0.2.2, `time` 0.4.2, `securerandom` 0.4.1 (controllata il
  2026-12-12: c'è anche una copia normale della stessa versione). `require "optparse"` riesce anche
  con `ruby --disable-gems`.
- Non sono default gem in Ruby 4.0.7: `minitest` (6.1.0), `rake` (13.4.2) e `logger` (1.7.0). Vanno
  dichiarate nel `Gemfile` o nel gemspec.
- Per controllare una libreria guarda tutte le copie, non solo la prima:

  ```sh
  ruby -e 'Gem::Specification.find_all_by_name("json").each { |s| puts "#{s.version} default=#{s.default_gem?}" }'
  ```

  `find_all_by_name(nome).first` può restituire una copia più nuova installata a parte (per esempio
  `json` 3.2.0 o `psych` 5.5.0) e far sembrare «non di default» una default gem.

- Eseguibili delle gem (controllato il 2026-12-12): `gem install` con Ruby 4.0.7 di mise li mette
  in `~/.local/share/mise/installs/ruby/4.0.7/bin/`, la stessa cartella di `ruby`. Una shell li
  trova solo se il Ruby attivo è 4.0.7. Una shell interattiva cambia il `PATH` quando entra in un
  progetto con un altro Ruby; il tool Bash di Claude Code tiene il `PATH` della cartella di avvio
  della sessione. Il 2026-12-12 fissavano un altro Ruby `smith_CLI` e `smith_TUI` (4.0.1),
  `RatatuiRuby` (4.0.0) e i due `charming` (4.0.6); notcursesruby usa 4.0.7.
- L'eseguibile che RubyGems genera cerca `ruby` nella cartella da cui parte: un collegamento
  simbolico verso l'eseguibile fallisce con `exec: ruby: not found`; uno script che lo chiama con
  il percorso assoluto funziona. `wt` non usa nessuno dei due (decisione D23): l'utente installa la
  gem in ogni Ruby in cui serve.
- mise 2026.12.4 ha `idiomatic_version_file_enable_tools` vuota: ignora `.ruby-version`. Prova:
  una cartella con `.ruby-version` uguale a `3.4.12` dà Ruby 4.0.7 con `mise exec`, e 3.4.12 solo
  con `MISE_IDIOMATIC_VERSION_FILE_ENABLE_TOOLS=ruby`.
- `OptionParser` (optparse 0.8.1) ha tre comportamenti da gestire in una CLI che restituisce il
  codice di uscita (provati il 2026-12-12):
  - le opzioni implicite `--help`, `--version` e `--*-completion-*` chiamano `exit`; stanno in
    `parser.base.long`, e `wt` le toglie con `p.base.long.clear`;
  - senza `require_exact = true` accetta i prefissi non ambigui (`--js` per `--json`);
  - un argomento con byte UTF-8 non validi fa sollevare `ArgumentError`, non
    `OptionParser::ParseError`; lo stesso argomento come stringa binaria (`String#b`) passa.
- Ruby ignora un errore di scrittura quando svuota il buffer di stdout all'uscita:
  `ruby -e "puts 1; exit 0" > /dev/full` esce con 0. Con `$stdout.flush` esplicito l'errore
  (`Errno::ENOSPC`, `Errno::EPIPE`) diventa un'eccezione. Con stdout chiuso (`>&-`) `mise exec`
  passa a Ruby un altro descrittore: per provarlo avvia Ruby senza `mise exec`.
- Minitest 6.1.0: `assert_equal(nil, x)` non è ammesso. I glob di default di
  `Minitest::TestTask` includono `test/**/test_*.rb`, che prenderebbe anche
  `test/test_helper.rb`: il `Rakefile` usa solo `test/**/*_test.rb`.
- Minitest 6.1.0 non ha più `minitest/mock` (niente `stub`). Per provare una corsa in una finestra
  troppo breve, avvia il vero `exe/wt` con `ruby -I lib -r <patch.rb>`, dove la patch fa
  `Wt::Pairs.prepend` di un metodo che il codice vecchio e quello nuovo chiamano entrambi: solo così
  `red-green.sh` vede il rosso (`test/integration/list_test.rb`, `list_with_patch`, lotto 4c). Un
  helper di test chiamato `name` si scontra con `Minitest::Test#name` e ferma il processo con
  `ArgumentError` fuori da ogni test.
- Il confronto «nessuna scrittura» di una cartella di stato usa mtime e ctime, non l'atime: con
  `relatime` (ext4 e tmpfs di questa macchina) la prima lettura dopo una scrittura con rinomina
  cambia l'atime (review del piano del lotto 4c).
- Non esiste un Ruby di sistema: `/usr/bin/ruby` manca. mise ha `gem:rubocop` e `gem:ruby-lsp`
  nella configurazione globale, installati in cartelle isolate con uno script di avvio.
- Codifica dei percorsi in Ruby 4.0.7 (provato il 2026-12-12):
  - Senza un locale UTF-8 (`LC_ALL=C`, `env -i`) la codifica esterna non è UTF-8, e Ruby etichetta
    in modo diverso i nomi dei file e l'output dei programmi. Per questo `exe/wt` imposta
    `Encoding.default_external = Encoding::UTF_8`. Con `ruby -w` l'assegnazione stampa
    `warning: setting Encoding.default_external`: `exe/wt` la esegue con `$VERBOSE` spento.
  - `File.realpath` dà la codifica `ASCII-8BIT` a un nome che non è valido in UTF-8. `Dir.pwd`,
    `Dir.children`, `File.join`, `File.expand_path` e l'output dei programmi restano UTF-8. Unire o
    confrontare con `start_with?` una stringa binaria e una stringa UTF-8 non ASCII solleva
    `Encoding::CompatibilityError`. `Wt::Repository.realpath` rimette la codifica del percorso di
    partenza.
  - `String#split` solleva su una stringa che non è valida in UTF-8: dividi i byte con `String#b`.
    Anche `String#strip` solleva `Encoding::CompatibilityError` («invalid byte sequence in
    UTF-8»), e lo stderr di Git che stampa un percorso non UTF-8 è etichettato UTF-8 da `exe/wt`:
    prima `force_encoding(Encoding::UTF_8).scrub`, poi `strip` (review della PR #7, `Wt::Remove`).
  - Il messaggio di un `SystemCallError` sollevato su un percorso binario (`String#b`) è binario:
    unirlo a testo UTF-8 non ASCII solleva `Encoding::CompatibilityError`, che non è un
    `SystemCallError` e arriva fino all'utente come backtrace (review della PR #4). Porta il
    messaggio a UTF-8 con `force_encoding` e `scrub` dove nasce l'errore (`Wt::Manifest`).
- La suite gira con il locale UTF-8 dell'utente: non vede i difetti che compaiono con `LC_ALL=C`.
  Un test che li copre passa `"LC_ALL" => "C"` a `exe/wt`.
- Psych 5.3.1 (provato il 2026-12-12): `YAML.safe_load` tiene l'ultimo valore di una chiave
  ripetuta, legge solo il primo documento e applica la chiave di merge `<<` sopra le chiavi già
  lette. `Psych.parse_stream` mostra chiavi e documenti come sono scritti. `File.read` in modo
  testo con `BOM|UTF-8` solleva `ArgumentError` su un file UTF-16 («ASCII incompatible encoding
  needs binmode»): serve il modo `rb:BOM|UTF-8`.
- YAML e JSON per il controllo della sintassi dopo un merge (provato il 2026-12-15, Ruby 4.0.7):
  - `YAML.safe_load` su più documenti legge solo il primo: un secondo documento rotto passa.
    `Psych.safe_load_stream` esiste anche nella psych di default 5.3.1 e solleva
    `Psych::SyntaxError` su un documento rotto, ma anche `Psych::DisallowedClass` per una data o un
    simbolo e `AliasesNotEnabled` per un'ancora, che sono YAML validi. `Psych.parse_stream`
    controlla solo la sintassi, senza creare oggetti: `wt merge-helper` usa questo.
  - Senza Bundler RubyGems carica psych 5.5.0 e json 3.2.0 installati da altre gem, non le default
    (5.3.1 e 2.18.0): `ruby --disable-gems` carica le default. `JSON.parse` di una chiave ripetuta:
    json 2.18.0 la accetta (tiene l'ultimo valore), json 3.2.0 solleva `JSON::ParserError`. Con
    `allow_duplicate_key: false` tutte e due sollevano. `JSON.parse("")` solleva.
  - Riprovato il 2026-12-18 per i settings di Claude Code (`Wt::ClaudeSettings`, che passa
    `allow_duplicate_key: false`), con json 2.18.0 e 3.2.0: un BOM, un surrogato isolato (`\ud800`) e
    più di 100 livelli (`JSON::NestingError`, sottoclasse di `ParserError`) sollevano
    `JSON::ParserError`. `JSON.parse` accetta `1E400` (diventa `Infinity`) e byte non UTF-8 dentro
    una stringa, ma `JSON.pretty_generate` poi solleva `JSON::GeneratorError`; `1e2` torna come `100.0`.
    Commenti `//` e `/* */`: json 2.18.0 li accetta sempre, anche con `allow_comments: false`, che
    ignora; json 3.2.0 li rifiuta con `ParserError` e li accetta con `allow_comments: true` (prova
    del 2026-12-18). `Wt::ClaudeSettings` rifiuta da sé una `/` fuori da una stringa.
- Altri comportamenti di Ruby 4.0.7 provati il 2026-12-12:
  - `File#flock(File::LOCK_EX | File::LOCK_NB)` restituisce `false` quando il lock è già preso,
    anche fra due descrittori dello stesso processo. Un processo figlio non eredita il descrittore.
  - `mode:` di `FileUtils.mkdir_p` e `perm:` di `File.write` valgono solo quando la cartella o il
    file nascono: su una cartella o un file già presenti serve `File.chmod`.
  - `Dir.pwd` solleva `Errno::ENOENT` quando la directory corrente è stata cancellata.
  - `Interrupt` non è uno `StandardError`: esce da un `rescue` senza classe e ferma anche Minitest.
  - `Thread.handle_interrupt(Object => :never)` rimanda le eccezioni di SIGINT (`Interrupt`), SIGTERM
    e SIGHUP (`SignalException`) alla fine del blocco, anche durante `sleep` e `Process::Waiter#value`.
    Due segnali restano in coda come due eccezioni: la seconda esce più tardi, fuori dal `rescue`.
    `Thread.handle_interrupt(Object => :immediate) { Thread.pass }` ne solleva una alla volta, e
    un ciclo su `Thread.pending_interrupt?` svuota la coda (`Wt::Runner.holding_signals`).
- `FileUtils.rm_rf` lascia senza errore una cartella che contiene una cartella senza permesso di
  scrittura (provato il 2026-12-13). `FileUtils.chmod_R("u+rwx", dir, force: true)` entra anche in
  una cartella `0o000` e non segue i link: `GitSandbox#teardown` lo esegue prima di `rm_rf`.
  `FileUtils.rm_r` invece solleva `Errno::EACCES` al primo file che non può cancellare e lascia gli
  altri file della cartella; su un percorso che non esiste solleva `Errno::ENOENT` (provato il
  2026-12-14). `Wt::Pairs` cancella la directory di una coppia con `rm_r`, per poter segnalare l'errore.
- Una scrittura atomica (temporaneo, `fsync`, `File.rename`) mette al posto del file un inode
  nuovo, con il proprietario e il gruppo primario del processo: un file di un gruppo condiviso
  perde il gruppo, e ACL, attributi estesi e hard link non restano. `IO#chown(-1, gid)` riesce
  solo se l'utente fa parte di quel gruppo; solo root cambia il proprietario. `chown` può azzerare
  i bit setuid e setgid, quindi `chmod` va dopo. Ogni scrittura di un file dell'utente passa da
  `Wt::AtomicFile.replace` (finding MEDIUM della review della PR #18, lotto 6f).
- `File.lstat` solleva `Errno::ENAMETOOLONG` in due casi diversi (provato il 2026-12-15 su ext4,
  `NAME_MAX` 255 e `PATH_MAX` 4096 con il NUL): un componente più lungo di `NAME_MAX`, che nessuna
  voce può avere, e un percorso assoluto più lungo di `PATH_MAX`, la cui voce può esistere ed è
  raggiungibile con un percorso relativo. Non leggere l'errore come «voce assente»:
  `Wt::Leftovers.siblings_of` legge i nomi della cartella con `Dir.children` (review della PR #10).
  `FileUtils.rm_rf` lascia senza errore le voci oltre `PATH_MAX`: un test che le crea le cancella
  con un comando avviato con `chdir:` nella loro cartella. RuboCop (`ThreadSafety/DirChdir`)
  rifiuta `Dir.chdir`: nei test usa `system` o `IO.popen` con `chdir:`.
- Minitest: due file di test che definiscono la stessa classe la riaprono. Caricati nello stesso
  processo (`rake`, `red-green.sh` con più file), il secondo sostituisce `setup` e gli helper del
  primo, e `bin/ptest` lo nasconde quando mette i due file in processi diversi (PR #10). Ogni
  classe di test ha un nome suo.
- `File.join`, `File.expand_path` e `File.realpath` sollevano `ArgumentError` (`string contains
  null byte`), non un `SystemCallError`, per un percorso con un NUL: un `rescue SystemCallError`
  non lo prende, e `wt` esce con un backtrace e il codice 1. Un percorso letto da un file (la riga
  `gitdir:` di un `.git`) va controllato prima (review della PR #16, `Remove#check_git_file`).
- In `String#gsub` la stringa di sostituzione `"\\0"` è il riferimento alla corrispondenza intera:
  `s.gsub("\0", "\\0")` rimette il NUL. Per un testo letterale con `\` usa il blocco,
  `s.gsub("\0") { "\\0" }` (provato il 2026-12-20, fix della PR #16).

## Unison

- `/usr/bin/unison`, versione 2.54.0 (ocaml 5.4.1), pacchetto Arch `extra/unison` 2.54.0-1.
  `unison-fsmonitor` è installato.
- `~/.unison` contiene archivi dell'utente, usati da un altro processo (ultimo aggiornamento visto
  il 2026-12-12 alle 02:41). `wt` e ogni prova impostano sempre `UNISON` e `-logfile`: con queste
  due impostazioni Unison non scrive in `~/.unison` né in `~/unison.log`.
- Il manuale installato (`unison -doc all`) cita la preferenza `mergebatch`, che Unison 2.54.0 non
  ha.
- Gli altri fatti provati sono nella sezione 14 di [WT_PLAN.md](../WT_PLAN.md).

## Nomi

- Su RubyGems.org la gem `wt` esiste dal 2018 («A simple gem for web tracking»): per questo la gem
  del progetto si chiama `wt-sync`. Il 2026-12-12 `wt-sync` era libero su RubyGems.org; la gem non
  è pubblicata, quindi il nome non è riservato. Controllo:
  `curl -s -o /dev/null -w '%{http_code}' https://rubygems.org/api/v1/gems/wt-sync.json` (404 =
  libero).
- Il pacchetto Arch `extra/worktrunk` (0.81.0 il 2026-12-12) installa `/usr/bin/wt`. Il 2026-12-12
  non era installato, e nessun comando `wt` era nel `PATH`.

## Git e altri strumenti

- Git 2.56.1. `flock` è in `/usr/bin/flock`.
- Claude Code 2.1.346, poi 2.1.353 dal 2026-12-19: i fatti provati sugli hook sono nelle sezioni 9
  e 14 di `WT_PLAN.md`.
- Claude Code interattivo in una cartella nuova chiede «Trust this folder?»; la risposta «Yes»
  scrive in `~/.claude.json`, la configurazione dell'utente (2.1.353, 2026-12-19). `claude -p` non
  chiede. Un verify interattivo in una cartella temporanea serve quindi la conferma dell'utente
  (regola «Azioni esterne»); senza, resta non verificato.
- Con un ingresso `EnterWorktree` attivo, Claude Code rifiuta un comando `git` che lavora fuori dal
  worktree (`git -C <checkout principale> worktree list`): «This session is isolated in the
  worktree … Refusing to run it» (2.1.353, 2026-12-21). Per rimuovere un worktree di review esci
  prima con `ExitWorktree` e `action: "keep"`. Un `cd` di Bash nel worktree, senza `EnterWorktree`,
  non ha questo blocco, ma resta attivo nelle chiamate dopo.
- `mise -C <dir> exec -- <comando>` avvia il comando dentro `<dir>`, non nella directory corrente
  (2026-12-19: un `wt init` per un repository temporaneo, lanciato con `mise -C <worktree> exec`,
  è partito nel progetto `wt` ed è stato rifiutato perché i percorsi condivisi sono tracciati). Per
  avviare `exe/wt` in un'altra cartella usa il Ruby per percorso, `$(mise which ruby)`.
- `litellm-bridge:reviewer` (review con un modello non-Claude) rifiutava `git fetch` e
  `git worktree add` (visto il 2026-12-12 e il 2026-12-13, la seconda volta senza nemmeno provare
  i comandi): il prompt dell'agente in Trinity vietava ogni operazione Git che cambia stato, e GPT
  lo metteva sopra l'eccezione scritta in `subagents/review.md`. Dal commit `d836add` di Trinity
  l'eccezione è anche nel prompt dell'agente; vale dalle sessioni nuove, perché la mod
  `litellm-bridge` legge il prompt all'avvio. Nel prompt del reviewer non anticipare il rifiuto:
  il 2026-12-13 l'avviso gli ha offerto l'uscita. Con `context: fork` la skill `trinity:linear`
  ereditava l'alias LiteLLM del chiamante e l'API rispondeva 404: dal commit `d41e35e` di Trinity
  la skill ha `model: sonnet`.
- Il limite d'uso del piano ChatGPT Plus (finestra di 300 minuti) fa rispondere ogni chiamata GPT
  via LiteLLM con `usage_limit_reached` e l'ora di reset (`resets_at`). La mod `litellm-bridge`
  scrive l'errore come testo dell'agente («[litellm-bridge] LiteLLM senza risposta: …»,
  `hooks/register.ts`), e la notifica del task dice solo che manca il report. Il 2026-12-13 il
  reviewer GPT ha lavorato 5 minuti, poi le sue 12 risposte sono state questo errore, e due
  `SendMessage` non sono serviti. Quando un agente `litellm-bridge` finisce senza report, cerca
  `usage_limit_reached` nel file `<output-file>` della notifica prima di mandargli un messaggio.
- DeepSeek Flash via LiteLLM ha solo i livelli di effort `low`, `high` e `max`:
  `review-models.mjs` rifiuta `model=deepseek-xhigh` (2026-12-19). Il reviewer del lotto 6c è stato
  `model=deepseek-max verify=sonnet-high`.
- `git worktree remove` si ferma con «Nome del file troppo lungo» quando il worktree contiene un
  percorso oltre `PATH_MAX`: il 2026-12-15 il reviewer della PR #10 ne ha creato uno in
  `.review-tmp/`. Git toglie comunque il worktree dal suo elenco, e la cartella rimasta si cancella
  con `rm -rf`, che scende con percorsi relativi.
- `ruby -i -pe` con un errore nello script ha lasciato vuoto `lib/wt/pairs.rb` (2026-12-12):
  cambia il codice con Edit o Write.
- Strumenti per le prove (controllato il 2026-12-12):
  - `bc` non è installato: calcola le durate con `date +%s%N` e `$(( ))`.
  - `tmux` è installato. Uno script non interattivo avvia i processi in background con `SIGINT`
    ignorato, quindi `kill -INT` non prova Ctrl-C: avvia il comando in `tmux -L <nome>` e manda
    `C-c` con `send-keys`.
  - `ls` ordina secondo il locale: per un ordine stabile usa `LC_ALL=C ls`.
  - `strace` è installato. Per tenere aperta la finestra di una corsa rallenta le cancellazioni di
    un processo: `strace -f -qq -o /dev/null -e trace=unlink,unlinkat,rmdir -e
    inject=unlink,unlinkat,rmdir:delay_enter=1500ms <comando>`. `git worktree remove` cancella con
    `unlink` e `rmdir`, non con `unlinkat`: un filtro sul solo `unlinkat` non rallenta niente
    (prova E52, 2026-12-19; gruppo M di `fase6.sh`).
  - `~/.claude/tmp` è un collegamento simbolico a `/mnt/data/home-offload/claude-tmp`: un percorso
    letto con `realpath` o stampato da Git comincia con la seconda forma. La suite crea i suoi
    repository in `/tmp`, senza link: un difetto con un link nel percorso lo trovano solo gli
    script del verify, che lavorano in `~/.claude/tmp` (lotto 3c, `wt status --worktree`).
  - `mise exec -C <dir> -- <comando>` avvia il comando dentro `<dir>`, non solo con la
    configurazione di `<dir>`: per avviare `wt` del worktree in un repository di prova usa
    `"$(mise which ruby)" -I<worktree>/lib <worktree>/exe/wt` dalla cartella del repository.
  - `ugrep` legge `\|` come carattere e un `(` senza chiusura come errore: per più pattern usa
    più `-e`, per un testo letterale `-F`.
  - La shell del tool Bash è zsh: `${PIPESTATUS[0]}` è vuoto. Salva l'output del comando in un
    log e leggi `$?` subito dopo.
  - `/proc/<pid>/fd` di un processo che sta eseguendo `execve` dà `Errno::EACCES` per un istante
    (prova del 2026-12-16, Linux 7.3.8: 36 volte su 200 avvii, letto subito dopo lo spawn). Un
    helper dei test che legge i file aperti di un processo appena avviato tratta `EACCES` ed
    `ENOENT` di `Dir.children` come «non ancora aperto» (lotto 5c). La cartella di un processo
    zombie resta leggibile.
  - `Process.spawn(..., out: file, err: file)` con lo stesso percorso apre il file due volte: lo
    stderr scrive dall'inizio e copre lo stdout (prova del lotto 5c, Ruby 4.0.7). Per un solo
    file usa `out: file, err: [:child, :out]`.
  - Ruby divide `RUBYOPT` sugli spazi: `-r<percorso con spazio>` dà `invalid switch in RUBYOPT`
    (prova del lotto 5c). Per caricare una patch di test nell'helper di merge, i test cambiano
    `WT_EXE`, che Unison passa alla shell tra virgolette (`test/support/merge_pause.rb`).
  - L'ordine dei worktree secondari in `git worktree list` non è quello di creazione: in un test
    che dà un nome a ogni worktree creali uno alla volta.

## Linear

- Progetto `wt`, team `ICH` (Ichelema), creato dall'utente. Id
  `fa5d42de-254d-415c-a488-168a4034e70c`, URL
  `https://linear.app/ichelema/project/wt-6594456571b4`. Il 2026-12-12 era in stato Backlog, con 0
  issue.
- Label del progetto: `lang:it` (issue e commenti in italiano) e `git:en` (commit e PR in inglese).
- Milestone del progetto, una per fase della roadmap, create il 2026-12-12. Una issue si assegna
  con `issueUpdate` e il campo `projectMilestoneId`:

  | Milestone | Id |
  |---|---|
  | 1 — Fondazioni | `b22a2789-d074-496f-8b5e-7ad0106be137` |
  | 2 — Repository e configurazione | `56fe7219-08f4-4bec-959e-6ff0b055909d` |
  | 3 — Motore di sincronizzazione | `b130ffc5-8af3-4a14-b104-d8d2b6be0fa3` |
  | 4 — Gestione dei worktree | `a12a8e1c-9b74-4936-bb49-97792782116d` |
  | 5 — Conflitti | `ac31b3c1-343a-4caf-b0de-d173d2de58aa` |
  | 6 — Consolidamento MVP | `2f4305fb-b689-4056-b796-3a5c06f190d9` |
  | 7 — Configurazione e osservabilità | `c468e9c0-3093-43ea-a508-35e5c3fed6b8` |
  | 8 — Manutenzione | `21a3369e-51d4-451d-bdbf-a683fe7094b8` |
  | 9 — Automazione opzionale | `372555b1-8af2-4f97-acd4-37d31ff2f9b2` |

- Più mutation dello stesso tipo si eseguono in un solo documento GraphQL con gli alias (`m1:`,
  `m2:`), non in un ciclo.
- Per leggere e cambiare le issue usa la skill `trinity:linear`. Una mutation parte solo dalla
  sessione principale, con un comando che inizia esattamente con
  `python3 /home/ichelema/.claude/skills/trinity/skills/linear/scripts/linear.py mutation`, senza
  variabili prima e fuori da un ciclo; le variabili vanno in un file JSON (`--variables @<file>`)
  scritto con il tool Write.
- La skill `trinity:linear` lanciata senza un compito preciso parte come agente in background e non
  fa niente: passale sempre il compito negli argomenti.
- Una lettura semplice si fa anche con lo script, senza la skill:
  `python3 /home/ichelema/.claude/skills/trinity/skills/linear/scripts/linear.py query '<GraphQL>'`.
  Lo script scrive su stderr una riga `[linear] x-ratelimit-…`: non unire stderr a stdout prima di
  `jq`.

## Hindsight

- Lo shim MCP sceglie il bank dalla cartella del progetto: nome del repository nel remote `origin`;
  senza remote, il nome della cartella; fuori da un repository Git, il bank comune
  `trinity-project`. Per questa cartella il bank risolto era `trinity-project` prima di `git init`
  ed è `wt` da quando esiste il remote `origin`.
- Il bank `wt` esiste dal 2026-12-12: lo ha creato `hindsight-set-mission.sh`, che crea il bank se
  manca. Il mental model `recurring-learnings` si aggiorna da solo ogni notte alle 03:00.
- I tool `mcp__hindsight__*` di una sessione vedono un solo bank. I retain fatti il 2026-12-12 con
  i tool di una sessione di notcursesruby sono nel bank `notcursesruby`: una sessione aperta qui non
  li trova. Gli stessi fatti sono nel bank `wt` con il primo retain, fatto con l'API REST
  (`POST http://127.0.0.1:8888/v1/default/banks/wt/memories`, corpo `{"items": [...], "async": true}`).
- Comando che mostra il bank risolto dalla cartella corrente:

  ```sh
  python3 /Dati/AI/Claude/Trinity/hooks/hindsight/lib/hindsight_config.py --banks
  ```

- Script di setup, da lanciare dalla cartella del progetto e solo con il bank `wt` risolto: se il
  bank risolto è `trinity-project`, cambiano il bank comune.

  ```sh
  bash /Dati/AI/Claude/Trinity/hooks/hindsight/ops/hindsight-set-mission.sh
  bash /Dati/AI/Claude/Trinity/hooks/hindsight/ops/hindsight-mental-models.sh seed
  bash /Dati/AI/Claude/Trinity/hooks/hindsight/ops/hindsight-mental-models.sh seed-kp
  ```

  Il primo applica le tre missioni di `hindsight.config.json`, il secondo crea il mental model, il
  terzo crea le 5 pagine di conoscenza. Un bank di progetto nasce al primo retain, senza missioni.

## Hook dell'utente

- Blast Radius: un hook dell'utente può mettere in coda un comando Bash che cancella file (visto
  con `rm -f` il 2026-12-12). Il comando non parte finché l'utente non risponde. Non riprovarlo:
  nei comandi di prova evita `rm` e sposta i file nella cartella temporanea della sessione.
  Blast Radius lascia passare un `rm -rf` sotto `~/.claude/tmp/` o in
  `.claude/worktrees/review+…/.review-tmp` solo se il percorso è scritto per intero nel testo del
  comando: un percorso in una variabile (`rm -rf "$V"`) va in coda.
- Blast Radius mette in coda anche `git push --force-with-lease`, cioè il comando con cui
  `5_remove-worktree` cancella il branch remoto del lotto (visto il 2026-12-12). Metti quel comando
  in una chiamata Bash a sé: gli altri comandi della stessa chiamata vanno in coda con lui.
- Un comando in coda parte quando l'utente risponde, anche molto dopo. Il 2026-12-12 un comando
  di un reviewer è partito dopo la rimozione del worktree di review e ha ricreato
  `.claude/worktrees/review+…/.review-tmp/`. Il 2026-12-13 un altro, con un `cd` nella cartella
  già rimossa, ha lavorato nella directory corrente della sessione e ha creato due repository di
  prova (`h1/`, `h1w/`) nella radice del progetto. Prima di rimuovere un worktree di review chiedi
  all'utente di rispondere No ai comandi in coda del reviewer; dopo una risposta in ritardo
  controlla `git status --short` del checkout principale e che `.claude/worktrees/` contenga solo
  i worktree attesi.
