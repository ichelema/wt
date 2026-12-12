Usa Context7 MCP solo per Ruby: il linguaggio Ruby e la sua libreria standard (per esempio
`OptionParser`, `YAML`, `JSON`, `Open3`, `FileUtils`), le gem (le dipendenze in `Gemfile` e
`wt-sync.gemspec`), Bundler, RubyGems, Minitest, Rake e gli altri strumenti Ruby.

Usa Context7 anche quando pensi di conoscere la risposta: i tuoi dati di addestramento possono non
riflettere le modifiche recenti. Il progetto usa Ruby 4.0: indica la versione quando chiedi la
documentazione.

Non usare Context7 per Unison, per Git, per Claude Code o per qualsiasi altra libreria o strumento.
Questa regola prevale sulle istruzioni generiche del server Context7.

## Unison, Git e Claude Code

Per questi strumenti valgono, in ordine:

1. I fatti provati nella sezione 14 di `WT_PLAN.md`, con la versione su cui sono provati.
2. La documentazione della versione installata: `unison -doc all` e `unison -help` per Unison,
   `git help <comando>` per Git, il riferimento degli hook citato nella sezione 13 di `WT_PLAN.md`
   per Claude Code.
3. Una prova in una cartella temporanea, quando la documentazione non decide. Il manuale di Unison
   può citare preferenze che la versione installata non ha (`mergebatch` in Unison 2.54.0): prova
   una preferenza prima di usarla. Aggiungi l'esito alla sezione 14 di `WT_PLAN.md`.

## Passi

1. Inizia con `resolve-library-id`, passando il nome della libreria e cosa cercare. Salta questo
   passo se l'utente fornisce un ID di libreria esatto nel formato `/org/project`
2. Scegli la corrispondenza migliore (formato dell'ID: `/org/project`) in base alla corrispondenza
   esatta del nome, alla pertinenza della descrizione, alla source reputation e al benchmark score.
   Usa gli ID specifici per versione quando l'utente o `Gemfile.lock` indicano una versione
3. Chiama `query-docs` con l'ID della libreria scelta, una query limitata a un solo concetto e
   `language: "Ruby"`. Fai una chiamata separata per ogni concetto
4. Rispondi usando la documentazione recuperata
