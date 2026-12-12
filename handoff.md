# Handoff — prossima sessione

Aggiornato il 2026-12-12. Questo file dice solo cosa fare nella prossima sessione. Le regole di
lavoro sono in [CLAUDE.md](CLAUDE.md), la specifica in [WT_PLAN.md](WT_PLAN.md), la memoria del
progetto in [memory/indice.md](memory/indice.md).

## Stato

- Ultimo merge su `master`: PR #2 (`feat: add repository discovery, configuration, wt init and wt
  doctor`), merge commit `0e61264`. La fase 2 «Repository e configurazione» è chiusa: ICH-697,
  ICH-698, ICH-699 e ICH-700 sono a Done.
- Nessun lotto in corso: nessun worktree in `.claude/worktrees/`, nessun branch oltre a `master`,
  né locale né su `origin`, nessuna PR aperta.
- Ultima suite, su `master` dopo il merge: `mise exec -- bundle exec rake`, 122 test, 1073
  asserzioni, 0 fallimenti, 0 errori.
- Comandi consegnati: `wt help`, `wt version`, `wt init`, `wt doctor`. Le 108 prove sulla gem
  installata sono nello script `.claude/skills/verify/fase2.sh`.
- Linear: la fase 3 «Motore di sincronizzazione» (milestone
  `b130ffc5-8af3-4a14-b104-d8d2b6be0fa3`) ha una sola issue, in Backlog: ICH-705, «Avviare
  `exe/wt` nei test con un ambiente pulito e con percorsi ostili». Le quattro issue del motore
  sono ancora da creare.
- Hindsight: bank `wt`. Retain del lotto della fase 2 fatto il 2026-12-12 (operazione
  `3a99d3f6-61f5-44b6-818e-1bc0c754b15e`).

## Prossimo passo

1. Se non li hai già fatti, esegui i passi 1–6 di «Come riprendere il lavoro» in
   [CLAUDE.md](CLAUDE.md). Il prossimo lavoro apre la fase 3: fai il recall in Hindsight su
   Unison, sullo stato della coppia, su `wt sync` e su `wt status`.
2. Crea le issue della fase 3 (decisione D20), con l'elenco già confermato dall'utente:

   | Issue | Contenuto |
   |---|---|
   | 1 | Adapter di Unison e stato per generazione della coppia, con il file marcatore |
   | 2 | `wt sync` di una coppia, con la registrazione automatica e `--dry-run` |
   | 3 | `wt sync --all` e convergenza |
   | 4 | `wt status` |

   Segui `/trinity:workflow:0_create-issue`: milestone in `issueCreate` con `projectMilestoneId`,
   label `Improvement`, ogni issue bloccata dalla precedente, nessuna conferma per ogni issue
   (preferenza in `memory/decisioni.md`). Leggi prima la riga della fase 3 nella roadmap di
   `WT_PLAN.md` (sezione 10), le sezioni 4, 6, 7 e 8 («Worktree non registrato») e la sezione 14.
   La issue 1 è bloccata anche da ICH-705, che esiste già: crea la relazione con
   `issueRelationCreate`.
3. Scrivi in queste issue i tre punti che la review della PR #2 ha rimandato alla fase 3:
   - un repository Git annidato dentro una directory condivisa;
   - i file tracciati in un worktree secondario, che oggi `wt` controlla solo nel main worktree
     (T17);
   - due percorsi condivisi sovrapposti (`memory` e `memory/sub`): prova come Unison tratta due
     `-path` sovrapposti e scrivi l'esito nella sezione 14.
4. Poi esegui il passo 0 del workflow per il terzo lotto: spiega le issue all'utente e proponi
   lotti di al massimo due issue (regola «Dimensione del lotto» di `CLAUDE.md`). ICH-705 entra nel
   primo lotto, da sola oppure con la issue 1: i test del motore nascono così nell'ambiente pulito.
   Proponi il comando del passo 1 e fermati.
5. Il verify del lotto usa la skill del progetto `.claude/skills/verify/`: riesegui `fase2.sh` per
   le regressioni e scrivi `fase3.sh` nel worktree del lotto, dentro la PR. Dalla fase 3 ogni
   `unison` lanciato a mano ha la variabile `UNISON` puntata nella cartella temporanea.
6. Regole nuove di `CLAUDE.md` dal 2026-12-12, da applicare dal terzo lotto: «Ambiente ostile»,
   «Causa prima del fix», «Prove e decisioni subito», «Verify», lo script
   `.claude/scripts/red-green.sh` nella regola «Test» e la regola di arresto nella regola «Review».

## Decisioni che servono all'utente

Nessuna. I punti aperti della PR #2 fuori dalla fase 3 sono già decisi (2026-12-12):

- ICH-703 (`info/exclude` dopo che un percorso è tolto da `config.yml`) e ICH-704 (elenco dei
  worktree riletto sotto il lock in `wt init`) sono in Backlog, nella milestone «6 —
  Consolidamento MVP».
- Gli argomenti della riga di comando non passano ancora dalla regola UTF-8: scrivilo nella issue
  di `wt attach <path>` quando crei le issue della fase 4.
- macOS non provato: è la decisione D12, senza issue.
