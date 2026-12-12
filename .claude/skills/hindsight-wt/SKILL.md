---
name: hindsight-wt
description: Formato del retain e regole del reflect in Hindsight per wt (bank wt, tag repo:wt). Usala prima di mcp__hindsight__retain, alla chiusura di un lotto o alla fine di un task significativo, e prima di mcp__hindsight__reflect, quando serve una sintesi su molte memorie o l'utente chiede un approfondimento esaustivo sulla memoria.
---

# Retain e reflect in Hindsight per wt

Bank, recall e pagine del bank sono nella sezione «Hindsight» di `CLAUDE.md`. Per il formato
generale carica la skill `trinity:hindsight`.

## Prima di tutto: quale bank

Il bank del progetto è `wt` solo se la cartella è un repository Git con il remote `origin`. Senza
il remote lo shim usa il bank comune `trinity-project`. Lo stato del bank è scritto in
`handoff.md`. Se il bank `wt` non è attivo, non fare il retain dei fatti del progetto: scrivili in
`memory/` e dillo all'utente in una riga.

## Retain

**Retain** (`mcp__hindsight__retain`) al passo 3 della chiusura di un lotto e alla fine di ogni
task significativo fuori dai lotti: cause
radice, correzioni (file e metodo), comportamenti verificati di Unison, di Git e degli hook con la
versione, decisioni dell'utente con la motivazione, approcci scartati e trappole dei test. Il
retain è asincrono: restituisce un `operation_id`, e i fatti diventano cercabili quando
l'estrazione finisce.

- `context`: una sola riga, che inizia con `Claude Code riferisce il proprio lavoro:` e nomina il
  dominio, per esempio
  `Claude Code riferisce il proprio lavoro: wt, lotto della fase 3 (adapter Unison e stato per generazione della coppia)`.
- `content`: testo ricco e concreto, in italiano, in forma attiva, con soggetto `Claude Code`.
  Comandi, path, nomi di metodi, preferenze di Unison, codici di uscita, hash, versioni e numeri
  di issue restano alla lettera.
- `tags`: `["claude-code", "repo:wt"]`. Aggiungi `branch:<nome>` solo per un fatto valido su un
  solo branch; per un fatto valido in tutti i progetti usa solo `claude-code`. Nessun altro tag.

Non salvare segreti, stato della sessione, output grezzo dei tool, fatti già nel codice o nella
storia git, requisiti già scritti in `WT_PLAN.md`, o regole già scritte in `CLAUDE.md`. I fatti
provati e le trappole si salvano anche se sono nella sezione 14 di `WT_PLAN.md`: il recall, il
mental model e le pagine del bank si costruiscono da lì.

## Reflect

**Reflect** (`mcp__hindsight__reflect`) quando serve una sintesi o un giudizio su molte memorie, non
un fatto singolo:

- prima di una scelta di design che tocca più fasi, per mettere insieme prove, decisioni e approcci
  scartati;
- quando l'utente chiede un approfondimento più esaustivo («cosa sai di…», «ricostruisci tutto
  su…»), dopo le ricerche larghe e mirate di `references/consultare-memoria.md` della skill
  `trinity:hindsight`.

```json
{
  "query": "<domanda>",
  "context": "<perché serve>",
  "budget": "mid",
  "max_tokens": 2000,
  "tags": ["claude-code", "repo:wt"],
  "tags_match": "any"
}
```

Fai sempre prima il recall: reflect costa più chiamate LLM. Confronta la risposta con i fatti dei
recall: reflect mette ordine, non aggiunge fatti. Controlla sul codice e sulle versioni installate
ogni fatto mutabile. Per un fatto singolo bastano recall e pagine.
