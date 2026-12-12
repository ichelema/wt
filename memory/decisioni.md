# Decisioni dell'utente

Le decisioni che l'utente ha già preso. Prima di una domanda all'utente cerca qui la risposta
(regola «Scelte» di [CLAUDE.md](../CLAUDE.md)). Una decisione che cambia un requisito è scritta
anche in [WT_PLAN.md](../WT_PLAN.md).

## Decisioni

| Data | Decisione | Motivo | Dove è scritta |
|---|---|---|---|
| 2026-12-11 | I file di Claude di notcursesruby (`CLAUDE.md`, `handoff.md`, `.mcp.json`, `hindsight.config.json`, `memory/`, `.claude/`) non devono essere visibili nel repository pubblico, con le stesse funzioni di oggi per l'agente | È l'origine di `wt` | `WT_PLAN.md`, sezione 1 |
| 2026-12-11 | Nei worktree servono copie vere dei file, non link | La ricerca dalla radice non entra nei link, e il tool Edit rifiuta un link a un file | `WT_PLAN.md`, sezione 1, «Requisiti non negoziabili» |
| 2026-12-12 | `wt` è uno strumento riusabile fra progetti, con Unison come motore; è un progetto separato in questa cartella, con un piano unico `WT_PLAN.md` | Serve a più progetti dell'utente, non solo a notcursesruby | `WT_PLAN.md` |
| 2026-12-12 | Approvate le sette correzioni della revisione 2 | Ogni correzione nasce da una prova con Unison 2.54.0, Git 2.56.1 o Claude Code 2.1.346 | `WT_PLAN.md`, sezione 14 |
| 2026-12-12 | Il merge automatico a tre vie resta nella prima versione (opzione A) | Scelta dell'utente. Claude Code aveva consigliato una prima versione che si ferma al conflitto: su 74 PR di notcursesruby il doppio cambio dello stesso file è successo 0 volte, e 3 difetti su 7 erano nel percorso del merge | `WT_PLAN.md`, sezione 14 |
| 2026-12-12 | Ruby 4, con Ruby 4.0.7 di mise; gem con RubyGems, `OptionParser`, libreria standard, configurazione YAML, test Minitest, nessun framework CLI | Piano di progetto dell'utente; la versione 4 è quella globale di mise su questa macchina | `WT_PLAN.md`, sezioni 1 e 10 |
| 2026-12-12 | `wt resolve <file>` riceve il percorso del file; il numero del conflitto resta in `wt conflicts`. Senza opzioni mostra solo lo stato. `--root` e `--local` scelgono una versione intera: la versione scartata resta salvata, e l'agente le usa solo su richiesta dell'utente o se la versione scartata non contiene niente da tenere | Confermate dall'utente dopo l'integrazione dei due documenti | `WT_PLAN.md`, sezioni 3, 5 e 15 |
| 2026-12-12 | `wt init` non ha l'opzione `--path`. La lista di default è `CLAUDE.md`, `handoff.md` e `memory` | Scelta dell'utente: «per ora» la lista si cambia a mano in `config.yml`; `wt track` è P1 | `WT_PLAN.md`, sezioni 3 e 4 |
| 2026-12-12 | Questo progetto ha la stessa struttura di file di Claude di notcursesruby; Context7 vale solo per Ruby | Richiesta dell'utente | `CLAUDE.md`, `.claude/rules/context7.md` |
| 2026-12-12 | Le issue stanno nel progetto Linear `wt` del team ICH, creato dall'utente. Il lavoro segue il workflow dei lotti di Trinity come in notcursesruby (opzione A): issue, worktree, PR, review e merge. L'alternativa scartata era Linear come semplice elenco, con il lavoro diretto su `master` | È il modo in cui l'utente lavora già, e tiene review e verify a ogni issue | `CLAUDE.md`, «Workflow di un lotto» |
| 2026-12-12 | Prima delle issue si rifinisce il piano con la skill `grill-me` (`/grill-me Rifinisci questo piano: WT_PLAN.md`). Con il piano definito si creano le milestone nel progetto Linear, poi le specifiche di ogni issue con `/trinity:workflow:0_create-issue`, e ogni issue si assegna alla sua milestone. L'utente ha risposto «per ora no» a una prima proposta di 9 issue, una per fase | Scelta dell'utente: le issue nascono dal piano rifinito, non dalla roadmap così com'è | `handoff.md`, passi 3–5; `CLAUDE.md`, «Workflow di un lotto» |
| 2026-12-12 | Il comando resta `wt`; la gem si chiama `wt-sync`; nessuna pubblicazione su RubyGems.org nella v1, solo installazione dalla cartella del progetto | Su RubyGems la gem `wt` esiste dal 2018 e il pacchetto Arch `worktrunk` installa `/usr/bin/wt`; il piano usa `wt` ovunque e il conflitto nasce solo se l'utente installa worktrunk. La pubblicazione si decide dopo l'uso in notcursesruby | `WT_PLAN.md`, sezioni 1, 10, 12 e 16 (D1–D3) |
| 2026-12-12 | Una generazione di worktree si riconosce da un file marcatore, `.git/worktrees/<nome>/wt-pair-id`: è l'unica eccezione al requisito «tutta la persistenza in `.git/unison/`» | Prova E13: la directory Git privata ricreata ha lo stesso percorso e lo stesso inode, e Ruby 4.0.7 non legge la data di creazione. Il marcatore è il solo modo affidabile | `WT_PLAN.md`, sezioni 1, 8 e 16 (D4) |
| 2026-12-12 | Il merge automatico vale per tutti i file di testo, non solo per `*.md`. Per `.json`, `.yml` e `.yaml` l'helper controlla la sintassi del risultato: un risultato non valido diventa un conflitto | Scelta dell'utente contro la proposta «solo `*.md`»: meno conflitti da risolvere a mano. Il controllo della sintassi copre il rischio di un file JSON rotto in tutti i worktree | `WT_PLAN.md`, sezioni 5 e 16 (D5, D6); prova E12 |
| 2026-12-12 | Nella v1 quattro hook: Git `post-checkout`, `PreToolUse` su `Bash`, `SessionStart`, `Stop`. A P1: `PreToolUse` su `Edit` e `Write`, `PostToolUse`, `SessionEnd`, launcher | Con `Stop` una modifica arriva all'hub a fine turno, senza un hook dopo ogni scrittura | `WT_PLAN.md`, sezioni 9 e 16 (D7) |
| 2026-12-12 | Gli hook di Claude Code li installa un comando: `wt hooks install` scrive in `~/.claude/settings.json`; `wt hooks install --local` scrive in `<progetto>/.claude/settings.local.json` | Scelta dell'utente contro la proposta «blocco JSON da copiare a mano». L'utente aveva scritto `~/.claude/settings.local.json`: quel file non esiste, e ha confermato il file del progetto | `WT_PLAN.md`, sezioni 3, 9 e 16 (D8) |
| 2026-12-12 | L'hook su `git worktree remove` blocca ogni rimozione con qualsiasi conflitto o errore, anche di un altro worktree. L'hook `Stop` ferma il turno una volta per conflitto, poi solo un promemoria | La regola semplice non legge il bersaglio dal comando, quindi non può sbagliare worktree. Fermare una sola volta evita un ciclo senza fine | `WT_PLAN.md`, sezioni 9 e 16 (D9, D10) |
| 2026-12-12 | Messaggi, help e README di `wt` in inglese. La v1 è provata su Linux; macOS è previsto ma non provato | Lo strumento è riusabile, e commit e PR sono già in inglese. I test girano solo su una macchina Linux | `WT_PLAN.md`, sezioni 1, 12 e 16 (D11, D12) |
| 2026-12-12 | `wt add` passa a P1: nella v1 i worktree si creano con `git worktree add` | Con l'hook `post-checkout` il comando non aggiunge funzioni; i comandi di Trinity usano già `git worktree add` | `WT_PLAN.md`, sezioni 3, 8 e 16 (D13) |
| 2026-12-12 | `wt sync --all` registra da solo un worktree non registrato se non contiene file divergenti; altrimenti lo segnala e serve `wt attach <path>` | Copre `wt init` in un progetto con worktree già presenti e i worktree creati da Claude Code, senza conflitti a sorpresa | `WT_PLAN.md`, sezioni 8 e 16 (D14) |
| 2026-12-12 | `wt` cancella la directory di una coppia subito dopo la rimozione del worktree | Scelta dell'utente contro la proposta «dopo 7 giorni»: i worktree di review creano 3 o 4 coppie per lotto, e dopo una sincronizzazione riuscita l'hub ha già tutti i dati | `WT_PLAN.md`, sezioni 8 e 16 (D15) |
| 2026-12-12 | A P1 le opzioni `wt sync --no-merge`, `wt sync --path`, `--verbose`, `wt resolve --merge`, `wt resolve --abort`. `wt sync --dry-run` resta P0 | Scelta dell'utente: la forma di `--dry-run` è già provata (prova E11) | `WT_PLAN.md`, sezioni 3 e 16 (D16) |
| 2026-12-12 | Nessuna CI nella v1: la suite completa passa in locale prima di ogni PR | Il piano è provato solo con Unison 2.54.0, e su GitHub Actions la versione può essere diversa. La CI diventa una issue dopo la v1 | `WT_PLAN.md`, sezioni 10 e 16 (D17) |
| 2026-12-12 | Su Linear una milestone per fase (9). Una issue per comando o componente, circa 20 per la v1. Le issue si creano una fase per volta: subito le fasi 1 e 2 | Ogni fase ha già criterio di completamento e test. Le fasi lontane possono cambiare con quello che si impara nelle prime | `WT_PLAN.md`, sezione 16 (D18–D20) |
| 2026-12-12 | I file di Claude di questo progetto sono tracciati in Git finché `wt` non funziona; `.claude/settings.local.json` resta fuori. Il repository `ichelema/wt` su GitHub è privato | I worktree dei lotti e i reviewer leggono `CLAUDE.md` e `memory/` solo se Git li traccia. Il repository privato non mostra i file di Claude | `WT_PLAN.md`, sezione 16 (D21, D22) |
| 2026-12-12 | Ruby 4.0.7 si fissa in `mise.toml`, non in `.ruby-version` | Prova: mise 2026.12.4 ignora `.ruby-version` (`idiomatic_version_file_enable_tools` vuota). Il file serve solo a chi sviluppa `wt` e non entra nella gem, quindi D23 resta rispettata | `mise.toml`; commento su ICH-695 |
| 2026-12-12 | `wt` senza comando stampa l'uso breve su stderr ed esce con 64 | Coerente con il codice 64 «uso CLI non valido»: un hook o un agente che dimentica il comando vede l'errore. Scartata: help su stdout con 0 | `lib/wt/cli.rb`; commento su ICH-696 |
| 2026-12-12 | Le opzioni di `wt` non si abbreviano (`require_exact`) | Finding della review di ICH-696: le abbreviazioni sono alias non documentati che si rompono quando un comando aggiunge un'opzione con lo stesso prefisso. L'utente ha scelto di correggere tutti i finding | `lib/wt/cli.rb`; commento su ICH-696 |
| 2026-12-12 | Il passo `2_work-verify` usa la skill del progetto `.claude/skills/verify/` | Richiesta dell'utente: le verifiche successive partono dalla ricetta provata | `.claude/skills/verify/SKILL.md` |
| 2026-12-12 | `wt` non dipende da mise né da un altro gestore di versioni. L'installazione è quella classica di RubyGems, una per ogni versione di Ruby in cui serve `wt`; gli hook chiamano `wt` con il solo nome, dal `PATH` | Scelta dell'utente: «se un giorno la distribuisco gli altri non devono essere legati a mise». Scartati lo script di avvio in `~/.local/bin`, il backend `gem:` di mise e il percorso assoluto dentro gli hook | `WT_PLAN.md`, sezioni 9, 12 e 16 (D23) |

## Preferenze sul modo di lavorare

- Spiegazioni semplici. Ha funzionato questa forma: prima «che cosa ho fatto», poi un esempio
  concreto, poi una sola domanda con due opzioni A e B. Una risposta con tabelle tecniche e più
  domande insieme non è stata capita (2026-12-12).
- Le figure e gli schemi aiutano l'utente a capire.
- Prima di decidere l'utente vuole le prove: ha chiesto più volte di provare i casi che erano
  rimasti alla sola documentazione.
- Per i comandi nuovi l'utente preferisce il minimo: niente opzioni in più finché non servono.
- Le domande vanno fatte una alla volta, con il riquadro delle domande (tool `AskUserQuestion`), non
  in un elenco dentro la risposta (2026-12-12).
- Creazione delle issue: dopo la seconda issue l'utente ha detto «dalla prossima non chiedermi
  approvazione» (2026-12-12). Per una issue di un elenco già confermato, Claude Code la crea senza
  mostrare prima il riepilogo, e riporta alla fine i campi salvati. Un elenco nuovo di issue
  richiede ancora la conferma (decisione D20).
