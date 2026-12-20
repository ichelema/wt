# Handoff — prossima sessione

Aggiornato il 2026-12-20. Questo file dice solo cosa fare nella prossima sessione. Le regole di
lavoro sono in [CLAUDE.md](CLAUDE.md), la specifica in [WT_PLAN.md](WT_PLAN.md), la memoria del
progetto in [memory/indice.md](memory/indice.md).

## Stato

- Ultimo merge su `master`: PR #17 (lotto 6e, ICH-791: l'hook `PreToolUse` blocca un
  `git worktree remove` mentre un worktree sta dentro un altro), merge commit `2f272f6`. ICH-791 è
  Done su Linear.
- Nessun lotto in corso: nessun worktree in `.claude/worktrees/`, nessuna PR aperta, nessun branch
  di lotto sul remote.
- Fase 6 «Consolidamento MVP»: restano i lotti 6f ICH-703 + ICH-704 e 6g ICH-782 (decisione del
  2026-12-20 in `memory/decisioni.md`). Nessuna issue aperta fuori dalla fase 6.
- Ultima suite, su `master` il 2026-12-20: `mise exec -- bin/ptest --coverage`, 903 test, 0
  fallimenti, 0 errori, righe 99,15 %, rami 94,06 %. RuboCop pulito.
- Hindsight: bank `wt`, retain del lotto 6e fatto il 2026-12-20.

## Prossimo passo

1. Se non li hai già fatti, esegui i passi 1–6 di «Come riprendere il lavoro» in
   [CLAUDE.md](CLAUDE.md).
2. Il lotto 6f è nuovo: fai il recall in Hindsight su ICH-703 (togliere da `info/exclude` le righe
   dei percorsi rimossi da `config.yml`) e ICH-704 (rileggere l'elenco dei worktree sotto il lock
   in `wt init`), con `lib/wt/init.rb`, `lib/wt/excludes.rb` e il lock. Leggi in `WT_PLAN.md` le
   sezioni 2, 4 (allowlist e `info/exclude`) e 7 (lock); in `memory/decisioni.md` la decisione del
   2026-12-12 che ha creato le due issue e quella del 2026-12-19 sui lotti.
3. Passo 0 del lotto 6f: spiega all'utente le due issue (regola «Passo 0» di `CLAUDE.md`). Poi
   proponi il passo 1:

   ```text
   /trinity:workflow:1_create-worktree master ICH-703 ICH-704
   ```

## Decisioni che servono all'utente

- Nessuna.
