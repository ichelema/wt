# Handoff — prossima sessione

Aggiornato il 2026-12-20. Questo file dice solo cosa fare nella prossima sessione. Le regole di
lavoro sono in [CLAUDE.md](CLAUDE.md), la specifica in [WT_PLAN.md](WT_PLAN.md), la memoria del
progetto in [memory/indice.md](memory/indice.md).

## Stato

- Ultimo merge su `master`: PR #16 (lotto 6d, ICH-738 copie conservate dopo un
  `git worktree remove` diretto, ICH-790 ricerca dei `.git` interni in `wt remove`), merge commit
  `5c6b051`. ICH-738 e ICH-790 sono Done su Linear.
- Nessun lotto in corso: nessun worktree in `.claude/worktrees/`, nessuna PR aperta, nessun branch
  di lotto sul remote.
- Fase 6 «Consolidamento MVP»: restano i lotti 6e ICH-791, 6f ICH-703 + ICH-704 e 6g ICH-782
  (decisione del 2026-12-20 in `memory/decisioni.md`). ICH-791 è nata il 2026-12-20 dal caso 23
  del piano del lotto 6d.
- Ultima suite, su `master` il 2026-12-20: `mise exec -- bin/ptest --coverage`, 892 test, 0
  fallimenti, 0 errori, righe 99,14 %, rami 93,98 %. RuboCop pulito.
- Hindsight: bank `wt`, retain del lotto 6d fatto il 2026-12-20.

## Prossimo passo

1. Se non li hai già fatti, esegui i passi 1–6 di «Come riprendere il lavoro» in
   [CLAUDE.md](CLAUDE.md).
2. Il lotto 6e è nuovo: fai il recall in Hindsight su ICH-791 (hook `PreToolUse` che, dopo
   `wt sync --all`, esegue in ogni worktree collegato la ricerca dei `.git` interni di ICH-790;
   il primo passo della issue è una prova con `wt hook pre-tool-use` sulla gem installata). Leggi
   in `WT_PLAN.md` la sezione 9, il punto 1 di «Rimozione» della sezione 8 e le prove E40, E48 ed
   E53 della sezione 14; in `memory/decisioni.md` D9 e le decisioni del 2026-12-18 e del
   2026-12-20 sull'hook.
3. Passo 0 del lotto 6e: spiega all'utente la issue (regola «Passo 0» di `CLAUDE.md`). Poi proponi
   il passo 1:

   ```text
   /trinity:workflow:1_create-worktree master ICH-791
   ```

## Decisioni che servono all'utente

- Nessuna.
