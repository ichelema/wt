---
name: rilascio
description: Regole di wt per il rilascio con trinity:github-pr-release (controlli prima del bump, Gemfile.lock con la versione nuova, gem non pubblicata). Usala insieme a trinity:github-pr-release quando l'utente chiede un rilascio, un bump di versione o il tag.
---

# Rilascio di wt

Il flusso è quello della skill `trinity:github-pr-release`. Questo file aggiunge le regole del
progetto ai suoi passi.

- **Verifica** (passo 3): i controlli della regola «Prima della PR e dopo ogni round di fix della
  review» di `CLAUDE.md`.
- **Lockfile** (passo 6, prima di `git bumpversion <X.Y.Z>`): lo script cambia solo
  `lib/wt/version.rb`, l'unico file con la versione, e `CHANGELOG.md`. Non aggiorna
  `Gemfile.lock`, e il primo `bundle exec` dopo il bump vi riscrive `wt-sync (X.Y.Z)` e sporca
  l'albero. Dopo i controlli, cambia a mano le due righe `wt-sync (…)` di `Gemfile.lock` con la
  versione nuova e crea il commit `chore(release): lock wt-sync X.Y.Z in Gemfile.lock`. Fra quel
  commit e `git bumpversion` non eseguire Bundler, che le riporterebbe alla versione vecchia
  (rilascio v0.2.0).
- **Pubblicazione** (passo 7): il rilascio finisce con la GitHub Release. La pubblicazione della
  gem su RubyGems.org non ne fa parte.
