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
- Non modificare file nel worktree: catture e log vanno nella cartella temporanea.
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
convergente, 20 errore di I/O o di stato, 64 uso non valido. Ogni errore va su stderr con il
prefisso `wt: `, l'uso del comando e il rimando a `wt help`.

Prove della fase 1, da ripetere in ogni verify perché coprono la CLI comune:

| Prova | Atteso |
|---|---|
| `run version` | `wt <versione>`, codice 0 |
| `run version --json` | un oggetto JSON con `version`, codice 0 |
| `run help`, `run --help`, `run -h` | l'elenco dei comandi pubblici, senza `merge-helper` e `hook`, codice 0 |
| `run help <comando>`, `run <comando> --help` | l'aiuto del comando, codice 0 |
| `run` | `wt: missing command` su stderr, codice 64 |
| `run sync` (comando non ancora realizzato), `run VERSION` | `wt: unknown command '…'`, codice 64 |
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

## Trappole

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
