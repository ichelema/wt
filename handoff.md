# Handoff — prossima sessione

Aggiornato il 2026-12-14. Questo file dice solo cosa fare nella prossima sessione. Le regole di
lavoro sono in [CLAUDE.md](CLAUDE.md), la specifica in [WT_PLAN.md](WT_PLAN.md), la memoria del
progetto in [memory/indice.md](memory/indice.md).

## Stato

- Ultimo merge su `master`: PR #9 (lotto 5a, ICH-739 registro dei conflitti e `wt conflicts`),
  merge commit `96d0faf`; dopo, solo il record delle metriche (`80199bb`) e la chiusura del lotto.
  ICH-739 è Done.
- Fase 5 «Conflitti», milestone «5 — Conflitti»:
  - ICH-740 helper di merge `wt merge-helper` (L), Todo, non più bloccata;
  - ICH-741 residui `.unison.merge*` di un merge interrotto (S), Todo, bloccata da ICH-740;
  - ICH-742 `wt resolve` (L), Todo, bloccata da ICH-740;
  - ICH-744 link simbolico cambiato sui due lati (`symbolic links changed on both sides`) come
    conflitto (stima 1), Backlog, aperta dalla review della PR #9.
- Lotti confermati dall'utente: 5b = ICH-740 + ICH-741; 5c = ICH-742. ICH-744 non ha ancora un lotto.
- Nessun lotto in corso: nessun worktree in `.claude/worktrees/`, nessuna PR aperta.
- Ultima suite, su `master` dopo il merge della PR #9: `mise exec -- bin/ptest --coverage`, 529
  test, 0 fallimenti, 0 errori, righe 99,1 %, rami 94,3 %; RuboCop pulito.
- In Backlog, milestone «6 — Consolidamento MVP»: ICH-703, ICH-704, ICH-723, ICH-732, ICH-738.
- Hindsight: bank `wt`. Retain del lotto 5a fatto il 2026-12-14 (operazione
  `61c551dc-ce8b-4fd5-8a8f-3ab12efa04da`).

## Prossimo passo

1. Se non li hai già fatti, esegui i passi 1–6 di «Come riprendere il lavoro» in
   [CLAUDE.md](CLAUDE.md). Il lotto 5b è nuovo: fai il recall in Hindsight con una query su
   ICH-740, ICH-741, `wt merge-helper`, preferenza `merge`, `CURRENTARCHOPT`, `git merge-file`,
   residui `.unison.merge*`, registro dei conflitti.
2. Chiedi all'utente dove va ICH-744 (vedi «Decisioni che servono all'utente»).
3. Esegui il passo 0 del lotto 5b: spiega ICH-740 e ICH-741 (regola «Passo 0» di `CLAUDE.md`).
   Il registro dei conflitti esiste già: l'helper vi salva la base e il candidato
   (`ConflictRegistry`, `lib/wt/conflict_registry.rb`); oggi ogni riga `failed:` è un errore con 20.
4. Poi proponi il passo 1:

   ```text
   /trinity:workflow:1_create-worktree master ICH-740 ICH-741
   ```

5. Da riportare all'utente quando si propongono le issue della fase 6: un worktree con un branch
   che traccia un percorso condiviso non si sincronizza (20), quindi `wt remove` resta bloccato e
   l'hook `PreToolUse` bloccherà ogni `git worktree remove` (D9). Inoltre le voci aperte di una
   coppia cancellata restano `[MISSING]` per sempre in `wt conflicts --all` (nessuna uscita nella
   v1): l'hook `Stop` deve decidere se le ricorda.

## Decisioni che servono all'utente

- ICH-744: in quale lotto? Proposta: dopo il lotto 5b, perché il suo primo criterio prova se con la
  preferenza `merge` attiva il motivo resta `skipped:`. In alternativa dentro il lotto 5b (tre
  issue: serve la scelta esplicita dell'utente, regola «Dimensione del lotto») o nella fase 6.
