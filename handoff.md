# Handoff — prossima sessione

Aggiornato il 2026-12-18. Questo file dice solo cosa fare nella prossima sessione. Le regole di
lavoro sono in [CLAUDE.md](CLAUDE.md), la specifica in [WT_PLAN.md](WT_PLAN.md), la memoria del
progetto in [memory/indice.md](memory/indice.md).

## Stato

- Ultimo merge su `master`: PR #12 (lotto 5d, ICH-742 `wt resolve`), merge commit `222b7bf`. Dopo,
  su `master` solo commit di documenti: metriche, memoria, `WT_PLAN.md` sezione 9 (decisioni del
  2026-12-18 sugli hook), questo file.
- Fase 6 «Consolidamento MVP» in preparazione. Nessun lotto in corso: nessun worktree in
  `.claude/worktrees/`, nessuna PR aperta, nessun branch di lotto sul remote.
- Issue nuove della milestone 6, create il 2026-12-18, in Backlog: ICH-778 (`wt hook
  session-start` e `pre-tool-use`, T23, T28), ICH-779 (`wt hook stop`, T37, bloccata da ICH-778),
  ICH-781 (`wt hooks install` e controllo in `wt doctor`, T36), ICH-782 (README e chiusura della
  v1 con T01–T38, bloccata da ICH-778, ICH-779, ICH-781). In Backlog dalla fase 2–4: ICH-703,
  ICH-704, ICH-723, ICH-732, ICH-738.
- Lotti decisi dall'utente (`memory/decisioni.md`, 2026-12-18): 6a ICH-778 + ICH-781, 6b ICH-779,
  6c ICH-732 + ICH-723, 6d ICH-738 + ICH-704, 6e ICH-703 + ICH-782.
- Passo 0 del lotto 6a fatto il 2026-12-18. Recall in Hindsight fatto sugli hook: confermati D7–D10
  e D23, nessun fatto nuovo. Due punti del passo 0 sono nei commenti delle issue, per il piano:
  l'hook `Stop` installato da ICH-781 prima che esista `wt hook stop` (commento su ICH-781); circa
  100 ms di avvio di `wt` per ogni comando Bash (commento su ICH-778).
- Fatti del riferimento degli hook (Claude Code 2.1.352, letto il 2026-12-18) scritti nei vincoli
  tecnici di ICH-778, ICH-779 e ICH-781; il lotto li prova con Claude Code reale e li aggiunge alla
  sezione 14 di `WT_PLAN.md`.
- Ultima suite, su `master` il 2026-12-18: `mise exec -- bin/ptest --coverage`, 740 test, 0
  fallimenti, 0 errori, righe 99,31 %, rami 93,51 %.
- Hindsight: bank `wt`.

## Prossimo passo

1. Se non li hai già fatti, esegui i passi 1–6 di «Come riprendere il lavoro» in
   [CLAUDE.md](CLAUDE.md). Il recall del lotto 6a è già fatto: rifallo solo dentro `2_work-issue`
   per la sezione «Memoria consultata» del piano. Leggi in `WT_PLAN.md` le sezioni 3, 9 e 11 (T23,
   T28, T36) e le prove della sezione 14 sugli hook.
2. Il passo 0 del lotto 6a è fatto: proponi all'utente il passo 1.

   ```text
   /trinity:workflow:1_create-worktree master ICH-778 ICH-781
   ```

3. Poi il passo 2. Nel piano porta all'utente le scelte aperte scritte nelle issue e nei loro
   commenti, una alla volta.

   ```text
   /trinity:workflow:2_work-issue ICH-778 ICH-781
   ```

## Decisioni che servono all'utente

Nessuna adesso. Le scelte aperte di ICH-778 e ICH-781 arrivano nel piano di `2_work-issue`.
