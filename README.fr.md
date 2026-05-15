# package-cooldown

Skill Claude Code qui protège tout projet Node.js ou Python contre les attaques
de la chaîne d'approvisionnement des paquets — celles qui ont touché
`tj-actions`, `polyfill.io`, `tanstack`, `coa`, `ua-parser-js`, et bien d'autres.

L'idée centrale est simple : **la plupart des versions malveillantes ne restent
en ligne que quelques heures avant d'être détectées.** Refuser d'installer tout
paquet publié dans les 7 derniers jours élimine entièrement la fenêtre d'attaque.

Ce skill épingle aussi les versions exactes, bloque les scripts d'installation
non autorisés (`postinstall`), régénère les lockfiles, et audite Renovate /
Dependabot pour que la protection survive à chaque mise à jour future.

## Démarrage rapide

```text
/package-cooldown
```

Le skill exécute un parcours interactif :

1. **Diagnostic** — audit en lecture seule de l'épinglage actuel, de l'état du
   lockfile et de la configuration Renovate/Dependabot.
2. **Garde-fous au niveau machine** — `~/.npmrc`, `~/.bunfig.toml`, config pnpm,
   `~/.config/pip/pip.conf`, mode `paranoid` de mise.
3. **Garde-fous au niveau projet** — versions exactes dans `package.json` /
   `pyproject.toml`, règles dans `pnpm-workspace.yaml`, génération d'`uv.lock`.
4. **Réinstallation propre** — suppression de `node_modules` + lockfile,
   réinstallation, commit du nouveau lockfile qui reflète vraiment les versions
   épinglées.
5. **Rapport** — synthèse structurée avant/après.

## Ce que ça bloque

| Vecteur d'attaque                                | Parade                                       |
|--------------------------------------------------|----------------------------------------------|
| Nouvelle version malveillante fraîchement publiée | Cooldown sur l'âge (`minimumReleaseAge`)     |
| Charge utile `postinstall` à l'installation       | `ignore-scripts`, `allowBuilds`, `enableScripts: false` |
| Dépendance transitive remplacée par une URL git   | pnpm `blockExoticSubdeps`                    |
| Régression de la preuve de confiance (signé → non signé) | pnpm `trustPolicy: no-downgrade`     |
| `^`/`~` qui réintroduisent de nouvelles versions  | `save-exact=true`, `rangeStrategy: pin`      |
| Lockfile altéré en CI                             | Lockfile commité + `--frozen-lockfile`       |
| Dépendances Python non épinglées                  | `uv.lock` + hashes SHA256 / `--require-hashes` |
| Runtime non épinglé (Node, Python)                | Versions exactes dans `mise.toml` + `paranoid = true` |
| Mises à jour futures fusionnant des paquets neufs | Renovate `minimumReleaseAge: "7 days"`       |

## Gestionnaires de paquets pris en charge

| Gestionnaire   | Cooldown natif sur l'âge                       | Blocage `postinstall`                       |
|----------------|------------------------------------------------|---------------------------------------------|
| **pnpm v10+**  | OUI — `minimumReleaseAge` (en minutes)         | OUI — liste blanche `allowBuilds` vide par défaut |
| **bun**        | OUI — `minimumReleaseAge` (en secondes)        | OUI par défaut — seules les `trustedDependencies` s'exécutent |
| npm 11         | NON — `min-release-age` est lu mais ignoré     | À activer : `ignore-scripts=true`           |
| yarn berry v4  | NON (utiliser un proxy Verdaccio)              | OUI — `enableScripts: false`                |
| yarn v1        | NON (hérite de `.npmrc`)                       | À activer : `ignore-scripts=true`           |
| uv / pip       | NON (utiliser `uv.lock` + hashes)              | sans objet (les wheels n'exécutent pas de scripts JS) |
| mise           | NON                                            | sans objet (utiliser `paranoid = true`)     |

## Arborescence

```text
package-cooldown/
  SKILL.md                Guide principal chargé par /package-cooldown
  README.md               Version anglaise
  README.fr.md            Vous êtes ici
  scripts/
    cooldown.sh           Point d'entrée principal (compatible bash/zsh/fish)
    lib.sh                Helpers — logs, chemins de config, vérifs de version
    merge_config.py       Fusion atomique et idempotente des fichiers de config
```

## Utilisation en ligne de commande

Les scripts peuvent être appelés directement, sans passer par le skill :

```bash
# Appliquer un cooldown de 7 jours à tous les gestionnaires détectés
bash scripts/cooldown.sh --days 7 --non-interactive

# Cibler certains gestionnaires
bash scripts/cooldown.sh --days 7 --manager bun,pnpm,uv

# Prévisualiser sans rien écrire
bash scripts/cooldown.sh --days 7 --dry-run

# Mode silencieux pour les logs CI
bash scripts/cooldown.sh --days 7 --quiet --non-interactive
```

Gestionnaires supportés : `npm pnpm yarn pip uv bun deno cargo go conda`.
Ceux qui ne sont pas dans le `PATH` sont ignorés avec un avertissement, jamais
une erreur bloquante. Si stdin n'est pas un TTY (CI, agents, pipes), le mode
non-interactif est activé automatiquement.

## Principes de conception

- **Écritures atomiques** — chaque écriture passe par un fichier temporaire +
  `os.replace()`, donc un crash ne laisse jamais un fichier à moitié écrit.
- **Idempotent** — exécuter le skill deux fois donne le même résultat. Les
  lignes existantes, commentaires et tokens d'authentification sont conservés.
- **Permissif** — les gestionnaires non installés sont ignorés, jamais une
  erreur. Cargo, Go et conda sont rapportés avec leurs mitigations disponibles
  (aucun cooldown natif n'existe pour ces écosystèmes en 2026).
- **Indépendant du shell** — fonctionne depuis bash, zsh, fish, et n'importe
  quel harnais d'agent grâce au shebang `#!/usr/bin/env bash`.
- **Défense en profondeur** — combine quatre couches : cooldown sur l'âge,
  épinglage exact, blocage des scripts d'installation, et politiques de
  confiance.

## Optionnel : scan des PR avec Socket Basics

Pour les projets sur GitHub, le skill peut aussi générer un fichier
`.github/workflows/socket-basics.yml` qui exécute
[Socket Basics](https://github.com/SocketDev/socket-basics) sur chaque PR
modifiant `package.json`, un lockfile, ou un manifeste Python. Cela complète le
cooldown : le cooldown empêche les versions malveillantes fraîches d'arriver
dans `node_modules`, Socket Basics signale les problèmes dans le code qui a
réellement été installé (SAST, détection de secrets, accessibilité des
dépendances).

Le template inclut des améliorations par rapport à celui par défaut : action
épinglée par SHA, filtres `paths` couvrant tous les lockfiles gérés par ce
skill, bloc `concurrency` pour annuler les runs obsolètes, et `fetch-depth: 0`
pour que Socket voie des diffs de dépendances exacts.

Nécessite une [clé API Socket](https://socket.dev/dashboard).

## Pourquoi c'est important

Quand un paquet est compromis sur le registre — `tj-actions/changed-files` en
mars 2025, `polyfill.io` en juin 2024, `ua-parser-js` en 2021 — la version
malveillante reste généralement en ligne **de 2 à 24 heures** avant que Socket,
Snyk, Aikido ou npm lui-même ne la retire.

Si votre `npm install` s'exécute pendant cette fenêtre, le malware atterrit dans
`node_modules`, exécute son script `postinstall`, et commence à exfiltrer vos
secrets avant qu'aucune relecture humaine n'ait lieu.

Un cooldown de 7 jours referme cette fenêtre pour tous les incidents présents
et futurs.

## Licence

MIT.
