import Foundation
import JadeServerKit

/// Italian sentences for what Jade-Server tells about a request: waits, dropped copies, its story.
enum RequestTexts {
    static func time(_ date: Date?) -> String {
        guard let date else { return "" }
        return date.formatted(.dateTime.hour().minute().locale(Locale(identifier: "it_IT")))
    }

    /// Why a copy was dropped, in a few words ("offline", "ha rifiutato").
    static func copyProblem(_ code: String?) -> String? {
        switch code {
        case "peer_offline": "offline"
        case "peer_rejected": "ha rifiutato"
        case "peer_refused": "non ha accettato la richiesta"
        case "peer_queue_too_long": "non l'ha mai mandata"
        case "download_stalled": "si è fermata"
        case "download_failed": "non riuscita"
        case "download_lost": "persa da slskd"
        case "verification_failed", "wrong_tracks", "wrong_durations": "file sbagliati"
        case "changed_by_you": "cambiata da te"
        case "same_user": "stesso utente di una copia non riuscita"
        case nil: nil
        default: "non riuscita"
        }
    }

    static func copyStatus(_ copy: RequestCandidate, current: Int?) -> String? {
        if copy.id == current { return "in uso" }
        switch copy.status {
        case "rejected": return "scartata da te"
        case "failed", "tried": return copyProblem(copy.problem) ?? "provata"
        default: return copyProblem(copy.problem)
        }
    }

    /// "posto libero", "37 in coda": whether the copy can arrive soon.
    static func availability(_ copy: RequestCandidate) -> String? {
        if copy.freeSlot == true { return "posto libero" }
        if let queue = copy.queueLength, queue > 0 { return "\(queue) in coda" }
        return nil
    }

    /// The headline and one sentence for a request that needs you, by error code.
    static func needsYou(_ request: AlbumRequest) -> (title: String, detail: String) {
        switch request.errorCode {
        case "no_results":
            return ("Nessuna copia trovata", "Ho cercato anche con meno parole. Puoi riprovare più tardi: chi condivide non è sempre collegato.")
        case "copies_exhausted":
            let tried = request.attempts.map { "Ho provato \($0) copie" } ?? "Ho provato tutte le copie buone"
            return ("Nessuno l'ha mandato", "\(tried) e nessuna è arrivata. Scegline un'altra qui sotto o cerca di nuovo.")
        case nil:
            return ("Scegli tu la copia", "Nessuna copia era sicuramente giusta. Scegline una qui sotto.")
        default:
            return ("Serve te", "Le copie sicure non sono andate. Scegline un'altra qui sotto o cerca di nuovo.")
        }
    }

    /// While downloading: what the server waits for, or nil when files are arriving.
    static func waiting(_ request: AlbumRequest) -> (title: String, detail: String)? {
        guard let wait = request.wait else { return nil }
        if wait.isService {
            let what = wait.service == "soulseek" ? "Soulseek non è collegato" : "slskd non risponde"
            return ("In attesa di Soulseek", "\(what). La richiesta aspetta senza perdere tempo e riparte da sola.")
        }
        if wait.isRemoteQueue {
            let user = wait.username ?? "chi lo condivide"
            let place = wait.place.map { ", al \($0)° posto" } ?? ""
            let deadline = wait.giveUpDate.map { " Se non parte entro le \(time($0)) provo un'altra copia." } ?? ""
            return ("In coda da \(user)", "\(user) ti ha messo in coda\(place).\(deadline)")
        }
        return nil
    }

    /// One line of the story.
    static func event(_ e: RequestEvent) -> String {
        let user = e.data["username"] ?? "chi lo condivide"
        switch e.kind {
        case "search_started":
            let text = e.data["text"].map { " “\($0)”" } ?? ""
            return e.data["round"] == "2" ? "Cerco di nuovo con meno parole:\(text)" : "Cerco\(text)"
        case "search_done":
            let found = Int(e.data["found"] ?? "") ?? 0
            let sure = Int(e.data["auto"] ?? "") ?? 0
            if found == 0 { return "Nessuna copia trovata" }
            return found == 1 ? "Trovata 1 copia" + (sure == 1 ? ", sicura" : "") : "Trovate \(found) copie, \(sure) sicure"
        case "copy_chosen":
            if e.data["byYou"] == "true" { return e.data["source"] == "import" ? "Hai scelto la copia nella cartella di importazione" : "Hai scelto la copia di \(user)" }
            if e.data["source"] == "import" { return "Uso la copia nella cartella di importazione" }
            var line = "Scelgo la copia di \(user)"
            if e.data["freeSlot"] == "true" { line += " (ha un posto libero)" }
            else if let queue = e.data["queue"], queue != "0" { line += " (\(queue) in coda)" }
            return line
        case "download_requested": return "Chiedo l'album a \(user)"
        case "waiting_queue": return e.data["place"].map { "\(user) mi ha messo in coda, al \($0)° posto" } ?? "\(user) mi ha messo in coda"
        case "download_started": return "\(user) ha iniziato a mandarlo"
        case "file_retry": return "Richiedo a \(user) \(e.data["file"].map { "“\($0)”" } ?? "un brano")"
        case "requeued": return "slskd aveva perso il download: lo richiedo a \(user)"
        case "copy_failed":
            let reason = e.data["reason"].map { " (\($0))" } ?? ""
            switch e.data["code"] {
            case "peer_offline": return "\(user) è offline"
            case "peer_rejected": return "\(user) ha rifiutato\(reason)"
            case "peer_refused": return "\(user) non ha accettato la richiesta"
            case "peer_queue_too_long": return "\(user) non l'ha mandato in tempo"
            case "download_stalled": return "Il download da \(user) si è fermato"
            case "download_lost": return "slskd ha perso di nuovo il download da \(user)"
            case "verification_failed", "wrong_tracks", "wrong_durations": return "I file di \(user) non corrispondono all'album"
            default: return "La copia di \(user) non è andata"
            }
        case "service_down": return e.data["service"] == "soulseek" ? "Soulseek si è scollegato: aspetto" : "slskd non risponde: aspetto"
        case "service_back": return "Soulseek è tornato, riprendo"
        case "search_lost": return "La ricerca si è persa: ricomincio"
        case "downloaded": return "Tutti i brani sono arrivati"
        case "needs_you": return "Ho bisogno di te"
        case "approved": return "Approvato"
        case "rejected": return e.data["tryAnother"] == "true" ? "Scartato: cerco un'altra copia" : "Scartato"
        case "cancelled": return "Annullato"
        case "retried": return "Ricomincio da capo"
        default: return e.kind
        }
    }
}
