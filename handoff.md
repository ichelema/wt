# Handoff — prossima sessione

Aggiornato il 2026-12-19. Questo file dice solo cosa fare nella prossima sessione. Le regole di
lavoro sono in [CLAUDE.md](CLAUDE.md), la specifica in [WT_PLAN.md](WT_PLAN.md), la memoria del
progetto in [memory/indice.md](memory/indice.md).

## Stato

- Ultimo merge su `master`: PR #15 (lotto 6c, ICH-732 recovery dei worktree spostati e del
  registro perso, ICH-723 maschera dei permessi `0o1777` in D14), merge commit `6b90a0b`. ICH-732
  e ICH-723 sono Done su Linear.
- Nessun lotto in corso: nessun worktree in `.claude/worktrees/`, nessuna PR aperta, nessun branch
  di lotto sul remote.
- Fase 6 «Consolidamento MVP»: restano i lotti 6d ICH-738 + ICH-790, 6e ICH-703 + ICH-704 e 6f
  ICH-782 (decisione del 2026-12-19 in `memory/decisioni.md`).
- Ultima suite, su `master` il 2026-12-19: `mise exec -- bin/ptest --coverage`, 868 test, 0
  fallimenti, 0 errori, righe 99,3 %, rami 94,2 %. RuboCop pulito.
- Su questa macchina c'è `~/.gem/gem-private_key.pem` dal 2026-12-19: `gem build` firma e chiede
  la passphrase. Test e ricetta di verify usano una `HOME` temporanea (`memory/ambiente.md`).
- Hindsight: bank `wt`, retain del lotto 6c fatto il 2026-12-19.

## Prossimo passo

1. Se non li hai già fatti, esegui i passi 1–6 di «Come riprendere il lavoro» in
   [CLAUDE.md](CLAUDE.md).
2. Il lotto 6d è nuovo: fai il recall in Hindsight su ICH-738 (corsa fra un `git worktree remove`
   diretto e un `wt sync --all` di un'altra sessione; il primo passo della issue è una prova che
   riproduce la corsa; `Worktree#usable?` guarda solo il file `.git`) e su ICH-790 (`wt remove A`
   cerca dentro A le voci `.git` che puntano a `.git/worktrees/`). Leggi in `WT_PLAN.md` le
   sezioni 2, 7 e 8 e le prove E13, E17 ed E40 della sezione 14.
3. Passo 0 del lotto 6d: spiega all'utente le issue del lotto (regola «Passo 0» di `CLAUDE.md`).
   Poi proponi il passo 1:

   ```text
   /trinity:workflow:1_create-worktree master ICH-738 ICH-790
   ```

## Decisioni che servono all'utente

- Nessuna.
