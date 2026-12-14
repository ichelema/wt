# Handoff — prossima sessione

Aggiornato il 2026-12-14. Questo file dice solo cosa fare nella prossima sessione. Le regole di
lavoro sono in [CLAUDE.md](CLAUDE.md), la specifica in [WT_PLAN.md](WT_PLAN.md), la memoria del
progetto in [memory/indice.md](memory/indice.md).

## Stato

- Ultimo merge su `master`: PR #7 (lotto 4b, ICH-729 cancellazione delle coppie orfane e ritirate
  + ICH-730 `wt remove`), merge commit `1010720`; record delle metriche in `37ec27e`. ICH-729 e
  ICH-730 sono a Done. Il commento di chiusura sulla PR riassume le due review (7 + 2 finding,
  tutti corretti); i due fix della seconda review (`6a56ccb`, `4b9cfa3`) non hanno avuto una
  review mirata.
- **Il verify del lotto 4b non è stato eseguito**: `.claude/skills/verify/fase4.sh` ha solo i
  gruppi A–K del lotto 4a, più due righe corrette per ICH-729. Mancano le prove sulla gem
  installata di `wt remove` e della cancellazione delle coppie (`[DELETED]`, `[MISSING]` con «the
  next wt sync deletes it», `[REMOVED]`).
- Fase 4 «Gestione dei worktree»: resta ICH-731 (`wt list`), in Backlog nella milestone
  «4 — Gestione dei worktree».
- Nessun lotto in corso: nessun worktree in `.claude/worktrees/`, nessun branch locale oltre a
  `master`, nessuna PR aperta; il branch remoto `improvments/ICH-729-730` è cancellato.
- Ultima suite, su `master` il 2026-12-14: `mise exec -- bin/ptest --coverage`, 454 test, 5090
  asserzioni, 0 fallimenti, 0 errori, righe 99,03 %, rami 94,42 %; RuboCop pulito (64 file).
- In Backlog, milestone «6 — Consolidamento MVP»: ICH-703, ICH-704, ICH-723 e ICH-732 (su ICH-732
  c'è un commento del 2026-12-14: dovrà cambiare anche `Pairs#orphans`).
- Hindsight: bank `wt`. Retain del lotto 4b fatto il 2026-12-14 (operazione
  `1a3a8351-5ca1-4a23-8321-0568c434f1b9`).

## Prossimo passo

1. Se non li hai già fatti, esegui i passi 1–6 di «Come riprendere il lavoro» in
   [CLAUDE.md](CLAUDE.md). Il passo apre un lotto nuovo: fai il recall in Hindsight su ICH-731.
2. Chiedi all'utente le decisioni della sezione sotto, prima del passo 0.
3. Lotto 4c = ICH-731 (`wt list`). Esegui il passo 0 (regola «Passo 0» di `CLAUDE.md`), poi
   proponi:

   ```text
   /trinity:workflow:1_create-worktree master ICH-731
   ```

4. Punti che toccano il lotto 4c:
   - Il verify del lotto 4c (`2_work-verify`) aggiunge a `fase4.sh` anche i gruppi del lotto 4b,
     che mancano: `wt remove` (rimozione riuscita, blocco con conflitto, lock occupato, worktree
     interno, fallimento di Git) e la cancellazione delle coppie orfane e ritirate.
   - `wt list` mostra una coppia orfana come `[MISSING]`: usa lo stesso predicato della pulizia,
     `Pairs#orphans` (percorso stampato da Git o reale, più i marcatori dei worktree con la
     cartella sparita), come fa già `wt status`.
   - `wt list` non passa da `Sync.locked`, che cancella le copie delle simulazioni, e non scrive
     niente: nemmeno le cancellazioni di ICH-729.
   - `test/support/test_times.tsv` non ha i tempi di `remove_test.rb` e `stale_pairs_test.rb`:
     `bin/ptest` li conta 1 s. Aggiornali con `bin/ptest --write-times` nel lotto.
5. Da riportare all'utente quando si propongono le issue della fase 6: un worktree con un branch
   che traccia un percorso condiviso non si sincronizza (20), quindi `wt remove` resta bloccato e
   l'hook `PreToolUse` bloccherà ogni `git worktree remove` (D9). È il caso dei branch nati prima
   di togliere i file condivisi dal tracciamento.

## Decisioni che servono all'utente

1. Creare una issue in Backlog, milestone 6, per la registrazione automatica dopo la perdita di
   `state/pairs.json`? Oggi `wt sync --all` registra da solo (D14) i worktree senza file propri,
   la prima sincronizzazione è un'unione senza base e un file cancellato torna; il comando
   successivo cancella le directory vecchie (decisione del 2026-12-14, opzione a). È della stessa
   classe di ICH-732.
2. Creare una issue in Backlog, milestone 6, per la corsa fra un `git worktree remove` diretto (o
   un Git rimasto vivo dopo un `kill -9` di `wt remove`) e un `wt sync --all` di un'altra
   sessione? Finché il file `.git` esiste il worktree è usabile, e Unison propaga all'hub le
   cancellazioni dei file che Git sta togliendo; con ICH-729 il comando successivo cancella anche
   i backup della coppia. Ragionamento della review del piano, non provato.
