# Handoff — prossima sessione

Aggiornato il 2026-12-12. Questo file dice solo cosa fare nella prossima sessione. Le regole di
lavoro sono in [CLAUDE.md](CLAUDE.md), la specifica in [WT_PLAN.md](WT_PLAN.md), la memoria del
progetto in [memory/indice.md](memory/indice.md).

## Stato

- Ultimo merge su `master`: PR #1 (`feat: add wt-sync gem skeleton and base CLI`), merge commit
  `cc3bf6d`. La fase 1 «Fondazioni» è chiusa: ICH-695 e ICH-696 sono a Done.
- Nessun lotto in corso: nessun worktree in `.claude/worktrees/`, nessun branch oltre a `master`,
  nessuna PR aperta.
- Ultima suite, su `master` dopo il merge: `mise exec -- bundle exec rake`, 16 test, 162
  asserzioni, 0 fallimenti, 0 errori.
- Linear: le 4 issue della fase 2 sono in Backlog, con la milestone «2 — Repository e
  configurazione». Ogni issue è bloccata dalla precedente.

  | Issue | Contenuto | Test |
  |---|---|---|
  | ICH-697 | Scoperta del repository e adapter dei processi esterni | T18 |
  | ICH-698 | Configurazione YAML e allowlist | T30 |
  | ICH-699 | `wt init`, lock interprocesso, esclusioni Git locali | T01 |
  | ICH-700 | `wt doctor` | — |

- Hindsight: bank `wt`. Retain del lotto fatto il 2026-12-12 (operazione
  `f10efc04-c6e2-45db-b4ae-ef5549fd8600`).

## Prossimo passo

1. Se non li hai già fatti, esegui i passi 1–6 di «Come riprendere il lavoro» in
   [CLAUDE.md](CLAUDE.md). Il secondo lotto è nuovo: fai il recall in Hindsight su ICH-697,
   ICH-698, ICH-699 e ICH-700.
2. Secondo lotto: le issue della fase 2. Esegui il passo 0 del workflow (spiega le quattro issue
   all'utente). Nel passo 0 chiedi all'utente se il lotto contiene tutte e quattro le issue oppure
   se le divide in due lotti, per esempio ICH-697 + ICH-698 e poi ICH-699 + ICH-700. Poi proponi il
   comando del passo 1 con le issue scelte e fermati. Con il lotto intero:

   ```text
   /trinity:workflow:1_create-worktree master ICH-697 ICH-698 ICH-699 ICH-700
   ```

3. Il verify del lotto usa la skill del progetto `.claude/skills/verify/` (sezione 4 per il
   repository Git temporaneo).
4. Dopo la chiusura della fase 2 crea le issue della fase 3 (decisione D20), con l'elenco già
   confermato dall'utente: adapter di Unison e stato della coppia; `wt sync` di una coppia con
   registrazione automatica e `--dry-run`; `wt sync --all`; `wt status`. Segui
   `/trinity:workflow:0_create-issue`: milestone in `issueCreate` con `projectMilestoneId`, label
   `Improvement`, nessuna conferma per ogni issue (preferenza in `memory/decisioni.md`).

## Decisioni che servono all'utente

- Lotto della fase 2: tutte e quattro le issue insieme, oppure due lotti. La domanda va al passo 0.
