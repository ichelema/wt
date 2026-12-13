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
- Nessun lotto in corso: nessun worktree in `.claude/worktrees/`, nessun branch locale oltre a
  `master`, nessuna PR aperta. Il branch remoto `improvments/ICH-709` (già mergiato) è ancora su
  `origin` se l'utente non ha confermato la sua cancellazione: si toglie con
  `git push --force-with-lease="refs/heads/improvments/ICH-709:db1711267258399edff743930b42b58be1a36f50" origin ":refs/heads/improvments/ICH-709"`.
- Ultima suite, su `master` dopo il merge: `mise exec -- bin/ptest --coverage`, 334 test, 3230
  asserzioni, 0 fallimenti, 0 errori, righe 98,77 %; RuboCop pulito. Script del verify sulla gem
  installata: `fase2.sh` 110/110, `fase3.sh` 243/243 (gruppi T e U nuovi).
- In Backlog, milestone «6 — Consolidamento MVP»: ICH-703, ICH-704 e ICH-723 (bit setgid nel
  controllo D14, trovato nel piano del lotto 3c).
- Hindsight: bank `wt`. Retain del lotto 3c fatto il 2026-12-13 (operazione
  `6e30f339-5177-4033-ad48-99d66299e9dd`).

## Prossimo passo

1. Se non li hai già fatti, esegui i passi 1–6 di «Come riprendere il lavoro» in
   [CLAUDE.md](CLAUDE.md). Il recall non serve finché le issue della fase 4 non esistono.
2. La fase 4 «Gestione dei worktree» non ha ancora issue (decisioni D18–D20: si creano una fase
   per volta). Leggi la riga della fase 4 nella roadmap di `WT_PLAN.md` (sezione 10), le sezioni 8
   e 9 e i test T02, T15, T16, T20, T27 e T35. Proponi all'utente l'elenco delle issue, una per
   comando o componente: `wt attach` (con gli argomenti non UTF-8, decisione del 2026-12-12),
   `wt list`, `wt remove`, adattatore Git `post-checkout`, cancellazione delle coppie ritirate e
   orfane. Un elenco nuovo richiede la conferma dell'utente (D20).
3. Dopo la conferma l'utente crea ogni issue con
   `/trinity:workflow:0_create-issue <descrizione>`; assegna ognuna alla milestone
   «4 — Gestione dei worktree» con la skill `trinity:linear`. Poi proponi i lotti (al massimo due
   issue ciascuno) e il passo 0 del primo.
4. Punti lasciati dal lotto 3c che toccano la fase 4:
   - `wt status` mostra una coppia orfana con `[MISSING]` e non la conta nel codice: la fase 4 la
     cancella alla prima operazione (sezione 8, «Rimozione», punto 6).
   - Il messaggio di un worktree non registrato suggerisce `wt attach <path>`, che nasce nella
     fase 4.
   - Un hook su `git worktree remove` userà il codice di `wt status` o di `wt sync`: un errore di
     un'altra coppia, o una voce rotta di `results.json`, non deve bloccare la rimozione sbagliata
     (`wt status --worktree`, decisioni del 2026-12-13).

## Decisioni che servono all'utente

- L'elenco delle issue della fase 4 (passo 2).
