# Handoff — prossima sessione

Aggiornato il 2026-12-12. Questo file dice solo cosa fare nella prossima sessione. Le regole di
lavoro sono in [CLAUDE.md](CLAUDE.md), la specifica in [WT_PLAN.md](WT_PLAN.md), la memoria del
progetto in [memory/indice.md](memory/indice.md).

## Stato

- Il progetto contiene solo documenti. Non c'è ancora codice: nessun lotto è iniziato, nessun
  worktree, nessuna PR, nessun merge. Nessuna suite di test esiste.
- `WT_PLAN.md` è alla revisione 4 del 12 dicembre 2026: l'intervista di rifinitura è finita, e
  l'utente ha confermato le 22 decisioni e le 9 scelte tecniche della sezione 16. Le stesse
  decisioni sono in [memory/decisioni.md](memory/decisioni.md).
- Git: branch `master`, con il primo commit del 12 dicembre 2026 (documenti e file di Claude). Il
  repository `ichelema/wt` su GitHub è privato, e `master` è su `origin`.
- Linear: il progetto `wt` (team `ICH`) ha 9 milestone, una per fase, create il 12 dicembre 2026
  (id in [memory/ambiente.md](memory/ambiente.md), «Linear»). Ha 1 issue: ICH-695, lo scheletro
  della gem `wt-sync`, in stato Todo, nella milestone «1 — Fondazioni».
- Hindsight: il bank risolto è `wt`. Il retain della rifinitura del piano è fatto il 12 dicembre
  2026 (`wt-rifinitura-piano-2026-12-12`).
- L'utente ha confermato il 12 dicembre 2026 l'elenco previsto delle 20 issue della v1.

## Prossimo passo

1. Se non li hai già fatti, esegui i passi 1–6 di «Come riprendere il lavoro» in
   [CLAUDE.md](CLAUDE.md).
2. **Crea le altre 5 issue delle fasi 1 e 2**, una alla volta, con il comando di Trinity. La prima
   della tabella esiste già: è ICH-695. Il comando lo lancia l'utente: proponilo con la descrizione
   già pronta e fermati. Se l'utente incolla il comando come testo, invocalo con il tool Skill
   (`trinity:workflow:0_create-issue`). Imposta la milestone già in `issueCreate`, con il campo
   `projectMilestoneId`, e usa la label `Improvement`: dà al passo 1 il prefisso `improvments`.

   ```text
   /trinity:workflow:0_create-issue <descrizione del lavoro da fare>
   ```

   Issue previste, in questo ordine:

   | Fase | Issue | Test |
   |---|---|---|
   | 1 | Scheletro della gem `wt-sync`: gemspec, `Gemfile`, `Rakefile`, `exe/wt`, suite | — |
   | 1 | CLI di base: argomenti, output testo e JSON, codici di uscita, `wt help`, `wt version` | — |
   | 2 | Scoperta del repository e adapter dei processi esterni | T18 |
   | 2 | Configurazione YAML e allowlist | T30 |
   | 2 | `wt init` con lock ed esclusioni Git | T01 |
   | 2 | `wt doctor` | — |

   Scrivi ogni descrizione dal piano: che cosa realizza la issue, le sezioni di `WT_PLAN.md` e i
   test di accettazione. Subito dopo la creazione assegna la issue alla sua milestone con lo
   script di `trinity:linear` (regola delle mutation in [memory/ambiente.md](memory/ambiente.md),
   «Linear») e controlla in Linear che l'assegnazione sia riuscita. Le issue delle fasi 3–6 si
   creano quando la fase precedente è chiusa (decisione D20); il loro elenco previsto è:
   fase 3, adapter di Unison e stato della coppia; `wt sync` di una coppia con registrazione
   automatica e `--dry-run`; `wt sync --all`; `wt status`. Fase 4, `wt attach` e hook
   `post-checkout`; `wt list`; `wt remove`. Fase 5, helper di merge; registro dei conflitti e
   `wt conflicts`; `wt resolve`; recovery. Fase 6, `wt hook <evento>`; `wt hooks install`;
   packaging e documentazione.
3. Primo lotto: le due issue della fase 1. Esegui il passo 0 del workflow, poi proponi:

   ```text
   /trinity:workflow:1_create-worktree master ICH-695 ICH-<m>
   ```

## Decisioni che servono all'utente

Nessuna.
