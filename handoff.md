# Handoff — prossima sessione

Aggiornato il 2026-12-12. Questo file dice solo cosa fare nella prossima sessione. Le regole di
lavoro sono in [CLAUDE.md](CLAUDE.md), la specifica in [WT_PLAN.md](WT_PLAN.md), la memoria del
progetto in [memory/indice.md](memory/indice.md).

## Stato

- Il progetto contiene solo documenti. Non c'è ancora codice: nessun lotto è iniziato, nessun
  worktree, nessuna PR, nessun merge. Nessuna suite di test esiste.
- `WT_PLAN.md` è alla revisione 4 del 12 dicembre 2026: l'utente ha confermato le 23 decisioni e
  le 9 scelte tecniche della sezione 16. L'ultima, D23, dice che `wt` non dipende da mise. Le stesse decisioni sono in
  [memory/decisioni.md](memory/decisioni.md).
- Git: branch `master`, allineato a `origin/master`. Il repository `ichelema/wt` su GitHub è
  privato. I commit contengono solo documenti e file di Claude.
- Linear: il progetto `wt` (team `ICH`) ha 9 milestone, una per fase (id in
  [memory/ambiente.md](memory/ambiente.md), «Linear»), e 6 issue create il 12 dicembre 2026, tutte
  con la label `Improvement`. Ogni issue è bloccata dalla precedente.

  | Issue | Milestone | Stato | Contenuto |
  |---|---|---|---|
  | ICH-695 | 1 — Fondazioni | Todo | Scheletro della gem `wt-sync` |
  | ICH-696 | 1 — Fondazioni | Todo | CLI di base, `wt help`, `wt version` |
  | ICH-697 | 2 — Repository e configurazione | Backlog | Scoperta del repository e adapter dei processi (T18) |
  | ICH-698 | 2 — Repository e configurazione | Backlog | Configurazione YAML e allowlist (T30) |
  | ICH-699 | 2 — Repository e configurazione | Backlog | `wt init`, lock, esclusioni Git (T01) |
  | ICH-700 | 2 — Repository e configurazione | Backlog | `wt doctor` |

- Hindsight: il bank risolto è `wt`. Il retain della rifinitura del piano è fatto il 12 dicembre
  2026 (`wt-rifinitura-piano-2026-12-12`).

## Prossimo passo

1. Se non li hai già fatti, esegui i passi 1–6 di «Come riprendere il lavoro» in
   [CLAUDE.md](CLAUDE.md). Il primo lotto è nuovo: fai il recall in Hindsight su ICH-695 e ICH-696.
2. Primo lotto: le due issue della fase 1, ICH-695 e ICH-696. Esegui il passo 0 del workflow
   (spiega le due issue all'utente), poi proponi questo comando e fermati. Scelta aperta da
   chiedere dentro `2_work-issue`: ICH-695 chiede di fissare Ruby 4.0.7 «con il file di
   configurazione di mise»; dopo la decisione D23 chiedi all'utente se preferisce `.ruby-version`,
   che leggono anche altri gestori di versioni.

   ```text
   /trinity:workflow:1_create-worktree master ICH-695 ICH-696
   ```

3. Dopo il merge del primo lotto, il secondo lotto contiene le issue della fase 2 (ICH-697–ICH-700),
   intere oppure divise in due lotti: chiedilo all'utente al passo 0.
4. Le issue delle fasi 3–6 si creano quando la fase precedente è chiusa (decisione D20). Elenco
   previsto, già confermato dall'utente: fase 3, adapter di Unison e stato della coppia;
   `wt sync` di una coppia con registrazione automatica e `--dry-run`; `wt sync --all`;
   `wt status`. Fase 4, `wt attach` e hook `post-checkout`; `wt list`; `wt remove`. Fase 5, helper
   di merge; registro dei conflitti e `wt conflicts`; `wt resolve`; recovery. Fase 6,
   `wt hook <evento>`; `wt hooks install`; packaging e documentazione. Per crearle segui il
   comando `/trinity:workflow:0_create-issue`: imposta la milestone già in `issueCreate` con
   `projectMilestoneId`, usa la label `Improvement` (dà al passo 1 il prefisso `improvments`) e
   non chiedere la conferma di ogni issue (preferenza in `memory/decisioni.md`).

## Decisioni che servono all'utente

Nessuna.
