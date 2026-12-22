<p align="center">
  <img src="docs/images/icon.png" width="128" height="128" alt="Jade's icon: a yellow J on black">
</p>

<h1 align="center">Jade</h1>

<p align="center"><b>English</b> · <a href="README.it.md">Italiano</a></p>

<p align="center">
  Your Jellyfin music, on iPhone and iPad.<br>
  A native, fast player built to work without a connection too.
</p>

<p align="center">
  <a href="https://github.com/Paluello/jade-ios/releases/latest/download/Jade.ipa"><b>⬇ Download the .ipa</b></a>
  &nbsp;·&nbsp;
  <a href="#install"><b>📲 How to install</b></a>
  &nbsp;·&nbsp;
  <a href="https://jade.paluello.me"><b>🌐 jade.paluello.me</b></a>
  <br>
  <sub>Version 1.9.0 · iPhone and iPad on iOS 26 · Jellyfin 10.10 or later · free and open source (MPL-2.0)</sub>
</p>

<p align="center">
  <img src="docs/images/home.webp" width="24%" alt="Jade's Home">
  <img src="docs/images/player.webp" width="24%" alt="The player with large cover art and AirPlay">
  <img src="docs/images/testi.webp" width="24%" alt="Synced lyrics">
  <img src="docs/images/artista.webp" width="24%" alt="An artist page">
</p>

> **About how it's made.** I'm a designer, not a developer. I designed Jade, made every
> product decision and tested it on my own devices; the code was written by Claude, an AI
> model by Anthropic, under my direction. I'd rather say it upfront.
> — [Mattia Paluello](https://paluello.me)

Jade is a music app for people who keep their own music on a [Jellyfin](https://jellyfin.org)
server. It takes its cues from Apple Music: large cover art, the system's Liquid Glass, a dark
theme with a single accent colour, yellow. Everything you see comes from a database on the
phone, so the app opens instantly and downloaded songs always play, even on a plane.

The interface is available in English and Italian and follows your iPhone's language
(English for any language other than Italian).

## Features

### 🎧 A player worth looking at
Large cover art, the favourite button under your thumb, and AirPlay in the middle of the
bottom bar. Tap the queue and the cover slides up to make room for what's next; tap lyrics and
they scroll in time with the song.

- Continuous playback in the background, from the Lock Screen and Control Center
- Siri and Shortcuts: "Hey Siri, album Rumours on Jade", "artist…", "playlist…", "liked songs on
  Jade", "shuffle on Jade". "Jade" has to be part of the phrase (Apple requires it)
- Editable queue: play next, add to queue, reorder, remove
- Swipe a song right to queue it, left to like it

### 📚 Your whole library, in order
Jellyfin albums, artists, songs and playlists, synced to the phone. An artist page opens with
their photo, their ten most played songs and latest albums, then the full discography. Search
finds songs, albums, artists, playlists and even words inside lyrics as you type.

### ⬇️ Offline that actually works
Download an album or a playlist and Jade fetches the original file from your server. Downloads
keep going with the app closed, you can follow each song's progress on one page, and failed
ones retry with a tap. Without a connection, Home shows what's on the device and greys out the
rest, so you never tap a song that can't play.

### 👋 Connects by itself
On first launch Jade looks for Jellyfin servers on your network and offers them. It also works
away from home with a public address or with [Tailscale](https://tailscale.com), or, if you have
[Jade-Server](https://github.com/Paluello/jade-server) 1.5 or later, with nothing at all: when
Jellyfin doesn't answer, Jade goes through Jade-Server with [iroh](https://iroh.computer), and at
home it goes back to the direct route by itself. Everyone signs in with their own Jellyfin
account, with their own profile picture and favourites.

<p align="center">
  <img src="docs/images/coda.webp" width="24%" alt="The queue of upcoming songs">
  <img src="docs/images/album.webp" width="24%" alt="An album page">
  <img src="docs/images/libreria.webp" width="24%" alt="The Library">
</p>

### 🎶 Listen Together
Open a room from the player and invite up to 5 friends with a QR code or a link: they hear what
you're playing, at the same moment, even from their own homes, and they can add, remove and move
songs in the queue. All they need is Jade, no Jellyfin account: the music comes from your iPhone
(away from home, from downloaded songs or through Jade-Server). Phones connect directly with
[iroh](https://iroh.computer); when the network doesn't allow it they go through iroh's free
relays, which only see encrypted data. You can set your own relay in Settings › Connection.

### 🔒 Nothing in between
No Jade account, no ads, no tracking. The app only talks to your server (directly at home,
through your Jade-Server when you're away) and, when you listen together, to your friends' phones.

## Install

### AltStore or SideStore
For now Jade is installed outside the App Store, for free, with your Apple ID.

1. Install [AltStore](https://altstore.io) or [SideStore](https://sidestore.io) on your iPhone.
2. In AltStore or SideStore, go to *Sources › +* and add the paluello.me source (it has all my apps):
   ```
   https://paluello.me/altstore.json
   ```
3. Install Jade from the source. Updates then show up in the app by themselves.

Or download `Jade.ipa` from the latest [release](https://github.com/Paluello/jade-ios/releases/latest)
and open it with AltStore or SideStore.

With a free Apple ID the signature lasts 7 days: AltStore renews it by itself when the phone
is on the same network as the computer running AltServer.

### From source
You need a Mac with Xcode 26. The project is generated with
[XcodeGen](https://github.com/yonaskolb/XcodeGen):

```bash
brew install xcodegen
xcodegen generate
open Jade.xcodeproj
```

Pick your iPhone, set your team in *Signing & Capabilities* and press Run.

## How it's built
- **SwiftUI**, Swift 6, iOS and iPadOS 26.
- **`Packages/JadeKit`** holds the logic without UI: `JellyfinKit` (Jellyfin API client,
  server discovery on the network), `JadeCore` (local database with
  [GRDB](https://github.com/groue/GRDB.swift), sync, queue, downloads) and `JadeJam` (messages and
  rules of Listen Together; the network is [IrohLib](https://github.com/n0-computer/iroh-ffi)). It
  can be tested without a simulator:
  ```bash
  cd Packages/JadeKit && swift test
  ```
- Texts live in `Jade/Localizable.xcstrings`: Italian is the source language, English is a
  translation (CI fails if one is missing). A new language is a new column in that file.
- Design decisions are in [docs/design.md](docs/design.md) (in Italian).
- Screenshots are regenerated from Actions › Screenshots, with the app in demo mode. The demo
  also has a fake Jade-Server, already connected: `-JadeDemoRoute online|requests|request|checkup`
  opens its pages.

## What's next
- **Jade-Server**, optional: search an album in the catalogue, request it and find it in your
  library shortly after. The server looks for it in the sources you configure, starting from
  albums you already own ([jade-server](https://github.com/Paluello/jade-server), see its
  responsible use section).
- Plays reported to Jellyfin, so the most played stay in sync with other apps.
- Listening stats and suggestions for new albums.

## Report a problem or suggest an idea
Open an [issue](https://github.com/Paluello/jade-ios/issues/new): describe what happened, your
iPhone model and your Jellyfin version. English or Italian are both fine.

---

Licensed under [MPL-2.0](LICENSE). Jade is not affiliated with the Jellyfin project.
