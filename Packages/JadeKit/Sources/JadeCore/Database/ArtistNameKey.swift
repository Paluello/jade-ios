import Foundation

/// Compares artist names the way a person would: case, accents, extra spaces and dash variants don't count.
public enum ArtistNameKey {
    public static func make(_ name: String) -> String {
        let folded = name.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
        let dashes = folded.map { "‐‑‒–—―".contains($0) ? "-" : $0 }
        return String(dashes).split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}
