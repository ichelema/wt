# WT — Piano di implementazione per la sincronizzazione dei worktree

**Stato:** specifica tecnica da implementare e validare. Revisione 2 del 2026-12-12: sette correzioni dopo le prove preliminari (sezione 14). Revisione 3 del 2026-12-12: integrazione del piano di progetto Ruby, cioè comandi con priorità, struttura della gem e roadmap in 9 fasi (sezione 15). Revisione 4 del 2026-12-12: rifinitura del piano con l'utente, 23 decisioni e 9 scelte tecniche (sezione 16).  
**Destinatario:** agente AI incaricato dello sviluppo (Claude Code, Codex o equivalente).

## 1. Obiettivo

Realizzare `wt`, una utility CLI riutilizzabile tra progetti Git, che estenda `git worktree` con la sincronizzazione bidirezionale dei file di contesto degli agenti AI non tracciati da Git.

Il progetto principale è l'hub; ciascun worktree contiene copie locali indipendenti. Gli agenti possono lavorare contemporaneamente su più worktree senza perdere modifiche ai file condivisi.

`wt` è una CLI globale scritta in Ruby 4 e distribuita come gem con RubyGems. La gem si chiama `wt-sync` e installa il comando `wt`: su RubyGems il nome `wt` è occupato (sezione 16). La versione di riferimento è Ruby 4.0.7, gestita con mise sulla macchina di sviluppo; il gemspec richiede Ruby 4.0 o successivo. Usa `OptionParser`, la libreria standard di Ruby, una configurazione YAML e test Minitest, senza framework CLI esterni. Git e Unison sono dipendenze esterne. La v1 è provata su Linux; macOS è previsto ma non provato, e nessun test su macOS blocca la v1. L'interfaccia offre output testuale e JSON per l'integrazione con gli agenti AI. I messaggi, l'help e il README sono in inglese.

Risorse iniziali:

- `CLAUDE.md`;
- `handoff.md`;
- `memory/` e tutti i suoi file e sottodirectory.

La lista deve essere configurabile per repository. `memory/` indica una directory personalizzata nel progetto, non necessariamente l'auto-memory interna di Claude Code.

### Requisiti non negoziabili

- Propagare automaticamente aggiunte, modifiche e cancellazioni unilaterali.
- Rilevare modifiche incompatibili rispetto all'ultimo stato comune, non basandosi solamente sui timestamp.
- Integrare automaticamente modifiche testuali compatibili mediante three-way merge.
- Segnalare i conflitti non risolvibili e preservare le versioni originali.
- Non tracciare i file condivisi nel repository Git principale; non modificare branch, index o commit per sincronizzarli.
- Conservare tutta la persistenza amministrativa in un'unica directory `.git/unison/` del repository principale. Unica eccezione (decisione dell'utente del 2026-12-12, sezione 16): un file marcatore con l'id della coppia nella directory Git privata di ogni worktree, `.git/worktrees/<nome>/wt-pair-id`.
- Non usare symlink o hardlink per le risorse condivise: servono copie indipendenti per rilevare i conflitti.
- Nessun daemon obbligatorio nella prima versione.

## 2. Architettura

Usare Git per il ciclo di vita dei worktree, Unison per la sincronizzazione e gli archivi di stato, `git merge-file` per il merge testuale e `wt` per l'orchestrazione.

```mermaid
flowchart TD
    A[Worktree A] <-->|Unison: coppia A| R[Main worktree / hub]
    B[Worktree B] <-->|Unison: coppia B| R
    C[Worktree C] <-->|Unison: coppia C| R
    R --- S[.git/unison: archivi, backup, lock, conflitti]
```

La root è un hub di sincronizzazione, non una sorgente che ha sempre precedenza. Le modifiche dei worktree devono poter aggiornare la root e viceversa. Non effettuare sincronizzazioni dirette tra worktree secondari.

### Layout previsto

```text
project/
├── .git/
│   ├── worktrees/
│   │   └── <nome>/wt-pair-id   # marcatore della generazione: unico file di `wt` fuori da unison/
│   ├── hooks/
│   │   └── post-checkout       # hook: una riga che esegue l'adattatore, scritta da `wt init` (sezione 9)
│   └── unison/                 # unica directory amministrativa
│       ├── config.yml          # configurazione del progetto (YAML)
│       ├── config.draft-*.yml  # bozza di `wt config edit` non ancora valida (sezione 3)
│       ├── post-checkout       # adattatore dell'hook (script sh), scritto da `wt init` (sezione 9)
│       ├── sync.lock           # lock comune
│       ├── pairs/
│       │   ├── <pair-id-A>/    # stato isolato della coppia A: è il valore di UNISON
│       │   │   ├── ar*  fp*    # archivi Unison della sola coppia A
│       │   │   ├── backup/     # backup e base della coppia A (UNISONBACKUPDIR)
│       │   │   └── unison.log
│       │   └── <pair-id-B>/    # stato isolato della coppia B
│       ├── conflicts/          # snapshot e metadati dei conflitti
│       ├── state/              # registro delle generazioni, ultimi risultati e storico (history.jsonl)
│       ├── history.git/        # versioni dei file condivisi: repository Git privato, bare (sezione 3)
│       └── tmp/                # copia degli ar* per una simulazione, cancellata alla fine (E34), e archivi vuoti per un percorso che torna (E64)
├── CLAUDE.md
├── handoff.md
└── memory/

worktree-a/
├── .git                        # file di riferimento Git, non directory
├── CLAUDE.md
├── handoff.md
└── memory/
```

I nomi interni sono proposti, non vincolanti; sono vincolanti la centralizzazione e l'isolamento per coppia. Non duplicare `.git/unison/` nei worktree. Ogni coppia ha la propria directory di stato (archivi, backup, log): il backup più recente di un'altra coppia non è necessariamente il suo antenato comune.

Un `<pair-id>` identifica una **generazione**: nasce a ogni registrazione di un worktree e non si ricava dal solo percorso. Unison ricava il nome dell'archivio dai percorsi delle due root: se due generazioni sullo stesso percorso condividono la directory `UNISON`, la seconda riusa l'archivio della prima e Unison propaga come cancellazioni i file che il worktree nuovo non ha (sezione 14, prova E6c). Il file marcatore `wt-pair-id` lega il worktree alla sua generazione (sezione 8).

### Scoperta del repository

Usare i comandi Git, senza ipotizzare che `.git` sia una directory nel worktree corrente:

```sh
git rev-parse --show-toplevel
git rev-parse --path-format=absolute --git-common-dir
git worktree list --porcelain -z
```

La prima voce dell'elenco individua il main worktree in un repository non bare. Usare parsing NUL-safe, percorsi assoluti canonici e argomenti strutturati, non concatenazioni shell. Escludere worktree mancanti/prunable dalle operazioni automatiche e segnalarli; rifiutare repository bare nella v1. Non scansionare directory a intuito. Distinguere le nuove istanze di worktree anche quando viene riutilizzato un percorso precedente.

## 3. Contratto della CLI

**Priorità:** P0 = prima versione utilizzabile; P1 = estensioni successive; P2 = funzionalità opzionali.

| Comando | Comportamento | Priorità |
|---|---|---|
| `wt init` | Inizializza configurazione, stato, controlli delle dipendenze, esclusioni Git locali e l'hook Git `post-checkout` (sezione 9). Alla prima esecuzione scrive in `config.yml` la lista di default, `CLAUDE.md`, `handoff.md` e `memory`; non ha opzioni per scegliere i percorsi. Idempotente: non cambia una configurazione che esiste già. | P0 |
| `wt add <path> [<branch>]` | Sincronizza lo stato esistente, crea il worktree delegando a Git, inizializza la nuova coppia e verifica la copia delle risorse. Mantiene, ove compatibile, la sintassi di `git worktree add` e passa a Git le altre opzioni. Non registra due volte il worktree che l'hook `post-checkout` ha già registrato. Nella v1 i worktree si creano con `git worktree add` (decisione dell'utente del 2026-12-12, sezione 16). | P1 |
| `wt attach [<path>]` | Registra come coppia nuova un worktree già creato da `git worktree add` (lo usa l'hook `post-checkout`, sezione 9) ed esegue la prima sincronizzazione; idempotente: su una coppia già registrata e non in recovery non crea una generazione nuova e sincronizza come `wt sync` (decisione dell'utente del 2026-12-13); non fa niente nel main worktree. È anche il comando esplicito per un worktree non registrato che contiene file divergenti (sezione 8). Su una coppia ferma in recovery (sezione 7) registra una generazione nuova ed esegue l'unione: è l'uscita esplicita dal recovery nella v1 (decisione dell'utente del 2026-12-13). | P0 |
| `wt remove <path>` | Sincronizza il worktree prima di rimuoverlo; blocca la rimozione se ci sono conflitti o errori che impediscono di preservare i dati. Decide solo la coppia del worktree: un conflitto o un errore di un'altra coppia non blocca la rimozione (D9 vale per l'hook). Una cancellazione fallita di un'altra coppia nello stesso comando dà comunque 20, con la rimozione fatta o bloccata (decisione dell'utente del 2026-12-14). Opzioni `--json` e `--quiet`; l'argomento segue la regola di `wt status --worktree` (prova E36). Rifiuta con 20 un worktree che ne contiene un altro (decisioni dell'utente del 2026-12-14; sezione 8, «Rimozione»). | P0 |
| `wt list` | Elenca i worktree e i branch tramite Git e indica lo stato di registrazione e di sincronizzazione noto: legge il registro e gli ultimi risultati, non i file condivisi, e non scrive niente (decisione dell'utente del 2026-12-13). | P0 |
| `wt sync` | Sincronizza la coppia corrente con la root; se eseguito nella root equivale a `wt sync --all`. Se un file cambia in una replica mentre Unison lo unisce o lo copia, riprova una volta nello stesso comando; se cambia ancora, l'esito della coppia è `changed`, con la riga `[CHANGED]` e il codice 11, e con `--all` le passate si fermano (decisioni dell'utente del 2026-12-23, ICH-808). | P0 |
| `wt sync --all` | Sincronizza serialmente tutte le coppie fino alla convergenza o al limite di passate. Registra da solo un worktree non registrato quando non c'è rischio; altrimenti lo segnala (sezione 8, «Worktree non registrato»). | P0 |
| `wt status` | Mostra conflitti persistenti, ultimo risultato, errori e modifiche pendenti verificabili; nessuna propagazione. Le modifiche in attesa vengono dalla stessa simulazione di `wt sync --dry-run`, una coppia alla volta: un conflitto fra due worktree che hanno cambiato lo stesso file appare solo con `wt sync --all`. Il codice di uscita è il peggiore (20, poi 10, poi 11) fra l'ultimo risultato delle coppie presenti e la simulazione; l'ultimo risultato di una coppia il cui worktree manca si mostra ma non conta (decisioni dell'utente del 2026-12-13). | P0 |
| `wt conflicts` | Elenca i conflitti irrisolti con identificativo, coppia di worktree e file coinvolti. | P0 |
| `wt resolve <file>` | Gestisce un conflitto specifico con merge o risoluzione esplicita, senza sovrascritture implicite. Senza opzioni mostra lo stato del conflitto e le azioni possibili, e non cambia niente. `<file>` è il percorso che stampano `wt sync` e `wt conflicts`, relativo alla radice delle repliche; nel main worktree serve `--worktree` (64 con l'elenco delle coppie). Le azioni che scrivono (`--apply`, `--root`, `--local`) scrivono solo se le repliche sono ancora l'istantanea che l'ultimo `--manual` ha mostrato; altrimenti escono con 10 senza scrivere (decisione dell'utente del 2026-12-18). Un lato cartella o file speciale da sovrascrivere o cancellare dà 20: le repliche si rendono uguali a mano, poi `wt sync` chiude la voce. Una risoluzione fermata dopo la prima scrittura ferma con 20 ogni sincronizzazione del repository, finché lo stesso comando non la completa (decisioni dell'utente del 2026-12-14 e del 2026-12-18). Dopo le scritture sincronizza la coppia, poi tutte le coppie, ed esce con il codice peggiore. | P0 |
| `wt doctor` | Verifica prerequisiti, configurazione, integrità dello stato e capacità supportate. Segnala se gli hook di Claude Code non sono installati. | P0 |
| `wt hooks install [--local]` | Scrive gli hook di Claude Code della v1 (sezione 9) in `~/.claude/settings.json`, oppure in `$CLAUDE_CONFIG_DIR/settings.json` quando la variabile è impostata (decisione dell'utente del 2026-12-18); con `--local` li scrive in `.claude/settings.local.json` del main worktree. Conserva gli hook che esistono già; ripetibile senza duplicati. | P0 |
| `wt help [command]` | Mostra la documentazione generale o di un comando. | P0 |
| `wt version` | Mostra la versione della CLI. | P0 |
| `wt diff <file>` | Mostra le differenze tra le versioni in conflitto e l'antenato comune, quando disponibile. Confronta le versioni dell'ultima istantanea del registro; se una replica è cambiata dopo, avvisa e rimanda a `wt sync` (decisione dell'utente del 2026-12-22). Legge soltanto, senza lock, e non vale come analisi per `wt resolve`. `<file>` e `--worktree` funzionano come in `wt resolve`. | P1 |
| `wt config show` | Stampa in YAML la configurazione in uso, con il percorso del file nella prima riga e `# default` accanto ai valori che il file non scrive. Dà 20 solo per un file scritto male: un percorso vietato dalla allowlist lo segnala `validate` (decisioni dell'utente del 2026-12-22, ICH-802). Senza lock. | P1 |
| `wt config edit` | Apre una bozza della configurazione nell'editor di Git (`git var GIT_EDITOR`, prova E65), senza tenere il lock. Un testo che `wt config validate` accetta diventa la configurazione, e il blocco di `info/exclude` lo segue subito. Altrimenti la configurazione di prima resta attiva, il codice è 20 e il testo resta nella bozza `config.draft-<impronta>.yml`, che il prossimo `edit` riapre se `config.yml` è ancora quello da cui era partita. Una bozza riaperta vale solo se l'editor la salva, anche senza cambi: altrimenti `config.yml` e la bozza restano come sono (0). Un testo vuoto è una rinuncia (0). Un `config.yml` cambiato mentre l'editor è aperto non viene sovrascritto: 20. Un editor che manca o che fallisce: 20, senza cambi. Un percorso tolto segue le regole di `wt untrack` sui conflitti aperti (decisioni dell'utente del 2026-12-22, ICH-802). | P1 |
| `wt config validate` | Controlla sintassi, chiavi e valori, e le regole della allowlist nel main worktree e in ogni worktree collegato usabile, compreso un repository Git annidato. Elenca tutti i percorsi non validi ed esce con 20. Senza lock e senza scritture (decisioni dell'utente del 2026-12-22, ICH-802). | P1 |
| `wt track <path>` | Aggiunge un percorso alle risorse sincronizzate e al blocco di `info/exclude`, con le verifiche di `wt config validate` in ogni worktree (sezione 4); non lo aggiunge a Git e non sincronizza. Un percorso rifiutato: 20, senza scrivere. Un percorso già condiviso, o dentro uno condiviso: 0, senza scrivere (`memory/../src` non è dentro `memory`: un segmento `..` o `.git` dà sempre 20); uno che contiene percorsi condivisi li sostituisce. Conserva i commenti di `config.yml` e rifiuta con 20 una lista che non ha un percorso per riga (decisioni dell'utente del 2026-12-22, ICH-803). | P1 |
| `wt untrack <path>` | Esclude una risorsa dalla sincronizzazione senza cancellarla, e la toglie dal blocco di `info/exclude`. Non controlla la allowlist: un percorso rimasto nella lista che `wt sync` rifiuterebbe non riceve una riga nuova nel blocco, dove Git lo nasconderebbe; elenca i file diversi fra le repliche, dice che cosa farà `git worktree remove` e indica `wt sync --all`. Rifiuta con 20 un percorso che non è nella lista, l'ultimo della lista, e uno con un conflitto aperto di un worktree che c'è ancora. Fa eccezione un percorso che `wt` non può più sincronizzare (tracciato da Git, o con un repository annidato): esce, e la voce del conflitto resta aperta (decisioni dell'utente del 2026-12-22, ICH-803). | P1 |
| `wt tracked` | Elenca i percorsi configurati per la sincronizzazione, uno per riga, normalizzati e senza quelli sovrapposti. | P1 |
| `wt log [<file>]` | Mostra lo storico delle sincronizzazioni, dei merge e dei conflitti di tutti i worktree, anche da un worktree collegato, dalla voce più vecchia. Una sincronizzazione lascia una voce solo quando porta una novità: un cambio in una replica, una coppia nuova, o un esito diverso dall'ultimo della stessa coppia. Restano le ultime 1000 voci, in `state/history.jsonl`. Ogni voce ha i nomi dei file che la sincronizzazione ha cambiato e dei conflitti che ha chiuso. Uno storico che non si scrive è un avviso e non cambia il codice della sincronizzazione (decisioni dell'utente del 2026-12-22). Con `<file>` mostra le versioni salvate di un file condiviso, o dei file di una cartella, dalla più vecchia: ora, worktree di origine e diff. `wt` salva le versioni dell'hub in `history.git` a ogni sincronizzazione che trova un cambio, prima e dopo il lavoro di Unison, anche senza worktree collegati; `wt sync --dry-run` e `wt status` non salvano. Un salvataggio che fallisce è un avviso. `<file>` è scritto come in `wt diff`; un percorso vuoto, assoluto o con `..` dà 64, un file senza versioni un messaggio e 0 (decisioni dell'utente del 2026-12-22, ICH-809). Legge soltanto, senza lock. | P1 |
| `wt compact [--clear]` | Compatta `history.git` senza perdere versioni e stampa lo spazio prima e dopo; non parte mai da solo. Con `--clear` cancella tutte le versioni; le voci di `wt log`, i backup di Unison e il registro dei conflitti restano. Prende il lock: occupato, 11. Un `history.git` rovinato dà 20 senza cancellare niente; si riparte con `--clear` (decisioni dell'utente del 2026-12-22, ICH-809). | P1 |
| `wt move <source> <destination>` | Sposta un worktree preservando i dati e gestendo il cambio di identità della coppia Unison (sezione 8). | P1 |
| `wt prune` | Rimuove i metadati obsoleti (conflitti chiusi, residui spostati in `state/`), preservando quanto necessario al recovery. Le coppie ritirate non lo aspettano: `wt` le cancella subito (sezione 8). | P1 |
| `wt repair` | Diagnostica e ripara lo stato incoerente con procedure non distruttive. | P1 |
| `wt watch` | Monitora le modifiche e attiva la sincronizzazione automatica (watcher con debounce). | P2 |

### Opzioni di sincronizzazione e risoluzione

| Comando / opzione | Descrizione | Priorità |
|---|---|---|
| `wt sync --dry-run` | Simula la sincronizzazione senza modificare i file condivisi né avanzare la base sincronizzata. Forma provata con Unison 2.54.0 (sezione 14, prove E11 ed E34): `-nocreation`, `-nodeletion` e `-noupdate` su tutte e due le root, senza `merge`, con `UNISON` su una copia dei soli archivi `ar*` della coppia in `.git/unison/tmp/`, cancellata alla fine: gli archivi veri e la loro impronta non cambiano. Una sola passata, anche con `--all`; non registra un worktree nuovo. Esce con 0 quando ci sono solo cambi in attesa, con 10 per un conflitto in attesa, con 20 per un errore (decisione dell'utente del 2026-12-13). La simulazione non chiama l'helper di merge: con `auto_merge_text: true` un file regolare con `contents changed on both sides` è un cambio in attesa `merge`, con 0, che `wt sync` unirà o segnalerà come conflitto (decisione dell'utente del 2026-12-15). | P0 |
| `wt sync --no-merge` | Disabilita il merge automatico: i conflitti di contenuto vengono saltati e segnalati. | P1 |
| `wt sync --path <path>` | Limita la sincronizzazione a una risorsa configurata. | P1 |
| `--json` | Produce output strutturato sui comandi pertinenti (almeno `status`, `sync`, `conflicts` e `resolve`). | P0 |
| `--verbose` | Mostra dettagli operativi aggiuntivi. | P1 |
| `--quiet` | Riduce l'output, mantenendo conflitti ed errori. | P0 |
| `wt conflicts --all` | Elenca i conflitti di tutti i worktree. | P0 |
| `wt resolve <file> --merge` | Tenta nuovamente il three-way merge. Nella v1 lo riprova già un `wt sync` normale. | P1 |
| `wt resolve <file> --manual` | Prepara le versioni necessarie alla risoluzione manuale o semantica: root, worktree, base e candidato (sezione 5). Le scrive come copie di lavoro in `.git/unison/conflicts/<id>/manual/` (`hub`, `worktree`, `base`, `candidate`, con l'estensione del file), senza generare un candidato che la voce non ha, e segna l'istantanea mostrata come analizzata; se le repliche sono cambiate aggiunge prima un'istantanea (decisioni dell'utente del 2026-12-18). | P0 |
| `wt resolve <file> --apply <merged-file>` | Applica il risultato risolto, previa verifica che le versioni di origine non siano cambiate (sezione 5). Scrive il file nelle due repliche con i permessi del file dell'hub, altrimenti del worktree, altrimenti di un file nuovo (decisione dell'utente del 2026-12-18). Un file vuoto scrive un file vuoto, senza il controllo della sintassi. | P0 |
| `wt resolve <file> --root` | Seleziona esplicitamente la versione della root. La versione scartata resta recuperabile nell'area dei conflitti. | P0 |
| `wt resolve <file> --local` | Seleziona esplicitamente la versione del worktree coinvolto. La versione scartata resta recuperabile nell'area dei conflitti. | P0 |
| `wt resolve <file> --abort` | Annulla la procedura di risoluzione senza scartare le modifiche originali. | P1 |
| `--worktree <path>` | Identifica il worktree interessato nei comandi di stato, diff e risoluzione quando il contesto corrente è insufficiente o ambiguo. | P0 |

Le priorità delle opzioni sono una decisione dell'utente del 2026-12-12 (sezione 16).

Comandi interni, fuori dal contratto pubblico: `wt merge-helper` (lo invoca Unison, sezione 5) e `wt hook <evento>` (lo invocano gli hook, sezione 9). `wt help` non li elenca.

Un conflitto è identificato dalla coppia e dal percorso del file. L'identificativo del registro (per esempio `c-123`) compare in `wt conflicts` e nell'output JSON; `wt resolve` riceve il percorso del file e, se lo stesso file è in conflitto in più coppie, l'opzione `--worktree`.

Supportare `--help`, diagnostica leggibile e `--json` quando opportuno. Non intercettare o ridefinire silenziosamente altre operazioni Git. Nessun prompt interattivo durante una sincronizzazione eseguita da hook; anche `wt resolve` non è interattivo: ogni azione è un'opzione esplicita.

### Codici di uscita del wrapper (contratto proposto)

| Codice | Significato |
|---|---|
| 0 | Operazione riuscita; per `sync --all`, convergenza verificata. |
| 10 | Conflitto irrisolto: intervento necessario. |
| 11 | Stato non convergente, modifiche concorrenti o timeout del lock. |
| 20 | Errore di I/O, trasferimento, dipendenza o stato non valido. |
| 64 | Uso CLI non valido. |
| 130 | Comando interrotto dall'utente (Ctrl-C, SIGINT): `wt` stampa `wt: interrupted`. È il valore che una shell mostra per un comando fermato da SIGINT (decisione dell'utente del 2026-12-12). |

Non confondere questi codici con quelli di Unison. Mappa misurata con Unison 2.54.0 (sezione 14):

| Codice Unison | Caso osservato | Riga di output utile |
|---|---|---|
| 0 | Tutto sincronizzato. | `Synchronization complete` |
| 1 | Conflitto senza `merge`: percorso saltato. | `skipped: <path> (contents changed on both sides)` |
| 2 | Conflitto vero con `merge` (helper uscito con stato non-zero), base mancante, oppure errore di trasferimento. | `failed: <path>` e `Failed [<path>]: <motivo>` |
| 3 | Errore fatale, blocco di `confirmbigdel`, interruzione. | `Aborting...` |
| 3 | Merge pubblicato solo nell'hub: il worktree è cambiato, o non si può scrivere (prova E66). | `Error: Internal error: New archives are not identical.` |

Il codice 2 non distingue un conflitto da un errore di I/O. Il wrapper classifica un percorso `failed` come conflitto (codice 10) solo se nella stessa esecuzione l'helper di merge ha registrato un conflitto per quel percorso; negli altri casi restituisce 20. Fa eccezione un file cambiato durante la sincronizzazione: `wt` riconosce le frasi delle prove E66 ed E67, o il record dell'helper, riprova una volta e poi restituisce 11. Vale anche per un merge pubblicato solo nell'hub: `wt` legge ogni percorso saltato o fallito, e i conflitti di quell'esecuzione hanno la loro voce, ma nessuna voce si chiude. Se nella stessa esecuzione è fallito altro, o se un file è stato cancellato, non riprova e restituisce 20: la cancellazione può essere quella di un worktree che Git sta rimuovendo (E52), e un'altra esecuzione la porterebbe nell'hub (decisione dell'utente del 2026-12-23). Conservare il codice originale e la diagnostica; non classificare un errore sconosciuto come successo o conflitto risolto.

## 4. Configurazione Unison

Impostare l'ambiente per ogni sottoprocesso Unison, senza modificare l'ambiente globale dell'utente. `UNISON` punta alla directory della coppia, non alla radice `.git/unison/`:

```sh
STATE_DIR="$(git rev-parse --path-format=absolute --git-common-dir)/unison"
PAIR_DIR="$STATE_DIR/pairs/$PAIR_ID"
```

Non eseguire mai `unison` senza `UNISON`: la directory di default `~/.unison` può contenere gli archivi di altre sincronizzazioni dell'utente.

Preferenze di base, generate dalla allowlist configurata:

```ini
path = CLAUDE.md
path = handoff.md
path = memory
auto = true
batch = true
fastcheck = false
backuplocation = central
backupcurrent = Name *
backup = Name *
maxbackups = 3
```

Passarle sulla riga di comando (forma provata), oppure scriverle in un profilo generato dentro la directory della coppia: Unison cerca i profili in `UNISON`, e in una directory senza profilo crea da solo un `default.prf` vuoto. Le root non stanno nel profilo: le passa il wrapper. Verificare i nomi delle preferenze e il comportamento nella versione installata (`unison -version`, `unison -doc all`, test di integrazione).

`fastcheck = false` è obbligatorio per il requisito «non basandosi solamente sui timestamp»: con il default Unison 2.54.0 non vede una riscrittura sul posto con la stessa dimensione e la data di modifica riportata al valore precedente (sezione 14, prova E8). Sulle risorse del progetto di riferimento il costo passa da 9 a 11 ms per coppia.

Invocazione provata (senza merge esterno):

```sh
UNISON="$PAIR_DIR" UNISONBACKUPDIR="$PAIR_DIR/backup" \
  unison "$MAIN_ROOT" "$WORKTREE_ROOT" -ui text -auto -batch -dumbtty \
  -logfile "$PAIR_DIR/unison.log" -path CLAUDE.md -path handoff.md -path memory -fastcheck false \
  -backuplocation central -backupcurrent 'Name *' -backup 'Name *'
```

- Impostare `UNISONBACKUPDIR` per coppia in modo esplicito, sotto `.git/unison/pairs/<pair-id>/backup/`; prevale su `backupdir`.
- Configurare una retention sufficiente e verificare che la base ancora necessaria non venga eliminata. Se la versione di Unison non permette di garantire la disponibilità dell'antenato corretto, mantenere snapshot immutabili per coppia nello stesso storage centrale o disabilitare il merge automatico per quella coppia. Fatto provato con Unison 2.54.0: Unison sceglie la base per impronta fra le versioni conservate (`maxbackups`, default 2) e, se la base non c'è più, rifiuta il merge con «No archive found» senza toccare le repliche. Con il backup per coppia la base dell'ultima sincronizzazione è sempre l'ultima versione salvata, tranne dopo un merge arrivato solo nell'hub, che aggiunge una versione (prova E66). Un comando ne può fare due, con il suo nuovo tentativo: per questo `maxbackups` vale 3 (decisione dell'utente del 2026-12-23, ICH-808). Dopo tre di fila, quindi in due comandi, il merge è un conflitto senza base.
- Non impostare `prefer`, `force`, `ignorearchives`, `ignorelocks` o modalità che eliminino divergenze automaticamente.
- Mantenere le protezioni di Unison contro cancellazioni anomale (`confirmbigdel`, default `true`); in caso di rifiuto (codice 3, «Aborting...») segnalare l'evento. Questa protezione scatta solo quando un intero percorso di primo livello risulta vuoto in una replica: non sostituisce l'isolamento per generazione (sezione 8). Un percorso di primo livello che è un file singolo (`handoff.md`) risulta «svuotato» anche quando un agente lo cancella: se i percorsi svuotati sono solo file, `wt` ripete l'esecuzione con `-confirmbigdel=false` e la cancellazione si propaga; una cartella svuotata resta bloccata (decisione dell'utente del 2026-12-13, prova E32). Resta bloccata anche una replica che, dopo la cancellazione, non ha più nessun percorso condiviso: un `git clean -fdx` in un worktree cancella tutti i file ignorati insieme (decisione dell'utente del 2026-12-13).
- Un percorso tolto da `paths` e poi rimesso, a mano o con un comando, non cancella file: la prima sincronizzazione dopo il ritorno rimette quelli che mancano da un lato, poi propaga o unisce le modifiche con la base vecchia (decisione dell'utente del 2026-12-22, ICH-803, prova E64). Ogni voce di `state/pairs.json` ha l'elenco `paths` dei percorsi per cui la base della coppia vale: `wt init` e ogni comando che sincronizza lo riducono ai percorsi della configurazione, per tutte le coppie. Per un percorso fuori dall'elenco, nuovo o tornato, `wt` esegue Unison tre volte: sui percorsi dell'elenco, come sempre; sul solo percorso, con archivi vuoti e senza merge; sul percorso, con gli archivi della coppia. Un primo passaggio non riuscito, o una cartella diventata file mentre il percorso non era condiviso (o il contrario), danno 20 per quel solo percorso, che non si sincronizza finché l'utente non sistema i file a mano. La protezione non vale se nessun comando di `wt` ha visto la configurazione senza il percorso, né per una coppia di `wt` 0.2.0 prima della sua prima sincronizzazione con una versione nuova. Prima della prima sincronizzazione di un percorso tornato, `wt status` e `--dry-run` simulano le stesse esecuzioni: mostrano le copie, i cambi, i conflitti e gli errori che `wt sync` troverà.
- Accettare solo percorsi relativi alla root nella allowlist. Rifiutare `.git`, traversal, symlink, file speciali, percorsi che si sovrappongono a codice tracciato, e configurazioni che includano l'intero repository. Rifiutare anche un percorso che contiene la directory di un worktree registrato (per esempio `.claude` quando i worktree sono in `.claude/worktrees/`): in quel caso si elencano le sottodirectory (`.claude/skills`, `.claude/rules`). Rifiutare anche un percorso che sta dentro la directory di un worktree (per esempio `.claude/worktrees/a/memory`): copierebbe i file di quel worktree negli altri (decisione dell'utente del 2026-12-12). Le regole sui link, sui file speciali e sui percorsi tracciati valgono in ogni replica di una sincronizzazione, non solo nell'hub: il branch di un worktree può tracciare un percorso che l'hub non traccia. Un repository Git annidato in un percorso condiviso (una voce `.git`, directory o file, nell'hub o in un worktree) ferma `wt sync` con 20 prima di ogni scrittura (decisione dell'utente del 2026-12-13).
- Verificare `git ls-files` in ogni worktree: una risorsa non tracciata nella root potrebbe esserlo in un altro branch. In tal caso fermarsi prima di scrivere.
- Usare esclusioni locali in `$GIT_COMMON_DIR/info/exclude` senza alterare `.gitignore` tracciati; non rimuovere file dall'index automaticamente. Non sovrascrivere esclusioni esistenti. Le righe di `wt` stanno in un blocco fra `# BEGIN wt-sync: lines rewritten by wt init` e `# END wt-sync`: `wt init` lo porta ai pattern dei percorsi di `paths`, toglie le righe dei percorsi usciti da `config.yml` e non tocca le righe fuori dal blocco, nemmeno se sono uguali a quella di un percorso condiviso. Fa eccezione la prima esecuzione su un file senza blocco: le righe uguali ai pattern dei percorsi attuali o della lista di default, scritte da una versione precedente di `wt`, entrano nel blocco (decisioni dell'utente del 2026-12-20, ICH-703). Un pattern nuovo va in fondo al blocco, un pattern già presente fuori dal blocco non ci entra, e il blocco resta anche vuoto. Limite accettato: un file a cui l'utente ha tolto tutti e due i confini vale come un file mai adottato, e il `wt init` dopo rifà l'adozione, quindi toglie anche una riga dell'utente uguale a un pattern di default che non è in `paths` (decisione dell'utente del 2026-12-20). Confini illeggibili (BEGIN senza END, END senza BEGIN, due blocchi) fermano `wt init` con 20 prima di ogni scrittura. `wt doctor` fallisce quando `wt init` scriverebbe il file. Per le righe tolte dal blocco `wt init` nomina solo i percorsi che Git non ignora più, chiesti a `git check-ignore` dopo la scrittura (prova E56): un'altra riga equivalente, un `.gitignore` o `core.excludesFile` possono ancora nasconderli. Un percorso tolto torna visibile a Git: le sue copie compaiono in `git status`, e `git worktree remove` rifiuta un worktree che le contiene (prova E40). `wt init` scrive il file con un temporaneo, `fsync` e una rinomina; `wt hooks install --local` aggiunge la sua riga senza lock, e `wt init` rilegge il file prima della rinomina. Il file nuovo tiene il modo e il gruppo del file sostituito, se l'utente ne fa parte, e il proprietario solo se `wt` gira come root; ACL, attributi estesi e hard link non restano (decisione dell'utente del 2026-12-20).

### Esempio di configurazione del wrapper

File `.git/unison/config.yml`:

```yaml
version: 1
paths:
  - CLAUDE.md
  - handoff.md
  - memory
max_passes: 5
lock_timeout_seconds: 30
auto_merge_text: true
```

I valori numerici sono default proposti e configurabili. Caricare il file con il caricamento sicuro di YAML, che accetta solo tipi di base, e rifiutare le chiavi sconosciute. Rifiutare anche una chiave ripetuta e un secondo documento YAML: la lista dei percorsi è una protezione e deve avere una sola lettura (decisione dell'utente del 2026-12-12).

Due percorsi sovrapposti valgono come il solo percorso esterno: `memory` e `memory/sub` diventano `memory`, senza errori, come `memory/` e `./memory` diventano `memory` (decisione dell'utente del 2026-12-12; Unison accetta i due `-path`, prova E19 della sezione 14).

`wt init` crea questo file con la lista di default `CLAUDE.md`, `handoff.md` e `memory`, senza opzioni per scegliere i percorsi (decisione dell'utente del 2026-12-12). Nella v1 la lista si cambia modificando il file a mano, e poi con `wt init`; dalla fase 7 anche con `wt track`, `wt untrack` e `wt config edit`. I tre comandi scrivono nello stesso modo, sotto il lock e dopo tutti i controlli: prima le basi delle coppie, limitate ai percorsi di prima, poi `info/exclude`, per ultimo `config.yml`. Un'interruzione lascia la configurazione di prima con le esclusioni nuove: `wt doctor` lo segnala, e lo stesso comando ripetuto completa (ICH-802, ICH-803).

Lista del progetto di riferimento (notcursesruby), dove i worktree stanno in `.claude/worktrees/`:

```yaml
version: 1
paths:
  - CLAUDE.md
  - handoff.md
  - .mcp.json
  - hindsight.config.json
  - memory
  - .claude/skills
  - .claude/rules
  - .claude/settings.json
  - .claude/settings.local.json
  - notcurses/src
  - notcurses/include
  - bin/gate
  - bin/mutate
  - bin/spec31
  - spec/gate_spec.rb
  - spec/mutate_spec.rb
```

Gli ultimi cinque percorsi sono gli script personali di sviluppo e le loro spec: stanno in cartelle con file tracciati, quindi la lista contiene i singoli file (decisione dell'utente del 2026-12-24).

`notcurses/` è un clone dei sorgenti C che Git ignora: `wt` lo rifiuta intero, per il suo `.git` e per i link in `notcurses/data`, quindi la lista contiene le due sottocartelle dei sorgenti (decisione dell'utente del 2026-12-24).

`.claude/settings.local.json` è nella lista (decisione dell'utente del 2026-12-24): `wt` sincronizza solo i worktree della stessa macchina, e una sessione avviata in un worktree trova così i permessi e gli hook. Limite accettato: due permessi diversi approvati in due checkout prima di una sincronizzazione sono un conflitto. Su una copia dei 33 file della lista senza `.claude/settings.local.json`, i sorgenti C e gli script (712 KB) la prima sincronizzazione di una coppia costa circa 20 ms e una sincronizzazione senza cambi circa 10 ms; il bit di esecuzione degli script viene conservato.

## 5. Rilevamento e risoluzione dei conflitti

Unison confronta ciascuna coppia rispetto al proprio ultimo stato comune. Il conflitto emerge al successivo `wt sync` (manuale o da hook), non appena viene salvato un file.

| Root rispetto alla base | Worktree rispetto alla base | Azione |
|---|---|---|
| Invariata | Invariato | Nessuna. |
| Modificata | Invariato | Propaga root → worktree. |
| Invariata | Modificato | Propaga worktree → root. |
| Modifiche identiche | Modifiche identiche | Aggiorna lo stato senza conflitto. |
| Modifiche differenti | Modifiche differenti | Tenta three-way merge se possibile. |
| Eliminato | Invariato | Propaga cancellazione. |
| Eliminato | Modificato | Conflitto da risolvere esplicitamente. |
| Nuovo file | Nuovo file diverso, stesso percorso | Conflitto add/add; non inventare un antenato. |

### Merge automatico

Configurare Unison per invocare un helper dedicato (il comando interno `wt merge-helper`) per tutti i file, usando la preferenza `merge`. Il merge automatico vale per tutti i file di testo, non solo per i file Markdown (decisione dell'utente del 2026-12-12, sezione 16): è l'helper a decidere se un file è di testo. La preferenza `mergebatch`, che il manuale cita ancora, non esiste in Unison 2.54.0 (`-mergebatch`: «unknown option»; nel profilo: «is not a valid option»). Con `-batch -auto` la sola `merge` avvia l'helper, e il conflitto appare nell'output come `<-M->`. L'helper deve usare una base valida per quella specifica coppia, oppure rifiutare il merge.

Il modello del comando contiene solo `PATH` (decisione dell'utente del 2026-12-15, prova E44). Unison avvia il comando con una shell e sostituisce i segnaposto per sottostringa, uno dopo l'altro, anche dentro i valori già inseriti: con `CURRENT1 CURRENT2 NEW PATH CURRENTARCHOPT` il file `memory/NEWS.md` arriva con percorsi rotti, e un nome come `a NEW;touch x;.md` esegue un comando. Solo `PATH`, l'ultima sostituzione, arriva sempre intatto. Il programma dell'helper arriva dall'ambiente di Unison, che Unison non riscrive: Ruby, `lib/` ed `exe/wt` della copia di `wt` in corsa. Forma usata:

```sh
-merge 'Regex ([^/]*/)*[^/]{1,234} -> "$WT_RUBY" -I "$WT_LIB" "$WT_EXE" merge-helper PATH'
```

L'helper ricava dal percorso i file che Unison crea accanto al file, nella prima root (l'hub): `.unison.merge1-<nome>` (versione dell'hub), `.unison.merge2-<nome>` (versione del worktree), `.unison.mergearch-<nome>` (la base: esiste solo quando Unison ha la base della coppia, e contiene quella che Unison ha scelto) e `.unison.mergenew1-<nome>` (`NEW`, scritto dall'helper). Senza `.unison.mergearch-<nome>` (prima sincronizzazione, unione di `wt attach`, backup cancellati) l'helper registra il conflitto senza base ed esce con stato non-zero. La forma con `CURRENTARCHOPT` della decisione del 2026-12-14 (prova E42) è sostituita. Unison costruisce questi nomi anche quando superano il limite del file system: il prefisso più lungo, `.unison.mergenewarch-`, aggiunge 21 byte, e con `NAME_MAX` 255 un nome di più di 234 byte fallisce prima dell'helper (prova E45). Per questo il pattern della preferenza accetta solo i nomi fino a 234 byte: è un'espressione regolare POSIX sui byte, senza `.`, che non accetterebbe un a capo nel nome. Un nome più lungo cambiato sui due lati non riceve il merge ed è un conflitto normale: codice 10, voce nel registro con le due versioni e senza candidato, anche nella simulazione (decisione dell'utente del 2026-12-15).

Regole dell'helper per il tipo di file:

- **File di testo**: le tre versioni (root, worktree, base) sono UTF-8 valido e non contengono byte nulli. Ogni altro file non riceve il merge: l'helper registra il conflitto ed esce con stato non-zero.
- **Controllo della sintassi**: dopo un merge pulito di un file `.json`, `.yml` o `.yaml`, l'helper controlla il risultato con la libreria standard di Ruby: `JSON.parse`, con le chiavi ripetute rifiutate, e `Psych.parse_stream`, che controlla la sintassi di tutti i documenti YAML senza creare oggetti (decisione dell'utente del 2026-12-15: il caricamento sicuro rifiuta date, simboli e ancore, che sono YAML validi). Se il risultato non è valido, il merge diventa un conflitto: l'helper non pubblica `NEW`, salva il candidato nell'area dei conflitti ed esce con stato non-zero. Gli altri file di testo passano senza controllo. Il controllo vale solo quando base, root e worktree passano tutte e tre: se una delle tre non passa già (un `.json` con commenti, un YAML con segnaposto di template), il file è trattato come gli altri file di testo (decisione dell'utente del 2026-12-14).

Operazione fondamentale:

```sh
git merge-file -p --diff3 "$ROOT_COPY" "$BASE_COPY" "$WT_COPY" > "$TEMP_RESULT"
```

Usare esclusivamente copie temporanee e gestire l'exit status prima di rendere disponibile l'output `NEW` a Unison. `git merge-file` restituisce zero per un merge pulito, un valore positivo per conflitti (o errori a seconda della modalità di invocazione), e un errore non riuscito non deve mai essere interpretato come successo.

- Successo: pubblicare soltanto il risultato completo e validato nell'output previsto da Unison. Lasciare a Unison il trasferimento e l'aggiornamento dell'archivio.
- Conflitto: non pubblicare l'output come merge riuscito; salvare il candidato con marcatori solo nell'area dei conflitti e restituire un codice non-zero all'engine.
- Base mancante, file binario, cambiamento di tipo, delete/modify: niente merge testuale forzato; richiedere risoluzione esplicita.
- Replica cambiata durante il merge: prima di rispondere l'helper rilegge il file nelle due repliche (`WT_HUB`, `WT_WORKTREE`). Se uno non è più quello che ha unito, lascia un record `changed` o `deleted` ed esce con stato non-zero: Unison pubblicherebbe il merge nell'hub prima di accorgersi del cambio nel worktree (prova E66). Vale anche per un merge in conflitto, che era fra versioni superate (decisione dell'utente del 2026-12-23, ICH-808). Limite accettato: negli ultimi millesimi di secondo, dopo la rilettura, il merge può ancora arrivare solo nell'hub; `wt` riprova, ma una riga tolta in quell'istante torna.
- Evitare modifiche dirette alle repliche dal merge helper. Non usare `--ours`, `--theirs` o `--union` come policy di default.

Comportamento osservato con Unison 2.54.0: quando l'helper esce con stato non-zero senza scrivere `NEW`, Unison riporta `Failed [<path>]: Merge program didn't change either temp file`, lascia intatte le repliche, non lascia file temporanei ed esce con 2. Se l'helper scrive `NEW` ed esce con stato non-zero, o muore a metà della scrittura, Unison riporta `One output detected but merge command returned nonzero exit status` e non pubblica niente (prova E44). Durante il merge Unison crea i file temporanei dentro la replica, accanto al file (`.unison.merge1-<nome>`, `.unison.merge2-<nome>`, `.unison.mergearch-<nome>`, `.unison.mergenew1-<nome>`): per l'interruzione vedi la sezione 7. Nei marcatori del candidato i lati si chiamano `hub`, `base` e `worktree` (`git merge-file -L`). `git merge-file` dà conflitto anche quando i due lati cambiano righe adiacenti o aggiungono una riga nello stesso punto (per esempio in coda alla stessa lista): è il comportamento atteso, non un errore dell'helper.

**Verifica obbligatoria:** simulare almeno tre worktree con basi diverse e controllare che il merge usi esattamente il corretto antenato, anche dopo più aggiornamenti dell'hub. Non abilitare il merge automatico in produzione prima di questo test. Prova preliminare del 2026-12-12: superata con tre worktree, backup per coppia e l'helper descritto sopra (sezione 14, prova E4). La suite la ripete (T10).

### Conflitti persistenti

Per ciascun conflitto registrare ID, coppia, percorso relativo, tipo, data, hash dei contenuti, stato e snapshot di root/worktree/base ove disponibile. Distinguere assenza di un file da file vuoto. Esempio:

```text
.git/unison/conflicts/<id>/
├── metadata.json
├── root.txt
├── worktree.txt
├── base.txt          # se disponibile
└── candidate.txt     # se generato
```

La CLI deve mostrare il problema immediatamente, con un riferimento utilizzabile dall'agente:

```text
[OK] feature-a: synchronization complete
[CONFLICT] feature-b: memory/architecture.md
  id: c-123
  action: wt resolve memory/architecture.md --worktree feature-b --manual
[PARTIAL] other non-conflicting paths synchronized
```

Non assumere che Unison fornisca JSON strutturato. Metodo verificato con Unison 2.54.0: dopo la riga finale `Synchronization complete` o `Synchronization incomplete`, i percorsi saltati compaiono come `skipped: <path> (<motivo>)` e quelli falliti come `failed: <path>`; il motivo del fallimento è nella riga `Failed [<path>]: ...`. La fonte principale dei conflitti di contenuto resta l'helper di merge: ha in mano le tre versioni e le registra nell'area dei conflitti. Il formato dell'output può cambiare con la versione: `wt doctor` lo controlla con una coppia di prova. Se un percorso non è identificabile, riportare il problema come stato indeterminato, senza sbloccare la rimozione.

### Risoluzione da parte dell'agente

`wt resolve <file> --manual` deve rendere accessibili le tre versioni e un candidato, non richiedere automaticamente una chiamata AI. L'agente analizza il significato delle modifiche, conserva entrambe le informazioni valide e prepara un file risolto in area temporanea, poi lo applica con `wt resolve <file> --apply <merged-file>`. In caso di istruzioni semanticamente incompatibili, chiede all'utente quale comportamento adottare.

Le altre azioni di `wt resolve` seguono le stesse regole: `--root` e `--local` scelgono una versione intera e conservano quella scartata nell'area dei conflitti; `--merge` riprova l'helper a tre vie e `--abort` lascia le repliche come sono (tutte e due P1). Tutte passano dai controlli qui sotto.

Prima di applicare la soluzione:

1. Acquisire il lock globale e controllare che gli hash delle repliche corrispondano al conflitto registrato: all'ultima istantanea della voce, e che quell'istantanea sia quella che `wt resolve --manual` ha mostrato. Un `wt sync` aggiunge un'istantanea quando una replica cambia, quindi una soluzione preparata prima va analizzata di nuovo (decisione dell'utente del 2026-12-18).
2. Se una replica è cambiata, non applicare una soluzione obsoleta; aggiornare il conflitto e ripetere l'analisi.
3. Verificare il candidato (nessun marcatore di conflitto che non fosse già nella versione dell'hub o del worktree, anche se viene dalla base; sintassi valida per `.json`, `.yml` e `.yaml` quando tutte le versioni presenti sono valide e il file non è vuoto, come nel merge automatico, che la controlla quando base e lati sono validi; ICH-782). Per una cancellazione usare un'azione esplicita, distinta da un file vuoto.
4. Conservare backup recuperabili e applicare la risoluzione alle due repliche con scritture sicure; prevedere recupero se il processo si interrompe tra le scritture. Il journal della voce resta finché le due scritture non sono fatte: fino ad allora ogni sincronizzazione del repository esce con 20, perché un merge di un'altra coppia porterebbe l'hub in un terzo stato (decisione dell'utente del 2026-12-18). Il file temporaneo di una scrittura si chiama `.unison.wt-<hex>.unison.tmp`, un nome che Unison non propaga (prove E32 ed E47).
5. Eseguire Unison per aggiornare lo stato della coppia, poi sincronizzare tutte le altre coppie. Chiudere il conflitto solo quando la relativa coppia è effettivamente riconciliata; segnalare eventuali nuovi conflitti.

Non modificare manualmente gli archivi binari di Unison. Un merge testuale pulito non garantisce la coerenza semantica di un documento Markdown: questa resta responsabilità degli agenti.

## 6. Sincronizzazione multi-worktree e convergenza

Una singola passata può non bastare: B può aggiornare la root dopo che A è già stato sincronizzato. Per `wt sync --all` adottare il seguente algoritmo:

```text
acquisisci lock globale
individua main root e worktree gestiti
cancella le coppie dei worktree che Git non elenca più (sezione 8)
registra i worktree non registrati senza file divergenti; segnala gli altri (sezione 8)
verifica allowlist, stato e dipendenze
per un numero limitato di passate:
    sincronizza serialmente ciascuna coppia root/worktree
    raccogli errori e conflitti, preservando gli originali
    se errore fatale o conflitto irrisolto:
        restituisci stato non convergente/conflitto
    confronta manifest di contenuto e presenza dei percorsi condivisi
    se tutti coincidono e non sono cambiate le repliche durante il controllo:
        restituisci successo
restituisci non convergente
rilascia lock
```

In presenza di conflitto fermare ulteriori passate globali; i trasferimenti non conflittuali già eseguiti restano validi. Non promettere una transazione globale o rollback automatico. Gli altri worktree potrebbero ancora avere versioni differenti e questo va dichiarato.

Confrontare contenuto, tipo e presenza dei file, non soltanto timestamp. Una sincronizzazione della singola coppia non garantisce che tutte le altre siano aggiornate. Per il protocollo agenti usare prevalentemente `wt sync --all`.

## 7. Concorrenza, sicurezza e recovery

- Usare un lock interprocesso comune per tutte le operazioni mutanti (`flock` tramite la libreria standard di Ruby, su Linux e macOS). Un lock per singolo worktree non è sufficiente.
- Evitare lock ricorsivi: le funzioni interne assumono il lock già acquisito. Gestire timeout, segnali, terminazioni e processi figli.
- Il lock coordina le esecuzioni del wrapper, non gli editor o gli agenti che scrivono direttamente. Non promettere assenza assoluta di race condition con scrittori non cooperativi.
- Un `git worktree remove` diretto è uno di questi scrittori: cancella la cartella nell'ordine di `readdir`, e un `wt sync --all` di un'altra sessione che trova il file `.git` ancora presente propaga all'hub, con 0, i file che Git ha già cancellato (sezione 14, prova E52). Sul disco la corsa è identica a una cancellazione voluta seguita dalla rimozione, quindi `wt` non la impedisce; ne limita il danno (ICH-738; decisione dell'utente del 2026-12-19). Prima di ogni esecuzione di Unison, anche nella seconda passata e nel nuovo tentativo senza `confirmbigdel`, `wt` ricontrolla il file `.git` e il marcatore del worktree: senza, la coppia esce con 20 e Unison non parte. Dopo ogni esecuzione che cancella file nell'hub, `wt` li annota in `pairs/<pair-id>/hub-deletions.json`; un'esecuzione senza cancellazioni non riscrive l'annotazione. Quando cancella una coppia orfana, ritirata da una registrazione nuova o senza voce (sezione 8, punti 6 e 7), ma non dopo `wt remove`, `wt` sposta in `state/kept/<pair-id>/` le copie del backup dei file annotati che l'hub non ha più, e lo scrive con una riga `[KEPT]` e con il campo `kept` del JSON; il codice di uscita non cambia. Un'annotazione che `wt` non può scrivere o leggere, o una copia che non si sposta, è un errore 20, e la coppia resta. Le copie restano fino a `wt prune` (P1) o alla cancellazione a mano.
- Effettuare verifiche di stabilità e hash prima/dopo operazioni critiche; usare sostituzioni atomiche per singolo file dove il wrapper scrive, e mantenere backup/journal recuperabili per aggiornamenti multipli. Segnalare variazioni concorrenti; non dichiarare convergenza su dati instabili.
- Una replica che cambia durante la sincronizzazione (ICH-808; decisioni dell'utente del 2026-12-23): una seconda esecuzione nello stesso comando legge la versione nuova; se il file cambia ancora, 11, con la versione di chi scrive intatta nella sua replica. L'archivio e la base restano validi e la coppia non va in recovery. Casi peggiori accettati: un file salvato a metà può essere unito così; una scrittura in un file aperto prima che Unison lo sostituisca si perde (prova E66); un percorso appena tornato condiviso che cambia durante la sua prima sincronizzazione dà 20.
- I temporanei `.unison.<nome>.<hash>.unison.tmp` di un trasferimento non finito sono residui come quelli di un merge interrotto: prima di ogni esecuzione `wt` li sposta in `state/merge-leftovers/`, file o cartelle, dentro i percorsi condivisi e accanto a loro se Git non li traccia. Riconosce solo quelli con l'`<hash>` di un archivio delle sue coppie: un Unison dell'utente può lavorare sulla stessa cartella (prova E67; decisione dell'utente del 2026-12-23).
- Le modifiche ai file condivisi dovrebbero avvenire in brevi finestre: sincronizzare prima, rileggere, modificare, sincronizzare dopo. Per una garanzia più forte servirebbe un protocollo di scrittura cooperativo sotto lock, rinviato alla v2.
- Conservare lo stato centralizzato con permessi restrittivi e non includere il contenuto dei file nei log ordinari. Le versioni dei file condivisi stanno in `history.git`, con modo 0700: `wt` le scrive solo sotto il lock, dopo i controlli della allowlist, e un'interruzione in qualunque punto lascia l'ultima versione com'era (prove E62 ed E63).
- Se gli archivi spariscono, cambiano identità o risultano corrotti, non ripartire automaticamente come se fosse la prima sincronizzazione. Segnalare recovery necessario. Non eliminare lock o archivi a intuito. Nella v1 l'uscita dal recovery è il comando esplicito `wt attach <path>`: registra una generazione nuova ed esegue l'unione, senza cancellare niente; un file cancellato dopo l'ultima sincronizzazione può tornare, e un file cambiato da un solo lato diventa un conflitto, perché senza la base l'unione non distingue i due casi (prova E30; decisione dell'utente del 2026-12-13, «unione pura»). `wt sync`, `wt sync --all` e `wt status` restano fermi con 20, e nessun innesco automatico esce dal recovery (decisione dell'utente del 2026-12-13). È in recovery anche un worktree che ha un marcatore `wt-pair-id` ma nessuna coppia registrata sul suo percorso con quell'id: un worktree spostato (`git worktree move`, hub spostato con il worktree dentro, cartella superiore sostituita da un link), anche con una generazione sana, perché Unison non ritrova gli archivi per la root nuova (prova E51); un registro `state/pairs.json` perso; un marcatore che non è quello scritto da `wt`. La registrazione automatica (sezione 8) non vale per questi worktree (ICH-732; decisioni dell'utente del 2026-12-19).
- Non adottare automaticamente worktree preesistenti con dati divergenti: se non esiste una base nota, la prima riconciliazione richiede il comando esplicito `wt attach <path>`. Un worktree senza file divergenti entra invece da solo. La regola è nella sezione 8, «Worktree non registrato».
- Interruzione di Unison durante un merge (per esempio il timeout di un hook o `kill -9`): gli originali restano intatti e non restano file di lock, ma nella prima replica restano i file temporanei `.unison.merge*`, e la sincronizzazione successiva li propaga all'altra replica come file normali (sezione 14, prova E7). Prima di ogni sincronizzazione, sotto lock, il wrapper cerca questi residui nei percorsi della allowlist di tutte e due le repliche e li sposta in `.git/unison/state/`, senza cancellarli. Per un percorso condiviso che è un file i residui stanno nella sua cartella, fuori dal percorso (prova E44): il wrapper sposta anche i nomi esatti `.unison.merge{1,2,arch,new1,new2,newarch}-<nome>`, se Git non li traccia (decisione dell'utente del 2026-12-15). I residui dell'hub si spostano dopo i rifiuti e prima del controllo D14; quelli delle due repliche di una coppia prima di ogni sua esecuzione di Unison. Un residuo che non si sposta ferma quell'esecuzione con 20. `wt status` e `wt sync --dry-run` elencano i residui senza spostarli, anche quelli di un worktree che non sincronizzano: `wt sync` non tocca un worktree che D14 lascia non registrato, quindi la riga dei suoi residui dice che li sposta `wt attach` (decisione dell'utente del 2026-12-15). Un helper sopravvissuto a Unison può ancora scrivere `.unison.mergenew1-<nome>`: ogni comando lo aspetta prima di leggere le repliche (sezione 5). Se l'attesa scade dopo una coppia di `wt sync --all`, nessun'altra coppia del comando esegue: ognuna riporta lo stesso errore come ultimo risultato, e il comando esce con 20. Non usare `ignore` per questi nomi senza una prova: non è verificato che non interferisca con il merge. Non è provata l'interruzione durante il salvataggio degli archivi.

## 8. Ciclo di vita dei worktree

### Creazione

Nella v1 i worktree si creano con `git worktree add`: l'hook `post-checkout` chiama `wt attach`, che esegue i passi 1 e 3–6. Il passo 2 vale solo per `wt add` (P1).

1. Acquisire il lock e verificare che lo stato globale sia coerente.
2. Invocare `git worktree add` con gli argomenti ricevuti.
3. Controllare che le risorse configurate nel nuovo branch siano realmente non tracciate.
4. Inizializzare la nuova coppia: i file assenti vengono copiati dall'hub, eventuali file preesistenti divergenti non devono essere sovrascritti.
5. Eseguire la prima sincronizzazione e verificare identità dei contenuti e creazione della base.
6. Se l'inizializzazione fallisce, restituire errore e mantenere il worktree recuperabile; non cancellare dati automaticamente.

**Riutilizzo di un percorso: requisito, non caso limite.** Ogni registrazione crea un `<pair-id>` nuovo e una directory `pairs/<pair-id>/` nuova, anche quando il percorso del worktree è già stato usato: nessuna generazione vede gli archivi di un'altra. Con l'archivio vecchio, Unison 2.54.0 propaga all'hub come cancellazioni i file che il worktree nuovo non ha ed esce con 0; la passata successiva porta le cancellazioni agli altri worktree. `confirmbigdel` lo ferma solo se un intero percorso di primo livello è vuoto (sezione 14, prove E6a–E6d). Nel progetto di riferimento il riuso è il caso normale: i worktree di review nascono sempre con lo stesso nome (`review+<base-name>`, `-gpt`, `-opus`, `-verify`).

Il registro in `state/` associa il percorso alla generazione attiva. Prima di sincronizzare, il wrapper controlla che il worktree sia l'istanza registrata; se l'istanza è nuova, registra una generazione nuova. L'istanza si riconosce da un file marcatore: alla registrazione `wt` scrive l'id della coppia in `wt-pair-id`, nella directory Git privata del worktree (`git rev-parse --git-dir`, cioè `.git/worktrees/<nome>/`). Il worktree è l'istanza registrata solo se il marcatore esiste e contiene l'id che il registro associa a quel percorso. Prova con Git 2.56.1 (sezione 14, prova E13): il marcatore resta dopo `git worktree move`, `lock`, `repair` e `gc`; Git lo cancella con `git worktree remove` e con `prune`; `git status` non lo mostra. Un'identità ricavata dalla sola directory non basta: dopo la ricreazione la directory ha lo stesso percorso e lo stesso inode, e Ruby 4.0.7 su Linux non legge la data di creazione (`File::Stat#birthtime` non è implementato). Il marcatore è l'unico file che `wt` scrive fuori da `.git/unison/`: l'utente ha accettato l'eccezione il 2026-12-12 (sezione 1). T20 prova questo meccanismo. Senza archivio, la prima sincronizzazione di una generazione è una unione: i file presenti da un solo lato vengono copiati, i file diversi diventano conflitti, niente viene cancellato.

### Worktree creato direttamente da Git

Nel progetto di riferimento i comandi del workflow creano i worktree con `git worktree add` dal tool Bash, anche quelli di review, e nessuna sessione entra nei worktree di review. L'hook Git `post-checkout` (sezione 9) chiama `wt attach` nel worktree nuovo: `wt attach` registra una generazione nuova ed esegue i passi 3–6 di «Creazione». Vale la regola di unione della prima sincronizzazione: `wt attach` non sovrascrive file già presenti e divergenti.

### Worktree non registrato

Un worktree che Git elenca può non avere una coppia: `wt init` è arrivato dopo la sua creazione, l'hook `post-checkout` non è partito (per esempio con `--no-checkout`), oppure lo ha creato Claude Code (sezione 9). Regola di `wt sync --all` (decisione dell'utente del 2026-12-12, sezione 16):

- **Registrazione automatica**: se ogni file condiviso presente nel worktree esiste anche nell'hub con lo stesso contenuto e gli stessi permessi (decisione dell'utente del 2026-12-13: Unison confronta anche i permessi, prova E32), confrontati con la maschera di Unison `0o1777`: setuid e setgid non contano, sticky conta (prova E50), `wt` registra una generazione nuova e sincronizza. Un worktree senza file condivisi rientra in questo caso: riceve le copie dall'hub. La regola vale solo per un worktree senza marcatore: uno con il marcatore ha già avuto una base, ed è in recovery (sezione 7).
- **Registrazione esplicita**: se il worktree contiene un file condiviso diverso da quello dell'hub, oppure assente nell'hub, `wt` non lo registra e non lo tocca. Lo segnala nell'output di `wt sync` e di `wt status`, con il comando da eseguire: `wt attach <path>`. `wt list` mostra solo lo stato già scritto, senza leggere i file condivisi: per un worktree senza coppia stampa `not registered` e rimanda a `wt status` (decisione dell'utente del 2026-12-13). `wt attach` applica la regola di unione, quindi i file diversi diventano conflitti.

Un worktree segnalato in questo modo non rende fallita la sincronizzazione delle altre coppie: `wt sync --all` le sincronizza, poi esce con 10. Anche `wt sync` in quel worktree esce con 10 (decisione dell'utente del 2026-12-13): i dati sono al sicuro e serve un'azione dell'agente; un codice diverso da 0 fa bloccare all'hook la rimozione del worktree (sezione 9).

### Rimozione

1. Identificare il worktree e verificare che non sia la root. Rifiutare con 20 un worktree che contiene la cartella di un altro worktree elencato da Git: con il worktree interno ignorato, `git worktree remove` lo cancella insieme all'esterno, con i suoi file condivisi non sincronizzati (prova E40; decisione dell'utente del 2026-12-14). Git può elencare il worktree interno a un altro percorso (dopo `git worktree move` dell'esterno), oppure non conoscerlo più (dopo `prune`), e un `.git` con un percorso relativo può non risolversi più (prova E53): per questo `wt` cerca anche dentro la cartella del worktree le voci `.git` che sono un file `gitdir:`, senza seguire i link tranne la voce `.git` stessa. Rifiuta con 20, senza sincronizzare né rimuovere, quando la cartella che contiene il percorso reale di `gitdir:` è `<git common dir>/worktrees`, oppure quando il percorso non porta a una cartella esistente; un `.git` che porta a un altro repository o a un submodule (anche `.git/worktrees/<nome>/modules/`) non blocca. È un marcatore preciso di Git, non una scansione a intuito (sezione 2). Ogni errore di lettura dentro la cartella dà 20. La ricerca gira sotto il lock, una volta, prima della sincronizzazione; subito prima di `git worktree remove` `wt` rilegge solo l'elenco di Git (ICH-790; decisioni dell'utente del 2026-12-19).
2. Sincronizzare e verificare che tutte le modifiche condivise del worktree siano presenti nell'hub.
3. Bloccare la rimozione se ci sono conflitti, trasferimenti incompleti, stato instabile o modifiche Git che impediscono una normale rimozione.
4. Delegare a `git worktree remove` senza aggiungere `--force` automaticamente, con il percorso assoluto del worktree sincronizzato e avviando Git dal main worktree: un argomento relativo Git lo cerca anche per suffisso fra i worktree (prova E40). Git cancella i file ignorati senza avvisi, quindi le copie condivise: per questo la sincronizzazione viene prima. Se Git esce con un errore ma non elenca più il worktree (prova E40), la coppia è ritirata come al punto 5 e il comando esce con 20.
5. Solo dopo successo, ritirare la registrazione della coppia e cancellare subito la sua directory `pairs/<pair-id>/`, con archivi e backup (decisione dell'utente del 2026-12-12, sezione 16): dopo una sincronizzazione riuscita l'hub contiene già tutti i dati. Mai eliminare le directory attive di altre coppie.
6. Coppie orfane: se un worktree registrato non compare più in `git worktree list` (rimozione fatta direttamente con Git), il wrapper cancella la sua coppia alla prima operazione successiva e lo segnala. Le copie salvate dei conflitti aperti di quella coppia restano in `conflicts/`. «Operazione» è un comando che scrive: `wt sync`, `wt sync --all`, `wt attach` e `wt remove`. `wt status` e `wt sync --dry-run` non cancellano: mostrano la coppia con `[MISSING]` (decisione dell'utente del 2026-12-13). Un worktree che Git elenca ancora, anche `prunable` o `locked`, non è orfano: il percorso del registro si confronta con quello che Git stampa e con il suo percorso reale. Non è orfana neanche una coppia il cui id è nel marcatore di un worktree che Git conosce: dopo `git worktree move` il worktree spostato è in recovery (sezione 7) e la sua coppia resta fino a `wt attach` (ICH-732). Gli stessi comandi cancellano le directory di `pairs/` che nessuna voce del registro nomina, tranne quelle il cui id è nel marcatore di un worktree che Git conosce (decisione dell'utente del 2026-12-14). Con un marcatore illeggibile non cancellano né coppie orfane né directory senza voce. La protezione dura finché `wt attach` non riscrive il marcatore: dopo la perdita di `state/pairs.json` ogni worktree con un marcatore resta in recovery fino al suo `wt attach` (decisione dell'utente del 2026-12-19). Prima di cancellare una coppia orfana, o una directory senza voce, `wt` conserva le copie dei file che la sua ultima esecuzione con cancellazioni ha cancellato nell'hub (sezione 7, ICH-738).
7. Coppie ritirate: quando una registrazione nuova sostituisce una generazione (worktree ricreato sullo stesso percorso, recovery con `wt attach`, worktree spostato), il wrapper cancella subito la directory della generazione vecchia, come al punto 5 (decisione dell'utente del 2026-12-13). La generazione sostituita è quella registrata sullo stesso percorso e quella che il marcatore vecchio del worktree nomina. Non cancella la directory di una generazione che il marcatore di un altro worktree elencato da Git nomina: è la base di quel worktree, che aspetta `wt attach` (ICH-732). Anche qui `wt` conserva prima le copie dei file che l'ultima esecuzione con cancellazioni della generazione vecchia ha cancellato nell'hub (sezione 7, ICH-738).

## 9. Integrazione con Claude Code

Il wrapper deve funzionare anche senza Claude Code. Gli hook sono adattatori sottili che invocano `wt`, non implementazioni alternative della sincronizzazione. Non affidarsi soltanto a `CLAUDE.md`: un agente può dimenticare un'istruzione.

| Innesco | Comportamento | Priorità |
|---|---|---|
| Hook Git `post-checkout` | `wt init` lo installa in `$GIT_COMMON_DIR/hooks/`, quindi vale per ogni worktree. Un hook già presente, che non è quello di `wt`, resta com'è: `wt init` non lo cambia, stampa la riga da aggiungere a mano ed esce con 0 (decisione dell'utente del 2026-12-13: una riga in coda romperebbe un hook non `sh` e non partirebbe dopo un `exec`). Con `core.hooksPath` impostato `wt init` non scrive nessun hook: stampa la riga da aggiungere a mano, e `wt doctor` segnala l'hook mancante (decisione dell'utente del 2026-12-13: la cartella può essere tracciata o comune a più repository). `wt init` e `wt doctor` leggono `core.hooksPath` nel worktree da cui partono, come Git (prova E39); un altro worktree con il suo `core.hooksPath` (`git config --worktree`) non si vede da lì, e un `git worktree add` lanciato da quel worktree resta senza coppia fino al primo `wt sync --all` (limite accettato dall'utente il 2026-12-13). Dopo `git worktree add` (con branch o con `--detach`) parte con la directory corrente nel worktree nuovo e il primo argomento uguale allo SHA nullo: in quel caso chiama `wt attach`. Lo SHA nullo arriva anche al primo `git switch` da un branch senza commit in un worktree che esiste già: l'hook chiama `wt attach` solo durante `git worktree add` (prove E37 ed E38). Negli altri casi, per esempio `git switch` nel main worktree, esce subito. Non chiede input e stampa la diagnostica su stderr. Esce sempre con 0, anche quando `wt attach` fallisce: `git worktree add` esce con il codice dell'hook dopo aver già creato il worktree (decisione dell'utente del 2026-12-13, prova E37). Non parte con `--no-checkout`. | P0 |
| `SessionStart` | Eseguire `wt sync --all` e comunicare eventuali conflitti al modello. | P0 |
| `PreToolUse` su `Bash` | Se il comando contiene una chiamata di Git con il sottocomando `worktree remove`, anche con opzioni globali fra `git` e `worktree` (`git -C <dir>`, `git -c <chiave>=<valore>`, `git --git-dir=<dir>`) e anche dentro una catena di comandi (decisione dell'utente del 2026-12-18: il passo di rimozione del workflow di Trinity usa `git -C <root> worktree remove`; un alias o uno script che chiama Git resta non visto): eseguire `wt sync --all` prima che il comando parta. Con esito diverso da 0 l'hook esce con 2: Claude Code non esegue il comando e lo stderr dell'hook arriva al modello. Non serve ricavare il worktree bersaglio dal testo del comando: qualsiasi conflitto o errore, anche di un altro worktree, blocca ogni rimozione. Il riconoscimento è un'espressione regolare permissiva sul testo del comando, e la sync riguarda il repository della sessione: il `cwd` dello stdin dell'hook, altrimenti `CLAUDE_PROJECT_DIR`, altrimenti la directory del processo (decisioni dell'utente del 2026-12-18). Limiti accettati: un testo che cita soltanto il comando avvia la sync, e la blocca se la sync esce diversa da 0; una rimozione in un altro repository (`git -C /altro`, `cd /altro &&`) non è vista; la sync parte prima di tutta la catena, quindi in `echo x >> wt/memory/a.md && git worktree remove wt` la modifica di `echo` si perde; una sync più lunga del timeout dell'hook (600 s di default) lascia partire il comando. Dopo una rimozione riconosciuta ogni errore dell'hook blocca, con il codice 2: un altro codice lascerebbe partire Git (letture approvate dall'utente il 2026-12-18). **Worktree dentro un altro** (ICH-791, decisioni dell'utente del 2026-12-20; prove E53 ed E54): quando la sync esce con 0, l'hook rilegge l'elenco di Git, a lock rilasciato, e cerca in ogni worktree collegato usabile, senza il main, con la stessa ricerca dei file `.git` di `wt remove` (sezione 8, «Rimozione», punto 1); blocca con 2 anche quando Git elenca il main worktree dentro un worktree collegato, che la ricerca non vede. Un worktree interno che Git elenca ma la cui cartella non esiste non blocca: Git non cancella niente. Il messaggio nomina i due worktree e dà l'uscita del caso: per un interno che Git non elenca a quel percorso (lo elenca altrove, oppure non lo elenca affatto, come una voce di `<common dir>/worktrees` senza il file `gitdir`) `git worktree repair <interno>`, `wt attach <interno>` e `wt remove <interno>`; per uno elencato lì `wt remove <interno>`; per un `.git` che non porta a una cartella spostare la cartella; cancellarla solo se l'utente lo chiede; per rimuovere subito un worktree resta `wt remove <path>`, che l'hook non intercetta. Un errore di lettura blocca e chiede di ripetere il comando; l'hook si ferma al primo ritrovamento. Limiti accettati: un worktree interno blocca ogni `git worktree remove` riconosciuto, anche un testo che cita soltanto il comando, finché non si sposta; una catena `git worktree move X outer/x && git worktree remove outer` passa, perché l'hook gira prima della catena; la finestra fra la sync e Git cresce della durata della ricerca, e il timeout dell'hook la comprende; un clone o un worktree di un altro repository in una cartella ignorata non blocca. | P0 |
| `Stop` | Eseguire `wt sync --all` a fine turno. Con un conflitto nuovo l'hook ferma la chiusura del turno una sola volta e passa il conflitto al modello, che prova a risolverlo oppure chiede all'utente. Se lo stesso conflitto è ancora aperto ai turni successivi, l'hook lo ricorda in una riga e non ferma più: il registro in `state/` tiene i conflitti già notificati. Tre letture decise dall'utente il 2026-12-18: una sessione in un worktree secondario ferma il turno solo per i conflitti della sua coppia, una sessione nel main worktree per quelli di tutte le coppie; «una sola volta» vale per ogni sessione di Claude Code (il registro tiene le coppie sessione e conflitto); il promemoria va solo all'utente, perché un testo al modello farebbe continuare il turno. Realizzazione (`wt hook stop`, prova E49): il blocco esce con 2 e lo stderr arriva al modello; il promemoria esce con 0 e una riga JSON `systemMessage`, che l'utente vede e il modello no. Il registro è `state/notified.json`, sotto il lock; l'hook esce con 2 solo dopo averlo scritto, e ogni altra uscita, anche un errore, dà 0. Quattro scelte dell'utente del 2026-12-19: il worktree della sessione si ricava come per `PreToolUse` (il `cwd` dello stdin, che segue `cd` ed `EnterWorktree`); con `wt sync --all` uscito con 20 una riga all'utente che rimanda a `wt status`, con 11 e 130 niente, mai un blocco per un errore, mentre i conflitti con id del report fermano il turno con qualunque codice; le voci di una coppia senza worktree (`[MISSING]`) non si notificano; un worktree senza coppia con file propri (D14) ferma il turno una volta per sessione, con `wt attach`. Pulizia: si toglie la voce di un conflitto non più aperto o `[MISSING]`, e quella di un worktree che ha una coppia già sincronizzata, con la regola di `wt sync`, o che Git non elenca più; nessuna scadenza. Senza `session_id` l'hook non ferma mai. | P0 |
| `PreToolUse` su `Edit` e `Write` | Per operazioni note di modifica dei percorsi condivisi, verificare lo stato e impedire la scrittura se irrisolto; non assumere di poter intercettare ogni scrittura effettuata via shell. | P1 |
| `PostToolUse` | Dopo modifiche note ai file condivisi, eseguire sincronizzazione e comunicare l'esito. | P1 |
| `SessionEnd` | Ultimo tentativo best-effort con timeout; non usarlo come unica garanzia di persistenza. | P1 |
| Launcher | Esegue `wt sync --all` prima di avviare Claude Code, per sincronizzare prima del caricamento delle istruzioni. | P1 |

La scelta dei quattro inneschi della v1, la regola di blocco della rimozione e il comportamento di `Stop` sono decisioni dell'utente del 2026-12-12 (sezione 16).

**Installazione.** I tre hook di Claude Code della v1 (`SessionStart`, `PreToolUse` su `Bash`, `Stop`) chiamano un solo comando interno, `wt hook <evento>`: legge il JSON dell'hook dallo standard input, esegue l'azione e traduce l'esito di `wt` nel codice di uscita dell'hook. In un repository senza `wt init` esce subito con 0. Li installa `wt hooks install`:

- senza opzioni scrive in `~/.claude/settings.json`, oppure in `$CLAUDE_CONFIG_DIR/settings.json` quando la variabile è impostata, perché Claude Code legge lì le impostazioni utente (decisione dell'utente del 2026-12-18); gli hook valgono per ogni progetto e per ogni worktree;
- con `--local` scrive in `.claude/settings.local.json` del main worktree, quindi valgono per quel solo progetto. Limite noto: una sessione avviata dentro un worktree non legge quel file.

Il comando conserva gli hook che esistono già e non crea duplicati se viene ripetuto. Nella v1 non esiste un comando che toglie gli hook: si tolgono a mano. `wt doctor` segnala se gli hook mancano. L'hook Git `post-checkout` lo installa invece `wt init`.

**Eventi da non usare come inneschi** (provato con Claude Code 2.1.346 e Git 2.56.1, sezione 14):

- `WorktreeCreate` e `WorktreeRemove` non partono quando il worktree è creato o rimosso con `git worktree add` e `git worktree remove` dal tool Bash, né con `EnterWorktree` su un percorso esistente.
- `WorktreeCreate` parte solo quando è Claude Code a creare il worktree (`--worktree`, `EnterWorktree` con un nome, subagente con `isolation: "worktree"`). Sostituisce la creazione nativa e lascia sul disco i worktree dei subagenti, che senza hook spariscono a fine lavoro: le coppie si accumulerebbero.
- `WorktreeRemove` è partito in un solo caso: `ExitWorktree` con `action: remove` e `discard_changes: true`, su un worktree nato dall'hook `WorktreeCreate`.
- `CwdChanged` parte per un `cd` del tool Bash, non per l'ingresso in un worktree.

Limite noto della v1: nei worktree creati da Claude Code l'hook `post-checkout` non parte. Il worktree resta senza coppia fino al primo `wt sync --all` (per esempio dall'hook `Stop`), che lo registra da solo se non contiene file divergenti (sezione 8, «Worktree non registrato»). Fino a quel momento il worktree non ha le risorse condivise. Un file `.worktreeinclude` non tracciato vi copia le risorse in sola andata, già alla creazione.

Gli eventi e i formati JSON dipendono dalla versione di Claude Code. Leggere la documentazione della versione installata: `Stop` è fine risposta/turno, non fine sessione; i codici di uscita degli hook non coincidono con quelli di `wt`. Mappare esplicitamente gli esiti e testare ciò che viene effettivamente mostrato all'agente. Gli hook di lifecycle possono sostituire il comportamento nativo, non sono necessariamente notifiche post-evento.

Gli hook devono stare in una configurazione disponibile prima della creazione dei worktree: per questo il default di `wt hooks install` è la configurazione utente. Non dipendere esclusivamente da un file non tracciato che non è ancora stato copiato. Gli hook chiamano `wt` con il solo nome, dal `PATH` (decisione dell'utente del 2026-12-12, D23 nella sezione 16): `wt` è installato con `gem install` nel Ruby attivo, e `wt init` e `wt hooks install` non scrivono percorsi assoluti né riferimenti a un gestore di versioni. Se `wt` non è nel `PATH`, l'hook Git `post-checkout` stampa su stderr una diagnostica chiara, che rimanda alla cartella sorgente di `wt` e al suo README; né l'hook né `wt doctor` suggeriscono `gem install wt-sync`, perché la gem non è pubblicata (decisione dell'utente del 2026-12-21, ICH-782). Il percorso assoluto dell'helper di merge (sezione 5) non è persistente: `wt` lo ricava dal proprio eseguibile a ogni sincronizzazione. Fatti provati: gli hook della sessione valgono anche nei subagenti, e `CLAUDE_PROJECT_DIR` resta la directory di avvio della sessione. Una rimozione fatta a mano fuori da Claude Code (`git worktree remove` in un terminale) non passa da nessun hook, e Git cancella senza avvisi le copie ignorate anche se modificate: lì si usa `wt remove` (limite noto).

### Sezione da aggiungere a `CLAUDE.md`

Integrare senza sostituire le istruzioni già esistenti:

Testo approvato dall'utente il 2026-12-21 (ICH-782): sostituisce quello della revisione 4, che non diceva che `--apply`, `--root` e `--local` richiedono prima `--manual`, né che un 10 può venire da un altro worktree; lo stesso testo è nel README.

```markdown
## Shared Context and Worktree Protocol

This repository uses `wt` to keep shared, untracked agent context in sync between
the main worktree and every linked worktree.

Shared resources: `CLAUDE.md`, `handoff.md` and `memory/` (the authoritative list
is `paths` in `config.yml`, in the `unison` directory of the Git common directory).

- Create worktrees with `git worktree add`: the Git `post-checkout` hook normally
  registers them. If `git worktree add` prints a `wt: post-checkout:` line, run
  `wt status`. A worktree created by Claude Code (`--worktree`,
  `isolation: "worktree"`) is registered by the first `wt sync --all`; if it already
  holds shared files of its own (missing from, or different from, the main
  worktree), run `wt attach <path>`.
- When the hooks of Claude Code are installed (`wt doctor` checks them), they run
  `wt sync --all` when a session starts and at the end of every turn, and they
  guard `git worktree remove` run through the Bash tool: the removal is blocked
  when the synchronization does not exit with 0 or when a worktree lives inside
  another one. Without the hooks, run `wt sync --all` at task start and before
  completing a task. In a plain terminal, remove a worktree with `wt remove`.
  Never remove a worktree with `rm -rf` or `git worktree prune`.
- Before modifying shared context, run `wt sync --all` and re-read the file. After
  modifying it, run `wt sync --all` again.
- Check the exit status: 0 success, 10 conflict or worktree to attach, 11 retry
  later (lock timeout or concurrent changes), 20 error. Never treat a partial sync
  as successful.
- On exit 10, follow the `action:` line under each entry. `wt conflicts` lists the
  conflicts of the current worktree, `wt conflicts --all` those of every worktree.
  In a linked worktree, resolve only the conflicts of that worktree and ask the
  user about the others; in the main worktree, add `--worktree <path>`.
- To resolve a conflict, run `wt resolve <file> --manual` first: it writes working
  copies of the versions it has (hub, worktree, base, candidate) and prints their
  paths. Write the merged result to a new file and run
  `wt resolve <file> --apply <merged-file>`. `--apply`, `--root` and `--local`
  write nothing until `--manual` has shown the current versions. A `[RESOLVED]`
  line means the conflict is closed, whatever the exit code (another conflict may
  still be open); if wt wrote nothing because a replica changed, run `wt sync`,
  then `--manual` again.
- Preserve valid changes from every agent. Ask the user when instructions
  conflict semantically or the intended resolution is unclear.
- Use `--root` or `--local` only when the user asks for it, or when the discarded
  version contains nothing to preserve. Do not use force or prefer-newer to bypass
  conflicts.
- When the Stop hook stops a turn for a conflict, resolve it or ask the user; it
  stops each session only once per conflict.
- Never delete or edit the state of wt (archives, pairs, registry, conflict
  entries) by hand; only the working copies of `--manual` are yours to read and
  edit. Leave `config.yml` to the user: run `wt track`, `wt untrack` or
  `wt config edit` only when the user asks for it.
- Never commit the shared resources to the main Git repository.
- A synchronization updates files on disk, not context already loaded into an AI
  session. Re-read shared instructions and memory when needed.
```

## 10. Implementazione: struttura della gem e roadmap

### Struttura delle directory del progetto Ruby

```text
wt/
├── bin/
│   └── ptest                  # Suite in processi paralleli (sviluppo, fuori dalla gem)
├── exe/
│   └── wt                     # Entry point della CLI
├── lib/
│   ├── wt.rb                  # Caricamento dei componenti
│   └── wt/
│       ├── version.rb         # Versione della gem
│       ├── cli.rb             # Parsing, dispatch e codice di uscita
│       ├── runner.rb          # Adapter dei processi esterni, senza shell
│       ├── repository.rb      # Root, directory Git comune ed elenco dei worktree
│       ├── allowlist.rb       # Regole sui percorsi condivisi
│       ├── excludes.rb        # Righe di info/exclude
│       ├── dependencies.rb    # Versioni di Git e di Unison
│       ├── init.rb            # wt init
│       ├── doctor.rb          # wt doctor
│       ├── worktree.rb        # Gestione dei worktree Git
│       ├── unison.rb          # Adapter Unison
│       ├── sync.rb            # Orchestrazione e convergenza
│       ├── merge.rb           # Three-way merge
│       ├── conflict.rb        # Rilevamento e risoluzione conflitti
│       ├── lock.rb            # Lock interprocesso
│       ├── config.rb          # Configurazione YAML
│       ├── output.rb          # Output testuale e JSON
│       └── errors.rb          # Errori e codici di uscita
├── test/
│   ├── test_helper.rb
│   ├── unit/
│   ├── integration/           # Test di accettazione T01–T38 (sezione 11)
│   ├── tools/                 # Test degli script di sviluppo (bin/ptest)
│   ├── support/               # Repository Git temporanei, avvio di exe/wt, coverage e tempi dei test
│   └── fixtures/
├── README.md
├── Gemfile
├── wt-sync.gemspec
└── .gitignore
```

La struttura è modulare, senza framework CLI esterni. I moduli P1/P2 possono essere aggiunti quando diventano necessari; evitare file e classi vuoti creati in anticipo.

La gem si chiama `wt-sync`, ma il codice resta in `lib/wt.rb` e `lib/wt/`, con il modulo `Wt`: `lib/wt/sync.rb` è il modulo di orchestrazione, non il punto d'ingresso della gem. Il gemspec non dichiara una licenza finché la gem non è pubblica.

Tre parti della specifica non hanno ancora un posto nell'albero: l'helper di merge che Unison invoca (sezione 5), gli adattatori degli hook (sezione 9) e il registro delle generazioni delle coppie (sezione 8). Aggiungerle nella fase in cui servono, come moduli di `lib/wt/`. L'helper e gli adattatori sono comandi interni di `wt` (`wt merge-helper`, `wt hook <evento>`): la gem installa un solo eseguibile, `exe/wt`.

Versione di Ruby: 4.0.7 di mise. Fissarla nel progetto con mise ed eseguire ogni comando Ruby attraverso mise. Fatti controllati su Ruby 4.0.7 (RubyGems 4.0.20):

| Libreria | In Ruby 4.0.7 | Conseguenza |
|---|---|---|
| `optparse`, `yaml` (con `psych`), `json`, `open3`, `fileutils`, `digest`, `tempfile`, `shellwords`, `time` | Default gem | Nessuna dipendenza runtime nel gemspec. |
| `minitest` | Non è una default gem: è installata come gem normale | Dichiararla nel `Gemfile` come dipendenza di sviluppo. |
| `rubocop`, `rubocop-performance`, `rubocop-thread_safety`, `standard`, `simplecov` | Non sono default gem | Dipendenze di sviluppo nel `Gemfile`, come `minitest`: lint e coverage, come in notcursesruby (decisione del 2026-12-13). |
| `logger` | Non è una default gem | Se serve, dichiararla nel gemspec; altrimenti non usarla. |

Prima di usare una libreria che non è in questa tabella, controllare allo stesso modo se è una default gem.

### Roadmap

| Fase | Priorità | Attività e comandi | Sezioni e test della specifica | Criterio di completamento |
|---|---|---|---|---|
| 1 — Fondazioni | P0 | Inizializzazione della gem, entry point, `OptionParser`, output, errori, test; `wt help`, `wt version`. | Sezione 3 (codici di uscita). | La CLI è installabile localmente, interpreta gli argomenti e restituisce errori coerenti. |
| 2 — Repository e configurazione | P0 | Individuazione della root e della directory Git comune, configurazione YAML, adapter dei processi esterni, lock, esclusioni Git locali; `wt init`, `wt doctor`. | Sezioni 2, 4 (allowlist) e 7 (lock); T01, T18, T30. | Da qualsiasi worktree si individua lo stesso stato condiviso e si verificano le dipendenze. |
| 3 — Motore di sincronizzazione | P0 | Adapter Unison, stato per generazione della coppia con il file marcatore, registrazione automatica dei worktree senza file divergenti, sincronizzazione a coppie, inizializzazione sicura, convergenza; `wt sync`, `wt sync --all`, `wt sync --dry-run`, `wt status`. In questa fase senza merge automatico. | Sezioni 4, 6, 7 e 8 («Worktree non registrato»); T03–T06, T11–T13, T17, T19, T22, T24, T29, T34, T38; T08 e T09 per il solo rilevamento. | Aggiunte, modifiche e rimozioni non conflittuali si propagano; più worktree convergono senza perdita di dati. |
| 4 — Gestione dei worktree | P0 | `wt attach`, `wt list`, `wt remove`, adattatore Git `post-checkout`, cancellazione delle coppie ritirate e orfane, integrazione con il motore e il lock. | Sezione 8; T02, T15, T16, T20, T27, T35. | I worktree creati con `git worktree add` ricevono le risorse condivise; la rimozione non avviene se la sincronizzazione non è sicura. |
| 5 — Conflitti | P0 | `wt conflicts`, `wt resolve` (`--manual`, `--apply`, `--root`, `--local`), helper di merge a tre vie per tutti i file di testo, controllo della sintassi di JSON e YAML, registro dei conflitti, verifiche prima dell'applicazione, recovery e output JSON. | Sezione 5; T07–T10, T14, T21, T25, T26, T31, T32, T33. | Merge compatibili automatici; conflitti incompatibili segnalati e risolvibili senza propagare marcatori o perdere versioni. |
| 6 — Consolidamento MVP | P0 | Test d'integrazione con Git e Unison reali, concorrenza, recovery, packaging della gem `wt-sync` con installazione locale, documentazione in inglese, hook di Claude Code della v1 (`wt hook <evento>`, `wt hooks install`, compreso il controllo su `git worktree remove`) e protocollo `CLAUDE.md`. | Sezioni 9 e 12; T23, T28, T36, T37; poi tutti i test T01–T38. | Tutti i comandi P0 e i test della sezione 11 passano; installazione e workflow multi-agente verificati. |
| 7 — Configurazione e osservabilità | P1 | `wt diff`, `wt config`, `wt track`, `wt untrack`, `wt tracked`, `wt log`, `wt compact` e le versioni salvate dei file condivisi. Le opzioni `wt sync --no-merge`, `wt sync --path`, `--verbose`, `wt resolve --merge` e `wt resolve --abort` sono rimandate, senza una fase (decisione dell'utente del 2026-12-22). | Sezioni 3 e 4 (allowlist). | Risorse e configurazione gestibili da CLI; diagnostica consultabile senza alterare i dati condivisi. |
| 8 — Manutenzione | P1 | `wt add`, `wt move`, `wt prune`, `wt repair`; hook `PreToolUse` su `Edit` e `Write`, `PostToolUse`, `SessionEnd` e launcher. | Sezioni 7, 8 e 9. | Creazione, spostamento e pulizia dei worktree preservano le versioni recuperabili e lo stato valido. |
| 9 — Automazione opzionale | P2 | `wt watch`, monitoraggio filesystem e sincronizzazioni serializzate. | Sezione 7 (lock). | Il monitoraggio evita loop e sincronizzazioni concorrenti, segnala conflitti e non compromette il funzionamento manuale. |

Completare e testare ogni fase prima di procedere alla successiva: non passare oltre se i test di non perdita dati della fase corrente falliscono. La prima release utilizzabile coincide con la conclusione della fase 6; le funzionalità P1 e P2 non devono ritardarla. La v1 non ha una CI e non viene pubblicata su RubyGems.org (decisioni dell'utente del 2026-12-12, sezione 16): la suite completa passa in locale, e la gem si installa dalla cartella del progetto. Se una dipendenza non espone le funzionalità necessarie, documentare la limitazione e fallire in sicurezza, senza inventare API o opzioni.

## 11. Test di accettazione obbligatori

I test sono scritti con Minitest. I test di accettazione di questa sezione stanno in `test/integration/` e usano Git e Unison reali; la fase a cui appartiene ogni test è nella roadmap della sezione 10. Usare repository e worktree temporanei reali, senza modificare il progetto dell'utente durante i test. Verificare hash e contenuto delle repliche, stato Git, exit status e artefatti di recovery. I test degli hook di Claude Code (T23, T28, T36, T37) chiamano `wt hook <evento>` con il JSON dell'hook sullo standard input e controllano codice di uscita e stderr; non toccano `~/.claude/`. La visibilità reale dei messaggi dentro Claude Code si prova nel passo di verify del lotto.

La mappa fra ogni test e i test di `test/integration/` che lo provano è in `test/integration/ACCEPTANCE.md`; un test di `test/unit/` controlla che sia completa (ICH-782).

| ID | Scenario | Esito atteso |
|---|---|---|
| T01 | `wt init` ripetuto dalla root e da un worktree | Unico stato `.git/unison/`; configurazione preservata. |
| T02 | Creazione worktree con `git worktree add` e risorse non tracciate | Copia identica e base inizializzata. |
| T03 | Modifica solo nella root | Propagazione senza conflitti. |
| T04 | Modifica solo nel worktree | Propagazione verso root e altri worktree con `--all`. |
| T05 | Aggiunta e cancellazione unilaterali | Propagate correttamente, anche in sottodirectory. |
| T06 | Modifiche identiche da due agenti | Nessun conflitto. |
| T07 | Modifiche compatibili su regioni testuali distinte | Merge automatico pulito. |
| T08 | Modifiche incompatibili sulla stessa regione | Originali preservati, codice 10, conflitto accessibile. |
| T09 | Delete/modify e add/add divergente | Nessuna scelta automatica distruttiva. |
| T10 | Tre o più worktree con basi differenti | Antenati corretti e nessuna modifica persa. |
| T11 | Ultimo worktree aggiorna l'hub dopo il primo | Passate successive fino a convergenza. |
| T12 | Due `wt sync --all` simultanei | Serializzazione mediante lock. |
| T13 | Editor scrive durante sync o resolve | Rilevare instabilità nei casi testati; nessun successo falso, backup recuperabile. |
| T14 | Soluzione di conflitto basata su hash obsoleti | Rifiuto e nuova analisi. |
| T15 | Rimozione con conflitti o errori di trasferimento | Rimozione bloccata. |
| T16 | Rimozione dopo sync riuscito | Dati presenti nell'hub; Git gestisce la rimozione. |
| T17 | File tracciato in un altro branch o path non autorizzato | Rifiuto prima della scrittura. |
| T18 | Percorsi con spazi e Unicode, worktree moved/prunable | Parsing e gestione sicuri. |
| T19 | Archivio mancante/corrotto, errore I/O, disco pieno | Diagnostica e recovery; nessuna reinizializzazione distruttiva. |
| T20 | Rimozione e ricreazione allo stesso path, con il worktree nuovo che ha già un file in ogni percorso condiviso | Generazione nuova; nessuna base obsoleta riutilizzata; nessuna cancellazione nell'hub. |
| T21 | Interruzione a metà applicazione di una risoluzione | Recovery esplicito e versioni recuperabili. |
| T22 | `wt status` ripetuto | Nessuna modifica alle repliche o avanzamento della base. |
| T23 | Conflitto durante hook Claude Code | Segnalazione effettivamente visibile all'agente e policy di blocco rispettata. |
| T24 | Repository con codice tracciato modificato | `wt` non modifica codice, index, commit o branch fuori dal lifecycle Git esplicito. |
| T25 | File binario, symlink o file speciale nella allowlist | Nessun merge testuale improprio; comportamento documentato e sicuro. |
| T26 | Unison interrotto con `kill -9` durante un merge | Originali intatti; residui `.unison.merge*` spostati fuori dalle repliche prima della sincronizzazione successiva; nessun residuo propagato. |
| T27 | `git worktree add` diretto (con branch e con `--detach`), poi `git switch` nel main worktree | Il primo registra la coppia tramite `post-checkout` e copia le risorse; il secondo non fa niente. Verificare anche lo stato d'uscita di `git worktree add` quando `wt attach` fallisce. |
| T28 | `git worktree remove` dal tool Bash con modifiche non sincronizzate, senza e con conflitto | Senza conflitto: sincronizzazione, poi rimozione. Con conflitto: comando bloccato e diagnostica visibile all'agente. |
| T29 | Riscrittura sul posto con stessa dimensione e data di modifica ripristinata | Modifica rilevata e propagata. |
| T30 | Allowlist con un percorso che contiene la directory dei worktree (per esempio `.claude`) | Rifiuto alla configurazione. |
| T31 | Conflitto vero con `merge` attivo, ed errore di trasferimento | Il primo dà codice 10 e il secondo 20, anche se Unison restituisce 2 in tutti e due i casi. |
| T32 | Modifiche compatibili su file di testo non Markdown: un file `.json` in una sottodirectory e un file senza estensione | Merge automatico pulito, repliche identiche. |
| T33 | Merge pulito per righe di un file `.json` e di un file `.yml`, con risultato di sintassi non valida | Nessun file non valido pubblicato; originali preservati, codice 10, conflitto accessibile con il candidato. |
| T34 | `wt sync --all` con un worktree non registrato: senza file condivisi, con copie identiche, con un file diverso | Nei primi due casi registrazione e sincronizzazione. Nel terzo nessuna registrazione, repliche intatte, segnalazione con il comando `wt attach`; le altre coppie sono sincronizzate. |
| T35 | `wt remove` riuscito, e `git worktree remove` diretto con un conflitto aperto | Nel primo caso la directory `pairs/<pair-id>/` è cancellata subito. Nel secondo la coppia orfana è cancellata alla prima operazione successiva, con segnalazione; le copie del conflitto restano in `conflicts/`. |
| T36 | `wt hooks install` e `wt hooks install --local`, ripetuti, con hook già presenti nel file | I tre hook della v1 sono scritti nel file giusto; gli hook presenti sono conservati; nessun duplicato. Il test usa una `HOME` temporanea. |
| T37 | Hook `Stop` con un conflitto nuovo, poi con lo stesso conflitto ancora aperto | La prima volta l'hook ferma il turno e la diagnostica arriva al modello. La seconda volta non ferma: solo un promemoria. |
| T38 | `wt sync --dry-run` con una modifica e un file nuovo in attesa | Repliche invariate; i cambi in attesa sono elencati. Il `wt sync` successivo li propaga. |

## 12. Deliverable e definizione di completamento

Consegnare la gem installabile `wt-sync`, che installa il comando `wt` (codice sorgente, `wt-sync.gemspec`, `Gemfile`), il merge helper, gli adattatori hook, la suite di test, un README in inglese con istruzioni di installazione/configurazione e la sezione da integrare in `CLAUDE.md`. La v1 si installa dalla cartella del progetto (`gem build`, poi `gem install`); la pubblicazione su RubyGems.org è un passo separato, che decide l'utente. L'installazione è quella classica di RubyGems, una per ogni versione di Ruby in cui serve `wt` (decisione D23, sezione 16): `wt` non dipende da mise né da un altro gestore di versioni, e il README non li richiede. mise resta solo lo strumento della macchina di sviluppo. Documentare la versione minima effettivamente testata di Ruby, Git, Unison e Claude Code, e dichiarare che macOS non è provato. Includere il risultato dei test e le limitazioni residue.

La v1 coincide con la fine della fase 6 della roadmap: tutti i comandi P0. La v1 è completata solo quando sincronizzazione bidirezionale, gestione delle cancellazioni, convergenza multi-worktree, rilevamento e risoluzione dei conflitti e blocco della rimozione non sicura sono dimostrati con test reali. Non dichiarare una sincronizzazione realtime o una garanzia transazionale contro scritture esterne: non sono obiettivi della v1.

## 13. Riferimenti tecnici

- [Unison — repository ufficiale](https://github.com/bcpierce00/unison)
- [Unison — sorgente del manuale ufficiale](https://github.com/bcpierce00/unison/blob/master/doc/unison-manual.tex)
- [Unison — man page, preferenze, archivi ed environment](https://man.archlinux.org/man/extra/unison/unison.1.en)
- [Git worktree — documentazione](https://git-scm.com/docs/git-worktree)
- [Git merge-file — documentazione](https://git-scm.com/docs/git-merge-file)
- [Claude Code — riferimento degli hook](https://code.claude.com/docs/en/hooks)

Le configurazioni e gli esempi di questa specifica rappresentano un piano, non codice già collaudato. L'agente deve verificare la compatibilità con le versioni locali e riportare eventuali scostamenti prima di implementare alternative che cambiano i requisiti. I fatti della sezione 14 sono invece provati, sulle versioni lì indicate.

## 14. Revisione 2: prove preliminari del 2026-12-12

Ambiente: Arch Linux, Unison 2.54.0 (ocaml 5.4.1), Git 2.56.1, `flock`; Ruby 4.0.7 installato con mise (versione globale). Gli hook di Claude Code sono provati con Claude Code 2.1.346 (2026-12-11). Le prove usano un repository temporaneo con i worktree in `.claude/worktrees/` e lo stato in `.git/unison/`. Le prove E1–E13 sono precedenti al codice di `wt` e riguardano le dipendenze. Le prove da E14 in poi nascono nei lotti: la colonna «Scenario» dice la fase.

| Prova | Scenario | Esito |
|---|---|---|
| E1 | Prima sincronizzazione, worktree senza file | Copia completa; `git status` pulito in ogni worktree (`info/exclude` è comune a tutti). |
| E2 | Modifica, aggiunta e cancellazione da un solo lato, tre worktree | Propagate; contenuti identici dopo una passata per coppia. |
| E3 | Conflitto senza `merge` | Codice 1, `skipped: <path>`, originali intatti; gli altri percorsi passano. |
| E4 | Tre worktree cambiano righe diverse dalla stessa base, backup per coppia | Merge pulito con la base giusta di ogni coppia; convergenza in due passate. |
| E4b | Come E4, con una sola directory di backup | Unison sceglie comunque la base giusta per impronta (`.bak.1.<nome>`). |
| E5 | Conflitto vero con `merge` (helper uscito con 1) | Codice 2, `failed: <path>`, originali intatti, nessun temporaneo rimasto. |
| E5b | Base uscita dalla rotazione dei backup | «No archive found…», codice 2, repliche invariate. |
| E6a, E6b | Worktree ricreato sullo stesso percorso con l'archivio vecchio; vuoto, oppure con un percorso ancora vuoto | `confirmbigdel`: «Aborting...», codice 3, hub intatto. |
| E6c | Come sopra, con almeno un file in ogni percorso | **Unison cancella i file dell'hub ed esce con 0**; le copie restano nei backup della coppia. |
| E6d | Come E6c, con una directory `UNISON` nuova | Nessuna cancellazione: unione dei due lati. |
| E7 | `kill -9` di Unison durante un merge | Nessun lock, originali intatti; restano `.unison.merge*` nella prima replica e la sincronizzazione successiva li propaga. |
| E8 | Riscrittura sul posto, stessa dimensione, data ripristinata | Non rilevata con il default; rilevata con `-fastcheck false`. |
| E10 | I 33 file del progetto di riferimento (712 KB) | Prima sincronizzazione circa 20 ms; senza cambi 9 ms, 11 ms con `-fastcheck false`. |
| E11 | Simulazione: `-nocreation`, `-nodeletion` e `-noupdate` su tutte e due le root, con una modifica e un file nuovo in attesa | Repliche invariate; codice 1; ogni cambio in attesa appare come `skipped: <path> (would update…)` o `(would create…)`. La sincronizzazione vera subito dopo propaga gli stessi cambi. Unison riscrive comunque i file dell'archivio. |
| E12 | Revisione 4. `-merge 'Name * -> <helper> CURRENT1 CURRENT2 CURRENTARCH NEW PATH'`, con cambi su righe diverse in `memory/sub/data.json` e in un file senza estensione, e cambi diversi in un file binario | Unison chiama l'helper per tutti e tre i file, con la base della coppia. I due file di testo escono dal merge identici sui due lati. Per il file binario l'helper esce con stato non-zero: `Failed [<path>]: Merge program didn't change either temp file`, repliche intatte, nessun temporaneo rimasto, codice 2. |
| E13 | Revisione 4, solo Git 2.56.1. Worktree creato, spostato, rimosso e ricreato sullo stesso percorso; file marcatore nella directory Git privata `.git/worktrees/<nome>/` | La directory ricreata ha lo stesso percorso e lo stesso inode: solo la data di creazione cambia. Il marcatore resta dopo `git worktree move`, `lock`, `unlock`, `repair` e `git gc`; sparisce con `git worktree remove` e con `git worktree prune`; `git status` non lo mostra. Se la cartella del worktree sparisce senza Git, `git worktree add` sullo stesso percorso fallisce finché non si esegue `prune`. In Ruby 4.0.7 su Linux `File::Stat#birthtime` solleva `NotImplementedError`. |
| E14 | Fase 2, Unison 2.54.0. `unison -version` con `UNISON` e `HOME` puntate su due cartelle di prova vuote | Unison stampa la versione e non crea file in nessuna delle due cartelle. `wt init` e `wt doctor` leggono la versione così. |
| E15 | Fase 2, Git 2.56.1. Variabili d'ambiente che Git passa a un hook | Nell'hook `post-checkout` di `git switch`, eseguito in un worktree secondario, Git imposta `GIT_DIR`; nell'hook `post-checkout` di `git worktree add` non la imposta. Con `GIT_DIR` ereditata ogni comando Git legge quel repository e non la cartella corrente. `git rev-parse --local-env-vars` elenca le 15 variabili di questo tipo: `wt` le toglie dall'ambiente dei programmi che avvia. |
| E16 | Fase 2, Git 2.56.1. Prima voce di `git worktree list` quando `.git` del main worktree non è una directory | Con `--separate-git-dir` e in un submodule la prima voce è la directory Git (`sep.gitdir`, `super/.git/modules/sub`), non la cartella di lavoro. Con `.git` symlink è la cartella che contiene la directory Git reale. `git rev-parse --show-toplevel` restituisce invece la cartella di lavoro. `wt` rifiuta questi layout con il codice 20. |
| E17 | Fase 2, Git 2.56.1. Worktree che Git elenca ma che non si possono usare | Un worktree `locked` con la cartella cancellata non è `prunable`. Un worktree senza il suo file `.git` è `prunable`. Un worktree spostato a mano, senza `git worktree move`, resta elencato al percorso vecchio come `prunable`, finché non si esegue `git worktree repair`. |
| E18 | Fase 2, Git 2.56.1. `git --literal-pathspecs ls-files -z -- <percorso>` per un percorso sotto una voce tracciata | Per un percorso sotto un submodule o sotto un file tracciato (`sub/memory`, `file.md/x`) la lista è vuota e il codice è 0. Per la voce stessa (`sub`) la lista contiene la voce. Per sapere se un percorso sta sotto una voce tracciata bisogna chiedere a Git anche le cartelle superiori. |
| E19 | Fase 3, Unison 2.54.0. Due `-path` sovrapposti: `-path memory -path memory/sub`, in tutti e due gli ordini, e lo stesso percorso ripetuto | Nessun errore, codice 0. Modifiche e cancellazioni in `memory/sub` passano una volta sola. `wt` tiene comunque il solo percorso esterno (sezione 4). |
| E20 | Fase 3, Unison 2.54.0. Archivi `ar*` della coppia cancellati dopo una sincronizzazione, con una cancellazione in attesa nel worktree | Unison stampa solo «Warning: No archive files were found for these roots», riparte come una prima sincronizzazione ed **esce con 0**: il file cancellato torna dall'hub. `wt` confronta l'impronta SHA-256 degli archivi salvata dopo l'ultima esecuzione e si ferma con 20 prima di avviare Unison. |
| E21 | Fase 3, Unison 2.54.0. Archivi `ar*` corrotti, con una cancellazione in attesa | Byte casuali: «Archive format mismatch … I will delete the old archive and start from scratch», **codice 0**, il file cancellato torna. Archivio vuoto (0 byte): «End_of_file exception raised in loading archive», codice 3. Uno solo dei due archivi rimosso: «inconsistent state. The archive file is missing on some hosts», codice 3. Ogni coppia ha due archivi `ar<32 cifre esadecimali>`, uno per root. |
| E22 | Fase 3, Unison 2.54.0. Output e archivi | Il riepilogo `Synchronization complete` (o `incomplete`) `… (N items transferred, M skipped, K failed)` e le righe `skipped:`/`failed:` vanno su stderr; `Failed [<path>]: <motivo>` va su stdout, e il motivo può continuare sulla riga dopo. Senza cambi Unison stampa solo «Nothing to do: replicas have not changed since last sync.», con codice 0. I nomi sono stampati byte per byte, senza escape: un nome con un a capo spezza la riga `skipped:` in due; il numero `M skipped` resta quello dei file. Root con spazi, non ASCII, non UTF-8 e con un a capo funzionano. Ogni esecuzione con codice 0, 1 o 2 riscrive gli archivi, anche senza cambi e in simulazione; il blocco di `confirmbigdel` (codice 3) non li cambia. |
| E23 | Fase 3, Unison 2.54.0. Root il cui nome finisce con uno spazio, una tabulazione o un a capo (`tree `) | **Unison toglie lo spazio bianco finale**: sincronizza `tree`, la crea se manca, ed esce con 0; `tree ` resta vuota. Uno spazio iniziale e un a capo in mezzo al nome non danno problemi. Con una `/` finale (`tree /`, anche `tree /.`) la root resta intatta, anche nelle preferenze `-nocreation`, `-nodeletion` e `-noupdate`: `wt` passa sempre le root così. |
| E24 | Fase 3, Unison 2.54.0. Lo stesso cambio sui due lati dopo una sincronizzazione | Codice 0, nessuna riga di riepilogo: stderr finisce con «Nothing to do: replicas have been changed only in identical ways since last sync.». Senza cambi la frase è «Nothing to do: replicas have not changed since last sync.» (E22). La frase chiude un'esecuzione senza riepilogo: `wt` la legge come «niente da propagare» solo come ultima riga di stderr, con codice 0 e senza riepilogo, perché altrove può far parte del nome di un file. |
| E25 | Fase 3, Unison 2.54.0. SIGINT o SIGTERM a Unison durante la propagazione di 4000 file | Unison stampa «Terminated!» e «Saving synchronizer state», esce con **3** e riscrive gli archivi, che restano validi: la sincronizzazione successiva riparte da lì e completa i file mancanti, senza «No archive files». Il codice 3 non distingue questo caso dal blocco di `confirmbigdel`, che non cambia gli archivi (E22). `wt` salva l'impronta degli archivi dopo ogni esecuzione con un codice di uscita; un processo ucciso senza codice (`kill -9`) resta da recovery. |
| E26 | Fase 3, Unison 2.54.0. Nome degli archivi | Unison ricava il nome degli archivi dalle due root e dal nome dell'host: con `UNISONLOCALHOSTNAME` diverso, o con la root dell'hub rinominata, non trova l'archivio, stampa «No archive files were found», riparte da zero ed **esce con 0**: il file cancellato nel worktree torna. Con `UNISONLOCALHOSTNAME` fisso gli archivi si ritrovano. `wt` passa sempre `UNISONLOCALHOSTNAME=wt` e salva nel registro la root dell'hub insieme all'impronta: un hub spostato ferma la coppia con 20 prima di Unison. |
| E27 | Fase 3, Unison 2.54.0. Sottocartella condivisa senza permessi di lettura (`chmod 000`) | Codice 1. Il motivo di `skipped:` contiene parentesi annidate e un a capo: `  skipped: memory/d/sub (Error in scanning directory:` e, alla riga dopo, `Permission denied [opendir(<root>/memory/d/sub)])`. Il motivo è la parentesi che chiude alla fine della voce: `wt` la trova bilanciando le parentesi dalla fine. Gli altri percorsi della coppia vengono sincronizzati. |
| E28 | Fase 3, Unison 2.54.0. Unison ucciso senza codice in istanti diversi, con 3000 file da propagare | Unison scrive l'intestazione del log (`Unison 2.54.0 (ocaml 5.4.1) log started at …` e le root) all'avvio, prima di leggere le repliche: in 80 uccisioni nei primi 40 ms (SIGKILL, codice 137; SIGINT, codice 3) il log è sempre cresciuto, con archivi e repliche invariati. Con SIGKILL dopo 0,15 s la replica aveva già 894 file nuovi e gli archivi erano quelli vecchi. Un Ctrl-C che arriva prima del gestore dei segnali di Unison lo uccide senza codice e senza la prima riga del log (review della PR #3). Quindi un log non cresciuto vuol dire che Unison non ha toccato nulla |
| E29 | Fase 3, Unison 2.54.0. Unison avviato in una directory corrente cancellata, con root assolute | Codice 3 e `Error: Error in canonizing path:` / `No such file or directory`, senza sincronizzare. Avviato nella directory della coppia, lo stesso comando sincronizza con 0: `wt` avvia Unison con `chdir` nella directory della coppia |
| E30 | Fase 3, Unison 2.54.0. Motivi delle righe `skipped:` senza `merge`, con e senza la simulazione (`-nocreation`, `-nodeletion`, `-noupdate`) | In simulazione una cancellazione, da tutti e due i lati, stampa `would update a file with noupdate or noupdatepartial set`, come una modifica; un file nuovo stampa `would create…`. Delete/modify (in tutti e due i versi) e cambio di tipo (file da un lato, directory dall'altro) stampano `conflicting updates`, con codice 1, anche in simulazione, e il file resta dove era. Add/add diverso, permessi cambiati da un lato e contenuto dall'altro, e un file diverso alla prima sincronizzazione senza archivio stampano `contents changed on both sides`; alla prima sincronizzazione gli altri file passano. Unison non ignora nessun nome per default (`.hidden`, `*.tmp`, `.#lock`, `a~`, `.unison.foo` sono copiati). `wt` legge come conflitto `contents changed on both sides` e `conflicting updates`, più `properties changed on both sides` della prova E32, e distingue in simulazione una modifica da una cancellazione controllando se il file esiste sui due lati |
| E31 | Fase 3, Git 2.56.1. Manutenzione automatica dopo `git commit`, nei repository dei test | Dopo un `git commit` Git avvia `git maintenance run --auto` staccato dal processo (`maintenance.autoDetach`), che crea e cancella `.git/objects/maintenance.lock`: un test che legge `.git` subito dopo un commit ha visto il file sparire fra l'elenco e la lettura (`ENOENT`), in 3 casi su circa 20 esecuzioni. Con `maintenance.auto = false` e `gc.auto = 0` nella configurazione del repository la manutenzione automatica non parte (`git help config`): `create_repo` dei test le imposta. `wt` non fa commit e non avvia la manutenzione |
| E32 | Fase 3, Unison 2.54.0. Prove per la review della PR #4 | (a) Un percorso condiviso che è un file (`handoff.md`) cancellato in una replica, con gli altri percorsi presenti: `confirmbigdel` lo vede come percorso svuotato, stampa `The following paths have been completely emptied in one replica:` e, una riga per percorso, `  '<percorso>'`; esce con 3 e non cambia gli archivi. Con `-confirmbigdel=false` la stessa esecuzione propaga la cancellazione e gli altri cambi ed esce con 0; in simulazione la cancellazione appare come `would update`. `-confirmbigdel false` (con lo spazio) non spegne la preferenza: `false` diventa un terzo argomento e Unison cerca un profilo. (b) Con `handoff.md` cancellato nell'hub e `memory/` svuotata nel worktree l'elenco ha tutti e due i percorsi. (c) Permessi cambiati in modo diverso sui due lati, e stesso contenuto con permessi diversi alla prima sincronizzazione: `skipped: <path> (properties changed on both sides)`, codice 1. (d) Unison non propaga i nomi che iniziano con `.unison.` e finiscono con `.unison.tmp` (anche `.unison.tmp`); propaga `x.unison.tmp` e `.unison.<nome>.unison.tmpX`. (e) SIGTERM durante il trasferimento di un file da 1,5 GB: codice 3, su stderr `  failed: memory/big.bin` e poi la riga `Terminated!`; su stdout `Failed [memory/big.bin]: Aborted by user request`; nella replica resta `.unison.big.bin.<32 cifre esadecimali>.unison.tmp` |
| E33 | Fase 3, Unison 2.54.0. stdout di un'esecuzione fermata da `confirmbigdel`, in modo `-dumbtty` con stdout su una pipe | Unison scrive l'avanzamento e lo cancella con un ritorno a capo: stdout finisce con `\ handoff.md` + CR + spazi + CR + `Aborting...` + LF. La riga `Aborting...` non segue quindi un a capo: `wt` la riconosce come riga a sé anche dopo un CR, e solo con il codice 3 (un nome di file può contenere la parola) |
| E34 | Fase 3, Unison 2.54.0. Simulazione (`-nocreation`, `-nodeletion`, `-noupdate` su tutte e due le root) con `UNISON` e `UNISONBACKUPDIR` su una copia (`cp -a`) della directory della coppia, dopo una prima sincronizzazione, con una modifica nel worktree, un file nuovo nell'hub, una cancellazione nel worktree e un conflitto | Codice 1; `skipped:` con `would update` (modifica e cancellazione), `would create` e `contents changed on both sides`. La directory vera della coppia, l'hub e il worktree restano identici: tipo, contenuto, data e permessi di ogni file e directory. `HOME` resta vuota. Cambiano solo gli archivi della copia. Una seconda simulazione su una copia nuova dà lo stesso elenco; la sincronizzazione vera successiva, con la directory vera, propaga gli stessi tre cambi e salta il conflitto. Con una copia che contiene solo i due archivi `ar*` e una cartella `backup/` vuota, senza `default.prf`, log e backup, l'esito è lo stesso. `wt status` e `wt sync --dry-run` simulano così, con la copia in `.git/unison/tmp/`, senza far avanzare la base (decisioni dell'utente del 2026-12-13) |
| E35 | Fase 3, Unison 2.54.0. Root con un a capo nel nome (hub o worktree), `-path memory`, archivi in una `UNISON` temporanea: prima sincronizzazione, poi una modifica nel solo hub e una cancellazione nel worktree, poi una seconda sincronizzazione | La prima esce con 0. La seconda stampa `Warning: Archive mismatch: found 'Archive for root … synchronizing roots …, …/linked'` e `but expected '…/linked` + a capo + `tree'.`, poi `I will delete the old archive and start from scratch.`: l'intestazione dell'archivio salva il nome della root solo fino all'a capo. Ogni esecuzione diventa una prima sincronizzazione, un'unione senza base: codice 1, la modifica del solo hub saltata come conflitto, **il file cancellato torna nel worktree**. L'impronta degli archivi salvata da `wt` non lo vede. Con CR, tabulazione, VT, FF, ESC, DEL, 0x01, U+0085, U+2028, un byte non UTF-8, virgolette o uno spazio finale nel nome lo stesso scenario propaga i due cambi con 0. `wt` rifiuta con 20, prima di Unison, un hub o un worktree con un a capo nel percorso (ICH-724, decisione dell'utente del 2026-12-13) |
| E36 | Fase 3, Git 2.56.1. Worktree aggiunto con `git worktree add` attraverso un link simbolico (`~/.claude/tmp` → `/mnt/data/home-offload/claude-tmp`), poi la sua cartella cancellata | `.git/worktrees/<nome>/gitdir` e `git worktree list --porcelain` hanno il percorso reale, anche dopo la cancellazione. Il registro di `wt` salva anch'esso il percorso reale: `wt status --worktree` confronta l'argomento dopo `File.realpath`, e per un worktree che non esiste più dopo il percorso reale della cartella superiore più vicina che esiste, seguito dal resto del percorso così come è scritto: un `~`, un nome vuoto o un `..` dopo un nome che non esiste non indicano nessuna cartella |
| E37 | Fase 4, Git 2.56.1. Argomenti, ambiente e codice di uscita dell'hook `post-checkout` | `git worktree add`, con un branch e con `--detach`: primo argomento SHA nullo, terzo 1, `GIT_DIR` non impostata, directory corrente nel worktree nuovo. Con `--no-checkout` e con `--orphan` l'hook non parte. Lo SHA nullo arriva anche in un worktree che esiste già, al primo `git switch` da un branch senza commit (dopo `git worktree add --orphan` o `git checkout --orphan`): lì Git imposta `GIT_DIR`, come in ogni altro `git switch` e `git checkout`, anche di un file (terzo argomento 0). **Se l'hook esce con 7, `git worktree add` esce con 7, ma il worktree è creato e `git worktree list` lo elenca.** `git clone` non copia l'hook |
| E38 | Fase 4, Git 2.56.1. Ambiente dell'hook `post-checkout` nel main worktree e nell'hook di `git worktree add`; repository SHA-256 | **Nel main worktree Git non imposta `GIT_DIR`**, in `git switch` e in `git checkout`: E37 vale per i worktree secondari. Dopo `git checkout --orphan x` nel main, il `git switch main` successivo passa SHA nullo, terzo argomento 1 e nessun `GIT_DIR`, come `git worktree add`: lo distingue la directory Git, che nel main è quella comune (`git rev-parse --absolute-git-dir` uguale a `--git-common-dir`). Nell'hook di `git worktree add` `git rev-parse --git-common-dir` stampa il percorso assoluto, e la directory corrente è il worktree nuovo. Lo stdout dell'hook arriva sullo stderr di Git. `git -c core.hooksPath=/dev/null worktree add` non avvia l'hook. In un repository SHA-256 lo SHA nullo ha 64 zeri. L'adattatore di `wt` controlla questi segnali in `sh`, senza avviare `wt` |
| E39 | Fase 4, Git 2.56.1. Quale hook `post-checkout` parte in `git worktree add` con `core.hooksPath` relativo e con `core.hooksPath` per worktree (`extensions.worktreeConfig`, `git config --worktree`) | Git legge `core.hooksPath` e risolve un valore relativo nel worktree da cui parte il comando: con `core.hooksPath=.rel` un `git worktree add` lanciato dal main esegue `<main>/.rel/post-checkout`, lanciato dal worktree W esegue `<W>/.rel/post-checkout`. Con `core.hooksPath` scritto solo nella configurazione di W, un `git worktree add` dal main esegue l'hook di `.git/hooks`, uno lanciato da W l'hook della cartella di W. `wt init` e `wt doctor` leggono quindi la chiave nel worktree da cui partono |
| E40 | Fase 4, Git 2.56.1. `git worktree remove` avviato dal main worktree, senza `--force` | Con un file tracciato modificato, un file non tracciato e non ignorato, un worktree `locked` o un submodule esce con 128 e non tocca niente; il rifiuto del `locked` ha due righe di stderr. **I file ignorati (le copie condivise, escluse da `info/exclude`) sono cancellati con codice 0.** Accetta `--` prima del percorso, e funziona anche con la directory corrente dentro il worktree. Con una sottocartella che non può cancellare esce con 255 dopo aver già tolto `.git/worktrees/<nome>` (marcatore compreso) e il file `.git`: il worktree non è più elencato, i file restanti stanno nella cartella, e un secondo tentativo dà «is not a working tree». **Un worktree B ignorato dentro la cartella del worktree A sparisce con A, con codice 0**, e Git elenca poi B come `prunable`; se B non è ignorato, Git rifiuta con 128. Un argomento relativo (`a`) viene cercato anche per suffisso fra i percorsi dei worktree: avviato dal main, ha rimosso `<main>/.wts/a` e non il worktree raggiunto da un link `a` nella directory corrente. Un worktree `locked` con la cartella cancellata resta dopo `git worktree prune`, e `remove` lo rifiuta finché non si esegue `git worktree unlock`. `wt remove` passa sempre il percorso assoluto |
| E41 | Fase 4, Git 2.56.1. `.git/worktrees/<nome>/HEAD` di un worktree secondario riscritto con un testo che non è un riferimento (lotto 4c) | `git worktree list --porcelain -z` stampa per quel worktree la riga `HEAD` con lo SHA nullo e nessuna riga `branch` né `detached`; `git worktree list` stampa `(error)`; il worktree non è `prunable`. Un `HEAD` su `refs/tags/v1` dà invece la riga `branch refs/tags/v1`. `git rev-parse` dentro quel worktree esce con un errore (`fatal: gitfile does not point to a valid repository`). `wt list` mostra `unknown HEAD` con 0; con una coppia nel registro la lettura del marcatore passa da `git rev-parse` e fallisce: riga `[ERROR]` e 20 (decisione S5) |
| E42 | Fase 5, Unison 2.54.0. Preferenza `merge` senza base: file diverso sui due lati alla prima sincronizzazione (nessun archivio), e conflitto dopo la cancellazione dei file di `backup/` della coppia (alla creazione di ICH-740) | Con `CURRENTARCH` Unison non chiama l'helper: `Failed [m.txt]: No archive found, but the 'merge' command template expects one.  (Consider enabling 'backupcurrent' for this file or using CURRENTARCHOPT instead of CURRENTARCH.)`, `failed: m.txt`, codice 2, repliche intatte. Quindi con `merge` attivo un add/add non è più `skipped: … (contents changed on both sides)` (E30) ma `failed:`. Con `CURRENTARCHOPT` Unison chiama l'helper anche senza base, e **toglie l'argomento invece di passarlo vuoto**: in mezzo agli altri, gli argomenti dopo scalano (il terzo diventa `NEW`); come ultimo argomento l'helper riceve 4 argomenti senza base e 5 con la base (`<UNISONBACKUPDIR>/<percorso>`). Gli argomenti arrivano fra apici, anche con spazi e lettere non ASCII nel nome. I file temporanei stanno nella prima root: `.unison.merge1-<nome>`, `.unison.merge2-<nome>`, `.unison.mergenew1-<nome>`. Con la base presente e cambi su righe diverse il merge è pulito, con 0 |
| E43 | Fase 5, Unison 2.54.0, preferenze di `Unison::PREFERENCES` senza `merge` (lotto 5a). Quali percorsi nomina Unison per un conflitto o un errore su una cartella, per un percorso tolto dalla configurazione, per un motivo che cambia e per un link | (a) Voce in conflitto su `memory/d/x.md`, poi `memory/d` cancellata nell'hub: Unison stampa solo `skipped: memory/d (conflicting updates)`, codice 1; lo stesso per `memory/d` cancellata da un lato e un file cambiato dentro dall'altro, e con un file illeggibile sotto una cartella già in conflitto. (b) `memory/d` illeggibile in una replica: solo `skipped: memory/d (Error in scanning directory: …)`, codice 1, riepilogo coerente; con `memory` illeggibile nell'hub solo `skipped: memory (…)`; un file illeggibile dà `skipped: <file> (Error in digesting …)`. Tornata leggibile, `memory/d/x.md` è di nuovo in conflitto. (c) Percorso in conflitto tolto da `-path`: `Nothing to do`, codice 0; rimesso, il conflitto torna. (d) Contenuti resi uguali a mano con permessi diversi sui due lati: lo stesso percorso passa da `contents changed on both sides` a `properties changed on both sides`. (e) Un lato riportato alla versione della base: Unison propaga l'altro, codice 0. (f) Link simbolico in un lato e file nell'altro, anche dopo un cambio del bersaglio: `skipped: memory/l (conflicting updates)`. (g) Delete/modify di `handoff.md` senza altri percorsi presenti in quella replica: `confirmbigdel` ferma con 3; con `-confirmbigdel=false` `skipped: handoff.md (conflicting updates)`, codice 1. Conseguenza per il registro dei conflitti: una voce non si chiude se il suo percorso, o una cartella sopra o sotto, è fra i conflitti o gli errori della corsa, e non si chiude se il percorso non è più fra i percorsi condivisi (decisioni dell'utente del 2026-12-14) |
| E44 | Fase 5, Unison 2.54.0. Preferenza `merge` con un helper di prova (lotto 5b, piano di ICH-740 e ICH-741) | (a) Unison avvia il comando del merge con una shell, nella sua directory corrente; le variabili del suo ambiente arrivano all'helper e si espandono nel comando. (b) **Unison sostituisce i segnaposto per sottostringa, uno dopo l'altro, anche dentro i valori già inseriti**: con `CURRENT1 CURRENT2 NEW PATH CURRENTARCHOPT` il file `memory/NEWS.md` arriva con `NEW` sostituito dentro `CURRENT1`, `CURRENT2` e la base; lo stesso con `PATH`, `CURRENT2`, `NEWARCH` e `BATCHMODE` nel nome, e con una parola chiave nel percorso dell'hub o dell'helper (gli apici non proteggono). Un file `a NEW;touch INJECTED;.md` rompe gli apici e la shell esegue `touch INJECTED`. `PATH` è l'ultima sostituzione e arriva sempre intatto, fra apici sicuri: nomi con `'`, `$(…)`, backtick, `;`, a capo e byte non UTF-8 arrivano uguali, senza comandi eseguiti. (c) I temporanei stanno nella prima root, accanto al file: `.unison.merge1-<nome>` (prima root), `.unison.merge2-<nome>` (seconda), `.unison.mergearch-<nome>` e `.unison.mergenew1-<nome>` (`NEW`). `.unison.mergearch-<nome>` esiste solo quando Unison ha la base, e contiene la base che Unison ha scelto anche quando `backup/<percorso>` contiene un'altra versione; senza base (add/add alla prima sincronizzazione, file di `backup/` spostati) manca. Per un file condiviso di primo livello (`top.md`) i temporanei stanno nella radice della root, fuori da `-path top.md`. Creati e cancellati, cambiano la data di modifica della cartella nella prima root anche quando l'helper non scrive niente (add/add, conflitto). (d) Helper che scrive `NEW` ed esce con 1, o che scrive `NEW` a metà e si uccide con SIGKILL: `One output detected but merge command returned nonzero exit status`, `failed:`, repliche intatte, codice 2. I permessi di `NEW` non arrivano alle repliche. In ogni caso Unison cancella i temporanei. (e) `kill -9` di Unison mentre l'helper gira: restano `.unison.merge1-`, `.unison.merge2-` e `.unison.mergearch-` nella prima root; l'helper resta vivo e può scrivere `NEW` dopo. Una corsa fermata da `confirmbigdel` (3) non chiama l'helper. (f) Con `merge` attivo: permessi cambiati sui due lati, o contenuto uguale con permessi diversi alla prima sincronizzazione → `skipped: … (properties changed on both sides)`, codice 1, helper non chiamato; contenuto cambiato in un lato e permessi nell'altro → `skipped: … (contents changed on both sides)`, helper non chiamato; delete/modify e file contro cartella → `conflicting updates`; lo stesso cambio sui due lati → 0 senza helper. Contenuto cambiato sui due lati e permessi cambiati in un lato → helper chiamato, merge pulito, codice 0, ma i permessi restano diversi; la corsa successiva li propaga, o con permessi cambiati sui due lati dà `properties changed on both sides`. `wt` ripete quindi la corsa dopo un merge pulito (decisione dell'utente del 2026-12-15) |
| E45 | Fase 5, Unison 2.54.0, preferenze di `Unison::PREFERENCES` più un `merge` che lascia solo un marcatore, file system con `NAME_MAX` 255 (fix del finding #6 della review della PR #10). File `memory/<nome>` cambiato su righe diverse nei due lati, con un nome di 200, 234, 235 e 248 byte | Fino a 234 byte Unison avvia il comando del merge. Da 235 byte non lo avvia: esce con 2, scrive `failed: memory/<nome>` su stderr e su stdout `Failed [memory/<nome>]: Error in querying file information:`, seguito sulla riga dopo da `File name too long [lstat(<hub>/memory/.unison.mergenewarch-<nome>)]` (con 248 byte il nome è `.unison.merge1-<nome>`). Repliche intatte, nessun file `.unison.*` lasciato. Il confine è 255 − 21, la lunghezza di `.unison.mergenewarch-`. Una modifica di un solo lato di un nome di 248 byte si propaga (test di ICH-741): solo il merge ha il limite. (b) Con `-merge 'Regex ([^/]*/)*[^/]{1,234} -> …'` il comando parte per un nome di 234 byte (anche 117 volte `é`), per un nome con un a capo e per una cartella con un a capo; per 235 byte (o 118 volte `é`, 236 byte) Unison non lo avvia ed esce con 1: `skipped: memory/<nome> (contents changed on both sides)`. Il pattern conta byte. `wt` usa questo pattern: un nome di più di 234 byte è un conflitto con voce (sezione 5; `test/integration/merge_test.rb`) |
| E46 | Fase 5, Unison 2.54.0, preferenze di `Unison::PREFERENCES`, con e senza `-merge 'Regex ([^/]*/)*[^/]{1,234} -> <helper> PATH'` e con e senza `-nocreation`/`-nodeletion`/`-noupdate` su tutte e due le root (lotto 5c, ICH-744). Link simbolico condiviso `memory/l` cambiato nei due lati | (a) Bersagli diversi nei due lati: `skipped: memory/l (symbolic links changed on both sides)`, codice 1, uguale in simulazione, senza merge e con il merge; ripetuto, stesso esito. L'helper di merge non parte mai per un link. (b) Link aggiunto nei due lati con bersagli diversi (add/add): stesso motivo, codice 1. (c) I due link resi uguali dopo il conflitto: la simulazione stampa `Nothing to do: replicas have been changed only in identical ways since last sync.`, codice 0; la sincronizzazione dopo `Nothing to do`, 0. Stesso bersaglio nuovo nei due lati: `Nothing to do`, 0. (d) Link contro file, link contro directory e link cancellato contro link cambiato: `skipped: memory/l (conflicting updates)`, codice 1. (e) Link cambiato da un solo lato: propagato; in simulazione `would update a file with noupdate or noupdatepartial set`. (f) Una FIFO in un percorso condiviso: `skipped: memory/pipe (path <root>/memory/pipe has unknown file type)`, codice 1. Il binario di Unison 2.54.0 contiene solo quattro motivi di conflitto: i tre di E30 ed E32 più `symbolic links changed on both sides`. Conseguenza: il motivo è un conflitto (`Sync::CONFLICT_REASONS`), con una voce del registro con i due lati `symlink`; un altro motivo resta un errore (sezione 3) |
| E47 | Fase 5, Unison 2.54.0, `wt sync` con il merge di `wt` (lotto 5d, piano di ICH-742). Un conflitto registrato, poi le due repliche rese uguali come le scrive `wt resolve`, poi `wt sync` | (a) Delete/modify di un file di primo livello (`handoff.md`) o sotto `memory/`, risolto cancellando la copia rimasta o scrivendola nell'altra replica: 0, la voce passa a `resolved`; `confirmbigdel` non interviene. (b) Conflitto di contenuto sull'unico file di `memory/d`, o sull'unico file di `memory`, risolto cancellandolo nei due lati: 0, `resolved`. (c) Link nell'hub e file nel worktree, risolto con una rinomina del link sul file, o del file sul link: 0, `resolved`. (d) Stesso contenuto e stessi permessi dopo un conflitto di contenuto e di permessi: 0, `resolved`; con i permessi lasciati diversi: `properties changed on both sides`, 10, istantanea nuova. (e) Dopo una soluzione scritta uguale nei due lati, due modifiche su righe diverse si uniscono con 0: la base della coppia è la soluzione. (f) Voce su `memory/d/x.md`, poi `memory/d` cancellata nell'hub: Unison nomina solo `memory/d` (E43a) e `wt` apre una seconda voce; con la cartella ricopiata a mano nell'hub le due voci si chiudono con 0. (g) Una cartella 0700 nei due lati, cancellata nell'hub e ricreata con la umask (0755): Unison propaga 0755 anche al worktree, con 0. `wt resolve` crea una cartella con i permessi della stessa cartella nell'altra replica. (h) `.unison.wt-<x>.unison.tmp` nella radice del worktree: Unison non lo propaga, ma `git status` lo mostra e `wt remove` esce con 20. (i) Una voce il cui percorso è stato tolto da `config.yml`, con le repliche rese uguali: `wt sync` esce con 0 e la voce resta aperta (decisione dell'utente del 2026-12-14): `wt resolve` la rifiuta con 20 |
| E48 | Fase 6, Claude Code 2.1.352 con `claude -p --setting-sources project,local`, Git 2.56.1 (verify del lotto 6a, PR #13). Gli hook di `wt hooks install --local` in un repository temporaneo, con un `wt` di appoggio che registra il JSON di ogni hook | (a) `SessionStart` parte anche con `-p`; il suo stdout in testo semplice con 0 entra nel contesto del modello, che lo cita alla lettera. (b) `PreToolUse` con 2 ferma `git -C <repo> worktree remove <w>`: il modello riceve lo stderr con il prefisso `PreToolUse:Bash hook error: [wt hook pre-tool-use]: `. (c) **Il `cwd` dello stdin e la directory del processo dell'hook seguono il `cd` del tool Bash** dentro il progetto. (d) Senza conflitto la rimozione parte dopo la sync: un file scritto con il tool `Write` dopo l'avvio della sessione è nell'hub; l'hook con il matcher `Bash` non parte per `Write`. (e) **Con `wt` fuori dal `PATH` l'hook fallisce senza bloccare**: `git worktree remove` parte e una nota non sincronizzata si perde, e con `-p` il modello non vede nessun errore (caso peggiore accettato il 2026-12-18). (f) `PreToolUse` parte prima del controllo dei permessi: per una redirezione poi negata (`needs approval`) l'hook era già uscito con 0. (g) `Stop` con 64 non blocca e `claude -p` esce con 0. (h) Git legge il file di esclusioni globale di default (`$XDG_CONFIG_HOME/git/ignore`, dove Claude Code scrive `**/.claude/settings.local.json`) anche con `GIT_CONFIG_GLOBAL=/dev/null`: `git add` rifiuta il file senza `-f` |
| E49 | Fase 6, Claude Code 2.1.353 con `claude -p --setting-sources project,local`, Git 2.56.1 (piano del lotto 6b, ICH-779). Un hook `Stop` di appoggio, senza `wt`, che registra lo stdin e risponde in modo diverso a ogni chiamata; poi `--resume` della stessa sessione | (a) Con 2 lo stderr arriva al modello come `Stop hook feedback`, il modello continua e la fine turno dopo ha `stop_hook_active: true`. (b) Con 0 e `{"systemMessage": …}` sullo stdout l'utente vede l'avviso `Stop says: …` (evento `system`/`informational` con `--output-format stream-json`); il testo non entra in nessuna richiesta al modello, neanche ai turni dopo un `--resume`. (c) Con 0 e stdout in testo semplice il testo resta solo nella trascrizione. (d) Il `cwd` dello stdin e la directory del processo di `Stop` seguono il `cd` del tool Bash e `EnterWorktree` con `path`; `CLAUDE_PROJECT_DIR` resta la cartella di avvio. (e) `--resume` tiene lo stesso `session_id`. (f) Lo stdin di `Stop` ha `session_id`, `transcript_path`, `cwd`, `hook_event_name`, `stop_hook_active`, `last_assistant_message`, `background_tasks`. Non provati: il `session_id` dopo `/clear` e dopo una compattazione |
| E50 | Fase 6, Unison 2.54.0, preferenze di `Unison::PREFERENCES` (piano del lotto 6c, ICH-723). Un file e una directory sotto `memory/` uguali nei due lati, con un solo bit fra setuid, setgid e sticky in più nell'hub: prima sincronizzazione senza archivi, poi il bit in tutti e due i lati e tolto solo nel worktree | Setuid e setgid, su file e su directory: alla prima sincronizzazione `Nothing to do: replicas have been changed only in identical ways since last sync.`, codice 0, e il bit non arriva nel worktree; tolti da un lato dopo una sincronizzazione, `Nothing to do: replicas have not changed since last sync.`, non propagati. Sticky: alla prima sincronizzazione `skipped: memory/x (properties changed on both sides)` (anche per la directory), codice 1; tolto da un lato, propagato con 0. Unison confronta e copia i permessi con la maschera `0o1777`, il default della preferenza `perms` (`unison -doc all`), che `wt` non imposta. Il controllo D14 usa la stessa maschera (`Unison::PERMISSIONS`) |
| E51 | Fase 6, Unison 2.54.0, `UNISONLOCALHOSTNAME=wt` (piano del lotto 6c, ICH-732). Prima sincronizzazione fra un hub e un worktree, poi un file cancellato nel worktree, poi la root del worktree rinominata, con la stessa directory `UNISON`; poi lo stesso con `-rootalias '//wt/<nuovo> -> //wt/<vecchio>'` | Senza alias Unison stampa su stdout `Warning: No archive files were found for these roots`, crea due archivi nuovi accanto ai due vecchi, esce con **0** e il file cancellato torna nel worktree: come per l'hub rinominato (E26). L'impronta dei file `ar*` salvata da `wt` non cambia, perché gli archivi vecchi restano. Con l'alias Unison ritrova gli archivi vecchi, propaga la cancellazione all'hub ed esce con 0, senza archivi nuovi. `wt` non usa `rootalias` (il manuale la dice pericolosa, e un alias sbagliato riparte da zero con 0): un worktree spostato è in recovery fino a `wt attach` (sezione 7; decisione dell'utente del 2026-12-19) |
| E52 | Fase 6, Git 2.56.1, Unison 2.54.0, ext4 (piano del lotto 6d, ICH-738). Hub con `CLAUDE.md`, `handoff.md` e `memory/{a..h}.md`, worktree `w1` (e `w2`) registrati e sincronizzati; `git worktree remove w1` lanciato sotto `strace -f -e inject=unlink,unlinkat,rmdir:delay_enter=<100–1500ms>`, e `wt sync --all` lanciato quando il primo file condiviso di `w1` è sparito | (a) Git cancella prima la cartella del worktree, ricorsiva, nell'ordine di `readdir` (qui `handoff.md`, `.git`, `memory/*`, `memory`, `CLAUDE.md`, la cartella), poi `.git/worktrees/w1/` con il marcatore; non scrive nessun segno di «rimozione in corso». (b) **La finestra esiste**: `handoff.md` cancellato con `.git` ancora presente; una cartella grande non condivisa fra un file condiviso e `.git` nell'ordine di `readdir` la allunga. (c) `wt sync --all` nella finestra: `[OK]`, exit 0, `handoff.md` cancellato nell'hub (e in `w2` nello stesso comando); la copia resta in `pairs/<id>/backup/handoff.md`; il comando dopo cancella la coppia orfana con il backup, e il file è perso. (d) Nessun segnale distingue la corsa dal flusso «cancello `handoff.md`, `wt sync`, `git worktree remove`»: `git worktree lock` preso nella finestra esce con 0 ma Git continua ed esce con 0; `git ls-files --deleted` è vuoto (Git cancella il file tracciato per ultimo); dopo la sync `.git` e marcatore ci sono ancora per 260–1500 ms. (e) `-nodeletion <hub>`: exit 1, `skipped: <path> (would delete a file with nodeletion or nodeletionpartial set)`, la cancellazione resta in attesa e gli altri cambi passano. (f) Con `-backup`, `-backupcurrent` e `-backuplocation central` il `backup/` della coppia tiene l'ultima versione di un file cancellato con il nome nudo e le precedenti come `.bak.1.<nome>`, `.bak.2.<nome>`, anche dopo altre sincronizzazioni. (g) Prima del lotto 6d la seconda passata di `wt sync --all` e il nuovo tentativo con `-confirmbigdel=false` rieseguivano Unison su un worktree che aveva già perso `.git` (provato con uno `unison` di appoggio). Scelta dell'utente: conservare le copie (sezione 7) |
| E53 | Fase 6, Git 2.56.1 (piano del lotto 6d, ICH-790). Worktree `outer` con il worktree `inner` dentro, ignorato | (a) Dopo `git worktree move outer outer2` Git elenca `inner` al percorso vecchio come `prunable` («gitdir file points to non-existent location»); `git worktree remove outer2` esce con 0 e cancella `inner` con i suoi file. (b) Con `worktree.useRelativePaths` il file `.git` di `inner` è `gitdir: ../../../../.git/worktrees/inner`: dopo uno spostamento di `outer` alla stessa profondità si risolve ancora, a un'altra profondità no (ENOENT), e `git worktree remove` cancella `inner` con 0. (c) Un `inner` tolto da `git worktree prune` ha un `.git` che punta a una cartella sparita; Git lo cancella con 0. (d) Il `.git` di un submodule dentro un worktree collegato punta a `.git/worktrees/<nome>/modules/<sm>`, non a `.git/modules/`. (e) Git accetta e elenca un worktree il cui `.git` è un link simbolico al file. (f) Con una cartella `000` dentro `outer` `git worktree remove` esce con 255 dopo aver tolto `outer` dal suo elenco, e `inner` resta; con `555` la cancellerebbe. (g) Una visita di 41.425 voci in Ruby 4.0.7 dura 0,42 s |
| E54 | Fase 6, Git 2.56.1, Unison 2.54.0, `wt` 0.1.0 installato da una cartella temporanea (piano del lotto 6e, ICH-791). `outer` e `outer/inner` registrati, `inner` ignorato; `git worktree move outer outer2`, `wt attach outer2`, un file condiviso solo in `outer2/inner` | (a) **Prima del fix `wt hook pre-tool-use` con `git -C <main> worktree remove <outer2>` esce con 0**: `wt sync --all` salta `inner`, elencato `prunable` al percorso vecchio; `git worktree remove outer2` esce con 0 e cancella `inner` con il file, che non è nell'hub. (b) Uscite: `wt remove outer2/inner` e `wt remove outer/inner` escono con 20, `wt remove outer2` con 20 (ICH-790); `git worktree repair` senza argomenti dal main esce con 0 e non cambia niente; `git worktree repair outer2/inner`, poi `wt sync --all` (20, recovery), `wt attach outer2/inner` (il file arriva nell'hub), `wt remove outer2/inner` e `wt remove outer2` escono con 0. (c) Con il main spostato in `P/main` di un worktree collegato `P` (dopo `git worktree repair`) la ricerca dei `.git` non trova niente, perché il `.git` del main è una cartella; `git worktree remove P` esce con 0 e cancella `main/.git`, cioè il repository. (d) Con `outer/inner` elencato e cancellato con `rm -rf`, `git worktree remove outer` esce con 0 senza perdere niente. (e) Una cartella semplice a un percorso che Git elenca `prunable`: `wt sync --all` la salta con 0 e `git worktree remove` la rifiuta con 128. (f) Una visita di `Remove` su un worktree in cui un altro processo crea e cancella file ha dato «cannot read … No such file or directory» 3 volte su 300 |
| E55 | Fase 6, Git 2.56.1 (piano del lotto 6f, ICH-703). Righe di `info/exclude` lette con `git check-ignore -q --no-index` | Una riga che comincia con `#` a colonna 0 è un commento, anche `# BEGIN wt-sync`; con uno spazio prima di `#` è un pattern (` # e` nasconde il file ` # e`). Git toglie il CR finale di una riga (`/b` seguito da CRLF nasconde `b`) e salta un BOM UTF-8 all'inizio del file, anche davanti a un commento. `wt` riconosce così i confini del suo blocco e i pattern: confini solo a colonna 0, CR finale e BOM iniziale ignorati |
| E56 | Fase 6, Git 2.56.1 (review mirata della PR #18, ICH-703). `git check-ignore -q --no-index -- <percorso>` con righe di `info/exclude` equivalenti | Una riga `memory` senza ancora, `/memory ` con uno spazio finale e `/memory` escludono `memory`, con la cartella presente o assente; `/memory/` lo esclude solo se la cartella esiste. Conta anche `.gitignore`. `-z` vale solo con `--stdin` («-z ha senso solo con --stdin»); `--literal-pathspecs` è rifiutato con 128 («magic specificatore percorso non supportato»); un `:` iniziale è letto come «magic» (`:top` esce con 1), `./:top` esce con 0; `*`, `?` e `[` nel percorso restano letterali (`a*b` sì, `axb` no). `wt init` chiede quindi un percorso per volta, con `./` davanti, e legge il codice di uscita |
| E57 | Fase 6, Claude Code 2.1.353, Git 2.56.1, Unison 2.54.0, gem `wt-sync` 0.1.0 installata (verify del lotto 6g, ICH-782). Repository temporaneo con `wt init`, due worktree `wa` e `wb` creati da `git worktree add` (registrati dall'hook `post-checkout` vero), `wt hooks install --local`; sessioni `claude -p --model sonnet --setting-sources project,local` avviate nel main, con un `wt` di appoggio che registra ogni hook (`test/verify/claude-code-setup.sh` e `claude-code.sh`) | 1) Due sessioni in parallelo entrano in `wa` e in `wb` con `cd` e creano ognuna un file di `memory/` con il tool `Write`: l'hook `Stop` parte con il `cwd` del worktree della sessione, esce con 0, e i due file arrivano nelle tre repliche. 2) Una sessione in `wa` cambia la stessa riga di `memory/a.md` nell'hub e in `wa`: il primo `Stop` esce con 2 e il modello riceve `[wt hook stop]: wt: the shared files have 1 open entry that this session was not told about …` con la riga `[CONFLICT]`; il secondo `Stop` della stessa sessione esce con 0 e una riga `systemMessage`; le due versioni restano. 3) Con il conflitto aperto, una sessione nel main esegue `git worktree remove .claude/worktrees/wb`: `PreToolUse` esce con 2, il risultato del tool è `PreToolUse:Bash hook error: [wt hook pre-tool-use]: wt: blocked this command: 'wt sync --all' exited with 10 …` con la riga `action:`, e `wb` resta; nella stessa sessione `SessionStart` esce con 0 e `Stop` ferma il turno una volta, perché la sessione è nuova (D10). 14 prove su 14 |
| E58 | Dopo la v1, Git 2.56.1, Claude Code 2.1.354, gem `wt-sync` 0.2.0 installata (primo uso di `wt` in questo repository, 2026-12-22) | 1) In un repository temporaneo `CLAUDE.md` è tracciato in un commit vecchio, poi tolto dall'indice e ignorato in `info/exclude`: `git checkout` del commit vecchio sovrascrive il file ignorato senza avviso ed esce con 0, e il ritorno al branch cancella il file. 2) Gli hook scritti da `wt hooks install --local` valgono nella sessione di Claude Code già aperta, senza riavvio: `git worktree remove` dal tool Bash ha portato nell'hub un file che esisteva solo nel worktree |
| E59 | Preparazione della fase 7, `wt` 0.2.0, Unison 2.54.0, Git 2.56.1 (2026-12-22). Un percorso `docs` aggiunto a `config.yml` di una coppia che esiste già, poi tolto, poi rimesso, ogni volta con `wt init` e `wt sync --all` | (a) Aggiunto: arriva nel worktree, codice 0. (b) Tolto: i file restano nelle due repliche e tornano visibili a Git (`?? docs/`); `git worktree remove` rifiuta il worktree. (c) **Un file di `docs` cancellato nel worktree mentre `docs` non è condiviso, poi `docs` rimesso: `wt sync --all` cancella il file anche nell'hub, codice 0**, perché gli archivi della coppia tengono la base vecchia. (d) Come (c), con tutta la cartella cancellata: `confirmbigdel` ferma con 20, niente cambia |
| E60 | Fase 7, Git 2.56.1 (piano di ICH-800, 2026-12-22). `git diff --no-index` su due file, con una configurazione ostile dell'utente | (a) **Con `core.autocrlf = true` due file che differiscono solo nei fine riga risultano uguali: nessun output e codice 0**, anche con `--no-ext-diff --no-textconv --no-color --text`. (b) `GIT_DIFF_OPTS=--unified=0` prevale su `--unified=3`. (c) `diff.noprefix` cambia i prefissi delle intestazioni; il file `attributes` in `$XDG_CONFIG_HOME/git/` e il `.gitattributes` del repository della directory corrente valgono anche con `--no-index` (`* -diff` dà `Binary files … differ`). (d) Un file mancante esce con 1, come due file diversi, con stdout vuoto: solo gli hunk distinguono i due casi. (e) Con `GIT_DIR=/dev/null`, `GIT_CONFIG_GLOBAL=/dev/null`, `GIT_CONFIG_NOSYSTEM=1`, `GIT_ATTR_NOSYSTEM=1`, `-c core.attributesFile=/dev/null` e senza `GIT_DIFF_OPTS`, `GIT_EXTERNAL_DIFF` e `GIT_ATTR_SOURCE` l'output non cambia. (f) `GIT_TRACE=1` scrive su stderr anche quando il confronto riesce |
| E61 | Fase 7, Unison 2.54.0 (ICH-801, 2026-12-22). Il numero di `items transferred` nella riga `Synchronization complete`, con `-fastcheck false` | (a) Creazione, modifica, cancellazione, permessi diversi, cartella vuota e merge contano 1 ciascuno. (b) **Una cartella nuova conta 1 con tutto il suo contenuto**: il numero non è quello dei file. (c) Nessun cambio, solo la data diversa, oppure lo stesso cambio sui due lati: nessun riepilogo, `Nothing to do: …`. (d) Un conflitto ripetuto dà ogni volta `0 items transferred`. (e) Dopo un merge pulito la seconda esecuzione non ha riepilogo |
| E62 | Fase 7, Git 2.56.1 (ICH-809, 2026-12-22). Salvare i file condivisi in un repository Git privato: `git add` e `git fast-import` | (a) **`git add` non salva i byte del file**: con `* text eol=lf` nel `.gitattributes` del progetto, `a\r\n` diventa `a\n`. `git fast-import` prende i byte dallo stdin e non legge né attributi né `.gitignore`. (b) Con le protezioni predefinite `fast-import` rifiuta con 128 un nome come `memory/git~1`; con `core.protectNTFS=false` e `core.protectHFS=false` lo accetta, insieme a nomi non UTF-8, con spazi, tab e barre rovesciate. Un link simbolico di nome `.gitmodules` resta rifiutato. (c) **Un nome con un a capo fuori dalle virgolette in stile C finisce il comando**, e il resto del nome è letto come il comando dopo. (d) **`M memory/x/y` seguito da `D memory/x` esce con 0 e il commit non ha nessuno dei due**: le cancellazioni vanno prima. (e) Uno stream tagliato fra due comandi esce con 0 e salva la metà letta; con `feature done` esce con 128 e il riferimento non si muove. Ogni 128 lascia un file `fast_import_crash_<pid>`. (f) `$XDG_CONFIG_HOME/git/attributes` con `-diff` cambia `git log -p` anche con `GIT_CONFIG_GLOBAL=/dev/null`: serve `core.attributesFile=/dev/null`. `GIT_DEFAULT_REF_FORMAT` ereditata cambia il formato del repository nuovo. (g) Costi sui file di questo progetto (ext4): 16 ms per salvataggio, 35 ms con `core.fsync=all`, 4–5 ms quando non c'è niente da salvare. Sul comando intero, con un worktree: `wt sync --all` a vuoto passa da circa 180 ms a 190–195 ms, con un cambio da circa 183 ms a 220–227 ms |
| E63 | Fase 7, Git 2.56.1 (ICH-809, 2026-12-22). `git gc` su `history.git` | (a) 1000 versioni: 19 MB prima, 0,8 MB dopo, mezzo secondo. (b) Quattro lettori con `git log -p` durante `git gc`: 180 letture, nessun errore. (c) Un oggetto rovinato: `gc` esce con 128 e non perde oggetti. (d) Senza il riferimento `gc` esce con 0 e tratta tutte le versioni come irraggiungibili: le tiene per due settimane, la scadenza predefinita. `wt compact` controlla il riferimento prima. (e) **I lock lasciati da un Git ucciso**: con `refs/heads/main.lock` ogni `fast-import` dopo fallisce; con `packed-refs.lock` `gc` stampa `fatal` ma esce con 0; con `objects/info/commit-graph.lock` esce con 128, e con `gc.writeCommitGraph=false` non lo usa |
| E64 | Fase 7, Unison 2.54.0 (ICH-803, 2026-12-22). Un percorso `docs` tolto e poi rimesso (E59), con un'esecuzione in più prima di quella normale: `-path docs`, una directory `UNISON` nuova e vuota, senza `-merge` | (a) **Con archivi vuoti Unison non cancella e non sovrascrive**: copia i file che mancano da un lato, anche una cartella intera, e salta quelli diversi (`contents changed on both sides`), codice 1. (b) L'esecuzione dopo, con gli archivi della coppia, usa ancora la base vecchia: un file cambiato da un lato si propaga, uno cambiato sui due lati riceve il merge con la base, uno cambiato sulle stesse righe resta in conflitto. (c) Un file cancellato in un percorso rimasto condiviso resta cancellato; una cancellazione fatta dopo il ritorno si propaga. (d) Una cartella diventata file da un lato è saltata al primo passaggio (`conflicting updates`), ma il secondo la propaga e cancella i file della cartella nell'altra replica, codice 0. (e) Con archivi vuoti un file illeggibile ferma tutta l'esecuzione con 3, mentre con gli archivi della coppia è un solo percorso saltato. (f) Se una replica ha perso tutti i percorsi condivisi, il primo passaggio le ridà dei file, e la regola su `confirmbigdel` (sezione 4) non la riconosce più: le esecuzioni sui percorsi rimasti condivisi vanno prima. (g) Nella simulazione (E34) con archivi vuoti un file con i permessi cambiati da un lato solo è `properties changed on both sides`, e una cartella diventata file è `conflicting updates`; sulla copia degli archivi della coppia il primo è un `would update`, ma un file che manca da un lato è una cancellazione. Servono tutte e due: le copie dalla prima, il resto dalla seconda, solo per i percorsi che ci sono dai due lati |
| E65 | Fase 7, Git 2.56.1 (ICH-802, 2026-12-22). `git var GIT_EDITOR` | Stampa, in quest'ordine, `GIT_EDITOR`, `core.editor`, `VISUAL` (solo se `TERM` c'è e non è `dumb`), `EDITOR`, oppure `vi`; il valore può avere argomenti (`code -w`), e Git lo avvia con una shell. Con `TERM=dumb` o senza `TERM`, e senza `GIT_EDITOR`, `core.editor` ed `EDITOR`, non stampa niente ed esce con 1. In una sessione di Claude Code `GIT_EDITOR` vale `true` |
| E66 | Fase 8, Unison 2.54.0 (ICH-808, 2026-12-23). Una replica cambia mentre l'helper di merge gira, con `-merge` e un helper che esce con 0 | (a) **Cambia il worktree: Unison pubblica il merge nell'hub, poi controlla il worktree e si ferma.** Codice 3; su stdout `Failed [memory/a.md]: Destination updated during synchronization` e, sulla riga dopo, `The contents of file memory/a.md have been modified`; stderr finisce con `Error: Internal error: New archives are not identical.` e `Retaining original archives.  Please run Unison again to bring them up to date.`. Nessun riepilogo e nessuna riga `failed:` o `skipped:`: stderr nomina ogni percorso saltato quando lo incontra, con `[CONFLICT] Skipping <path>` o `[ERROR] Skipping <path>` e il motivo sulla riga dopo, rientrato di due spazi, e prima dice quanti sono (`1 items will be synced, 7 skipped`); gli altri percorsi falliti hanno la loro riga `Failed […]` su stdout. Gli archivi restano quelli di prima, gli altri file sono già trasferiti, e nel worktree resta il temporaneo di E67. (b) La stessa riga `New archives are not identical` arriva quando il worktree non si può scrivere (`chmod 555`): lì il motivo è `Error in copying locally:` e `Permission denied [open(…)]`. (c) Cambia l'hub: Unison lo controlla per primo, non pubblica niente ed esce con 2, con il riepilogo e `failed:`. (d) **Due merge pubblicati solo nell'hub, uno dopo l'altro, tolgono la base dal backup** (`maxbackups`, default 2): il merge dopo non ha `.unison.mergearch-<nome>`. Con `-maxbackups 3` la base resta, e il merge dopo unisce le righe lontane. (e) Una riga che l'agente toglie durante il merge torna all'esecuzione dopo: l'hub ha già la versione vecchia del worktree. (f) Con l'helper che, dopo aver scritto `NEW`, confronta i file delle repliche con le copie `.unison.merge1-` e `.unison.merge2-` ed esce con uno stato diverso da 0 se uno è cambiato, Unison esce con 2 e lascia intatte le repliche e gli archivi. Con una scrittura in un istante casuale del merge il caso (a) scende da 72 a 3 volte su 80: restano gli istanti dopo il confronto. (g) Lo stesso contenuto riscritto non è un cambio; i permessi cambiati sì. (h) Un programma che apre il file un istante prima che Unison lo sostituisca con una rinomina scrive nella copia vecchia, già tolta dalla cartella: Unison esce con 0 e la scrittura si perde. Con un agente che scrive appena l'helper è uscito, 1 volta su 60, con questa versione di `wt` e con la 0.2.1 |
| E67 | Fase 8, Unison 2.54.0 (ICH-808, 2026-12-23). Un file cambia mentre Unison lo copia, senza merge, e i temporanei che restano | (a) Codice 2, con riepilogo e `failed:`. Destinazione cambiata, creata o cancellata: `Destination updated during synchronization` e, sulla riga dopo, `The contents of file <path> have been modified`, `The {file,directory,symlink} <path> has been {created,modified,deleted}` o `The properties of … have been modified`. Sorgente cambiata: `The source file <percorso assoluto>` e, sulla riga dopo, `has been modified during synchronization.  Transfer aborted.`. Sorgente sparita: `Error in copying locally:` e `<percorso assoluto>: No such file or directory`. Le righe `Failed […]` seguono un ritorno a capo CR dell'avanzamento, non un LF. (b) Resta il temporaneo `.unison.<nome>.<hash>.unison.tmp`, accanto alla destinazione: per una cartella nuova è una cartella, con i permessi dell'originale; per un percorso condiviso di primo livello sta nella radice della replica, e `git status` lo mostra. `<hash>` sono le 32 cifre dell'archivio `ar<hash>` della coppia per quella replica. Un nome più lungo di circa 60 byte è tagliato e seguito da altre 32 cifre. (c) Unison non propaga questi nomi (E32) e toglie il temporaneo solo quando ricopia lo stesso file: dopo un conflitto, o quando le repliche sono già uguali, resta anche con 0. (d) Una cartella senza il permesso di scrittura non si sposta in un'altra cartella (`EACCES`), nemmeno dal proprietario |

Correzioni di questa revisione:

1. Stato isolato per generazione della coppia (sezioni 2, 4, 8; T20).
2. Inneschi: hook Git `post-checkout` e `PreToolUse` su `Bash` al posto di `WorktreeCreate` e `WorktreeRemove`; comando `wt attach` (sezioni 3, 8, 9; T27, T28).
3. Allowlist: regola sulla directory dei worktree e lista del progetto di riferimento (sezione 4; T30).
4. `merge` al posto di `mergebatch` (sezione 5).
5. Mappa dei codici di uscita di Unison (sezioni 3 e 5; T31).
6. `fastcheck = false` (sezione 4; T29).
7. Residui di un merge interrotto (sezione 7; T26).

Non provato: l'interruzione durante il salvataggio degli archivi; `ignore` sui nomi `.unison.merge*`; le sessioni in background di Claude Code.

Decisione dell'utente del 2026-12-12: il merge automatico (fase 4) resta nella v1. Le correzioni 4, 5 e 7 e i test T07, T10, T14, T21, T26 e T31 sono quindi parte della v1.

Prerequisiti del progetto di riferimento, fuori dal perimetro di `wt`: togliere le risorse dal tracciamento prima di `wt init`, che rifiuta i percorsi tracciati; decidere storia e trasporto fra le macchine; cambiare le istruzioni che oggi committano queste risorse. `info/exclude` è locale a ogni clone.

## 15. Revisione 3: integrazione del piano di progetto (2026-12-12)

Questa revisione integra `WT_IMPLEMENTATION_PLAN.md`, il piano di progetto Ruby: descrizione del progetto (sezione 1), comandi con priorità e opzioni (sezione 3), struttura della gem e roadmap in 9 fasi (sezione 10). I requisiti di sincronizzazione delle sezioni 1–9 non cambiano.

Dove i due documenti erano diversi vale la scelta dell'ultima colonna:

| Punto | Specifica (revisione 2) | Piano di progetto | Scelta |
|---|---|---|---|
| Linguaggio | Preferenza per Python 3, Bash accettabile | Ruby 3.4+, RubyGems, `OptionParser`, Minitest | Ruby 4, con Ruby 4.0.7 di mise: decisione dell'utente. |
| Configurazione | `config.json`, chiavi in camelCase | YAML | `config.yml`, chiavi in snake_case. |
| Argomento di `wt resolve` | `<conflict-id>` | `<file>`, con `--worktree` se ambiguo | `<file>`; l'identificativo resta nel registro, in `wt conflicts` e nel JSON. |
| Applicazione di una soluzione | `--file <resolved-file>` | `--apply <merged-file>` | `--apply`. |
| `wt resolve <file>` senza opzioni | Non definito | Non definito | Mostra lo stato e le azioni possibili; non cambia niente. |
| `--root` e `--local` | Vietata la sovrascrittura unilaterale per aggirare un conflitto | Scelta esplicita di una versione | Ammesse come scelta esplicita: stessi controlli di freschezza e di scrivibilità di `--apply` (non quelli dei marcatori e della sintassi: la versione scelta si copia com'è; ICH-782), versione scartata conservata, uso limitato nel protocollo di `CLAUDE.md`. |
| `wt attach` | Presente (correzione 2) | Assente | Resta, con priorità P0: lo chiama l'hook `post-checkout`. |
| Fasi | 6 passi | 9 fasi con priorità | Le 9 fasi; ogni test T01–T31 è assegnato a una fase. |
| `wt sync --dry-run` | Assente | Presente | Presente, con la forma provata nella prova E11. |
| `wt watch` | Estensione futura | P2 | P2. |

Confermate dall'utente il 2026-12-12: le tre scelte su `wt resolve`, cioè l'argomento `<file>`, il comportamento senza opzioni e i limiti di `--root` e `--local`.

## 16. Revisione 4: rifinitura del piano con l'utente (2026-12-12)

Questa revisione registra l'intervista di rifinitura del piano: 23 decisioni dell'utente e 9 scelte tecniche. L'utente ha confermato insieme le prime 22 decisioni e le scelte tecniche; la decisione D23 è arrivata dopo, lo stesso giorno. Due prove nuove le sostengono: E12 ed E13 (sezione 14).

Fatti controllati il 2026-12-12 per le decisioni sul nome: su RubyGems.org la gem `wt` esiste dal 2018 («A simple gem for web tracking»); il pacchetto Arch `extra/worktrunk` 0.81.0 installa `/usr/bin/wt`, un altro strumento per i worktree Git; sulla macchina di sviluppo non c'è nessun comando `wt`; il nome `wt-sync` è libero su RubyGems.org.

### Decisioni dell'utente

| N. | Tema | Decisione | Sezioni corrette |
|---|---|---|---|
| D1 | Nome del comando | Resta `wt`. Il conflitto con worktrunk nasce solo se l'utente lo installa. | 1 |
| D2 | Nome della gem | `wt-sync`; il comando installato resta `wt`. | 1, 10, 12 |
| D3 | Pubblicazione | Nessuna pubblicazione su RubyGems.org nella v1: installazione dalla cartella del progetto. La pubblicazione è un passo separato, che decide l'utente. | 10, 12 |
| D4 | Identità di una generazione | File marcatore `wt-pair-id` in `.git/worktrees/<nome>/`, con una eccezione scritta nel requisito di centralizzazione. | 1, 2, 8; E13 |
| D5 | File con merge automatico | Tutti i file di testo, non solo `*.md`. Alternative scartate: solo `*.md`; lista configurabile. | 5; E12; T32 |
| D6 | Controllo dopo il merge | Per `.json`, `.yml` e `.yaml` l'helper controlla la sintassi del risultato; un risultato non valido diventa un conflitto. | 5; T33 |
| D7 | Hook nella v1 | Quattro inneschi: Git `post-checkout`, `PreToolUse` su `Bash`, `SessionStart`, `Stop`. A P1: `PreToolUse` su `Edit` e `Write`, `PostToolUse`, `SessionEnd`, launcher. | 9, 10 |
| D8 | Installazione degli hook | Comando `wt hooks install`: scrive in `~/.claude/settings.json`; con `--local` scrive in `.claude/settings.local.json` del progetto. Alternativa scartata: un blocco JSON da copiare a mano. | 3, 9; T36 |
| D9 | Blocco di `git worktree remove` | Qualsiasi conflitto o errore, anche di un altro worktree, blocca ogni rimozione. L'hook non ricava il bersaglio dal comando. | 9 |
| D10 | `Stop` con un conflitto | L'hook ferma il turno una volta per conflitto; ai turni successivi solo un promemoria. | 9; T37 |
| D11 | Lingua | Messaggi, help e README in inglese. Il piano, `CLAUDE.md` e la memoria del progetto restano in italiano. | 1, 5, 12 |
| D12 | Piattaforme | Provato su Linux; macOS previsto ma non provato. Nessun test su macOS blocca la v1. | 1, 12 |
| D13 | `wt add` | Passa a P1: nella v1 i worktree si creano con `git worktree add`, e l'hook chiama `wt attach`. | 3, 8, 10 |
| D14 | Worktree non registrato | `wt sync --all` lo registra da solo se non contiene file divergenti; altrimenti lo segnala e serve `wt attach <path>`. | 3, 6, 7, 8, 9; T34 |
| D15 | Coppie ritirate | `wt` cancella la directory `pairs/<pair-id>/` subito dopo la rimozione del worktree. Alternative scartate: dopo 7 giorni; mai, fino a `wt prune`. | 3, 8; T35 |
| D16 | Priorità delle opzioni | A P1: `wt sync --no-merge`, `wt sync --path`, `--verbose`, `wt resolve --merge`, `wt resolve --abort`. `wt sync --dry-run` resta P0. | 3, 5, 10; T38 |
| D17 | CI | Nessuna CI nella v1: la suite completa passa in locale prima di ogni PR. La CI diventa una issue dopo la v1. | 10 |
| D18 | Milestone su Linear | Una milestone per ogni fase della roadmap: 9. | — |
| D19 | Dimensione delle issue | Una issue per comando o per componente: da 2 a 4 per fase, circa 20 per la v1. Un lotto raggruppa le issue di una fase o di mezza fase. | — |
| D20 | Creazione delle issue | Una fase per volta: subito le issue delle fasi 1 e 2; le issue di ogni fase successiva quando la fase precedente è chiusa. | — |
| D21 | File di Claude di questo progetto | Tracciati in Git finché `wt` non funziona. | — |
| D22 | Repository su GitHub | `ichelema/wt`, creato privato dopo la conferma del piano. L'utente lo ha reso pubblico (confermato il 2026-12-24). | — |
| D23 | Installazione e `PATH` | `wt` non dipende da mise né da un altro gestore di versioni: chi riceve la gem non deve usarli. L'installazione è quella classica di RubyGems, una per ogni versione di Ruby in cui serve `wt`. Gli hook chiamano `wt` con il solo nome. Alternative scartate: uno script di avvio in `~/.local/bin`; il backend `gem:` di mise; il percorso assoluto dentro gli hook. | 9, 12 |

### Scelte tecniche confermate dall'utente

1. Un file è «di testo» se le tre versioni sono UTF-8 valido e senza byte nulli; ogni altro file diventa un conflitto, senza merge (sezione 5).
2. L'helper di merge e gli adattatori degli hook sono comandi interni di `wt` (`wt merge-helper`, `wt hook <evento>`): la gem installa un solo eseguibile (sezioni 3 e 10).
3. `wt hooks install` è P0, nella fase 6. Conserva gli hook presenti e si può ripetere. Nella v1 non esiste un comando che li toglie (sezione 9).
4. `--local` scrive nel main worktree. Una sessione avviata dentro un worktree non legge quel file: limite noto (sezione 9).
5. Anche la coppia di un worktree rimosso direttamente con Git viene cancellata subito; le copie dei conflitti aperti restano in `conflicts/` (sezione 8).
6. In questo progetto `.claude/settings.local.json` resta fuori da Git, con una riga in `.gitignore`.
7. Il gemspec non dichiara una licenza finché la gem non è pubblica (sezione 10).
8. Test di accettazione nuovi: T32–T38 (sezione 11), assegnati alle fasi 3–6 (sezione 10).
9. La suite prova gli hook con `wt hook <evento>` e un JSON di ingresso; la visibilità reale in Claude Code si prova nel verify del lotto (sezione 11).

Precisazione della decisione D14, scritta nella sezione 8: un worktree entra da solo solo se ogni suo file condiviso esiste nell'hub con lo stesso contenuto. Un file presente solo nel worktree richiede `wt attach`, come un file diverso.
