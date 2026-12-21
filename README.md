<p align="center">
  <img src="docs/images/icon.png" width="128" height="128" alt="Icona di Jade: una J gialla su fondo nero">
</p>

<h1 align="center">Jade</h1>

<p align="center">
  La tua musica da Jellyfin, su iPhone e iPad.<br>
  Un player nativo, veloce e pensato per funzionare anche senza rete.
</p>

<p align="center">
  <a href="https://github.com/Paluello/jade-ios/releases/latest/download/Jade.ipa"><b>⬇ Scarica l'.ipa</b></a>
  &nbsp;·&nbsp;
  <a href="#installare"><b>📲 Come installarla</b></a>
  &nbsp;·&nbsp;
  <a href="https://jade.paluello.me"><b>🌐 jade.paluello.me</b></a>
  <br>
  <sub>Versione 1.3.0 · iPhone e iPad con iOS 26 · Jellyfin 10.10 o successivo · gratuita e open source (MPL-2.0)</sub>
</p>

<p align="center">
  <img src="docs/images/home.webp" width="24%" alt="La Home di Jade">
  <img src="docs/images/player.webp" width="24%" alt="Il player con la copertina grande e AirPlay">
  <img src="docs/images/testi.webp" width="24%" alt="I testi sincronizzati">
  <img src="docs/images/artista.webp" width="24%" alt="La pagina di un artista">
</p>

Jade è un'app musicale per chi tiene la propria musica su un server
[Jellyfin](https://jellyfin.org). Si ispira ad Apple Music: copertine grandi, Liquid Glass
di sistema, un tema scuro con un solo colore, il giallo. Tutto quello che vedi viene da un
database sul telefono, quindi l'app si apre subito e i brani scaricati partono sempre,
anche in aereo.

## Funzioni

### 🎧 Un player che si fa guardare
Copertina grande, preferito a portata di pollice e AirPlay al centro della barra in basso.
Tocca la coda e la copertina sale per far posto ai prossimi brani; tocca i testi e scorrono
a tempo con la canzone, come in Apple Music.

- Riproduzione continua in background, dalla schermata di blocco e dal Centro di controllo
- Siri e Comandi Rapidi: «Ehi Siri, album Rumours su Jade», «artista…», «playlist…»,
  «brani piaciuti su Jade», «casuale su Jade». Il nome «Jade» va detto nella frase (lo chiede Apple)
- Coda modificabile: riproduci dopo, aggiungi in coda, riordina, togli
- Scorri un brano verso destra per metterlo in coda, verso sinistra per il preferito

### 📚 Tutta la libreria, ordinata
Album, artisti, brani e playlist di Jellyfin, sincronizzati sul telefono. La pagina
di un artista apre con la sua foto, i dieci brani più ascoltati e gli ultimi album, poi
tutta la discografia. La ricerca trova brani, album, artisti e playlist mentre scrivi.

### ⬇️ Offline che funziona davvero
Scarica un album o una playlist e Jade prende il file originale dal server. I download
continuano con l'app chiusa, si seguono da una pagina con l'avanzamento di ogni brano e
quelli non riusciti si riprovano con un tocco. Senza rete la Home mostra quello che hai sul dispositivo e
il resto si spegne, così non tocchi mai un brano che non può partire.

### 👋 Si collega da sola
Al primo avvio Jade cerca i server Jellyfin nella tua rete e te li propone. Funziona anche
fuori casa con un indirizzo pubblico o con [Tailscale](https://tailscale.com), oppure, se hai
[Jade-Server](https://github.com/Paluello/jade-server) 1.5 o più recente, senza niente: quando
Jellyfin non risponde Jade passa da Jade-Server con [iroh](https://iroh.computer), e a casa torna
alla strada diretta da sola. Ognuno entra con il proprio account Jellyfin, con la sua foto
profilo e i suoi preferiti.

<p align="center">
  <img src="docs/images/coda.webp" width="24%" alt="La coda dei prossimi brani">
  <img src="docs/images/album.webp" width="24%" alt="La pagina di un album">
  <img src="docs/images/libreria.webp" width="24%" alt="La Libreria">
</p>

### 🎶 Ascolta insieme
Apri una stanza dal player e invita fino a 5 amici con un codice QR o un link: sentono quello
che ascolti tu, nello stesso momento, anche da casa loro, e possono aggiungere, togliere e
spostare i brani nella coda. A loro basta Jade, senza account Jellyfin: la musica parte dal tuo
iPhone (fuori casa, dai brani scaricati o tramite Jade-Server). I telefoni si collegano direttamente con
[iroh](https://iroh.computer); quando la rete non lo permette passano per i relay gratuiti di
iroh, che vedono solo dati cifrati. Puoi indicare un relay tuo in Impostazioni › Connessione.

### 🔒 Niente in mezzo
Nessun account Jade, nessuna pubblicità, nessun tracciamento. L'app parla solo con il tuo
server (a casa direttamente, fuori casa tramite il tuo Jade-Server) e, quando ascolti insieme,
con i telefoni dei tuoi amici.

## Installare

### AltStore o SideStore
Per ora Jade si installa fuori dall'App Store, gratis, con il tuo Apple ID.

1. Installa [AltStore](https://altstore.io) o [SideStore](https://sidestore.io) sull'iPhone.
2. Scarica `Jade.ipa` dall'ultima [release](https://github.com/Paluello/jade-ios/releases/latest).
3. Aprilo con AltStore o SideStore.

Con un Apple ID gratuito la firma dura 7 giorni: AltStore la rinnova da solo quando il
telefono è sulla stessa rete del computer con AltServer.

### Da sorgente
Serve un Mac con Xcode 26. Il progetto si genera con
[XcodeGen](https://github.com/yonaskolb/XcodeGen):

```bash
brew install xcodegen
xcodegen generate
open Jade.xcodeproj
```

Scegli il tuo iPhone, imposta il tuo team in *Signing & Capabilities* e premi Run.

## Com'è fatta
- **SwiftUI**, Swift 6, iOS e iPadOS 26.
- **`Packages/JadeKit`** contiene la logica senza interfaccia: `JellyfinKit` (client
  dell'API di Jellyfin, ricerca dei server in rete), `JadeCore` (database locale con
  [GRDB](https://github.com/groue/GRDB.swift), sincronizzazione, coda, download) e `JadeJam`
  (messaggi e regole di Ascolta insieme; la rete è [IrohLib](https://github.com/n0-computer/iroh-ffi)). Si testa
  anche senza simulatore:
  ```bash
  cd Packages/JadeKit && swift test
  ```
- Le scelte di progetto sono in [docs/design.md](docs/design.md).
- L'ha disegnata [Mattia Paluello](https://paluello.me); il codice l'ha scritto Claude, un
  modello di intelligenza artificiale di Anthropic, guidato e provato da Mattia.
- Gli screenshot si rifanno da Actions › Screenshots, con l'app in modalità demo. La demo ha
  anche un Jade-Server finto, già collegato: `-JadeDemoRoute online|requests|request|checkup`
  apre le sue pagine.

## Cosa arriva dopo
- **Jade-Server**, facoltativo: cerca un album nel catalogo, richiedilo e ritrovalo in
  libreria poco dopo. Il server lo cerca nelle sorgenti che configuri, a partire dagli album
  che hai già ([jade-server](https://github.com/Paluello/jade-server), leggi
  [Uso responsabile](https://github.com/Paluello/jade-server#uso-responsabile)).
- Ascolti inviati a Jellyfin, così i più ascoltati restano allineati anche con altre app.
- Statistiche e proposte di nuovi album.

## Segnalare un problema o proporre un'idea
Apri una [segnalazione](https://github.com/Paluello/jade-ios/issues/new): descrivi cosa
è successo, il modello di iPhone e la versione di Jellyfin.

<details>
<summary><b>In English</b></summary>

**Jade** is a free, open source music app for iPhone and iPad that plays your own music
from a [Jellyfin](https://jellyfin.org) server.

- Siri and Shortcuts: "Hey Siri, album Rumours su Jade" (Italian phrases for now)
- Native SwiftUI player with Liquid Glass, AirPlay, an animated queue and synced lyrics
- Albums, artists, songs and playlists, synced to an on-device database
- Real offline mode: background downloads of original files, with a progress page
- Finds Jellyfin servers on your network at first launch; works with Tailscale too
- No Jade account, no ads, no tracking

**Install:** download `Jade.ipa` from the [latest release](https://github.com/Paluello/jade-ios/releases/latest)
and open it with AltStore or SideStore, or build it with Xcode 26 and XcodeGen.
Requires iOS 26 and Jellyfin 10.10 or later. The app and docs are in Italian for now.

</details>

---

Licenza [MPL-2.0](LICENSE). Jade non è affiliata al progetto Jellyfin.
