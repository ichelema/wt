---
name: verify
description: >-
  Ricetta per provare wt sulla sua superficie, cioè il comando `wt` installato dalla gem wt-sync,
  in una cartella temporanea. Usala nel passo `2_work-verify` di un lotto, oppure quando serve
  provare a mano un comando di wt come lo vede un utente. Non sostituisce la suite di test.
---

# Verify di wt

La superficie di `wt` è il comando installato dalla gem `wt-sync`, non `lib/` del repository.
Costruisci la gem, installala in una `GEM_HOME` temporanea e avvia `wt` da una cartella fuori dal
repository, senza Bundler. Ricetta provata il 2026-12-12 con Ruby 4.0.7, RubyGems 4.0.20 e mise
2026.12.4 (PR #1, fase 1).

## Regole

- Lavora solo in una cartella creata con `mktemp -d "$HOME/.claude/tmp/verify.XXXXXX"`: Blast
  Radius lascia cancellare senza conferma solo sotto `~/.claude/tmp/`.
- Non avviare `wt` con `bundle exec`, con `ruby -Ilib exe/wt` o dentro il repository: proveresti
  `lib/` del worktree e non la gem installata.
- Non toccare un progetto dell'utente, `~/.unison` o `~/.claude/`. Dalla fase 3, ogni `unison`
  lanciato a mano per controllare uno stato ha la variabile `UNISON` puntata dentro la cartella
  temporanea (`CLAUDE.md`, regola «Unison»).
- Non modificare file nel worktree: catture e log vanno nella cartella temporanea. L'unica
  eccezione è lo script delle prove della fase, `.claude/skills/verify/fase<N>.sh`: nasce nel
  worktree ed entra nella PR (`CLAUDE.md`, regola «Verify»).
- Il tool Bash non conserva variabili e funzioni da una chiamata all'altra. Esegui i passi 1–3 in
  una sola chiamata. Altrimenti annota il valore di `$V` dopo il primo blocco, e ripeti in testa a
  ogni chiamata successiva `V=<valore>` e il blocco di `RB` e `run` del passo 2. Senza `V` i
  percorsi diventano `/wt-sync.gem`, `/bin` e simili, e la pulizia non trova la cartella.

## 1. Costruisci e installa la gem

Dalla radice del worktree:

```bash
V=$(mktemp -d "$HOME/.claude/tmp/verify.XXXXXX")
mise exec -- gem build -q wt-sync.gemspec --output "$V/wt-sync.gem"
mise exec -- env GEM_HOME="$V/gh" GEM_PATH="$V/gh" gem install -q --local --no-document \
  --install-dir "$V/gh" --bindir "$V/bin" "$V/wt-sync.gem"
```

Controlla il contenuto della gem: solo `exe/` e `lib/`, nessuna dipendenza, nessuna licenza
(decisioni D2, D3 e scelta tecnica 7 di `WT_PLAN.md`).

```bash
tar -xOf "$V/wt-sync.gem" metadata.gz | gunzip | ugrep -A12 '^files:'
tar -xOf "$V/wt-sync.gem" metadata.gz | gunzip | ugrep -n '^(dependencies|licenses):'
```

## 2. Avvia `wt` come un utente

La funzione `run` avvia `wt` con un ambiente pulito (`env -i`): nel `PATH` ci sono solo la cartella
`bin` temporanea, la cartella del Ruby di mise e `/usr/bin`. Stampa stdout, stderr e codice di
uscita, che sono la cattura della prova.

```bash
mkdir -p "$V/cwd"
RB=$(dirname "$(mise which ruby)")
run() {
  echo "\$ wt $*"
  ( cd "$V/cwd" && env -i HOME="$HOME" PATH="$V/bin:$RB:/usr/bin" \
      GEM_HOME="$V/gh" GEM_PATH="$V/gh" wt "$@" ) >"$V/out" 2>"$V/err"
  local code=$?
  sed 's/^/  out| /' "$V/out"; sed 's/^/  err| /' "$V/err"; echo "  exit=$code"
}
```

Passa gli argomenti a `run` uno per uno (`run version --json`). In zsh una variabile che contiene
più parole va divisa con `${=var}`, altrimenti arriva a `wt` come un solo argomento.

## 3. Prove

Codici di uscita del contratto (`WT_PLAN.md`, sezione 3): 0 riuscito, 10 conflitto, 11 non
convergente, 20 errore di I/O o di stato, 64 uso non valido, 130 comando interrotto con Ctrl-C.
Ogni errore va su stderr con il prefisso `wt: `; un errore d'uso aggiunge l'uso del comando e il
rimando a `wt help`. Un backtrace di Ruby su stderr (`.rb:<riga>:in`) o il codice 1 sono sempre
un difetto.

Prove della fase 1, da ripetere in ogni verify perché coprono la CLI comune:

| Prova | Atteso |
|---|---|
| `run version` | `wt <versione>`, codice 0 |
| `run version --json` | un oggetto JSON con `version`, codice 0 |
| `run help`, `run --help`, `run -h` | l'elenco dei comandi pubblici, senza `merge-helper` e `hook`, codice 0 |
| `run help <comando>`, `run <comando> --help` | l'aiuto del comando, codice 0 |
| `run` | `wt: missing command` su stderr, codice 64 |
| `run bogus`, `run VERSION` | `wt: unknown command '…'`, codice 64 |
| `run version --bogus`, `run --bogus`, `run --version` | `wt: invalid option: …`, codice 64, nessuna uscita anticipata di `OptionParser` |
| `run version extra`, `run help version extra` | errore d'uso, codice 64 |

Per un comando nuovo prova il comando con le sue opzioni, poi almeno un bordo: opzione scritta male,
argomento mancante o in più, `--json` letto da un parser, comando ripetuto due volte di seguito.

```bash
( cd "$V/cwd" && env -i HOME="$HOME" PATH="$V/bin:$RB:/usr/bin" GEM_HOME="$V/gh" GEM_PATH="$V/gh" \
    wt version --json ) | mise exec -- ruby -rjson -e 'p JSON.parse($stdin.read)'
```

## 4. Dalla fase 2: un repository Git temporaneo

I comandi che lavorano su un repository (`wt init`, `wt sync`, `wt attach` e gli altri) si provano
in un repository creato nella cartella temporanea, con i worktree in `.claude/worktrees/` come nel
progetto di riferimento:

```bash
git init -q -b master "$V/repo"
git -C "$V/repo" commit -q --allow-empty -m init
mkdir -p "$V/repo/memory"
echo "# hub" > "$V/repo/CLAUDE.md"
git -C "$V/repo" worktree add -q -b feature "$V/repo/.claude/worktrees/feature"
```

Per avviare `wt` dentro il repository, cambia nella funzione `run` la cartella `$V/cwd` con il
percorso voluto. Controlla dopo ogni prova lo stato Git (`git -C "$V/repo" status --short`) e il
contenuto di `.git/unison/`. I fatti già provati su Unison, Git e gli hook sono nella sezione 14 di
`WT_PLAN.md`.

## 5. Prove della fase 2: lo script `fase2.sh`

`fase2.sh`, in questa cartella, contiene le 110 prove del lotto della fase 2 (PR #2, due aggiunte nella fase 3) su `wt init`,
`wt doctor` e sulla CLI comune. Ogni prova ha l'esito atteso: lo script stampa una riga `ok` per
prova, la cattura intera solo quando l'esito è diverso, e alla fine la riga `TOTALE`. Rieseguilo a
ogni verify, dopo il passo 1: mostra le regressioni sui comandi già consegnati.

```bash
RB=$(dirname "$(mise which ruby)")
bash .claude/skills/verify/fase2.sh "$V" "$RB" > "$V/fase2.log" 2>&1
ugrep -a -v '^ok  ' "$V/fase2.log"   # atteso: i titoli dei gruppi e «TOTALE: 110 prove, 110 ok, 0 con problemi»
```

| Gruppo | Che cosa prova |
|---|---|
| A | CLI comune: `version`, `help`, errori d'uso con codice 64 |
| B | Flusso principale: `wt doctor` prima di `wt init`, `wt init` dal main worktree e da un worktree, ripetizione, `info/exclude` |
| C | Errori: fuori da Git, repository bare, percorso tracciato, T30, symlink, `config.yml` non valido, dipendenze mancanti, riga di `info/exclude` mancante e riparata |
| D | Lock tenuto da un altro processo, timeout con codice 11, `SIGTERM`, Ctrl-C vero in tmux, cinque `wt init` insieme |
| E | T18 sulla superficie, senza locale: percorsi non ASCII, a capo nel nome, worktree `prunable`, nomi che non sono UTF-8, JSON con U+FFFD |
| F | Nomi con `*`, `?`, `[` e `#`: Git ignora solo i nomi esatti |
| G | `.git` non scrivibile, stato parziale, `config.yml` vuota, file temporaneo residuo |
| H | La `HOME` di prova resta vuota |

Lo script non controlla `~/.unison`: confronta a mano la data di modifica prima e dopo
(`stat -c %y ~/.unison`).

Per un comando nuovo scrivi le prove nello script della sua fase, `fase<N>.sh` in questa cartella,
con le stesse funzioni `check` ed `expect`. Scrivi lo script nel worktree del lotto prima della
prima prova: dopo un fix le prove si ripetono tutte, e uno script nella cartella temporanea si
perde.

## 6. Prove della fase 3: lo script `fase3.sh`

`fase3.sh` prova il motore di sincronizzazione sulla gem installata. I gruppi A–J vengono dal lotto
3a (PR #3), quando il motore non aveva un comando: lo script scrive in `$V/driver.rb` un programma
che carica la gem con `require "wt"` e guida `Wt::Pairs` con l'ambiente di `env -i`. I gruppi L–S
vengono dal lotto 3b (PR #4) e passano da `wt sync`. Si esegue dopo `fase2.sh`, sulla stessa
installazione, in una cartella `$V` nuova (lo script non riparte su un `$V/f3` già usato):

```bash
bash .claude/skills/verify/fase3.sh "$V" "$RB" > "$V/fase3.log" 2>&1
ugrep -a -v '^ok  ' "$V/fase3.log"   # atteso: i titoli dei gruppi e la riga TOTALE senza problemi
```

| Gruppo | Che cosa prova |
|---|---|
| A, B | La gem contiene il motore; percorsi sovrapposti ridotti da `wt init` e `wt doctor` (E19) |
| C, D | Registrazione, marcatore, permessi, prima sincronizzazione, propagazione nei due sensi |
| E | Conflitto (codice Unison 1), modifiche identiche, simulazione senza scritture |
| F, G | T19: archivi spariti, corrotti o vuoti fermano con 20 prima di Unison; `confirmbigdel` non blocca la coppia |
| H | Worktree ricreato sullo stesso percorso: generazione nuova, unione senza cancellazioni (E6c) |
| I | Nomi di worktree con spazio o tabulazione finale, ritorno a capo nel nome, non UTF-8 (E23); con un a capo, finale o nel nome, rifiutati con 20 prima di Unison (E35) |
| J | Errori di stato con 20 |
| L | `wt sync` di una coppia: help, registrazione automatica, T03, T04, T05, `results.json`, T24 |
| M | `--dry-run`: create, update e delete (E30), repliche e `results.json` invariati, JSON |
| N | T08, T09 (delete/modify), `confirmbigdel` con 20 e coppia non bloccata |
| O | Worktree non registrati: 10 con `wt attach`, registrazione da `--all` (T34) |
| P | `--all`: T11 in due passate, `max_passes` con 11, `--json`, `--quiet`, conflitto con `--all` |
| Q | Rifiuti con 20: T17 nel branch di un worktree, repository annidato, link; lock (11, attesa, T12); errori d'uso |
| R | Senza locale: nomi non UTF-8 sincronizzati e con a capo rifiutati nella sola loro coppia (E35), JSON con U+FFFD, worktree prunable, `GIT_DIR` ereditata, directory corrente cancellata |
| S | Ctrl-C in tmux a metà di `wt sync --all` con 6000 file: 130, poi la sincronizzazione converge |
| T | `wt status` (ICH-709): registrazione solo simulata, T22 (output, `.git/unison` e repliche invariati), modifiche in attesa poi propagate, conflitto della simulazione e dell'ultimo risultato, `--quiet`, `--worktree` (relativo, ripetuto, mancante, main, sconosciuto, senza valore), `--json` anche d'errore, worktree da registrare e mancanti, copia lasciata in `tmp/`, lock con 11, `GIT_DIR` ereditata, Ctrl-C in tmux durante la simulazione con 15000 file |
| U | `wt sync --dry-run` con archivi veri invariati (E34); worktree con l'a capo nel nome come errore della sua coppia e hub con l'a capo rifiutato con 20 (ICH-724, E35) |
| K | `HOME` di prova vuota e `~/.unison` invariato |

## 7. Prove della fase 4: lo script `fase4.sh`

`fase4.sh` prova `wt attach` e l'hook Git `post-checkout` (lotto 4a, gruppi A–I), `wt remove` e la
cancellazione delle coppie (lotto 4b, gruppi L e M) e `wt list` (lotto 4c, gruppo N) sulla gem installata. I comandi `git` che
devono avviare l'hook girano con l'ambiente di `env -i` e con la cartella `bin` della gem nel
`PATH`, come in una sessione dove `wt` è installato. Gli script delle fasi 2 e 3 creano invece i
worktree con `-c core.hooksPath=/dev/null`, così le loro prove restano quelle di prima. Si esegue
sulla stessa installazione, in una cartella `$V` senza `f4/`:

```bash
bash .claude/skills/verify/fase4.sh "$V" "$RB" > "$V/fase4.log" 2>&1
ugrep -a -v '^ok  ' "$V/fase4.log"   # atteso: i titoli dei gruppi e la riga TOTALE senza problemi
```

| Gruppo | Che cosa prova |
|---|---|
| A | CLI di `wt attach`: help, uso, errori d'uso con 64, main worktree senza `wt init` |
| B | `wt init` installa l'hook (0755) e l'adattatore (0600); secondo `wt init` invariato; `wt doctor` ok |
| C | T27 e T02: `git worktree add` con branch e `--detach` registra; switch nel main e nel worktree, orfano nel main, `--no-checkout`, `checkout -- file` non avviano `wt` |
| D | `wt attach` esplicito: il comando stampato da `wt sync --all` eseguito da `sh`, unione con conflitto, idempotenza, rifiuti con 20 |
| E | Recovery: `wt sync`, `--all` e `status` restano a 20 con il comando; `wt attach` fa l'unione pura |
| F | `wt attach` fallito dall'hook (20, `wt` fuori dal `PATH`, lock con 11): `git worktree add` esce con 0 |
| G | Hook di altri, `core.hooksPath` tracciato, riga in fondo a un hook `sh -e` senza `wt init` |
| H | Nomi non ASCII e non UTF-8 con l'hook, `GIT_DIR` ereditata, directory corrente cancellata, repository SHA-256 |
| I | Ctrl-C in tmux durante `wt attach` con 6000 file: 130, poi un nuovo attach completa |
| L | `wt remove`: T16 e T35 (cambio nell'hub, cartella e `pairs/<id>` cancellate), T15 con un conflitto (10), percorso relativo, `--json`, `--quiet`, rifiuto di Git (20), worktree che ne contiene un altro, main, cartella qualsiasi, cartella sparita con `git worktree prune`, lock con 11, nome non UTF-8 senza locale, directory corrente cancellata |
| M | Coppie orfane: `[MISSING]` in `wt status` e `--dry-run` senza cancellare, `[DELETED]` da `wt sync --all`; generazione ritirata da `wt attach`; directory senza voce cancellata, nome che non è un id lasciato |
| N | `wt list`: help e errori d'uso, senza `wt init`, righe `[HUB]`, `[REGISTERED]` con branch ed esito, conflitto con 0, `[NOT REGISTERED]` con un file illeggibile, `[PRUNABLE]`, `[MISSING]` orfana e non orfana, nomi non UTF-8, stesso elenco da un worktree e con `GIT_DIR`, due esecuzioni con `.git/unison` identico e senza `sync.lock`, lock tenuto, `results.json` non valido, marcatore illeggibile, directory corrente cancellata |
| K | `HOME` di prova vuota e `~/.unison` invariato |

## 8. Prove della fase 5: lo script `fase5.sh`

`fase5.sh` prova il registro dei conflitti e `wt conflicts` (lotto 5a, ICH-739, gruppi A–K) e
l'helper di merge e i residui di un merge interrotto (lotto 5b, ICH-740 e ICH-741, gruppi L–O) e
`wt resolve` (lotto 5d, ICH-742, gruppi P–T) sulla gem installata. Si esegue sulla stessa installazione, in una cartella `$V` senza `f5/`:

```bash
bash .claude/skills/verify/fase5.sh "$V" "$RB" > "$V/fase5.log" 2>&1
ugrep -a -v '^ok  ' "$V/fase5.log"   # atteso: i titoli dei gruppi e la riga TOTALE senza problemi
```

| Gruppo | Che cosa prova |
|---|---|
| A | CLI di `wt conflicts`: help, fuori da Git, senza `wt init` (anche `--json`), errori d'uso con 64, elenco vuoto |
| B | T08: riga `id:` sotto `[CONFLICT]`, originali intatti, una voce, metadato, copie con il loro SHA-256, permessi 0700/0600, `wt conflicts` nel worktree e nell'hub, `--json`, `--worktree` |
| C | Stesso id e registro identico su tre sync, anche `--all` |
| D | Istantanea nuova quando il worktree cambia: le due versioni restano |
| E | Chiusura automatica con le repliche rese uguali; un conflitto nuovo sullo stesso file ha un id nuovo |
| F | T09: delete/modify, add/add, file vuoto contro cancellato |
| G | Nessuna chiusura falsa: con `memory/d` cancellata Unison nomina solo la cartella (E43) |
| H | `--dry-run`, `wt status` e `wt conflicts` mostrano l'id e lasciano il registro identico; `wt conflicts` con il lock tenuto; sync ferma dal lock (11) senza chiusure |
| I | T35: worktree rimosso con Git, coppia cancellata, voce `[MISSING]` |
| J | Voce non valida: 20 con le altre elencate, `wt sync` non la tocca; residuo `.new-*` cancellato |
| K | Senza locale: nome non UTF-8 (testo a byte, JSON con U+FFFD, stesso id), `GIT_DIR` ereditata, directory corrente cancellata, sottocartella |
| L | Merge (ICH-740), in un repository suo (`f5/merge`): T07, conflitto con candidato e marcatori `hub`/`base`/`worktree`, add/add `no common base`, T25 binario, T33 JSON e YAML, nomi con `NEW`, `PATH`, `CURRENT1`, `;` e non UTF-8 (nessun comando eseguito), `[PENDING] merge` in `--dry-run` e `wt status`, `wt help` senza `merge-helper`, `wt merge-helper` diretto (64, 20), `auto_merge_text: false`, permessi dopo il merge, gem installata in un percorso con spazio e lettere accentate, Ctrl-C in tmux durante 40 merge |
| M | Residui (ICH-741): elencati da `wt status` e `--dry-run` senza `create`, spostati da `wt sync --all` con cartella, metadati e permessi, fratello di `CLAUDE.md` spostato e nome non esatto lasciato, residuo del worktree, `--json`, `--quiet`, residuo non spostabile (20, Unison non avviato), `wt remove` |
| N | T26 sulla gem installata: Unison fermato con `SIGSTOP` quando i file del merge sono nell'hub, poi `kill -9`; residui solo nell'hub, spostati dalla sync di un'altra coppia; coppia in recovery; `wt attach` |
| O | Senza locale: merge di un nome non UTF-8 con `GIT_DIR` ereditata, residuo non UTF-8 (byte nel testo, U+FFFD nel JSON), directory corrente cancellata |
| P | CLI di `wt resolve` (lotto 5d, ICH-742, repository `f5/resolve`): senza `wt init`, help, errori d'uso con 64, nessun conflitto (anche `--json`) |
| Q | Riga `action:` con il percorso assoluto in `wt sync` e nel JSON, nessuna riga per un `[LAST CONFLICT]` senza id; 64 nell'hub; forma senza opzioni con registro identico; `--worktree` relativo; il comando della riga `action:` eseguito da `sh` scrive le copie di `manual/` (0600); T14 con contenuto e con permessi cambiati dopo `--manual`, anche ripetendo il comando; `--apply` con marcatori nuovi, cartella o file mancante (20), poi riuscito con i permessi dell'hub in tre repliche; voce già chiusa (20); criterio 11 (conflitto nuovo in un altro worktree, 10); `--json` |
| R | Delete/modify con `--root` (cancellato ovunque, versione in `files/`) e con `--local`; conflitto di permessi con `--local`; lato cartella rifiutato con 20 e registro identico, poi chiuso da `wt sync` dopo la copia a mano |
| S | File di 100 MB: `kill -9` mentre `wt resolve --local` scrive il file temporaneo dell'hub, poi `wt sync`, `--all` e `wt status` a 20 con il comando, `[INTERRUPTED]`, lo stesso comando completa; Ctrl-C in tmux mentre `--root` scrive il temporaneo del worktree: 130, repliche intatte, nessun journal né temporaneo |
| T | Senza locale: nome non UTF-8 (comando della riga `action:` eseguito da `sh`, U+FFFD nel JSON), `GIT_DIR` ereditata, directory corrente cancellata |
| Z | `HOME` di prova vuota e `~/.unison` invariato |

Dopo il gruppo G il worktree `feat` ha un conflitto aperto su `memory/d`: ogni `wt sync --all`
successivo esce con 10. Dal gruppo L, con il merge attivo, un file cambiato sulle stesse righe dei
due lati è `merge conflict`, un add/add è `no common base`, e la simulazione mostra un cambio sui
due lati come `[PENDING] … merge` con 0 (`fase3.sh` e `fase4.sh` lo sanno già).

## 9. Prove della fase 6: lo script `fase6.sh` e Claude Code reale

`fase6.sh` prova gli hook di Claude Code (`wt hook session-start`, `wt hook pre-tool-use`),
`wt hooks install [--local]` e i controlli nuovi di `wt doctor` (lotto 6a, ICH-778 e ICH-781), e
`wt hook stop` (lotto 6b, ICH-779), e il recovery dei worktree spostati e i permessi di D14 (lotto
6c, ICH-732 e ICH-723), e le copie conservate e la ricerca dei `.git` interni (lotto 6d, ICH-738 e ICH-790), e l'hook `pre-tool-use` con un worktree dentro un altro (lotto 6e, ICH-791), e il blocco di `wt` in `info/exclude` e la rilettura dei worktree sotto il lock di `wt init` (lotto 6f, ICH-703 e ICH-704), e i comandi del `README.md` (lotto 6g, ICH-782), sulla gem installata. Lo stdin di un hook è il JSON che scrive Claude Code (`bash_json`, `start_json`).
La `HOME` dei comandi è `$V/f6/home`, mai quella dell'utente. Si esegue sulla stessa installazione,
in una cartella `$V` senza `f6/`:

```bash
bash .claude/skills/verify/fase6.sh "$V" "$RB" > "$V/fase6.log" 2>&1
ugrep -a -v '^ok  ' "$V/fase6.log"   # atteso: i titoli dei gruppi, la riga info dei tempi e TOTALE senza problemi
```

| Gruppo | Che cosa prova |
|---|---|
| A | CLI: `wt help` elenca `hooks install [--local]` e non `hook`; errori d'uso con 64 di `wt hooks` e di `wt hook` |
| B | T36 nel file globale: file e cartella nuovi, i tre hook, permessi, ripetizione con file identico, file dell'utente conservato, `CLAUDE_CONFIG_DIR`, `HOME` relativa, file non validi (anche chiave ripetuta, BOM, `1E400`) con 20 e byte identici, link, link pendente, sola lettura |
| C | `--local`: dal main e da un worktree, riga in `info/exclude` e `git status` invariato, fuori da Git, file tracciato, file già ignorato, directory corrente cancellata |
| D | `wt doctor`: hook mancanti, globali, solo locali con la nota; `wt` nel `PATH`, un altro `wt` che esce con 2, nessun `wt`; file non valido; nessuna scrittura; `--json` |
| E | `pre-tool-use`: comandi che non sono una rimozione, T28 con la rimozione vera, D9, le forme riconosciute, stdin non JSON, tool `Write`, `git` fuori dal `PATH` (2), fuori da Git e senza `wt init` (0), `CLAUDE_PROJECT_DIR` |
| F | `session-start`: conflitto su stdout con 0, sync riuscita senza output, stdin non JSON, errore su stdout |
| G | Senza locale: repository non ASCII, nome non UTF-8 senza `cwd` nel JSON, directory del processo cancellata, `GIT_DIR` ereditata, submodule senza `wt init` |
| I | `stop`: T37 (2, poi 0 con una riga JSON `systemMessage`), `stop_hook_active`, perimetro (c no, b e main sì), registro con le sessioni, senza `session_id`, stdin non JSON, fuori da Git, senza `wt init`, sync riuscita, percorso non ASCII, nome non UTF-8, directory del processo cancellata, `GIT_DIR`, submodule |
| J | Lotto 6c, ICH-732: dopo `git worktree move` `wt sync --all`, `wt sync` nel worktree, `--dry-run`, `wt status` (anche `--worktree` e `--json`) e `wt remove` escono con 20, `wt list` con 0, l'hook `pre-tool-use` blocca con 2, l'hook `stop` scrive una riga all'utente; `pairs/<id>` conservata e il file cancellato non torna; il comando `wt attach` stampato, eseguito da `sh`, esce dal recovery e cancella la coppia vecchia. Hub spostato con il worktree dentro e `git worktree repair`; `state/pairs.json` perso, anche senza la directory della coppia; percorso vecchio riusato da `git worktree add` con l'hook `post-checkout` vero; nome non UTF-8 senza locale e con `GIT_DIR` |
| L | Lotto 6c, ICH-723: setgid di una cartella e setuid di un file solo nell'hub: `wt status` 0 senza `[UNREGISTERED]`, `wt sync --all` registra con 0 e i bit restano dove erano; sticky diverso: 10 con `wt attach` |
| M | Lotto 6d, ICH-738: cancellazioni propagate, annotazione conservata da un sync vuoto, `git worktree remove` diretto, poi `[DELETED]` e tre `[KEPT]` (anche un nome non UTF-8) con le copie in `state/kept/<id>/`; seconda sync senza `[KEPT]`; stesso percorso riusato, registrato da `wt sync --all --json` con `kept`; nessuna copia dopo `wt remove`; copia non spostabile (20, coppia conservata, poi completata); corsa vera con `git worktree remove` rallentato da `strace` (E52); `unison` di appoggio che toglie `.git` dopo la prima esecuzione: 20 e `b.md` intatto |
| N | Lotto 6d, ICH-790: `git worktree move` dell'esterno, `wt attach`, `wt remove` con 20 e il file del worktree interno intatto, `--json`, `GIT_DIR`; interno tolto da `prune`; percorsi relativi spostati a un'altra profondità; cartella illeggibile; repository annidato con un suo worktree (0); nome interno non UTF-8 senza locale |
| P | Lotto 6f, ICH-703: blocco in fondo con le righe dell'utente prima, `wt init` ripetuto senza riscrivere; percorso tolto da `config.yml`: `wt doctor` 20, `wt init` stampa `Removed from`, `memory/` visibile in `git status` del worktree, `wt remove` rifiuta con 20 e il file resta; riga di `wt hooks install --local` dopo il blocco e conservata; CRLF senza riscrittura; adozione delle righe vecchie con `/memory` tolta; confini malformati (20, nessuno stato), sistemati a mano, `wt doctor` senza `run 'wt init'`; link che resta link con il modo 640, nessun temporaneo; sola lettura con 20; senza locale: repository non ASCII, riga non UTF-8 conservata, percorso non ASCII, riga non UTF-8 nel blocco in testo e in JSON con U+FFFD |
| Q | Lotto 6f, ICH-704: `flock` tiene `sync.lock`, `wt init` aspetta, un worktree nasce in `memory/w1`: 20, restano solo `.git/unison` e `sync.lock`, `info/exclude` invariato |
| R | Lotto 6g, ICH-782: il quick start del README sulla gem installata (`wt init` con tre righe, `config.yml`, blocco di `info/exclude`, `git worktree add` registrato, modifica e `wt sync --all`, `wt status`, `wt list`, `wt doctor`, `wt hooks install --local`); `wt init` con un percorso tracciato: 20 senza `.git/unison`; conflitto: 10, `wt conflicts`, `wt list` con 0, `--root` prima di `--manual` 10, conflitto di un altro worktree 20 con `--worktree`, `--manual`, `--apply` con `[RESOLVED]`; `wt attach --json` e `wt list --json`: 64 |
| H | Mediana di 7 esecuzioni: l'hook senza rimozione costa meno di `wt version` (circa 65 contro 105 ms il 2026-12-18) |
| Z | `~/.unison` e `~/.claude/settings.json` dell'utente invariati |

**Claude Code reale.** I test e `fase6.sh` avviano `wt hook` con un JSON scritto a mano; quello che
arriva al modello si prova solo con una sessione vera (prova E48 della sezione 14 di `WT_PLAN.md`).
Ricetta del 2026-12-18 (Claude Code 2.1.352):

1. In `$V/cc/repo`: `wt init`, tre worktree con `-c core.hooksPath=/dev/null`, `wt sync --all`, un
   conflitto, poi `wt hooks install --local`. Mai `wt hooks install` senza `--local`: scriverebbe
   nelle impostazioni dell'utente.
2. Un `wt` di appoggio in `$V/cc/logbin`, primo nel `PATH`: registra argomenti, directory e JSON di
   ogni hook in `$V/cc/hook.log`, poi passa lo stdin a `$V/bin/wt`.
3. Dalla cartella del repository:
   `PATH="$V/cc/logbin:$V/bin:$RB:$PATH" GEM_HOME="$V/gh" GEM_PATH="$V/gh" claude -p --setting-sources project,local --output-format json --max-turns 8 --allowedTools "Bash(cd:*)" "Bash(pwd)" "Bash(git -C:*)" < prompt.txt`.
   `--setting-sources project,local` tiene fuori gli hook dell'utente, come Blast Radius.
4. Il prompt chiede passi fissi: citare le righe di `SessionStart`, eseguire il comando, citare il
   messaggio del blocco. `.result` contiene solo l'ultimo messaggio: il resto è nella trascrizione
   `~/.claude/projects/<cartella>/<session_id>.jsonl` (`session_id` e `transcript_path` sono nel
   JSON degli hook).
5. Per creare un file dentro la sessione usa il tool `Write` (`--allowedTools "Write"`): una
   redirezione di Bash chiede l'approvazione e con `-p` non parte.

Gli script `claude-code-setup.sh` e `claude-code.sh` (lotto 6g, ICH-782, prova E57) eseguono
questa ricetta con tre prove: due sessioni in parallelo in `wa` e `wb` che creano un file
condiviso, un conflitto che arriva al modello una sola volta, una `git worktree remove` bloccata.
Lanciali dopo gli script delle fasi, che misurano i tempi nel gruppo H:

```bash
bash .claude/skills/verify/claude-code-setup.sh "$V" "$RB"
bash .claude/skills/verify/claude-code.sh "$V" "$RB" > "$V/claude-code.log" 2>&1
tail -1 "$V/claude-code.log"   # atteso: TOTALE: 14 prove, 14 ok, 0 con problemi
```

Il `wt` di appoggio scrive ogni hook, con il codice di uscita, in `$V/cc/hook.log`. Le sessioni
usano il login dell'utente e `--model sonnet`, e scrivono le trascrizioni in `~/.claude/projects/`.

## Trappole

- Se l'utente ha una chiave di firma in `~/.gem/gem-private_key.pem` (c'è dal 2026-12-19), `gem
  build` firma la gem con quella chiave e chiede la passphrase: senza terminale fallisce con
  `Could not parse PKey`. Al passo 1 costruisci e installa con una `HOME` temporanea:
  `mkdir -p "$V/buildhome"`, poi `HOME="$V/buildhome" mise exec -- gem build …` e lo stesso per
  `gem install`.

- Un worktree dentro l'hub (`.claude/worktrees/`) compare in `git status` dell'hub come `?? .claude/`
  quando il repository di prova non lo esclude: per T24 confronta lo stato Git prima e dopo, non
  con uno stato vuoto.
- Per un Ctrl-C a metà di `wt sync --all` serve lavoro vero: 3000 file nuovi finiscono in meno di
  1,2 s, 6000 file con tre worktree durano circa 5 s. Scrivi il codice di uscita in un file: la
  sessione tmux può chiudersi prima della cattura del pannello.
- Un KO di un gruppo Ctrl-C (`fase3.sh` gruppo S, 2026-12-20) con `no server running on
  /tmp/tmux-<uid>/wtverify` nel log e `exit=0` vuol dire che il server tmux non c'era quando è
  partito `send-keys`: la sincronizzazione è finita senza segnale. È un problema dell'ambiente, non
  di `wt`: riesegui lo script in una cartella `$V` nuova, con `gh/`, `bin/` e la gem collegati.

- `fase3.sh` controlla il contenuto di `$V/wt-sync.gem`: se gli script girano in cartelle diverse
  da quella della gem, collega anche il file della gem, non solo `gh/` e `bin/`.

- Ogni script di fase lavora in una sua sottocartella di `$V` (`fase3.sh` usa `$V/f3`): gli script
  girano sulla stessa installazione, e un repository lasciato da `fase2.sh` in `$V/repo` falsa le
  prove successive. `fase4.sh` scrive però `ctrlc.out` e `ctrlc.code` direttamente in `$V`: per
  ripetere gli script usa una cartella `$V` nuova, non solo una senza `f4/`, o il gruppo I legge il
  codice del giro prima e cattura l'output a metà.

- Prova ogni comando anche senza locale (`env -i`, come fa `run`) e in un percorso con caratteri
  non ASCII e con un nome che non è UTF-8 (`$'caf\xE9 repo'`): la suite gira con il locale UTF-8
  dell'utente e non vede questi difetti. Nel lotto della fase 2 il verify ne ha trovati tre.
- Ctrl-C: uno script non interattivo avvia i processi in background con `SIGINT` ignorato, quindi
  `kill -INT` non prova niente. Avvia `wt` in `tmux -L wtverify` e manda `C-c` con `send-keys`
  (`fase2.sh`, gruppo D). Alla fine ferma il server: `tmux -L wtverify kill-server`. Dentro tmux
  lancia il comando da uno script `bash`, che dopo un figlio uscito con 130 scrive il codice: con
  `sh -c` il Ctrl-C ferma anche la shell, e il file del codice non nasce.
- `~/.claude/tmp` è un collegamento simbolico: `wt` e Git stampano il percorso reale
  (`realpath "$V"`). Confronta l'output con quel percorso, non con `$V`.
- `ls` ordina secondo il locale: per confrontare un elenco di nomi usa `LC_ALL=C ls -A`.
- `bc` non è installato: calcola le durate con `date +%s%N` e `$(( ))`.
- Con un Ruby minore di 4.0 attivo `gem install` rifiuta la gem
  (`requires Ruby version >= 4.0`): è il comportamento voluto.
- L'eseguibile generato da RubyGems è uno script `/bin/sh`: cerca `ruby` nella propria cartella e,
  se manca, usa il `ruby` del `PATH`. Per questo il `PATH` di `run` contiene la cartella del Ruby di
  mise.
- Ruby ignora un errore di scrittura quando svuota il buffer di stdout all'uscita: per questo
  `Wt::Output` svuota stdout dopo ogni risultato. `wt version > /dev/full` deve uscire con 20 e
  `wt: cannot write to stdout` su stderr. Per provare stdout chiuso (`>&-`) avvia `wt` senza
  `mise exec`: con stdout chiuso `mise exec` passa a Ruby un altro descrittore, e il comando esce
  con 0.

## Pulizia

Scrivi il percorso della cartella per intero, senza variabili: Blast Radius riconosce
`~/.claude/tmp/` solo nel testo del comando, e un `rm -rf "$V"` va in coda per la conferma
dell'utente.

```bash
rm -rf "/home/<utente>/.claude/tmp/verify.XXXXXX"   # il valore stampato di $V
git status --short   # nel worktree deve essere vuoto
```
