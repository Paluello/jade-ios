# Jade

Jade è un'app musicale nativa per iPhone e iPad per chi ascolta la propria musica da [Jellyfin](https://jellyfin.org).

- **Prima di tutto un client Jellyfin:** libreria, player, playlist e un offline che funziona davvero.
- **Con Jade-Server (facoltativo):** cerca un album che non hai, richiedilo e ritrovalo in libreria poco dopo. Vedi [jade-server](https://github.com/Paluello/jade-server).

> Stato: in sviluppo, fase 0 (fondamenta). Non ancora utilizzabile.

## Requisiti

- iOS / iPadOS 26
- Jellyfin 10.10 o successivo

## Sviluppo

Il progetto Xcode si genera con [XcodeGen](https://github.com/yonaskolb/XcodeGen):

```bash
brew install xcodegen
xcodegen generate
open Jade.xcodeproj
```

La logica (client Jellyfin, database, sincronizzazione) vive nel pacchetto `Packages/JadeKit` e si testa senza simulatore:

```bash
cd Packages/JadeKit && swift test
```

Progetto e scelte: [docs/design.md](docs/design.md).

## Licenza

[MPL-2.0](LICENSE).
