# Handoff — prossima sessione

Aggiornato il 2026-12-21. Questo file dice solo cosa fare nella prossima sessione. Le regole di
lavoro sono in [CLAUDE.md](CLAUDE.md), la specifica in [WT_PLAN.md](WT_PLAN.md), la memoria del
progetto in [memory/indice.md](memory/indice.md).

## Stato

- Ultimo merge su `master`: PR #18 (lotto 6f, ICH-703: blocco di `wt` in `info/exclude`; ICH-704:
  `wt init` rilegge l'elenco dei worktree sotto il lock), merge commit `0ef11a2`. ICH-703 e
  ICH-704 sono Done su Linear.
- Nessun lotto in corso: nessun worktree in `.claude/worktrees/`, nessuna PR aperta, nessun branch
  di lotto sul remote.
- Fase 6 «Consolidamento MVP»: resta il lotto 6g, ICH-782 da sola (decisione del 2026-12-20 in
  `memory/decisioni.md`). È l'unica issue aperta del progetto.
- Ultima suite, su `master` il 2026-12-21: `mise exec -- bin/ptest --coverage`, 929 test, 0
  fallimenti, 0 errori, righe 99,08 %, rami 94,0 %. RuboCop pulito.
- Hindsight: bank `wt`, retain del lotto 6f fatto il 2026-12-21.

## Prossimo passo

1. Se non li hai già fatti, esegui i passi 1–6 di «Come riprendere il lavoro» in
   [CLAUDE.md](CLAUDE.md).
2. Il lotto 6g è nuovo: fai il recall in Hindsight su ICH-782 (README della v1 in inglese,
   sezione da integrare in `CLAUDE.md`, versioni minime provate di Ruby, Git, Unison e Claude
   Code, limiti residui, mappa dei test T01–T38). Leggi in `WT_PLAN.md` la sezione 12 (consegna),
   la sezione 11 (test T01–T38), la sezione 9 con «Shared Context and Worktree Protocol» (testo
   per `CLAUDE.md`) e la decisione D11 della sezione 16 (lingua); in
   `memory/decisioni.md` le decisioni del 2026-12-18 e del 2026-12-20 sui lotti della fase 6.
3. Passo 0 del lotto 6g: spiega all'utente la issue (regola «Passo 0» di `CLAUDE.md`). Poi proponi
   il passo 1:

   ```text
   /trinity:workflow:1_create-worktree master ICH-782
   ```

## Decisioni che servono all'utente

- Nessuna.
