# Handoff — prossima sessione

Aggiornato il 2026-12-14. Questo file dice solo cosa fare nella prossima sessione. Le regole di
lavoro sono in [CLAUDE.md](CLAUDE.md), la specifica in [WT_PLAN.md](WT_PLAN.md), la memoria del
progetto in [memory/indice.md](memory/indice.md).

## Stato

- Ultimo merge su `master`: PR #8 (lotto 4c, ICH-731 `wt list`), merge commit `72ce406`. La fase 4
  è chiusa. Dopo il merge su `master` ci sono solo commit di documenti (fino a `82b5dd2`):
  decisioni della fase 5, prova E42 e cambio della sezione 5 di `WT_PLAN.md`.
- Fase 5 «Conflitti»: le quattro issue sono create, nella milestone «5 — Conflitti», tutte in Todo:
  - ICH-739 registro dei conflitti e `wt conflicts` (M);
  - ICH-740 helper di merge `wt merge-helper` (L), bloccata da ICH-739;
  - ICH-741 residui `.unison.merge*` di un merge interrotto (S), bloccata da ICH-740;
  - ICH-742 `wt resolve` (L), bloccata da ICH-739 e ICH-740.
- Lotti confermati dall'utente: 5a = ICH-739; 5b = ICH-740 + ICH-741; 5c = ICH-742. Il passo 0
  del lotto 5a è già fatto (spiegazione data all'utente il 2026-12-14).
- Prova nuova E42 (sezione 14): con `CURRENTARCH` e senza base Unison non chiama l'helper; la
  sezione 5 ora usa `CURRENTARCHOPT` come ultimo argomento (4 argomenti = base mancante).
- Nessun lotto in corso: nessun worktree in `.claude/worktrees/`, nessuna PR aperta.
- Ultima suite, su `master` il 2026-12-14 prima dei soli commit di documenti:
  `mise exec -- bin/ptest --coverage`, 484 test, 0 fallimenti, 0 errori, righe 99,09 %, rami
  94,31 %; RuboCop pulito.
- In Backlog, milestone «6 — Consolidamento MVP»: ICH-703, ICH-704, ICH-723, ICH-732, ICH-738.
- Hindsight: bank `wt`. Retain delle decisioni e della prova E42 della fase 5 fatto il 2026-12-14 (operazione `fbf5efdf-2d2c-4139-992e-87184e7de4c6`).

## Prossimo passo

1. Se non li hai già fatti, esegui i passi 1–6 di «Come riprendere il lavoro» in
   [CLAUDE.md](CLAUDE.md). Il recall in Hindsight serve al passo 3 qui sotto, che apre il lotto:
   query su ICH-739, registro `conflicts/`, `wt conflicts`, `Sync`, `SyncReport`, `Pairs`.
2. Proponi all'utente il passo 1 del lotto 5a:

   ```text
   /trinity:workflow:1_create-worktree master ICH-739
   ```

3. Poi `/trinity:workflow:2_work-issue ICH-739`. Le decisioni del 2026-12-14 su ICH-739
   (chiusura automatica della voce, istantanee conservate) sono nel commento sulla issue e in
   `memory/decisioni.md`.
4. Da riportare all'utente quando si propongono le issue della fase 6: un worktree con un branch
   che traccia un percorso condiviso non si sincronizza (20), quindi `wt remove` resta bloccato e
   l'hook `PreToolUse` bloccherà ogni `git worktree remove` (D9).

## Decisioni che servono all'utente

Nessuna.
