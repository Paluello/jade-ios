# Jade: progetto

Il documento di progetto completo (visione, funzioni MVP e successive, architettura di app e server, consigli, roadmap) è qui:
https://claude.ai/artifact/LjnEuobECR5unTEanjyFST

## Decisioni principali (27 novembre 2026)

- **Due progetti:** `jade-ios` (questa app, SwiftUI) e `jade-server` (Python, facoltativo). Android in futuro in un repo separato.
- **L'app funziona da sola** come client Jellyfin completo. Jade-Server aggiunge ricerca e richiesta di album, che cerca nelle sorgenti configurate sul server.
- **Offline-first:** l'interfaccia legge sempre da un database locale (GRDB); la rete aggiorna il database. Un brano scaricato non dipende mai dalla rete per partire.
- **Coda di download robusta:** stato persistente per brano, `URLSession` in background, circa 4 download contemporanei, ripresa e 5 tentativi.
- **Più utenti:** ognuno con il proprio account Jellyfin.
- **Piattaforme:** iOS e iPadOS 26; compatibilità con iOS 18 rimandata. Jellyfin minimo 10.10.
- **Licenze:** app MPL-2.0, server AGPL-3.0.
- **Nessun codice preso da DroppedNeedle**, usato solo come riferimento di idee.

## Roadmap

0. Fondamenta: repo, progetto, accesso a Jellyfin, database locale e sincronizzazione.
1. Player: libreria, ricerca, player gapless, preferiti, playlist, layout iPad.
2. Offline: coda di download robusta, modalità offline automatica.
3. Jade-Server: richieste di album e collegamento con l'app.
4. Beta.
5. Consigli personali.
6. Dopo: App Store, iOS 18, altre fonti, CarPlay, Mac.

I piani di lavoro sono in [docs/superpowers/plans](superpowers/plans).
