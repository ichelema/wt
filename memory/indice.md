# Indice della memoria

Memoria persistente di wt: i fatti durevoli che servono a più sessioni. Ogni file tratta un solo
tema. Leggi questo indice, poi apri solo i file che servono. Le regole d'uso sono in
[CLAUDE.md](../CLAUDE.md), sezione «Memoria del progetto».

## Temi

| File | Contenuto |
|---|---|
| [decisioni.md](decisioni.md) | Decisioni dell'utente con data e motivo: strategia, merge automatico, Ruby 4, forma dei comandi, lista di default, rifinitura del piano (revisione 4), scelte dei lotti delle fasi 1, 2 e 3, archivi e interruzioni della coppia, preferenze sul modo di spiegare e di lavorare |
| [ambiente.md](ambiente.md) | Cartella del progetto, versioni installate, Ruby 4.0.7 e default gem, comando della suite, comportamenti di mise, OptionParser, Minitest e dello stdout di Ruby, codifica dei percorsi, Psych, `File#flock`, `Thread.handle_interrupt` e i segnali, `ENAMETOOLONG` e `PATH_MAX`, scrittura atomica e metadati del file, strumenti per le prove (tmux, `ls`, `bc`), Unison, Git, reviewer non-Claude, Linear, Hindsight e risoluzione del bank, hook dell'utente |

## Fuori da `memory/`

- [WT_PLAN.md](../WT_PLAN.md): la specifica e la roadmap. La sezione 14 contiene i fatti provati su
  Unison, Git e gli hook di Claude Code (prove E1–E57); una prova nuova va lì. La sezione 15
  contiene le scelte fatte integrando il piano di progetto. La sezione 16 contiene le 23 decisioni
  e le 9 scelte tecniche della rifinitura del piano (revisione 4).
- Il bank Hindsight `wt`: vedi [CLAUDE.md](../CLAUDE.md), sezione «Hindsight».
- Le issue e la storia dei lotti: progetto Linear `wt` (team `ICH`), git e le PR. Vedi
  [CLAUDE.md](../CLAUDE.md), sezione «Workflow di un lotto».
- Il progetto di riferimento notcursesruby
  (`/mnt/data/Sviluppo/Progetti/Personali/20261027_notcursesruby`): è il primo progetto che userà
  `wt`. La sua lista di percorsi è nella sezione 4 di `WT_PLAN.md`.
