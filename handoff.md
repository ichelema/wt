# Handoff — prossima sessione

Aggiornato il 2026-12-13. Questo file dice solo cosa fare nella prossima sessione. Le regole di
lavoro sono in [CLAUDE.md](CLAUDE.md), la specifica in [WT_PLAN.md](WT_PLAN.md), la memoria del
progetto in [memory/indice.md](memory/indice.md).

## Stato

- Ultimo merge su `master`: PR #6 (lotto 4a, ICH-727 `wt attach` + ICH-728 hook Git
  `post-checkout` installato da `wt init`), merge commit `3a95504`. ICH-727 e ICH-728 sono a Done.
  Il commento di chiusura sulla PR riassume verify e review; i 7 commit dei fix della review
  (`a919a6d`..`29352b3`, tutti finding LOW) non hanno avuto la review mirata, per la regola
  «Review».
- Il branch remoto `improvments/ICH-727-728` può esistere ancora: la sua cancellazione
  (`git push --force-with-lease … origin :refs/heads/improvments/ICH-727-728`) era in coda in
  Blast Radius senza risposta. Se `git ls-remote --heads origin` lo mostra ancora, cancellalo con
  quel comando (il branch è già nel merge).
- Fase 4 «Gestione dei worktree»: restano ICH-729 (coppie ritirate e orfane), ICH-730
  (`wt remove`, bloccata da ICH-729) e ICH-731 (`wt list`), in Backlog nella milestone
  «4 — Gestione dei worktree».
- Nessun lotto in corso: nessun worktree in `.claude/worktrees/`, nessun branch locale oltre a
  `master`, nessuna PR aperta.
- Ultima suite, su `master` il 2026-12-13: `mise exec -- bin/ptest --coverage`, 391 test, 4101
  asserzioni, 0 fallimenti, 0 errori, righe 98,8 %; RuboCop pulito. Script del verify sulla gem
  installata: `fase2.sh` 110/110, `fase3.sh` 243/243, `fase4.sh` 90/90 (nuovo, gruppi A–K).
- In Backlog, milestone «6 — Consolidamento MVP»: ICH-703, ICH-704, ICH-723 e ICH-732 (una coppia
  in recovery esce dal recovery con `wt sync --all` dopo `git worktree move` o dopo lo
  spostamento dell'hub con il worktree dentro; trovata nel piano del lotto 4a).
- Hindsight: bank `wt`. Retain del lotto 4a fatto il 2026-12-13 (operazione
  `350f6267-e822-4df1-b7c8-a4e3b3460b96`).

## Prossimo passo

1. Se non li hai già fatti, esegui i passi 1–6 di «Come riprendere il lavoro» in
   [CLAUDE.md](CLAUDE.md). Il passo apre un lotto nuovo: fai il recall in Hindsight su ICH-729 e
   ICH-730.
2. Lotto 4b = ICH-729 + ICH-730 (decisione del 2026-12-13), poi 4c = ICH-731. Esegui il passo 0
   del lotto 4b (regola «Passo 0» di `CLAUDE.md`), poi proponi all'utente:

   ```text
   /trinity:workflow:1_create-worktree master ICH-729 ICH-730
   ```

3. Punti che toccano il lotto 4b:
   - `Pairs#register` (`lib/wt/pairs.rb`) toglie dal registro la voce vecchia dello stesso
     percorso ma lascia `pairs/<id vecchio>/` e la voce di `state/results.json`. Succede con un
     worktree ricreato e con `wt attach` su una coppia in recovery: i test di `attach_test.rb` lo
     controllano con l'asserzione «ICH-729 removes it», da cambiare nel lotto.
   - ICH-729 dice che dopo `git worktree move` la coppia del percorso vecchio è orfana e si
     cancella. ICH-732 chiede invece di riconoscere un worktree spostato dal marcatore: nel piano
     di ICH-729 controlla che le due issue non si contraddicano.
   - `wt remove` deve sincronizzare la sola coppia del worktree; l'hook `PreToolUse` della fase 6
     userà invece `wt sync --all` (D9). Un errore di un'altra coppia, o una voce rotta di
     `results.json`, non deve bloccare `wt remove` di un worktree sano (`wt status --worktree`,
     decisioni del 2026-12-13).
   - T35 in questa fase è provato in parte: le copie dei conflitti in `conflicts/` nascono nella
     fase 5, e lì si aggiunge il controllo sulle copie.
   - I test creano i worktree con l'hook spento (`GitSandbox#add_worktree`); un test che vuole
     l'hook usa gli helper di `test/integration/post_checkout_test.rb`.
4. Da riportare all'utente quando si propongono le issue della fase 6: un worktree con un branch
   che traccia un percorso condiviso non si sincronizza (20), quindi `wt remove` resta bloccato e
   l'hook `PreToolUse` bloccherà ogni `git worktree remove` (D9). È il caso dei branch nati prima
   di togliere i file condivisi dal tracciamento.

## Decisioni che servono all'utente

Nessuna.
