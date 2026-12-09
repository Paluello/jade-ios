import Foundation
import JadeServerKit

/// Italian sentences for what Jade-Server tells about a request: waits, dropped copies, its story.
enum RequestTexts {
    static func time(_ date: Date?) -> String {
        guard let date else { return "" }
        return date.formatted(.dateTime.hour().minute())
    }

    /// Why a copy was dropped, in a few words ("offline", "ha rifiutato").
    static func copyProblem(_ code: String?) -> String? {
        switch code {
        case "peer_offline": String(localized: "offline")
        case "peer_rejected": String(localized: "ha rifiutato")
        case "peer_refused": String(localized: "non ha accettato la richiesta")
        case "peer_queue_too_long": String(localized: "non l'ha mai mandata")
        case "download_stalled": String(localized: "si è fermata")
        case "download_failed": String(localized: "non riuscita")
        case "download_lost": String(localized: "persa da slskd")
        case "verification_failed", "wrong_tracks", "wrong_durations": String(localized: "file sbagliati")
        case "changed_by_you": String(localized: "cambiata da te")
        case "same_user": String(localized: "stesso utente di una copia non riuscita")
        case nil: nil
        default: String(localized: "non riuscita")
        }
    }

    static func copyStatus(_ copy: RequestCandidate, current: Int?) -> String? {
        if copy.id == current { return String(localized: "in uso") }
        switch copy.status {
        case "rejected": return String(localized: "scartata da te")
        case "failed", "tried": return copyProblem(copy.problem) ?? String(localized: "provata")
        default: return copyProblem(copy.problem)
        }
    }

    /// "posto libero", "37 in coda": whether the copy can arrive soon.
    static func availability(_ copy: RequestCandidate) -> String? {
        if copy.freeSlot == true { return String(localized: "posto libero") }
        if let queue = copy.queueLength, queue > 0 { return String(localized: "\(queue) in coda") }
        return nil
    }

    /// The headline and one sentence for a request that needs you, by error code.
    static func needsYou(_ request: AlbumRequest) -> (title: String, detail: String) {
        switch request.errorCode {
        case "no_results":
            return (String(localized: "Nessuna copia trovata"), String(localized: "Ho cercato anche con meno parole. Puoi riprovare più tardi: chi condivide non è sempre collegato."))
        case "copies_exhausted":
            let tried = request.attempts.map { String(localized: "Ho provato \($0) copie") } ?? String(localized: "Ho provato tutte le copie buone")
            return (String(localized: "Nessuno l'ha mandato"), String(localized: "\(tried) e nessuna è arrivata. Scegline un'altra qui sotto o cerca di nuovo."))
        case nil:
            return (String(localized: "Scegli tu la copia"), String(localized: "Nessuna copia era sicuramente giusta. Scegline una qui sotto."))
        default:
            return (String(localized: "Serve te"), String(localized: "Le copie sicure non sono andate. Scegline un'altra qui sotto o cerca di nuovo."))
        }
    }

    /// While downloading: what the server waits for, or nil when files are arriving.
    static func waiting(_ request: AlbumRequest) -> (title: String, detail: String)? {
        guard let wait = request.wait else { return nil }
        if wait.isService {
            let what = wait.service == "soulseek" ? String(localized: "Soulseek non è collegato") : String(localized: "slskd non risponde")
            return (String(localized: "In attesa di Soulseek"), String(localized: "\(what). La richiesta aspetta senza perdere tempo e riparte da sola."))
        }
        if wait.isRemoteQueue {
            let user = wait.username ?? String(localized: "chi lo condivide")
            let place = wait.place.map { String(localized: ", al \($0)° posto") } ?? ""
            let deadline = wait.giveUpDate.map { String(localized: " Se non parte entro le \(time($0)) provo un'altra copia.") } ?? ""
            return (String(localized: "In coda da \(user)"), String(localized: "\(user) ti ha messo in coda\(place).\(deadline)"))
        }
        return nil
    }

    /// One line of the story.
    static func event(_ e: RequestEvent) -> String {
        let user = e.data["username"] ?? String(localized: "chi lo condivide")
        switch e.kind {
        case "search_started":
            let text = e.data["text"].map { " “\($0)”" } ?? ""
            return e.data["round"] == "2" ? String(localized: "Cerco di nuovo con meno parole:\(text)") : String(localized: "Cerco\(text)")
        case "search_done":
            let found = Int(e.data["found"] ?? "") ?? 0
            let sure = Int(e.data["auto"] ?? "") ?? 0
            if found == 0 { return String(localized: "Nessuna copia trovata") }
            return found == 1 ? String(localized: "Trovata 1 copia") + (sure == 1 ? String(localized: ", sicura") : "") : String(localized: "Trovate \(found) copie, \(sure) sicure")
        case "copy_chosen":
            if e.data["byYou"] == "true" { return e.data["source"] == "import" ? String(localized: "Hai scelto la copia nella cartella di importazione") : String(localized: "Hai scelto la copia di \(user)") }
            if e.data["source"] == "import" { return String(localized: "Uso la copia nella cartella di importazione") }
            var line = String(localized: "Scelgo la copia di \(user)")
            if e.data["freeSlot"] == "true" { line += String(localized: " (ha un posto libero)") }
            else if let queue = e.data["queue"], queue != "0" { line += String(localized: " (\(queue) in coda)") }
            return line
        case "download_requested": return String(localized: "Chiedo l'album a \(user)")
        case "waiting_queue": return e.data["place"].map { String(localized: "\(user) mi ha messo in coda, al \($0)° posto") } ?? String(localized: "\(user) mi ha messo in coda")
        case "download_started": return String(localized: "\(user) ha iniziato a mandarlo")
        case "file_retry":
            let file = e.data["file"].map { "“\($0)”" } ?? String(localized: "un brano")
            return String(localized: "Richiedo a \(user) \(file)")
        case "requeued": return String(localized: "slskd aveva perso il download: lo richiedo a \(user)")
        case "copy_failed":
            let reason = e.data["reason"].map { " (\($0))" } ?? ""
            switch e.data["code"] {
            case "peer_offline": return String(localized: "\(user) è offline")
            case "peer_rejected": return String(localized: "\(user) ha rifiutato\(reason)")
            case "peer_refused": return String(localized: "\(user) non ha accettato la richiesta")
            case "peer_queue_too_long": return String(localized: "\(user) non l'ha mandato in tempo")
            case "download_stalled": return String(localized: "Il download da \(user) si è fermato")
            case "download_lost": return String(localized: "slskd ha perso di nuovo il download da \(user)")
            case "verification_failed", "wrong_tracks", "wrong_durations": return String(localized: "I file di \(user) non corrispondono all'album")
            default: return String(localized: "La copia di \(user) non è andata")
            }
        case "service_down": return e.data["service"] == "soulseek" ? String(localized: "Soulseek si è scollegato: aspetto") : String(localized: "slskd non risponde: aspetto")
        case "service_back": return String(localized: "Soulseek è tornato, riprendo")
        case "search_lost": return String(localized: "La ricerca si è persa: ricomincio")
        case "downloaded": return String(localized: "Tutti i brani sono arrivati")
        case "needs_you": return String(localized: "Ho bisogno di te")
        case "approved": return String(localized: "Approvato")
        case "rejected": return e.data["tryAnother"] == "true" ? String(localized: "Scartato: cerco un'altra copia") : String(localized: "Scartato")
        case "cancelled": return String(localized: "Annullato")
        case "retried": return String(localized: "Ricomincio da capo")
        default: return e.kind
        }
    }
}
