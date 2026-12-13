# Handoff — prossima sessione

Aggiornato il 2026-12-13. Questo file dice solo cosa fare nella prossima sessione. Le regole di
lavoro sono in [CLAUDE.md](CLAUDE.md), la specifica in [WT_PLAN.md](WT_PLAN.md), la memoria del
progetto in [memory/indice.md](memory/indice.md).

## Stato

- Ultimo merge su `master`: PR #5 (lotto 3c, ICH-709 `wt status` + ICH-724 a capo nel percorso),
  merge commit `09abcf7`; poi `178ecc6` (record delle metriche). ICH-709 e ICH-724 sono a Done.
  Il commento di chiusura sulla PR riassume verify e review; i 7 commit dei fix della review
  (`f87fdc8`..`db17112`) non hanno avuto la review mirata: l'utente ha fatto il merge senza.
- **La fase 3 «Motore di sincronizzazione» è completa**: nessuna issue aperta nella milestone 3.
- **Le cinque issue della fase 4 «Gestione dei worktree» esistono**, in Backlog, nella milestone
  «4 — Gestione dei worktree»: ICH-727 (`wt attach`), ICH-728 (adattatore Git `post-checkout`,
  bloccata da ICH-727), ICH-729 (coppie ritirate e orfane, bloccata da ICH-727), ICH-730
  (`wt remove`, bloccata da ICH-729), ICH-731 (`wt list`). Le decisioni prese alla creazione sono
  nei commenti delle issue, in `memory/decisioni.md` (righe del 2026-12-13) e in `WT_PLAN.md`
  (sezioni 3, 7, 8 e 9; prova E37 nella sezione 14).
- Nessun lotto in corso: nessun worktree in `.claude/worktrees/`, nessun branch oltre a `master`,
  né locale né su `origin`, nessuna PR aperta.
- Ultima suite, su `master` il 2026-12-13: `mise exec -- bin/ptest --coverage`, 334 test, 3230
  asserzioni, 0 fallimenti, 0 errori, righe 98,77 %; RuboCop pulito. Script del verify sulla gem
  installata: `fase2.sh` 110/110, `fase3.sh` 243/243 (gruppi T e U nuovi).
- In Backlog, milestone «6 — Consolidamento MVP»: ICH-703, ICH-704 e ICH-723 (bit setgid nel
  controllo D14, trovato nel piano del lotto 3c).
- Hindsight: bank `wt`. Retain del lotto 3c fatto il 2026-12-13 (operazione
  `6e30f339-5177-4033-ad48-99d66299e9dd`); retain della creazione delle issue della fase 4 fatto
  il 2026-12-13 (operazione `0a6ee0fa-8724-4db4-9d05-f65b9433893c`).

## Prossimo passo

1. Se non li hai già fatti, esegui i passi 1–6 di «Come riprendere il lavoro» in
   [CLAUDE.md](CLAUDE.md). Il passo apre un lotto nuovo: fai il recall in Hindsight su ICH-727 e
   ICH-728.
2. Lotti previsti della fase 4 (decisione del 2026-12-13): 4a = ICH-727 + ICH-728, 4b = ICH-729 +
   ICH-730, 4c = ICH-731. Esegui il passo 0 del lotto 4a (regola «Passo 0» di `CLAUDE.md`), poi
   proponi all'utente:

   ```text
   /trinity:workflow:1_create-worktree master ICH-727 ICH-728
   ```

3. Punti che toccano la fase 4:
   - `lib/wt/init.rb` non installa ancora l'hook `post-checkout`: ICH-728 cambia anche `wt init`.
   - `Pairs#register` (`lib/wt/pairs.rb`) toglie dal registro la voce vecchia dello stesso
     percorso, ma lascia `pairs/<id vecchio>/` sul disco: la cancella ICH-729, nel lotto 4b.
   - T35 in questa fase è provato in parte: le copie dei conflitti in `conflicts/` nascono nella
     fase 5, e lì si aggiunge il controllo sulle copie.
   - Un hook su `git worktree remove` userà il codice di `wt status` o di `wt sync`: un errore di
     un'altra coppia, o una voce rotta di `results.json`, non deve bloccare la rimozione sbagliata
     (`wt status --worktree`, decisioni del 2026-12-13).
4. Da riportare all'utente quando si propongono le issue della fase 6: un worktree con un branch
   che traccia un percorso condiviso non si sincronizza (20), quindi `wt remove` resta bloccato e
   l'hook `PreToolUse` bloccherà ogni `git worktree remove` (D9). È il caso dei branch nati prima
   di togliere i file condivisi dal tracciamento.

## Decisioni che servono all'utente

Nessuna.
