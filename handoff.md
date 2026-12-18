# Handoff — prossima sessione

Aggiornato il 2026-12-18. Questo file dice solo cosa fare nella prossima sessione. Le regole di
lavoro sono in [CLAUDE.md](CLAUDE.md), la specifica in [WT_PLAN.md](WT_PLAN.md), la memoria del
progetto in [memory/indice.md](memory/indice.md).

## Stato

- Ultimo merge su `master`: PR #13 (lotto 6a, ICH-778 `wt hook session-start` e `pre-tool-use`,
  ICH-781 `wt hooks install` e controlli in `wt doctor`), merge commit `cea25f9`. ICH-778 e
  ICH-781 sono Done su Linear.
- Nessun lotto in corso: nessun worktree in `.claude/worktrees/`, nessuna PR aperta, nessun branch
  di lotto sul remote.
- Fase 6 «Consolidamento MVP»: restano i lotti 6b ICH-779 (`wt hook stop`, T37), 6c ICH-732 +
  ICH-723, 6d ICH-738 + ICH-704, 6e ICH-703 + ICH-782 (decisione del 2026-12-18 in
  `memory/decisioni.md`). Il blocco di ICH-779 da parte di ICH-778 è risolto.
- Fino al merge del lotto 6b l'hook `Stop` scritto da `wt hooks install` esce con 64 a ogni fine
  turno (decisione del 2026-12-18): non installare gli hook nelle impostazioni reali prima del 6b.
- Ultima suite, su `master` il 2026-12-18: `mise exec -- bin/ptest --coverage`, 811 test, 0
  fallimenti, 0 errori, righe 99,33 %, rami 93,99 %. RuboCop pulito.
- Verify con Claude Code reale: ricetta nella sezione 9 di `.claude/skills/verify/SKILL.md`, prova
  E48 nella sezione 14 di `WT_PLAN.md`.
- Hindsight: bank `wt`, retain del lotto 6a fatto il 2026-12-18.

## Prossimo passo

1. Se non li hai già fatti, esegui i passi 1–6 di «Come riprendere il lavoro» in
   [CLAUDE.md](CLAUDE.md). Il lotto 6b è nuovo: fai il recall in Hindsight su ICH-779, sull'hook
   `Stop` e sul registro dei conflitti notificati. Leggi in `WT_PLAN.md` la sezione 9 (riga `Stop`
   e le tre letture di D10 del 2026-12-18), la sezione 11 (T37) e la prova E48 della sezione 14.
2. Passo 0 del lotto 6b: spiega all'utente ICH-779 (regola «Passo 0» di `CLAUDE.md`). Il codice
   da estendere è `lib/wt/claude_hook.rb`: `wt hook stop` oggi è un evento sconosciuto (64), e i
   test di `test/integration/claude_hook_test.rb` e di `.claude/skills/verify/fase6.sh` lo
   fissano. Poi proponi il passo 1.

   ```text
   /trinity:workflow:1_create-worktree master ICH-779
   ```

## Decisioni che servono all'utente

Nessuna adesso. Le scelte aperte di ICH-779 arrivano nel piano di `2_work-issue`.
