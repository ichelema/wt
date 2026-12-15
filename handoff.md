# Handoff — prossima sessione

Aggiornato il 2026-12-15. Questo file dice solo cosa fare nella prossima sessione. Le regole di
lavoro sono in [CLAUDE.md](CLAUDE.md), la specifica in [WT_PLAN.md](WT_PLAN.md), la memoria del
progetto in [memory/indice.md](memory/indice.md).

## Stato

- Ultimo merge su `master`: PR #10 (lotto 5b, ICH-740 helper di merge `wt merge-helper` e ICH-741
  residui di un merge interrotto), merge commit `9f225f9`; dopo, solo la chiusura del lotto e il
  record delle metriche. ICH-740 e ICH-741 sono Done.
- I fix `6d7b247` e `5cc41c3` della review mirata sono entrati senza una seconda review mirata, per
  scelta dell'utente. Gli script di verify non sono stati rieseguiti dopo i fix delle review: il
  prossimo verify li ripete tutti.
- Fase 5 «Conflitti», milestone «5 — Conflitti»:
  - ICH-742 `wt resolve` (stima 5), Todo, non più bloccata;
  - ICH-744 link simbolico cambiato sui due lati (`symbolic links changed on both sides`) come
    conflitto (stima 1), Backlog;
  - ICH-754 test T26 instabile sotto `bin/ptest` parallelo, Backlog, aperta durante la review
    della PR #10.
- Lotti confermati dall'utente: 5c = ICH-742; ICH-744 in un lotto suo dopo il 5b (decisione del
  2026-12-14). L'ordine fra ICH-744 e il 5c, e il posto di ICH-754, sono da decidere.
- Nessun lotto in corso: nessun worktree in `.claude/worktrees/`, nessuna PR aperta.
- Ultima suite, su `master` dopo il merge della PR #10: `mise exec -- bin/ptest --coverage`, 662
  test, 0 fallimenti, 0 errori, righe 99,29 %, rami 94,44 %; RuboCop pulito.
- In Backlog, milestone «6 — Consolidamento MVP»: ICH-703, ICH-704, ICH-723, ICH-732, ICH-738.
- Hindsight: bank `wt`. Retain del lotto 5b fatto il 2026-12-15 (operazione
  `3f3f941a-9c8b-4b45-8e72-e2d2c0b746f9`).

## Prossimo passo

1. Se non li hai già fatti, esegui i passi 1–6 di «Come riprendere il lavoro» in
   [CLAUDE.md](CLAUDE.md).
2. Chiedi all'utente le decisioni della sezione sotto. Il lotto scelto è nuovo: fai il recall in
   Hindsight con una query sulle sue issue (per il 5c: ICH-742, `wt resolve`, registro dei
   conflitti, candidato del merge, `ConflictRegistry`).
3. Esegui il passo 0 del lotto scelto (regola «Passo 0» di `CLAUDE.md`), poi proponi il passo 1,
   per esempio:

   ```text
   /trinity:workflow:1_create-worktree master ICH-742
   ```

4. Da riportare all'utente quando si propongono le issue della fase 6: un worktree con un branch
   che traccia un percorso condiviso non si sincronizza (20), quindi `wt remove` resta bloccato e
   l'hook `PreToolUse` bloccherà ogni `git worktree remove` (D9). Inoltre le voci aperte di una
   coppia cancellata restano `[MISSING]` per sempre in `wt conflicts --all` (nessuna uscita nella
   v1): l'hook `Stop` deve decidere se le ricorda.

## Decisioni che servono all'utente

- Ordine dei prossimi lotti della fase 5: prima ICH-744 (link simbolici, stima 1) o prima il 5c
  (ICH-742 `wt resolve`, stima 5)?
- Dove va ICH-754 (test T26 instabile): nello stesso lotto di ICH-744, in un lotto suo, o nella
  fase 6?
