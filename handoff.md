# Handoff — prossima sessione

Aggiornato il 2026-12-13. Questo file dice solo cosa fare nella prossima sessione. Le regole di
lavoro sono in [CLAUDE.md](CLAUDE.md), la specifica in [WT_PLAN.md](WT_PLAN.md), la memoria del
progetto in [memory/indice.md](memory/indice.md).

## Stato

- Ultimo merge su `master`: PR #4 (lotto 3b, ICH-707 + ICH-708: `wt sync` di una coppia e
  `wt sync --all` con la convergenza), merge commit `97c71e4`. ICH-707 e ICH-708 sono a Done.
  Il commento di chiusura sulla PR riassume verify e 4 review; i 4 commit dell'ultimo giro di fix
  (`65a5263`..`6027dce`) non hanno avuto una review.
- Nessun lotto in corso: nessun worktree in `.claude/worktrees/`, nessun branch oltre a `master`,
  né locale né su `origin`, nessuna PR aperta.
- Ultima suite, su `master` dopo il merge: `mise exec -- bundle exec rake`, 273 test, 2506
  asserzioni, 0 fallimenti, 0 errori. Script del verify: `fase2.sh` 110/110, `fase3.sh` 171/171.
- Linear, fase 3 «Motore di sincronizzazione»: resta ICH-709 (`wt status`), in Backlog, ultimo
  lotto della fase (3c, scelta dell'utente in `memory/decisioni.md`).
- Hindsight: bank `wt`. Retain del lotto 3b fatto il 2026-12-13 (operazione
  `f11074d7-4a49-496f-b38b-0ab0f9ed6580`).

## Prossimo passo

1. Se non li hai già fatti, esegui i passi 1–6 di «Come riprendere il lavoro» in
   [CLAUDE.md](CLAUDE.md). Il prossimo lavoro apre il lotto 3c: fai il recall in Hindsight su
   `wt status`, `results.json`, la simulazione di Unison che riscrive gli archivi (E11) e T22.
2. Esegui il passo 0 del workflow per ICH-709. Leggi la riga della fase 3 nella roadmap di
   `WT_PLAN.md` (sezione 10), le sezioni 3, 6 e 8 e le prove E11, E22 ed E30–E33 della sezione 14.
   Poi proponi il comando e fermati:

   ```text
   /trinity:workflow:1_create-worktree master ICH-709
   ```

3. Punti lasciati dal lotto 3b per ICH-709, da mettere nel piano di `2_work-issue`:
   - `wt status` legge `.git/unison/state/results.json`, scritto da `Pairs#record`: per coppia
     `worktree` (Base64), `time`, `outcome` (`ok`, `conflict`, `error`), `code` (0, 10, 20),
     `conflicts` ed `errors` (`path` in Base64 o `null`, `reason`). Un `wt sync --all` che finisce
     con 11 non scrive 11 nei risultati delle coppie: la scelta va fatta nel piano.
   - La issue chiede una prova per le modifiche in attesa senza far avanzare la base: oggi
     `wt sync --dry-run` usa la simulazione di Unison, che riscrive archivi e impronta (E11, E22),
     quindi non soddisfa T22 così com'è. Il confronto con `Wt::Manifest` è l'altra strada.
   - Un worktree non registrato si segnala con lo stesso controllo D14 di `Sync#divergences`
     (contenuto, tipo e permessi).
4. La review con `litellm-bridge:reviewer` (GPT) del 2026-12-13 si è fermata per il limite d'uso
   di 5 ore del piano ChatGPT Plus, non per un difetto del reviewer (`memory/ambiente.md`, «Git e
   altri strumenti»): GPT si può usare di nuovo come reviewer. Se un agente `litellm-bridge`
   finisce senza report, cerca `usage_limit_reached` nel suo file di output.

## Decisioni che servono all'utente

- Un test di `test/integration/unison_test.rb` (lotto 3a) lascia in `/tmp` cartelle `wt-test*`
  con una sottocartella senza permessi: Unison propaga all'hub il `chmod 0o500` della prova, e
  `FileUtils.rm_rf` del teardown non riesce a cancellarla. Il 2026-12-13 in `/tmp` ce n'erano 39.
  Creo una issue in Backlog per correggere il test?
