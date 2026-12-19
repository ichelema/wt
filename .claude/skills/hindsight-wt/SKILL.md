---
name: hindsight-wt
description: Formato del retain e regole del reflect in Hindsight per wt (bank wt, tag repo:wt). Usala prima di mcp__hindsight__retain, alla chiusura di un lotto o alla fine di un task significativo, e prima di mcp__hindsight__reflect, quando serve una sintesi su molte memorie o l'utente chiede un approfondimento esaustivo sulla memoria. Usala anche dopo una modifica di hindsight.config.json o di bank-config.json, per applicarla al bank.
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
mental model e le pagine del bank si costruiscono da lì. Lo stato del lavoro va solo nel paragrafo
della sezione «Stato del lavoro».

### Stato del lavoro

Al passo 3 della chiusura chiudi il `content` con un paragrafo datato sullo stato del lavoro. Le
pagine del bank scrivono solo i fatti dei retain, e «Feature Work» parte dai fatti di stato più
recenti. Il 2026-12-19, senza questo paragrafo, la pagina elencava fra il lavoro anche i lotti già
chiusi 6a (ICH-778, ICH-781) e 5d. Scrivi queste righe, in quest'ordine, con ogni issue per
esteso:

```text
Stato del lavoro di wt al <AAAA-MM-GG>, dopo il lotto <n>.
Chiuso: lotto <n>, <issue>, PR #<n>, issue a <stato>.
Fase in corso: fase <n> «<nome>» della roadmap, restano i lotti <n> <issue>, <n> <issue>.
Prossimo lotto: <n>, <issue> (<comando o funzione>, <file>). Poi <lotto>.
Lavoro pianificato, in Backlog: fase <n> «<nome>»: <issue> (<tema>), <issue> (<tema>).
Decisioni aperte: <decisione>, oppure «nessuna».
Ultima versione: v<X.Y.Z> del <AAAA-MM-GG>, oppure «nessun rilascio».
[Unreleased] ha voci non rilasciate, oppure è vuota.
```

- La fase in corso, i lotti che restano e il prossimo lotto vengono da «Stato» di `handoff.md`,
  dalla roadmap della sezione 10 di `WT_PLAN.md` e dalle scelte dei lotti in
  `memory/decisioni.md`.
- Il lavoro pianificato sono le issue aperte del progetto Linear `wt` fuori dalla fase in corso,
  con la loro milestone: l'elenco viene da Linear, dalla richiesta del passo 1 della chiusura.
- Le decisioni aperte vengono da «Decisioni che servono all'utente» di `handoff.md`.
- Versione e `[Unreleased]` vengono da `lib/wt/version.rb`, dai tag `v*` di git e da
  `CHANGELOG.md`.
- Scrivi il paragrafo anche nel retain di un rilascio e di una issue chiusa fuori dai lotti: anche
  questi eventi cambiano le righe.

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

## Configurazione del bank

La configurazione del bank `wt` sta in due file:

- `hindsight.config.json` (radice): missioni, mental model `recurring-learnings`, 5 pagine;
- `.claude/skills/hindsight-wt/bank-config.json`: etichette `knowledge`, `memory_defense` (redact
  dei dati sensibili), `entities_allow_free_form: false`.

Nessuno dei due arriva da solo nel bank: dopo ogni modifica applica al bank la parte cambiata,
nello stesso lavoro. Lo script e le chiamate qui sotto sono l'eccezione al divieto dei comandi
shell di `CLAUDE.md`. Lo script sceglie il bank dalla cartella corrente: lancialo dalla radice del
progetto, con il bank `wt` risolto (`memory/ambiente.md`, «Hindsight»). Le chiamate `curl` nominano
il bank nell'URL.

- **Missioni** (`retain_mission`, `reflect_mission`, `observations_mission`): lo script di Trinity
  scrive sul bank le tre missioni del file. Il suo output nomina il bank: deve essere `wt`.

  ```sh
  bash ~/.claude/skills/trinity/hooks/hindsight/ops/hindsight-set-mission.sh
  ```

  Le missioni nuove valgono per i retain, i consolidamenti e i reflect successivi.

- **Etichette** (`bank-config.json`): con le etichette `knowledge` il server mette sui fatti dei
  retain successivi i tag `knowledge:feature-work`, `knowledge:decision`, `knowledge:convention`,
  `knowledge:component` e `knowledge:concept`. `hindsight-set-mission.sh` non le scrive. La
  chiamata sovrascrive solo le chiavi che invia:

  ```sh
  curl -fsS -X PATCH http://127.0.0.1:8888/v1/default/banks/wt/config \
    -H 'Content-Type: application/json' \
    --data-binary @.claude/skills/hindsight-wt/bank-config.json
  ```

  Il bank ha le etichette dal 2026-12-19. Il primo retain dopo quella data deve produrre fatti con
  un tag `knowledge:*`: controllalo con la GET dei tag del punto «Filtro delle pagine».

- **Pagine** (`knowledge_pages`): `seed-kp` crea solo le pagine che mancano e non cambia una pagina
  esistente. Per una pagina esistente manda al bank i campi cambiati (`source_query`, `tags`), con
  il `page_id` della tabella di `CLAUDE.md`. Il cambio della `source_query` avvia da solo la
  riscrittura della pagina:

  ```sh
  curl -fsS -X PATCH http://127.0.0.1:8888/v1/default/banks/wt/pages/nodes/<page_id> \
    -H 'Content-Type: application/json' --data-binary @<corpo.json>
  ```

- **Filtro delle pagine** (`tags`): dal 2026-12-19 le 5 pagine hanno `"tags": []` e si costruiscono
  da tutto il bank. Fino a quella data il bank non aveva le etichette: nessuno degli 801 fatti ha
  un tag `knowledge:*`, e con i filtri `knowledge:<tipo>` le 5 pagine erano vuote. Un filtro
  rimesso toglie dalla pagina tutti i fatti senza quel tag, quindi tutti i fatti precedenti al
  2026-12-19. Proponi all'utente di rimettere il filtro di «Decisions», «Conventions»,
  «Components» o «Concepts» solo quando i fatti con quel tag bastano a scrivere la pagina.
  «Feature Work» resta senza filtro, come in notcursesruby. I fatti per tag si contano così:

  ```sh
  curl -fsS 'http://127.0.0.1:8888/v1/default/banks/wt/tags?limit=100'
  ```

- **Mental model** `recurring-learnings` (`mental_models`): `seed` crea solo un mental model che
  manca. Per quello esistente manda i campi cambiati con `PATCH /mental-models/recurring-learnings`:
  `source_query`, e `max_tokens` con il valore di `mental_model_max_tokens` del file. Qui il `PATCH`
  non avvia la riscrittura (prova del 2026-12-18 sul bank `notcursesruby`, che sta sullo stesso
  server): avviala tu.

  ```sh
  curl -fsS -X POST \
    http://127.0.0.1:8888/v1/default/banks/wt/mental-models/recurring-learnings/refresh \
    -H 'Content-Type: application/json' -d '{"mode": "full"}'
  ```

  Tieni `mental_model_max_tokens` sopra la misura del testo: oltre il limite il refresh `delta`
  toglie blocchi per liberare spazio, anche lezioni ancora valide (sul bank `notcursesruby`, il
  2026-12-18, 19 paragrafi su 35). Il 2026-12-19 qui il limite era 1024 e il testo 7957 caratteri.

- **Modalità** (`trigger.mode`): le 5 pagine e il mental model sono elenchi e stanno in modalità
  `full`, che riscrive la pagina da zero a ogni refresh. La modalità non sta in
  `hindsight.config.json`, e `seed` e `seed-kp` creano in `delta`: dopo un `seed` porta a `full`
  ogni pagina creata. `trigger` è una patch parziale: gli altri campi restano (prova del
  2026-12-19).

  ```sh
  curl -fsS -X PATCH http://127.0.0.1:8888/v1/default/banks/wt/pages/nodes/<page_id> \
    -H 'Content-Type: application/json' -d '{"trigger": {"mode": "full"}}'
  curl -fsS -X PATCH http://127.0.0.1:8888/v1/default/banks/wt/mental-models/recurring-learnings \
    -H 'Content-Type: application/json' -d '{"trigger": {"mode": "full"}}'
  ```

  Con `delta` il refresh lavora per blocchi, e un elenco intero è un blocco solo: per cambiare una
  voce il refresh sostituisce o toglie tutto l'elenco.

- **Controllo**: rileggi dal bank il valore cambiato e confrontalo con il file. Missioni ed
  etichette si leggono con `curl -fsS http://127.0.0.1:8888/v1/default/banks/wt/config`, il testo
  di una pagina con `mcp__hindsight__get_page`. `max_tokens` e `trigger` si leggono con una
  richiesta GET a `/mental-models/<id>`: l'elenco `/mental-models` dà gli id `mm-...` delle pagine,
  ma lascia a null questi campi.
