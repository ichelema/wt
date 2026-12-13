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
- Nessun lotto in corso: nessun worktree in `.claude/worktrees/`, nessun branch oltre a `master`,
  né locale né su `origin`, nessuna PR aperta.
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
2. L'elenco delle issue della fase 4 «Gestione dei worktree» è confermato (decisione del
   2026-12-13 in `memory/decisioni.md`), in questo ordine: `wt attach` (con gli argomenti non
   UTF-8, decisione del 2026-12-12), adattatore Git `post-checkout`, cancellazione delle coppie
   ritirate e orfane, `wt remove`, `wt list`. Controlla in Linear quali issue esistono già nella
   milestone «4 — Gestione dei worktree». Leggi la riga della fase 4 nella roadmap di `WT_PLAN.md`
   (sezione 10), le sezioni 8 e 9 e i test T02, T15, T16, T20, T27 e T35.
3. L'utente crea ogni issue che manca con `/trinity:workflow:0_create-issue <descrizione>`:
   proponi il comando con la descrizione. Assegna ogni issue alla milestone
   «4 — Gestione dei worktree» con la skill `trinity:linear`. Poi proponi i lotti (`wt attach` +
   `post-checkout`, poi cancellazione + `wt remove`, poi `wt list`) e il passo 0 del primo.
4. Punti che toccano la fase 4, lasciati dal lotto 3c o trovati nel codice il 2026-12-13:
   - `lib/wt/init.rb` non installa ancora l'hook `post-checkout`: la issue dell'adattatore cambia
     anche `wt init`.
   - `Pairs#register` (`lib/wt/pairs.rb`) toglie dal registro la voce vecchia dello stesso
     percorso, ma lascia `pairs/<id vecchio>/` sul disco: è una coppia ritirata da cancellare.
   - Create il 2026-12-13: ICH-727 (`wt attach`), ICH-728 (adattatore `post-checkout`) e ICH-729
     (coppie ritirate e orfane), le ultime due bloccate da ICH-727, e ICH-730 (`wt remove`,
     bloccata da ICH-729). Manca la issue di `wt list`. Le decisioni prese alla creazione sono in
     `memory/decisioni.md`; la prova E37 (sezione 14) dice che cosa riceve l'hook e con quale codice esce `git worktree add`.
   - `wt status` mostra una coppia orfana con `[MISSING]` e non la conta nel codice: la fase 4 la
     cancella alla prima operazione (sezione 8, «Rimozione», punto 6).
   - Il messaggio di un worktree non registrato suggerisce `wt attach <path>`, che nasce nella
     fase 4.
   - Un hook su `git worktree remove` userà il codice di `wt status` o di `wt sync`: un errore di
     un'altra coppia, o una voce rotta di `results.json`, non deve bloccare la rimozione sbagliata
     (`wt status --worktree`, decisioni del 2026-12-13).

## Decisioni che servono all'utente

Nessuna.
