# Bobine

Un magnéto à bande qui joue les radios du monde. App macOS native (Swift, macOS 12.3 et plus, Apple Silicon et Intel), et [version Ubuntu](#ubuntu) (GTK 3).

![Bobine : on choisit un genre, SomaFM se feuillette page après page, le son se coupe pendant que la bande tourne, l'enregistrement part 2 minutes plus tôt et se réécoute sur l'étagère](docs/bobine.gif)

- **COUPER LE SON** : la grosse touche. La radio et la bande continuent de tourner.
- **REC** : enregistre en remontant jusqu'à 2 minutes avant l'appui. Le repère orange de la bande règle ce recul.
- **Genres** : SomaFM (toutes ses chaînes), ambient, dark ambient, drone, industrial, gothic, jazz, techno… Les longues listes se feuillettent par pages de 24.
- **BANDES** : l'étagère des enregistrements. Réécouter sur le magnéto, exporter en WAV ou M4A, effacer (vers la corbeille), ou glisser une boîte vers une autre app.
- **Afficheur** à segments : la station et le morceau défilent, le compteur donne la mémoire ou la durée enregistrée.

| | |
|---|---|
| Espace | écouter, couper le son, le rendre |
| R | enregistrer / arrêter et garder |
| ← → | station d'avant, d'après |
| B | ouvrir ou fermer l'étagère |
| Échap | arrêter la lecture d'une bande |

Les enregistrements vont dans `Musique/Bobine`, en WAV 24 bits. Le volume et la coupure n'y changent rien.

```bash
bash build_app.sh --install
```

## Ubuntu

Même façade, mêmes touches, même bande de 2 minutes, pour Ubuntu (essayée sur 26.10, prévue pour 22.04 et plus). Le code est dans `linux/` (Python, GTK 3, ffmpeg, PulseAudio ou PipeWire).

```bash
bash linux/build_deb.sh --install
```

Pour essayer sans installer : `linux/bobine.sh`. Le volume se règle aussi à la molette, et Ctrl+Q quitte. `bobine --selftest` et `--selftest-reseau` existent aussi.

## Contrôles

`Bobine --selftest` contrôle la bande, l'enregistrement et l'afficheur. `--selftest-reseau` essaie les genres sur le vrai réseau. Annuaire : [Radio Browser](https://www.radio-browser.info), et la liste officielle de [SomaFM](https://somafm.com), radio sans publicité financée par ses auditeurs. La radio et le cadran viennent de [Brume](https://github.com/obareau/brume). Licence MIT.

Un enregistrement reste soumis aux droits de l'œuvre diffusée.
