import Foundation
import JellyfinKit

private func sortKey(_ dto: BaseItemDTO) -> String {
    (dto.sortName ?? dto.name ?? dto.id).lowercased()
}

extension ArtistRecord {
    init(_ dto: BaseItemDTO) {
        self.init(id: dto.id, name: dto.name ?? "", sortName: sortKey(dto), imageTag: dto.imageTags?["Primary"])
    }
}

extension AlbumRecord {
    init(_ dto: BaseItemDTO) {
        self.init(id: dto.id, name: dto.name ?? "", sortName: sortKey(dto), albumArtistId: dto.albumArtists?.first?.id,
                  albumArtistName: dto.albumArtist, year: dto.productionYear, imageTag: dto.imageTags?["Primary"],
                  dateCreated: dto.dateCreated)
    }
}

extension TrackRecord {
    init(_ dto: BaseItemDTO) {
        let artists = dto.artistItems?.compactMap(\.name).joined(separator: ", ")
        self.init(id: dto.id, name: dto.name ?? "", albumId: dto.albumId, albumArtistName: dto.albumArtist,
                  artistNames: artists?.isEmpty == false ? artists : nil, discNumber: dto.parentIndexNumber,
                  trackNumber: dto.indexNumber, durationSeconds: dto.durationSeconds, container: dto.container,
                  dateCreated: dto.dateCreated, isFavorite: dto.isFavorite,
                  playCount: dto.userData?.playCount ?? 0, hasLyrics: dto.hasLyrics)
    }
}
