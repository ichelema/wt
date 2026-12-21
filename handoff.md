# Handoff — prossima sessione

Aggiornato il 2026-12-21. Questo file dice solo cosa fare nella prossima sessione. Le regole di
lavoro sono in [CLAUDE.md](CLAUDE.md), la specifica in [WT_PLAN.md](WT_PLAN.md), la memoria del
progetto in [memory/indice.md](memory/indice.md).

## Stato

- Ultimo merge su `master`: PR #19 (lotto 6g, ICH-782: README della v1, protocollo per
  `CLAUDE.md`, mappa T01–T38, prova E57 con Claude Code reale), merge commit `402b530`. ICH-782 è
  Done su Linear.
- **La fase 6 «Consolidamento MVP» è chiusa: la v1 è completa.** Nessun lotto in corso: nessun
  worktree in `.claude/worktrees/`, nessuna PR aperta, nessun branch di lotto sul remote.
- Linear: nessuna issue aperta nel progetto `wt`. Le milestone 7, 8 e 9 non hanno issue (D20: le
  issue di una fase nascono quando la fase precedente è chiusa).
- Nessun rilascio: `lib/wt/version.rb` dice 0.1.0, nessun tag `v*`; `[Unreleased]` di
  `CHANGELOG.md` ha le voci delle fasi 5 e 6.
- Ultima suite, su `master` il 2026-12-21: `mise exec -- bin/ptest --coverage`, 935 test, 0
  fallimenti, 0 errori, righe 99,08 %, rami 94,0 %. RuboCop pulito. Verify del lotto 6g: script
  `fase2.sh`–`fase6.sh` 1230/1230 sulla gem installata, `claude-code.sh` 14/14.
- Hindsight: bank `wt`, retain del lotto 6g fatto il 2026-12-21.

## Prossimo passo

1. Se non li hai già fatti, esegui i passi 1–6 di «Come riprendere il lavoro» in
   [CLAUDE.md](CLAUDE.md). Il recall serve solo se il passo scelto apre un lotto.
2. Chiedi all'utente quale lavoro aprire, con le scelte di «Decisioni che servono all'utente», e
   segui la risposta:
   - rilascio della v1: lo guida la skill `trinity:github-pr-release` (sezione «Rilascio» di
     `CLAUDE.md`), con `git bumpversion --dry-run` per il numero; la pubblicazione è un'azione
     esterna e chiede una conferma a parte;
   - fase 7 «Configurazione e osservabilità»: proponi l'elenco delle issue dalla riga della fase 7
     della roadmap (`WT_PLAN.md`, sezione 10) e dalla sezione 3 (comandi P1), una per comando o
     componente (D19); dopo la conferma creale con `/trinity:workflow:0_create-issue` e assegnale
     alla milestone «7 — Configurazione e osservabilità».

## Decisioni che servono all'utente

- Rilasciare ora la v1 (0.1.0: commit, tag e GitHub Release, senza pubblicare la gem) oppure
  aspettare.
- Aprire la fase 7 subito oppure prima usare `wt` nei progetti (notcursesruby, e questo stesso
  progetto, che oggi traccia i file di Claude in Git per la decisione D21).
