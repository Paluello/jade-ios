import Foundation

/// The language Jade is shown in: Italian for whoever has the phone in Italian, English for everyone else.
enum AppLanguage {
    /// "it" or "en", also what Jade-Server is asked to write its mixes in.
    static var code: String { Bundle.main.preferredLocalizations.first == "it" ? "it" : "en" }
}
