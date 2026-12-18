# Handoff — prossima sessione

Aggiornato il 2026-12-18. Questo file dice solo cosa fare nella prossima sessione. Le regole di
lavoro sono in [CLAUDE.md](CLAUDE.md), la specifica in [WT_PLAN.md](WT_PLAN.md), la memoria del
progetto in [memory/indice.md](memory/indice.md).

## Stato

- Ultimo merge su `master`: PR #12 (lotto 5d, ICH-742 `wt resolve`), merge commit `222b7bf`; dopo,
  solo il record delle metriche (`9157f64`). ICH-742 è Done.
- La fase 5 «Conflitti» è completa: tutte le issue della milestone «5 — Conflitti» sono Done.
- Nessun lotto in corso: nessun worktree in `.claude/worktrees/`, nessuna PR aperta, nessun branch
  di lotto sul remote.
- Il verify del lotto 5d ha rieseguito gli script delle fasi 2–5 sulla gem installata: 822 prove
  su 822. I commit `32d0e58`, `f1331b7` e `97fd36d` (fix dei finding LOW dell'ultima review) sono
  entrati senza review; i finding LOW #4 e #5 restano aperti, descritti nei commenti della PR #12.
- Ultima suite, su `master` dopo il merge della PR #12: `mise exec -- bin/ptest --coverage`, 740
  test, 0 fallimenti, 0 errori, righe 99,31 %, rami 93,51 %; RuboCop pulito.
- In Backlog, milestone «6 — Consolidamento MVP»: ICH-703, ICH-704, ICH-723, ICH-732, ICH-738.
- Hindsight: bank `wt`. Retain del lotto 5d fatto il 2026-12-18 (operazione
  `f18e77b6-19d3-4fb7-976d-8133de4a18b3`).

## Prossimo passo

1. Se non li hai già fatti, esegui i passi 1–6 di «Come riprendere il lavoro» in
   [CLAUDE.md](CLAUDE.md). Leggi in `WT_PLAN.md` la riga della fase 6 nella roadmap (sezione 10)
   e le sezioni 9 e 12, con i test T23, T28, T36 e T37.
2. Leggi in Linear le issue della milestone «6 — Consolidamento MVP» e proponi all'utente l'ordine
   dei lotti, di al massimo due issue ciascuno (regola «Dimensione del lotto»). Fai il recall in
   Hindsight sulle issue del primo lotto.
3. Esegui il passo 0 del primo lotto (regola «Passo 0»), poi proponi il passo 1:

   ```text
   /trinity:workflow:1_create-worktree master <ID...>
   ```

4. Da riportare all'utente quando si propongono le issue della fase 6: un worktree con un branch
   che traccia un percorso condiviso non si sincronizza (20), quindi `wt remove` resta bloccato e
   l'hook `PreToolUse` bloccherà ogni `git worktree remove` (D9). Inoltre le voci aperte di una
   coppia cancellata restano `[MISSING]` per sempre in `wt conflicts --all` (nessuna uscita nella
   v1): l'hook `Stop` deve decidere se le ricorda.

## Decisioni che servono all'utente

- Finding LOW #4 e #5 della review della PR #12: creare due issue in Backlog, oppure accettarli come
  costi noti? #4: uno scarto del journal (A8) può rimuovere una cartella vuota creata dall'utente.
  #5: `--manual` stampa il report tenendo il lock, quindi un terminale fermo fa aspettare le sync
  fino al timeout (11).
