# Handoff — prossima sessione

Aggiornato il 2026-12-12. Questo file dice solo cosa fare nella prossima sessione. Le regole di
lavoro sono in [CLAUDE.md](CLAUDE.md), la specifica in [WT_PLAN.md](WT_PLAN.md), la memoria del
progetto in [memory/indice.md](memory/indice.md).

## Stato

- Ultimo merge su `master`: PR #3 (lotto 3a, ICH-705 + ICH-706: ambiente pulito dei test, adapter
  di Unison e generazioni della coppia), merge commit `e023050`. ICH-705 e ICH-706 sono a Done.
- Nessun lotto in corso: nessun worktree in `.claude/worktrees/`, nessun branch oltre a `master`,
  né locale né su `origin`, nessuna PR aperta.
- Ultima suite, su `master` dopo il merge: `mise exec -- bundle exec rake`, 203 test, 1694
  asserzioni, 0 fallimenti, 0 errori. Script del verify: `fase2.sh` 110/110, `fase3.sh` 77/77.
- Linear, fase 3 «Motore di sincronizzazione»: restano ICH-707 (`wt sync` di una coppia, con la
  registrazione automatica e `--dry-run`), ICH-708 (`wt sync --all` e convergenza) e ICH-709
  (`wt status`), in Backlog e in catena di blocco.
- Hindsight: bank `wt`. Retain del lotto 3a fatto il 2026-12-12 (operazione
  `40dfc97d-8c7e-427f-9ba7-feded35ae51b`).

## Prossimo passo

1. Se non li hai già fatti, esegui i passi 1–6 di «Come riprendere il lavoro» in
   [CLAUDE.md](CLAUDE.md). Il prossimo lavoro apre il lotto 3b: fai il recall in Hindsight su
   `wt sync`, sul lock, sulla registrazione automatica, su `--dry-run`, su `Wt::Pairs` e su
   `Wt::Unison`.
2. Esegui il passo 0 del workflow per il lotto 3b, ICH-707 + ICH-708 (scelta dell'utente in
   `memory/decisioni.md`). Leggi la riga della fase 3 nella roadmap di `WT_PLAN.md` (sezione 10),
   le sezioni 3, 4, 7 e 8 e le prove E19–E29 della sezione 14. Poi proponi il comando e fermati:

   ```text
   /trinity:workflow:1_create-worktree master ICH-707 ICH-708
   ```

3. Punti lasciati dal lotto 3a per ICH-707, da mettere nel piano di `2_work-issue`:
   - `Wt::Pairs` assume che il chiamante tenga il lock del repository: `wt sync` deve prenderlo
     (`Wt::Lock`). Due `register` concorrenti senza lock perderebbero una voce del registro.
   - `Pairs#synchronize` accetta una `Pair` che il registro non contiene più: `wt sync` deve
     rileggere la coppia sotto il lock.
   - I test «Ambiente ostile» del motore senza locale (`LC_ALL=C`) passano da `exe/wt` con
     `wt sync`: oggi il motore è provato con un driver Ruby.
   - Un SIGTERM mandato solo a `wt` aspetta la fine di Unison (`Runner.holding_signals`): il
     timeout di un hook deve tenerne conto.
4. La skill `trinity:linear` ha `model: sonnet` dal commit `d41e35e` di Trinity. Controlla in
   questa sessione che funzioni anche quando la chiama un agente `litellm-bridge`.

## Decisioni che servono all'utente

Nessuna.
