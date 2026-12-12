---
name: context7-mcp
description: >-
  Usa questa skill solo quando l'utente chiede di Ruby, della libreria standard di Ruby, di gem o di
  strumenti Ruby (Bundler, RubyGems, Minitest, Rake). Non usarla per Unison, per Git, per Claude
  Code o per altre librerie: per quelli valgono la sezione 14 di WT_PLAN.md e la documentazione
  installata.
---

Quando l'utente chiede di Ruby, di una gem o di uno strumento Ruby, usa Context7 per recuperare la
documentazione aggiornata invece di affidarti ai dati di addestramento. Il progetto usa Ruby 4.0.
Non usare Context7 per Unison, per Git, per Claude Code o per altre librerie: la regola è in
`.claude/rules/context7.md`.

## Quando usare questa skill

Attiva questa skill quando l'utente:

- Fa domande di installazione o configurazione sugli strumenti Ruby ("Come configuro un task di
  Rake per i test?")
- Chiede codice che usa la libreria standard o una gem ("Scrivi il parsing delle opzioni con
  `OptionParser`")
- Ha bisogno di riferimenti all'API Ruby ("Quali opzioni accetta `Open3.capture3`?")
- Nomina librerie, gem o strumenti Ruby specifici (`OptionParser`, `YAML`, Minitest, Bundler, ecc.)

## Come recuperare la documentazione

### Passo 1: risolvi l'ID della libreria

Chiama `resolve-library-id` con:

- `libraryName`: il nome della libreria estratto dalla domanda dell'utente
- `query`: cosa cercare nella documentazione della libreria (migliora l'ordinamento per pertinenza)

### Passo 2: scegli la corrispondenza migliore

Tra i risultati della risoluzione, scegli in base a:

- La corrispondenza esatta o più vicina al nome chiesto dall'utente
- Il benchmark score: un punteggio più alto indica una documentazione di qualità migliore
- Se l'utente ha indicato una versione (per esempio "Minitest 6"), preferisci gli ID specifici per
  versione

### Passo 3: recupera la documentazione

Chiama `query-docs` con:

- `libraryId`: l'ID Context7 della libreria scelta
- `query`: cosa cercare nella documentazione della libreria, limitato a un solo concetto
- `language`: `"Ruby"`

Se la domanda dell'utente copre più concetti distinti, fai una chiamata `query-docs` separata per
ogni concetto con lo stesso ID di libreria. Fai eccezione quando la domanda riguarda l'interazione
tra i concetti. Le query combinate diluiscono l'ordinamento e restituiscono risultati superficiali
per ogni argomento.

### Passo 4: usa la documentazione

Integra la documentazione recuperata nella risposta:

- Rispondi alla domanda dell'utente con informazioni aggiornate e accurate
- Includi gli esempi di codice pertinenti presi dalla documentazione
- Cita la versione della libreria quando è rilevante
- Controlla sul Ruby installato (Ruby 4.0.7 di mise) ogni fatto che decide il codice: la
  documentazione recuperata può descrivere una versione diversa

## Linee guida

- **Sii specifico**: descrivi cosa cercare nella documentazione della libreria, ma limita ogni query
  a un solo concetto
- **Un argomento per query**: dividi le domande su più argomenti in chiamate `query-docs` separate.
  Risolvi l'ID della libreria una sola volta, poi fai una query per concetto. Fai eccezione quando
  la domanda riguarda l'interazione tra i concetti
- **Attenzione alle versioni**: quando l'utente nomina una versione, usa gli ID specifici per
  versione, se il passo di risoluzione li restituisce
- **Preferisci le fonti ufficiali**: quando esistono più corrispondenze, preferisci i pacchetti
  ufficiali o principali rispetto ai fork della comunità
