# Handoff — prossima sessione

Aggiornato il 2026-12-14. Questo file dice solo cosa fare nella prossima sessione. Le regole di
lavoro sono in [CLAUDE.md](CLAUDE.md), la specifica in [WT_PLAN.md](WT_PLAN.md), la memoria del
progetto in [memory/indice.md](memory/indice.md).

## Stato

- Ultimo merge su `master`: PR #8 (lotto 4c, ICH-731 `wt list`), merge commit `72ce406`; record
  delle metriche in `99c4b06`. ICH-731 è a Done. **La fase 4 «Gestione dei worktree» è chiusa**:
  ICH-727, ICH-728, ICH-729, ICH-730 e ICH-731 sono a Done.
- Il commento di chiusura sulla PR #8 riassume verify (513 prove ok) e review (6 finding, tutti
  corretti). I cinque commit dei fix (`f0fff1a`…`2bdc402`) non hanno avuto la review mirata.
- `.claude/skills/verify/fase4.sh` ha ora i gruppi del lotto 4b (L `wt remove`, M coppie orfane e
  ritirate) e N (`wt list`).
- Nessun lotto in corso: nessun worktree in `.claude/worktrees/`, nessun branch locale oltre a
  `master`, nessuna PR aperta; il branch remoto `improvments/ICH-731` è cancellato.
- Ultima suite, su `master` il 2026-12-14: `mise exec -- bin/ptest --coverage`, 484 test, 5370
  asserzioni, 0 fallimenti, 0 errori, righe 99,09 %, rami 94,31 %; RuboCop pulito (67 file).
- Fase 5 «Conflitti»: nessuna issue ancora creata (decisione D20: le issue di una fase si creano
  quando la precedente è chiusa).
- In Backlog, milestone «6 — Consolidamento MVP»: ICH-703, ICH-704, ICH-723, ICH-732 e ICH-738.
  ICH-732 copre anche la registrazione automatica dopo la perdita di `state/pairs.json` (commento
  del 2026-12-14). ICH-738 è la corsa fra un `git worktree remove` diretto e un `wt sync --all`,
  da provare prima del fix.
- Hindsight: bank `wt`. Retain del lotto 4c fatto il 2026-12-14 (operazione
  `2b02dc3f-d16d-4a7f-b2f6-924af1982ab4`).

## Prossimo passo

1. Se non li hai già fatti, esegui i passi 1–6 di «Come riprendere il lavoro» in
   [CLAUDE.md](CLAUDE.md). Il passo apre una fase nuova: fai il recall in Hindsight sui conflitti
   (`wt conflicts`, `wt resolve`, helper di merge, registro dei conflitti).
2. Fase 5 «Conflitti» (sezione 10 di `WT_PLAN.md`; sezione 5; test T07–T10, T14, T21, T25, T26,
   T31, T32, T33). Proponi all'utente l'elenco delle issue della fase, una per comando o
   componente (decisione D19), per esempio: helper di merge a tre vie con il controllo di JSON e
   YAML; registro dei conflitti e `wt conflicts`; `wt resolve` (`--manual`, `--apply`, `--root`,
   `--local`) con le verifiche prima dell'applicazione e il recovery. Un elenco nuovo richiede la
   conferma dell'utente (D20). Dopo la conferma crea ogni issue con
   `/trinity:workflow:0_create-issue <descrizione>` e assegnala alla milestone
   «5 — Conflitti» con `trinity:linear`.
3. Poi proponi i lotti (al massimo due issue ciascuno) e il passo 0 del primo lotto.
4. Da riportare all'utente quando si propongono le issue della fase 6: un worktree con un branch
   che traccia un percorso condiviso non si sincronizza (20), quindi `wt remove` resta bloccato e
   l'hook `PreToolUse` bloccherà ogni `git worktree remove` (D9). È il caso dei branch nati prima
   di togliere i file condivisi dal tracciamento.

## Decisioni che servono all'utente

Nessuna.
