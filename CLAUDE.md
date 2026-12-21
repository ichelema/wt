# CLAUDE.md — wt

`wt` è una CLI globale in Ruby 4, distribuita come gem `wt-sync`, che estende `git worktree`: sincronizza nei
due sensi, con Unison, i file di contesto degli agenti AI che Git non traccia (per esempio
`CLAUDE.md`, `handoff.md` e `memory/`) fra il checkout principale e i suoi worktree. Questo file
contiene il workflow dei lotti e le procedure operative. La specifica, i requisiti e la roadmap sono
in [WT_PLAN.md](WT_PLAN.md). Il prossimo passo è in [handoff.md](handoff.md), i fatti del progetto
sono in [memory/indice.md](memory/indice.md). Le issue sono nel progetto Linear `wt`.

## Struttura delle cartelle

| Percorso | Contenuto |
|---|---|
| `WT_PLAN.md` | Specifica tecnica e piano: requisiti non negoziabili, comandi con priorità, configurazione di Unison, conflitti, hook, roadmap in 9 fasi, test T01–T38, prove già fatte (sezione 14) e scelte chiuse (sezioni 15 e 16) |
| `handoff.md` | Cosa fare nella prossima sessione |
| `memory/` | Memoria del progetto, con l'indice in `memory/indice.md` |
| `hindsight.config.json` | Missioni, mental model e pagine del bank Hindsight del progetto |
| `.mcp.json` | Server MCP del progetto: Context7 |
| `.claude/rules/context7.md` | Quando usare Context7: solo per Ruby |
| `.claude/skills/` | Skill del progetto: `context7-mcp` (documentazione di Ruby), `hindsight-wt` (retain e reflect), `verify` (ricetta del passo `2_work-verify`, con lo script delle prove di ogni fase) |
| `.claude/scripts/red-green.sh` | Prova che un fix parte da un test che fallisce: esegue i test sul codice di partenza e sul checkout (regola «Test») |
| `.claude/settings.json` | Hook di avvio: ricorda la sezione «Come riprendere il lavoro» |
| `.claude/worktrees/` | Worktree del workflow: dei lotti, creati da `1_create-worktree`, e delle review (`review+…`, temporanei e senza branch) |
| `exe/`, `lib/`, `test/` | Codice della gem. Nascono nella fase 1: la struttura è in `WT_PLAN.md`, sezione 10 |
| `CHANGELOG.md` | Cambi visibili per chi usa `wt`: le voci stanno in `[Unreleased]` fino al rilascio (sezione «Rilascio») |

## Come riprendere il lavoro

Quando l'utente chiede di riprendere:

1. Controlla di essere nel checkout principale su `master`. Se sei su un altro branch o in un
   worktree, fermati e chiedi all'utente.
2. Se il repository ha già commit sul remote, porta `master` in pari con
   `git pull --ff-only origin master`.
3. Leggi [handoff.md](handoff.md) per intero. Confronta lo stato che descrive con git, con i test e
   con Linear: se non coincide, vale lo stato reale; dillo all'utente in una riga.
4. Leggi in [WT_PLAN.md](WT_PLAN.md) i «Requisiti non negoziabili» della sezione 1, la riga della
   fase in corso nella roadmap della sezione 10 e le sezioni che quella riga cita. Leggi la sezione
   14 prima di usare Unison, Git o gli hook: contiene i fatti già provati.
5. Leggi [memory/indice.md](memory/indice.md) e apri [memory/decisioni.md](memory/decisioni.md).
   Apri gli altri file solo quando `handoff.md` li cita, oppure quando ti serve il loro tema.
6. Se il prossimo passo apre un lotto nuovo (il passo 0 di una issue o `2_work-issue`), fai il
   recall in Hindsight sulle issue del lotto (sezione «Hindsight»). Se il passo chiude un lotto o
   continua un lavoro già descritto in `handoff.md`, il recall non serve.
7. Esegui il «Prossimo passo» di `handoff.md`. Se al passo 3 lo stato non coincide, ricava il passo
   dallo stato reale: per esempio, con il worktree del lotto già creato, il passo del workflow che
   segue.

## Workflow di un lotto

Un lotto è un gruppo di issue risolte in un worktree, un branch e una PR. Le issue sono nel
progetto Linear `wt` (team `ICH`): per leggerle e cambiarle usa la skill `trinity:linear`. Una
issue nuova si crea con `/trinity:workflow:0_create-issue <descrizione del lavoro da fare>` e si
assegna subito a una milestone del progetto: il comando non imposta la milestone, quindi
l'assegnazione si fa con `trinity:linear`. Milestone e issue seguono la roadmap di `WT_PLAN.md`
(sezione 10), e i lotti seguono lo stesso ordine. La prima versione utilizzabile è la fine della
fase 6.

### Comandi

L'utente lancia i comandi della tabella: il modello non può invocarli. Proponi il comando con i suoi
argomenti in un blocco di codice e fermati. `<ID...>` sono gli ID delle issue del lotto. I passi 2–6
trovano il worktree da quegli ID, quindi passali sempre nello stesso ordine; il passo 8 usa invece
il nome del worktree (`<prefisso>+<ID-numeri>`).

| Passo | Comando | Cosa fa |
|---|---|---|
| 0 | — | Spiega all'utente le issue del lotto (regola «Passo 0»), poi proponi il passo 1 |
| 1 | `/trinity:workflow:1_create-worktree master <ID...>` | Crea il branch `<prefisso>/<ID-numeri>` e il worktree in `.claude/worktrees/` |
| 2 | `/trinity:workflow:2_work-issue <ID...>` | Porta le issue a In Progress, scrive il piano, implementa e apre la PR, senza merge |
| 3 | `/trinity:workflow:2_work-simplify <ID...>` | Semplifica il codice della PR |
| 4 | `/trinity:workflow:2_work-verify <ID...>` | Prova la PR sulla superficie: i comandi di `wt` in un repository temporaneo, con Git e Unison reali |
| 5 | `/trinity:workflow:3_independent-review <ID...> model=<reviewer> verify=<verify>` | Review avversaria in sola lettura, con reviewer e verify passati sempre per esteso (per esempio `model=fable-xhigh verify=gpt-sol-high`, l'ex `hard`, o `model=fable-high verify=deepseek`, l'ex `soft`). Con dei finding, correggi quelli che sceglie l'utente; la regola «Review» dice quando serve la review mirata: lo stesso comando, con gli stessi `model=` e `verify=`, più `since=<SHA recensito>` |
| 6 | `/trinity:workflow:4_review-fix-loop <ID...> [round=N] [model=…] [model2=…] [lastcheck=…]` | Al posto della review mirata, se l'utente lo sceglie: due review in parallelo e fix in al massimo 3 round (o `round=N`, da 1 a 5); gli argomenti facoltativi cambiano i modelli delle due review e del round finale sul diff dei fix |
| 7 | Merge della PR | Lo fa l'utente, alle condizioni della regola «Merge» |
| 8 | `/trinity:workflow:5_remove-worktree <prefisso>+<ID-numeri>` | Rimuove worktree e branch; poi esegui «Chiusura dopo il merge» |

### Regole

- **Passo 0**: prima del worktree, per ogni issue spiega in modo chiaro che cosa chiede, quali
  sezioni di `WT_PLAN.md` realizza, i test di accettazione della fase e le scelte aperte. Aggiungi
  un esempio (comandi, sequenza di eventi o figura) quando rende la spiegazione più chiara. Le
  domande all'utente vengono dentro `2_work-issue`, prima del piano.
- **Memoria nel piano**: aggiungi al piano di `2_work-issue` una sezione «Memoria consultata»: la
  query del recall in Hindsight e i fatti utili trovati, oppure «nessun fatto utile»; i file di
  `memory/` aperti; le righe della sezione 14 di `WT_PLAN.md` che toccano il lotto; le pagine del
  bank lette, di solito «Decisions» e «Conventions». Copia questi fatti nel prompt dei subagenti.
- **Un lotto alla volta**: ogni lotto parte da `master` aggiornato, dopo il merge del lotto
  precedente. Non passare alla fase successiva se i test della fase corrente falliscono.
- **Dimensione del lotto**: al passo 0 proponi lotti di al massimo due issue. Un lotto più grande
  richiede una scelta esplicita dell'utente: una PR grande allunga ogni review e lascia più fix
  senza una nuova review (il lotto della fase 2 aveva quattro issue, oltre 2100 righe e 17 finding
  in due review).
- **Requisiti**: non cambiare i requisiti di `WT_PLAN.md` e non aggiungere funzioni non richieste.
  Un lotto tocca solo il codice delle sue issue. Se un requisito o un acceptance criterion si
  rivela sbagliato o impossibile, fermati e proponi all'utente il testo nuovo; dopo la conferma
  aggiorna `WT_PLAN.md` e la issue su Linear.
- **Scelte**: una scelta con due letture valide spetta all'utente. Prima di chiedere, cerca la
  risposta in [memory/decisioni.md](memory/decisioni.md), nelle sezioni 15 e 16 di `WT_PLAN.md` e nella
  pagina «Decisions» del bank. Se una scelta chiusa risponde già, applicala e dillo all'utente in
  una riga, con la fonte.
- **Test**: Minitest. Ogni lotto esegue i test di accettazione della sua fase (`T01`–`T38`) in
  `test/integration/`, con Git e Unison reali, in cartelle temporanee. Un test non tocca mai un
  progetto dell'utente né `~/.unison`. Un fix parte da un test che fallisce sul codice attuale:
  prima del commit del fix esegui dalla radice del worktree
  `bash .claude/scripts/red-green.sh <ref di partenza> <file di test...>`, e crea il commit solo
  con `PASS`. Il ref di partenza è lo SHA recensito, oppure l'ultimo commit prima del fix.
- **Ambiente ostile**: un comando che legge percorsi ha un test per ognuno di questi casi, già nel
  piano di `2_work-issue`: `exe/wt` avviato senza locale (`LC_ALL=C`), percorso non ASCII, nome
  che non è UTF-8, directory corrente cancellata, variabili di Git ereditate (`GIT_DIR`), worktree
  annidato in un altro worktree, submodule. La suite gira nel locale UTF-8 dell'utente: senza
  questi test i difetti compaiono solo nel verify o in review.
- **Causa prima del fix**: prima di correggere un problema del verify o un finding della review
  scrivi in una riga il meccanismo, cioè quale codice produce il difetto e perché. Correggi nel
  punto in cui il difetto nasce, per tutta la classe degli input, non nel punto in cui il sintomo
  appare. Se un fix precedente ha già toccato lo stesso difetto, il punto della causa è quel fix.
- **Prove e decisioni subito**: non aspettare la chiusura del lotto. Una prova nuova su Unison, su
  Git o sugli hook entra nella sezione 14 di `WT_PLAN.md` nel worktree del lotto, nello stesso
  commit del codice o del fix che la usa. Un comportamento provato di Ruby entra in
  `memory/ambiente.md` allo stesso modo. Una decisione dell'utente entra in `memory/decisioni.md`
  e in un commento sulla issue nel turno in cui l'utente la prende.
- **Verify**: lo script delle prove di una fase nasce in `.claude/skills/verify/fase<N>.sh`, nel
  worktree del lotto, ed entra nella PR. Riesegui a ogni verify anche gli script delle fasi
  precedenti.
- **Prima della PR e dopo ogni round di fix della review**: la suite completa dei test passa, con
  la coverage sopra le soglie, e RuboCop non trova offense: i comandi sono in
  [memory/ambiente.md](memory/ambiente.md). `.rubocop_todo.yml` congela le offense che c'erano
  quando RuboCop è entrato nel progetto: non rigenerarlo per far passare codice nuovo, correggi le
  offense. Il progetto non ha ancora una CI: quando una issue la aggiunge, aggiorna questa regola e
  la regola «Merge».
- **Unison**: non eseguire mai `unison` senza la variabile `UNISON`: `~/.unison` contiene archivi
  dell'utente. Se una dipendenza non offre quello che serve, documenta il limite e fallisci in
  sicurezza: non inventare opzioni.
- **Ruby**: Ruby 4.0.7 di mise. Nessuna gem a runtime; `minitest`, `rake`, RuboCop e SimpleCov
  stanno nel `Gemfile`. Prima di usare una libreria nuova controlla se è una default gem
  ([memory/ambiente.md](memory/ambiente.md)).
- **Commit**: un commit per issue, Conventional Commits in inglese con scope.
- **Merge**: chiedi il merge all'utente quando valgono le «Condizioni di merge» di
  `3_independent-review`; senza CI, i controlli sono la suite verde, con la coverage sopra le
  soglie, e RuboCop pulito sull'ultimo commit della PR. Il merge lo esegue l'utente:
  `gh pr merge <n> --merge`. Questa richiesta prevale su «Non proporre comandi di merge» di
  `3_independent-review` e `4_review-fix-loop`.
- **Review**: `4_review-fix-loop` crea le issue dei finding residui senza chiedere: in questo
  progetto chiedi prima la conferma all'utente. Un difetto nuovo trovato in review diventa una
  issue nuova in Backlog, con la conferma dell'utente. Dopo i fix di una review con almeno un
  finding MEDIUM, HIGH o BLOCKER proponi la review mirata, con `since=<SHA recensito>`: legge
  solo i commit dei fix. Dopo i fix di una review con soli finding LOW non proporre un'altra
  review: se valgono le condizioni della regola «Merge», chiedi il merge, e scrivi nel commento
  sulla PR quali commit non hanno avuto una review.
- **Azioni esterne**: creare un repository su GitHub, fare il merge di una PR, pubblicare la gem,
  cambiare le impostazioni dell'utente o scrivere in un bank Hindsight che non è quello del progetto
  richiedono la conferma esplicita dell'utente. Il push dei branch dei lotti e l'apertura delle PR
  sono autorizzati.
- **Lingua** (label di progetto `lang:it` e `git:en`): issue e commenti su Linear in italiano;
  commit, titolo e corpo delle PR in inglese. `CLAUDE.md`, `handoff.md`, `memory/` e `WT_PLAN.md`
  restano in italiano.
- **File di Claude nei worktree**: un worktree riceve `CLAUDE.md`, `memory/` e `.claude/` solo se
  Git li traccia. È il problema che `wt` risolve: finché `wt` non funziona, lo stato di questi file
  è scritto in `handoff.md`.

### Chiusura dopo il merge

Dopo il merge della PR, e dopo `5_remove-worktree`, esegui questi passi in ordine, senza aspettare
che l'utente li chieda. Prima controlla che il checkout principale sia su `master`, allineato a
`origin/master`, con `git status` vuoto.

1. Esegui su `master` la suite completa. Controlla in Linear che le issue del lotto siano a Done,
   oppure nello stato scelto con l'utente. Nella stessa richiesta chiedi le issue aperte del
   progetto, con la loro milestone: servono al passo 3.
2. Controlla che le decisioni dell'utente del lotto siano in un commento sulla issue Linear e in
   [memory/decisioni.md](memory/decisioni.md), e che le prove nuove siano nella sezione 14 di
   `WT_PLAN.md` (regola «Prove e decisioni subito»): scrivi quelle che mancano. Scrivi l'esito di
   review e verify in un commento sulla PR. Scrivi le lezioni durevoli nel file del tema in
   `memory/`.
3. Fai il retain in Hindsight, con il formato di `.claude/skills/hindsight-wt/SKILL.md`, compreso
   il paragrafo «Stato del lavoro».
4. Riscrivi `handoff.md` (sezione «Come scrivere handoff.md»).

## Rilascio

Un rilascio non fa parte del workflow di un lotto: parte solo quando l'utente lo chiede, da
`master`, senza worktree di lotto aperti. Lo guida la skill `trinity:github-pr-release`, con lo
script `git bumpversion` (`scripts/bin/git-bumpversion.mjs` di Trinity, collegato nel PATH come
`git-bumpversion`).

- **Voci**: una modifica con un effetto visibile per chi usa `wt` aggiunge la sua voce in
  `[Unreleased]` di [CHANGELOG.md](CHANGELOG.md), dentro la PR: in inglese, sotto `Added`,
  `Changed`, `Deprecated`, `Removed`, `Fixed` o `Security`, con l'ID della issue nudo
  (`ICH-727`). Refactor, test e documenti interni non hanno una voce.
- **Prima release**: il changelog è nato vuoto il 2026-12-14. I cambi precedenti non hanno una
  voce: prima del primo bump la skill li ricava dalla storia di git, e l'utente li approva.
- **Numero**: `git bumpversion --dry-run` lo propone dai tipi dei commit dopo l'ultimo tag: un
  `feat` porta al MINOR, il resto al PATCH, e in `0.x` anche un cambio incompatibile porta al
  MINOR. Lo conferma l'utente. La versione sta solo in `lib/wt/version.rb`.
- **Bump**: prima i controlli della regola «Prima della PR e dopo ogni round di fix della
  review», poi `git bumpversion <X.Y.Z>`: aggiorna versione e changelog, crea il commit
  `chore(release): X.Y.Z` e il tag `vX.Y.Z`, tutto in locale.
- **Lockfile**: `git bumpversion` non aggiorna `Gemfile.lock`, e il primo `bundle exec` dopo il
  bump vi riscrive `wt-sync (X.Y.Z)` e sporca l'albero. Dopo i controlli, cambia a mano le due
  righe `wt-sync (…)` di `Gemfile.lock` con la versione nuova e crea il commit
  `chore(release): lock wt-sync X.Y.Z in Gemfile.lock`; fra quel commit e `git bumpversion` non
  eseguire Bundler, che le riporterebbe alla versione vecchia (rilascio v0.2.0).
- **Pubblicazione**: `git bumpversion --publish` fa il push di `master` e del tag e crea la GitHub
  Release. È un'azione esterna (regola «Azioni esterne»): serve una conferma esplicita
  dell'utente, a parte da quella sul numero. La pubblicazione della gem non ne fa parte.

## Memoria del progetto

- [memory/indice.md](memory/indice.md) è l'indice: un tema per file, una riga per file. Leggi
  l'indice e apri solo i file che servono.
- La memoria è un consiglio, non la fonte di verità: controlla ogni fatto mutabile sul codice, sui
  test, su git, su Linear e sulle versioni installate.
- Scrivi solo fatti durevoli e controllati sul codice o con una prova.
- Aggiorna il file del tema e non creare duplicati. Per un tema nuovo crea un file e aggiungi la
  sua riga all'indice.
- Quando un fatto cambia, correggi la riga. Quando un fatto non vale più o non serve più (workaround
  tolto, bug corretto, scelta sostituita, misura superata), rimuovi la riga: la storia resta in git.
- Se un controllo sul codice, sui test, su git, su Linear o sulle versioni installate smentisce un
  fatto di `memory/`, correggi o rimuovi il fatto nello stesso lavoro.
- Prima di scrivere un fatto cerca lo stesso tema negli altri file di `memory/`: correggi o rimuovi
  le righe che il fatto nuovo smentisce.
- Le decisioni dell'utente vanno in [memory/decisioni.md](memory/decisioni.md), con la data e il
  motivo. Se una decisione cambia un requisito, aggiorna anche `WT_PLAN.md`.
- I fatti provati su Unison, Git e gli hook di Claude Code stanno nella sezione 14 di `WT_PLAN.md`:
  aggiungi lì le prove nuove, non in `memory/`.
- La storia dei lotti sta in git, nelle PR e in Linear: `memory/` tiene solo fatti durevoli.
- Bug nuovi e lavoro futuro vanno in Linear, con la conferma dell'utente.
- Non scrivere in `memory/` il prossimo passo (va in `handoff.md`), le procedure (vanno in questo
  file), i requisiti (vanno in `WT_PLAN.md`) e i segreti.

## Hindsight

Hindsight è la memoria a lungo termine tra le sessioni: tiene cause radice, decisioni, approcci
scartati e trappole che non stanno nei file del progetto. Per il formato completo carica la skill
`trinity:hindsight`.

- Il bank del progetto è `wt`: lo shim MCP lo ricava dal remote `origin` di Git
  (`https://github.com/ichelema/wt.git`). Il bank esiste dal 2026-12-12, con le missioni, il mental
  model e le 5 pagine di `hindsight.config.json`.
- **Se il remote `origin` manca o cambia, lo shim usa un altro bank**; fuori da un repository Git
  usa il bank comune `trinity-project`. Prima di lanciare uno script di setup controlla il bank
  risolto ([memory/ambiente.md](memory/ambiente.md), «Hindsight»). Se il bank risolto non è `wt`,
  non fare il retain dei fatti del progetto: scrivili in `memory/` e dillo all'utente.
- Usa i tool `mcp__hindsight__*`, non comandi shell. Fa eccezione la configurazione del bank
  (punto «Configurazione»).
- Recall e retain automatici sono spenti: li chiami tu. All'avvio un hook di Trinity mostra il
  mental model «Apprendimenti ricorrenti e criticità»: è un consiglio, come il recall.
- **Recall** (`mcp__hindsight__recall`) all'inizio di ogni lotto, con una query sulle issue, sui
  comandi, sui file e sugli strumenti del lotto. Riportane l'esito nel piano di `2_work-issue`
  (regola «Memoria nel piano»):

  ```json
  {
    "query": "<issue, comandi, file e strumenti del lotto>",
    "budget": "high",
    "tags": ["claude-code", "repo:wt"],
    "tags_match": "any"
  }
  ```

  Fai un recall anche davanti a un fallimento che il diff non spiega, con una query sul sintomo
  (nome del test, messaggio d'errore, comando), e prima di una domanda all'utente quando la scelta
  potrebbe essere già stata fatta e `memory/decisioni.md` non risponde.

- **Pagine**: le 5 pagine di conoscenza del bank, definite in `hindsight.config.json`, non vengono
  iniettate all'avvio; si leggono con `mcp__hindsight__get_page` e il loro id:

  <!-- prettier-ignore -->
  | Pagina | `page_id` |
  |---|---|
  | Decisions | `kp-7cea26227b4c462abd96ad0e138160df` |
  | Conventions | `kp-d0c5bbc3040d41e6bccd697e77238b5a` |
  | Feature Work | `kp-1eb12115ac1644e891a70a650526a219` |
  | Components | `kp-c4db40f93b8b463fb6fe079d31cc9787` |
  | Concepts | `kp-1adb1007b3dd4af8a94def4998eb8cc4` |

  Se `get_page` risponde che la pagina non esiste, trova l'id con `mcp__hindsight__search_pages` e
  correggi questa tabella. È testo già sintetizzato, senza chiamate LLM; come il recall, è un
  consiglio da controllare sul codice.

- **Retain e reflect**: il retain (`mcp__hindsight__retain`) al passo 3 della chiusura e alla fine
  di ogni task significativo fuori dai lotti; il reflect (`mcp__hindsight__reflect`) quando serve
  una sintesi su molte memorie. Prima di chiamarli leggi `.claude/skills/hindsight-wt/SKILL.md`:
  formato di `context`, `content` e `tags`, cosa non salvare e quando il reflect serve.
- **Configurazione**: `hindsight.config.json` e `.claude/skills/hindsight-wt/bank-config.json` non
  arrivano da soli nel bank. Dopo ogni modifica applicala al bank come dice «Configurazione del
  bank» di `.claude/skills/hindsight-wt/SKILL.md`.
- I subagenti non leggono Hindsight: copia nel loro prompt i fatti utili, con la data o la fonte.
- Se il server non risponde, prosegui e dillo in una riga.

## Come scrivere handoff.md

`handoff.md` dice solo cosa fare nella prossima sessione. Riscrivilo per intero quando l'utente
chiude la sessione e alla fine di «Chiusura dopo il merge». Scrivilo nel checkout principale, su
`master`: la sessione nuova legge quel file. Tre sezioni:

- **Stato**: data, ultimo merge su `master` (PR e commit), lotto, branch, worktree e PR in corso,
  ultima suite di test (comando ed esito), stato del bank Hindsight se è cambiato.
- **Prossimo passo**: passi numerati, con il comando da proporre all'utente. Il primo passo rimanda
  ai passi 1–6 di «Come riprendere il lavoro» e comincia con «Se non li hai già fatti».
- **Decisioni che servono all'utente**: le domande aperte, oppure «Nessuna».

Non scrivere in `handoff.md` la storia del lavoro (sta in git, in Linear e nelle PR), i fatti
durevoli (vanno in `memory/`) e i requisiti (vanno in `WT_PLAN.md`).
