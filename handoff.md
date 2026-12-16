# Handoff — prossima sessione

Aggiornato il 2026-12-16. Questo file dice solo cosa fare nella prossima sessione. Le regole di
lavoro sono in [CLAUDE.md](CLAUDE.md), la specifica in [WT_PLAN.md](WT_PLAN.md), la memoria del
progetto in [memory/indice.md](memory/indice.md).

## Stato

- Ultimo merge su `master`: PR #11 (lotto 5c, ICH-744 link simbolico cambiato sui due lati come
  conflitto e ICH-754 test T26 deterministico), merge commit `8ee8d5c`; dopo, solo il record delle
  metriche (`70b20e5`) e la chiusura del lotto. ICH-744 e ICH-754 sono Done.
- Il verify (`2_work-verify`) non è stato eseguito nel lotto 5c, e gli script di verify non girano
  dalla PR #10: il prossimo verify li ripete tutti. Il commit `2ab900d` (solo `CHANGELOG.md`) è
  entrato senza review.
- Fase 5 «Conflitti», milestone «5 — Conflitti»: resta ICH-742 `wt resolve` (stima 5), Todo. È il
  lotto 5d (decisione dell'utente del 2026-12-16).
- Nessun lotto in corso: nessun worktree in `.claude/worktrees/`, nessuna PR aperta. Il branch
  remoto `bug/ICH-744-754` può esistere ancora: la sua cancellazione aspettava la conferma
  dell'utente.
- Ultima suite, su `master` dopo il merge della PR #11: `mise exec -- bin/ptest --coverage`, 667
  test, 0 fallimenti, 0 errori, righe 99,38 %, rami 94,69 %; RuboCop pulito.
- In Backlog, milestone «6 — Consolidamento MVP»: ICH-703, ICH-704, ICH-723, ICH-732, ICH-738.
- Hindsight: bank `wt`. Retain del lotto 5c fatto il 2026-12-16 (operazione
  `e87a84c8-aefc-4eb2-bec2-dc031e4b26e2`).

## Prossimo passo

1. Se non li hai già fatti, esegui i passi 1–6 di «Come riprendere il lavoro» in
   [CLAUDE.md](CLAUDE.md). Il lotto 5d è nuovo: fai il recall in Hindsight con una query su
   ICH-742, `wt resolve`, registro dei conflitti, candidato del merge, `ConflictRegistry`, voci
   dei link simbolici (`symlink`, SHA-256 del target).
2. Esegui il passo 0 di ICH-742 (regola «Passo 0» di `CLAUDE.md`). ICH-742 ha stima 5: valuta con
   l'utente se dividerla, perché un lotto grande allunga le review (regola «Dimensione del
   lotto»). Poi proponi il passo 1:

   ```text
   /trinity:workflow:1_create-worktree master ICH-742
   ```

3. Da riportare all'utente quando si propongono le issue della fase 6: un worktree con un branch
   che traccia un percorso condiviso non si sincronizza (20), quindi `wt remove` resta bloccato e
   l'hook `PreToolUse` bloccherà ogni `git worktree remove` (D9). Inoltre le voci aperte di una
   coppia cancellata restano `[MISSING]` per sempre in `wt conflicts --all` (nessuna uscita nella
   v1): l'hook `Stop` deve decidere se le ricorda.

## Decisioni che servono all'utente

Nessuna.
