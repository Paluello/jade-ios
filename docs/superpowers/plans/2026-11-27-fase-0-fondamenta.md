# Jade, fase 0 (Fondamenta): piano di implementazione

> **Per agenti:** SOTTO-SKILL RICHIESTA: superpowers:subagent-driven-development (consigliata) o superpowers:executing-plans, task per task. I passi usano le caselle (`- [ ]`).

**Obiettivo:** l'app Jade si collega a un server Jellyfin, scarica i metadati della libreria musicale in un database locale e li mostra anche senza rete.

**Architettura:** un pacchetto Swift locale (`Packages/JadeKit`) con due librerie testabili senza simulatore, `JellyfinKit` (client HTTP) e `JadeCore` (database GRDB e sincronizzazione), più un target app SwiftUI generato con XcodeGen che usa solo queste librerie. L'interfaccia legge sempre dal database locale; la rete aggiorna il database.

**Stack:** Swift 6 (strict concurrency), SwiftUI, iOS/iPadOS 26, GRDB 7, XcodeGen, XCTest/Swift Testing, GitHub Actions su macOS.

**Spec:** documento "Jade: progetto app e server" (https://claude.ai/artifact/LjnEuobECR5unTEanjyFST), sezioni "Architettura dell'app Jade", "Roadmap" (fase 0) e "Scelte mie e domande aperte". Una copia in Markdown va in `docs/design.md` del repo al Task 1.

## Vincoli globali

- Repo: `Paluello/jade-ios`, pubblico, licenza MPL-2.0.
- Target minimo: iOS 26 / iPadOS 26. Compatibilità iOS 18 rimandata.
- Un solo target app per iPhone e iPad.
- Jellyfin minimo 10.10.0: versioni inferiori vengono rifiutate con un messaggio chiaro.
- Database locale SQLite tramite GRDB; i file del database stanno in Application Support, mai in Caches.
- Il token Jellyfin sta nel Portachiavi, mai in UserDefaults o nel database.
- Nessuna chiamata di rete blocca l'apertura dell'app o la visualizzazione della libreria già sincronizzata.
- Nessun codice preso da DroppedNeedle.
- Testi dell'interfaccia in italiano; codice, nomi e commit in inglese.
- Header di autorizzazione Jellyfin: `Authorization: MediaBrowser Client="Jade", Device="<modello>", DeviceId="<uuid stabile>", Version="<versione app>"`, più `, Token="<token>"` dopo l'accesso.

## Focus della revisione

1. **Indirizzo del server scritto "male":** senza schema (`music.casa.it`), con barra finale, con un percorso da reverse proxy (`https://casa.it/jellyfin`), con porta (`192.168.1.5:8096`). Deve funzionare in tutti i casi; senza schema si prova `https`, poi `http`. Test nel Task 2.
2. **Server in rete locale via `http`:** l'app deve poter parlare con `http://192.168.x.x:8096` (ATS: `NSAllowsLocalNetworking`, e permesso di rete locale con testo in italiano). Verifica nel Task 6.
3. **Libreria grande:** 50.000 brani devono sincronizzarsi a pagine senza esaurire la memoria e con scritture a blocchi per pagina. Test nel Task 5.
4. **Sincronizzazione interrotta** (app chiusa a metà): al riavvio il database è coerente e la sincronizzazione riprende; lo stato di sync si aggiorna solo dopo il commit della pagina. Test nel Task 5.
5. **Avvio senza rete:** con libreria già sincronizzata l'app mostra subito artisti e album, senza spinner bloccanti, e segnala "offline" in modo discreto. Test nel Task 5, verifica nel Task 6.

---

### Task 1: Repo, pacchetto e CI

**File:**
- Crea: `README.md`, `LICENSE` (testo MPL-2.0), `.gitignore` (Xcode, SwiftPM, `*.xcodeproj` generato), `docs/design.md` (copia del documento di progetto)
- Crea: `project.yml` (XcodeGen: target `Jade`, iOS 26, bundle id `me.paluello.jade`, dipendenza dal pacchetto locale `Packages/JadeKit`, prodotti `JellyfinKit` e `JadeCore`)
- Crea: `Packages/JadeKit/Package.swift` (swift-tools 6.0, piattaforme iOS 26 e macOS 15 per i test, dipendenza GRDB `from: "7.0.0"`, librerie `JellyfinKit` e `JadeCore`, `JadeCore` dipende da `JellyfinKit` e GRDB)
- Crea: `Packages/JadeKit/Sources/JellyfinKit/JellyfinKit.swift`, `Packages/JadeKit/Sources/JadeCore/JadeCore.swift` (vuoti con un `public enum` segnaposto)
- Crea: `Jade/JadeApp.swift` (una `WindowGroup` con `Text("Jade")`)
- Crea: `.github/workflows/ci.yml`: su `push` e `pull_request`, `runs-on: macos-15`, `cd Packages/JadeKit && swift test`
- Test: `Packages/JadeKit/Tests/JadeKitSmokeTests/SmokeTests.swift`

**Interfacce:**
- Produce: prodotti SwiftPM `JellyfinKit` e `JadeCore`, importabili dall'app e dai task successivi.

- [ ] **Passo 1:** scrivi `SmokeTests.testPackagesImport()` che importa entrambe le librerie e verifica che compilino (`XCTAssertTrue(true)`).
- [ ] **Passo 2:** `cd Packages/JadeKit && swift test`. Atteso: PASS.
- [ ] **Passo 3:** `xcodegen generate` e apertura in Xcode: il target `Jade` compila ed esegue sul simulatore iPhone e iPad. (Da fare sul Mac di Mattia.)
- [ ] **Passo 4:** commit `chore: scaffold repo, JadeKit package and CI` e push; la CI deve essere verde.

---

### Task 2: Indirizzo del server e informazioni pubbliche

**File:**
- Crea: `Packages/JadeKit/Sources/JellyfinKit/ServerAddress.swift`
- Crea: `Packages/JadeKit/Sources/JellyfinKit/HTTPTransport.swift`
- Crea: `Packages/JadeKit/Sources/JellyfinKit/JellyfinClient.swift`
- Crea: `Packages/JadeKit/Sources/JellyfinKit/JellyfinError.swift`
- Test: `Packages/JadeKit/Tests/JellyfinKitTests/ServerAddressTests.swift`, `PublicInfoTests.swift`, con `MockTransport` in `Tests/JellyfinKitTests/Support/MockTransport.swift`

**Interfacce:**
- Produce:
  - `struct ServerAddress: Sendable, Hashable { static func candidates(from input: String) throws -> [URL] }`: restituisce gli URL base da provare in ordine (senza schema: `https` poi `http`), senza barra finale, conservando percorso e porta. Input vuoto o non valido: `JellyfinError.invalidAddress`.
  - `protocol HTTPTransport: Sendable { func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) }` e `struct URLSessionTransport: HTTPTransport`.
  - `struct ClientIdentity: Sendable { let deviceName: String; let deviceId: String; let appVersion: String }`
  - `actor JellyfinClient { init(baseURL: URL, identity: ClientIdentity, transport: HTTPTransport, token: String? = nil) }`
  - `struct PublicServerInfo: Decodable, Sendable { let serverName: String; let version: String; let id: String }` (chiavi JSON `ServerName`, `Version`, `Id`)
  - `func JellyfinClient.publicInfo() async throws -> PublicServerInfo` su `GET /System/Info/Public`
  - `static func JellyfinClient.connect(input: String, identity:, transport:) async throws -> (JellyfinClient, PublicServerInfo)`: prova i candidati in ordine, il primo che risponde vince; versione < 10.10.0 → `JellyfinError.unsupportedVersion(String)`; nessuno risponde → `JellyfinError.serverUnreachable`.
  - `enum JellyfinError: Error, Equatable { case invalidAddress, serverUnreachable, unsupportedVersion(String), invalidCredentials, http(Int), decoding }`

- [ ] **Passo 1: test che falliscono.** In `ServerAddressTests`:
  - `"music.casa.it"` → `["https://music.casa.it", "http://music.casa.it"]`
  - `"https://casa.it/jellyfin/"` → `["https://casa.it/jellyfin"]`
  - `"192.168.1.5:8096"` → `["https://192.168.1.5:8096", "http://192.168.1.5:8096"]`
  - `"  "` → lancia `.invalidAddress`

  In `PublicInfoTests` con `MockTransport`:
  - risposta `{"ServerName":"Casa","Version":"10.10.3","Id":"abc"}` → `publicInfo().version == "10.10.3"`
  - `connect("casa.it")` con `https` che fallisce e `http` che risponde → client con `baseURL == http://casa.it`
  - versione `"10.9.11"` → `.unsupportedVersion("10.9.11")`
  - ogni richiesta porta l'header `Authorization` che inizia con `MediaBrowser Client="Jade"`
- [ ] **Passo 2:** `swift test --filter JellyfinKitTests`. Atteso: FAIL (tipi mancanti).
- [ ] **Passo 3:** implementa le interfacce sopra. Confronto versioni componente per componente numerico.
- [ ] **Passo 4:** `swift test --filter JellyfinKitTests`. Atteso: PASS.
- [ ] **Passo 5:** commit `feat(jellyfin): server address parsing and public info`.

---

### Task 3: Accesso e sessione

**File:**
- Modifica: `Packages/JadeKit/Sources/JellyfinKit/JellyfinClient.swift`
- Crea: `Packages/JadeKit/Sources/JellyfinKit/JellyfinSession.swift`
- Crea: `Packages/JadeKit/Sources/JadeCore/SessionStore.swift`
- Test: `Packages/JadeKit/Tests/JellyfinKitTests/AuthTests.swift`, `Packages/JadeKit/Tests/JadeCoreTests/SessionStoreTests.swift`

**Interfacce:**
- Consuma: `JellyfinClient`, `JellyfinError` (Task 2).
- Produce:
  - `struct JellyfinSession: Codable, Sendable, Equatable { let baseURL: URL; let serverId: String; let userId: String; let userName: String; let accessToken: String }`
  - `func JellyfinClient.authenticate(username: String, password: String) async throws -> JellyfinSession` su `POST /Users/AuthenticateByName` con corpo `{"Username": ..., "Pw": ...}`; dalla risposta usa `AccessToken`, `ServerId`, `User.Id`, `User.Name`. 401 → `.invalidCredentials`.
  - `func JellyfinClient.withToken(_ token: String) -> JellyfinClient`
  - `protocol SecretStore: Sendable { func read(_ key: String) throws -> Data?; func write(_ data: Data, for key: String) throws; func delete(_ key: String) throws }` con `InMemorySecretStore` (test) e `KeychainSecretStore` (Security framework, `kSecAttrAccessibleAfterFirstUnlock`, così funziona anche in background).
  - `struct SessionStore { init(secrets: SecretStore); func save(_ s: JellyfinSession) throws; func load() throws -> JellyfinSession?; func clear() throws }` con chiave `jellyfin.session`.

- [ ] **Passo 1: test che falliscono.**
  - `testAuthenticateSendsCredentialsAndParsesSession`: il corpo inviato contiene `"Username":"mattia"` e `"Pw":"segreto"`; la sessione ha `accessToken == "tok"` e `userId == "u1"`.
  - `testAuthenticateWrongPasswordThrowsInvalidCredentials`: 401 → `.invalidCredentials`.
  - `testTokenIsSentAfterLogin`: dopo `withToken("tok")` l'header contiene `Token="tok"`.
  - `testSessionRoundTrip` e `testClearRemovesSession` su `SessionStore` con `InMemorySecretStore`.
- [ ] **Passo 2:** `swift test`. Atteso: FAIL.
- [ ] **Passo 3:** implementa.
- [ ] **Passo 4:** `swift test`. Atteso: PASS.
- [ ] **Passo 5:** commit `feat: Jellyfin login and session storage`.

---

### Task 4: Database locale

**File:**
- Crea: `Packages/JadeKit/Sources/JadeCore/Database/AppDatabase.swift`
- Crea: `Packages/JadeKit/Sources/JadeCore/Database/Records.swift`
- Test: `Packages/JadeKit/Tests/JadeCoreTests/AppDatabaseTests.swift`

**Interfacce:**
- Produce:
  - `final class AppDatabase: Sendable { let writer: any DatabaseWriter; init(_ writer: any DatabaseWriter) throws; static func onDisk(at url: URL) throws -> AppDatabase; static func inMemory() throws -> AppDatabase }`. `onDisk` usa `DatabasePool` (WAL) e crea la cartella in Application Support.
  - Migrazione `v1`:
    - `artist(id TEXT PK, name TEXT NOT NULL, sortName TEXT NOT NULL, imageTag TEXT)`
    - `album(id TEXT PK, name TEXT NOT NULL, sortName TEXT NOT NULL, albumArtistId TEXT NULL REFERENCES artist ON DELETE SET NULL, albumArtistName TEXT, year INTEGER, imageTag TEXT, dateCreated DATETIME)`
    - `track(id TEXT PK, name TEXT NOT NULL, albumId TEXT NULL REFERENCES album ON DELETE SET NULL, albumArtistName TEXT, artistNames TEXT, discNumber INTEGER, trackNumber INTEGER, durationSeconds DOUBLE, container TEXT, dateCreated DATETIME)`
    - `syncState(id INTEGER PK CHECK (id = 1), lastFullSync DATETIME, lastDeltaSync DATETIME, inProgressKind TEXT, inProgressStartIndex INTEGER)`
    - indici su `album.albumArtistId`, `track.albumId`, `artist.sortName`, `album.sortName`
  - Record `ArtistRecord`, `AlbumRecord`, `TrackRecord`, `SyncStateRecord`: `Codable, FetchableRecord, PersistableRecord, Sendable`.
  - `func AppDatabase.albums(ofArtist id: String) throws -> [AlbumRecord]`, `func tracks(ofAlbum id: String) throws -> [TrackRecord]` (ordinati per disco, poi traccia).

- [ ] **Passo 1: test che falliscono.**
  - `testMigrationCreatesTables`: dopo `inMemory()` le quattro tabelle esistono.
  - `testTracksOrderedByDiscThenTrack`: brani (disco 2, traccia 1), (1, 2), (1, 1) → ordine (1,1), (1,2), (2,1).
  - `testDeletingAlbumKeepsTracksWithNullAlbum`.
  - `testUnicodeNamesRoundTrip`: `"Sigur Rós"`, `"坂本龍一"` si salvano e si rileggono uguali.
- [ ] **Passo 2:** `swift test --filter JadeCoreTests`. Atteso: FAIL.
- [ ] **Passo 3:** implementa.
- [ ] **Passo 4:** `swift test --filter JadeCoreTests`. Atteso: PASS.
- [ ] **Passo 5:** commit `feat(core): local database schema`.

---

### Task 5: Sincronizzazione della libreria

**File:**
- Modifica: `Packages/JadeKit/Sources/JellyfinKit/JellyfinClient.swift`
- Crea: `Packages/JadeKit/Sources/JellyfinKit/ItemsQuery.swift`, `Packages/JadeKit/Sources/JellyfinKit/BaseItemDTO.swift`
- Crea: `Packages/JadeKit/Sources/JadeCore/Sync/LibrarySync.swift`, `Packages/JadeKit/Sources/JadeCore/Sync/Mapping.swift`
- Test: `Packages/JadeKit/Tests/JellyfinKitTests/ItemsTests.swift`, `Packages/JadeKit/Tests/JadeCoreTests/LibrarySyncTests.swift` (con un `FakeLibrarySource`)

**Interfacce:**
- Consuma: `JellyfinClient`, `JellyfinSession` (Task 3), `AppDatabase` e record (Task 4).
- Produce:
  - `enum ItemKind: String, Sendable { case artist = "MusicArtist", album = "MusicAlbum", track = "Audio" }`
  - `struct ItemsPage: Sendable { let items: [BaseItemDTO]; let totalRecordCount: Int; let startIndex: Int }`
  - `func JellyfinClient.items(userId: String, kind: ItemKind, startIndex: Int, limit: Int, minDateLastSaved: Date?) async throws -> ItemsPage`: `GET /Items` con `userId`, `IncludeItemTypes`, `Recursive=true`, `StartIndex`, `Limit`, `SortBy=SortName`, `Fields=SortName,DateCreated,ProductionYear,AlbumArtist,ArtistItems,MediaSources`, `EnableImageTypes=Primary`, `MinDateLastSaved` in ISO 8601 se presente. Per gli artisti usa `GET /Artists/AlbumArtists` con gli stessi parametri di paging.
  - `protocol LibrarySource: Sendable { func page(kind: ItemKind, startIndex: Int, limit: Int, since: Date?) async throws -> ItemsPage }` con `JellyfinLibrarySource(client:session:)`.
  - Mappatura: `RunTimeTicks / 10_000_000` → `durationSeconds`; `ImageTags.Primary` → `imageTag`; `ArtistItems` → `artistNames` uniti con `", "`; `IndexNumber` → `trackNumber`; `ParentIndexNumber` → `discNumber`.
  - `actor LibrarySync { init(db: AppDatabase, source: LibrarySource, pageSize: Int = 500, now: @Sendable () -> Date = Date.init); func run(_ kind: SyncKind) async throws; nonisolated var progress: AsyncStream<SyncProgress> }`
  - `enum SyncKind: String, Sendable { case full, delta }`, `struct SyncProgress: Sendable { let kind: ItemKind; let done: Int; let total: Int }`
  - Regole: `full` scarica tutto in ordine artisti → album → brani, ogni pagina scritta in una transazione che aggiorna anche `syncState.inProgressStartIndex`; a fine giro elimina i record il cui id non è stato visto (gli id visti vanno in una tabella temporanea, non in memoria) e imposta `lastFullSync`. `delta` usa `since = lastDeltaSync ?? lastFullSync`; senza nessuna sync precedente diventa `full`. Una sync interrotta riprende da `inProgressStartIndex` per lo stesso tipo.
  - `func LibrarySync.recommendedKind() async throws -> SyncKind`: `full` se mai fatta o se `lastFullSync` è più vecchia di 7 giorni, altrimenti `delta`.

- [ ] **Passo 1: test che falliscono.**
  - `ItemsTests.testItemsQueryParameters`: la richiesta contiene `IncludeItemTypes=Audio`, `StartIndex=500`, `Limit=500`, `Recursive=true`.
  - `ItemsTests.testTicksToSeconds`: `RunTimeTicks = 2_400_000_000` → `240.0`.
  - `LibrarySyncTests.testFullSyncPagesThroughLargeLibrary`: sorgente con 1.200 brani e `pageSize 500` → 3 richieste per i brani, 1.200 righe in `track`.
  - `testFullSyncRemovesDeletedItems`: dopo una seconda full senza il brano X, X non c'è più.
  - `testDeltaUsesLastSyncDate`: la seconda sync passa `since == ` data della prima.
  - `testInterruptedSyncResumes`: la sorgente lancia un errore alla terza pagina; `syncState.inProgressStartIndex == 1000` e le prime 1.000 righe sono salvate; la sync seguente chiede solo da 1000 in poi.
  - `testLargeLibraryPagesWithoutLoadingAll`: 50.000 brani finti generati pagina per pagina; la sync termina con 50.000 righe e la sorgente non riceve mai `limit > 500`.
  - `testOfflineLaunchReadsLocalData`: con sorgente che lancia sempre `serverUnreachable`, `run(.delta)` lancia ma i dati già salvati restano leggibili e intatti.
- [ ] **Passo 2:** `swift test`. Atteso: FAIL.
- [ ] **Passo 3:** implementa.
- [ ] **Passo 4:** `swift test`. Atteso: PASS.
- [ ] **Passo 5:** commit `feat(core): paged library sync with resume`.

---

### Task 6: App minima: accesso e libreria

**File:**
- Crea: `Jade/AppModel.swift` (`@Observable @MainActor final class AppModel`: carica `SessionStore`, apre `AppDatabase.onDisk`, avvia `LibrarySync.run(recommendedKind())` in background all'avvio e al ritorno in primo piano, espone `isOffline: Bool` e `syncProgress: SyncProgress?`)
- Crea: `Jade/Login/LoginView.swift` (campi indirizzo, utente, password; errori in italiano per ogni `JellyfinError`)
- Crea: `Jade/Library/LibraryView.swift` (iPhone: `TabView` con Artisti e Album; iPad: `NavigationSplitView` con barra laterale), `ArtistsView.swift`, `AlbumsView.swift`, `AlbumDetailView.swift`
- Crea: `Jade/Library/Observed.swift` (osservazione GRDB con `ValueObservation` esposta come `AsyncSequence`)
- Modifica: `project.yml` (Info.plist: `NSAppTransportSecurity.NSAllowsLocalNetworking = true`, `NSLocalNetworkUsageDescription = "Jade si collega al tuo server Jellyfin nella rete di casa."`)

**Interfacce:**
- Consuma: `JellyfinClient.connect`, `authenticate` (Task 2-3), `SessionStore` e `KeychainSecretStore` (Task 3), `AppDatabase` (Task 4), `LibrarySync` (Task 5).

- [ ] **Passo 1:** implementa le viste. Le liste leggono solo dal database; nessuna vista attende la rete. Se la sync fallisce con `.serverUnreachable`, `isOffline = true` e una piccola etichetta "Offline" in alto, senza alert.
- [ ] **Passo 2: verifica manuale sul Mac e sul telefono di Mattia** (prova di passaggio della fase 0):
  - accesso con indirizzo `http://<ip-locale>:8096` e con l'indirizzo pubblico, se esiste;
  - la libreria completa compare (conteggio artisti e album uguale a quello della web UI di Jellyfin);
  - modalità aereo, chiudi e riapri l'app: artisti e album sono visibili subito, con l'etichetta "Offline";
  - layout iPad con barra laterale.
- [ ] **Passo 3:** commit `feat(app): login and offline library browsing`, push, CI verde.

---

## Esecuzione

Il Linux del cloud non ha Swift né Xcode. I Task 1-5 si verificano con la CI su macOS di GitHub (`swift test`); il Task 6 e il passo 3 del Task 1 richiedono il Mac di Mattia (Xcode, simulatore, telefono).
