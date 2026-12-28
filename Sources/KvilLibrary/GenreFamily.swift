import Foundation

/// Genres that are close, for comparing albums (REC-002). Genre tags are free text, so whole words are
/// looked for. A genre may be in several families. One that is not known here counts as missing.
enum GenreFamily: Int, CaseIterable {
    case rock, pop, electronic, calm, country, classical, jazz, hipHop, reggae

    private var words: [String] {
        switch self {
        case .rock:
            ["rock", "metal", "punk", "grunge", "hardcore", "alternative", "indie", "new wave", "emo", "goth"]
        case .pop: ["pop", "britpop", "synthpop", "disco", "new wave", "indie", "schlager"]
        case .electronic:
            [
                "electronic", "electronica", "electro", "techno", "house", "trance", "dance", "edm", "idm",
                "ambient", "dubstep", "synthpop", "trip hop", "drum and bass", "drum bass", "downtempo",
                "industrial", "breakbeat",
            ]
        case .calm: ["new age", "ambient", "celtic", "folk"]
        case .country: ["country", "folk", "bluegrass", "americana"]
        case .classical:
            [
                "classical", "opera", "baroque", "symphony", "concerto", "chamber", "choral", "soundtrack",
                "score", "film",
            ]
        case .jazz: ["jazz", "blues", "soul", "funk", "r b", "rnb", "gospel", "swing"]
        case .hipHop: ["hip hop", "hiphop", "rap"]
        case .reggae: ["reggae", "ska", "dub", "dancehall"]
        }
    }

    static func families(of genres: [String]) -> Set<GenreFamily> {
        let texts = genres.map { genre in
            " " + genre.lowercased().split { !$0.isLetter }.joined(separator: " ") + " "
        }
        return Set(
            allCases.filter { family in
                family.words.contains { word in texts.contains { $0.contains(" \(word) ") } }
            })
    }
}
