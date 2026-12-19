# Handoff — prossima sessione

Aggiornato il 2026-12-19. Questo file dice solo cosa fare nella prossima sessione. Le regole di
lavoro sono in [CLAUDE.md](CLAUDE.md), la specifica in [WT_PLAN.md](WT_PLAN.md), la memoria del
progetto in [memory/indice.md](memory/indice.md).

## Stato

- Ultimo merge su `master`: PR #14 (lotto 6b, ICH-779 `wt hook stop`, l'hook `Stop` di Claude
  Code), merge commit `b2393f4`. ICH-779 è Done su Linear.
- Nessun lotto in corso: nessun worktree in `.claude/worktrees/`, nessuna PR aperta. Il branch
  remoto `improvments/ICH-779` può essere ancora su `origin`, se la sua cancellazione non è stata
  confermata: `git ls-remote --heads origin improvments/ICH-779` lo dice.
- Fase 6 «Consolidamento MVP»: restano i lotti 6c ICH-732 + ICH-723, 6d ICH-738 + ICH-704, 6e
  ICH-703 + ICH-782 (decisione del 2026-12-18 in `memory/decisioni.md`).
- I tre hook di Claude Code della v1 ora esistono tutti: `wt hooks install` non scrive più un hook
  `Stop` che fallisce. L'avviso del 2026-12-18 «non installare gli hook prima del 6b» non vale più.
- Ultima suite, su `master` il 2026-12-19: `mise exec -- bin/ptest --coverage`, 857 test, 0
  fallimenti, 0 errori, righe 99,3 %, rami 94,13 %. RuboCop pulito.
- Hindsight: bank `wt`, retain del lotto 6b fatto il 2026-12-19.

## Prossimo passo

1. Se non li hai già fatti, esegui i passi 1–6 di «Come riprendere il lavoro» in
   [CLAUDE.md](CLAUDE.md). Il lotto 6c è nuovo: fai il recall in Hindsight su ICH-732 (coppia in
   recovery che esce dal recovery dopo `git worktree move` o dopo lo spostamento dell'hub, e
   registrazione automatica dopo la perdita di `state/pairs.json`, decisioni del 2026-12-14) e su
   ICH-723 (bit setgid nel controllo D14 dei worktree non registrati). Leggi in `WT_PLAN.md` le
   sezioni 7 e 8 e le prove della sezione 14 sui permessi (E32) e sul recovery.
2. Passo 0 del lotto 6c: spiega all'utente ICH-732 e ICH-723 (regola «Passo 0» di `CLAUDE.md`).
   Poi proponi il passo 1.

   ```text
   /trinity:workflow:1_create-worktree master ICH-732 ICH-723
   ```

## Decisioni che servono all'utente

Nessuna adesso. Le scelte aperte di ICH-732 e ICH-723 arrivano nel piano di `2_work-issue`.
