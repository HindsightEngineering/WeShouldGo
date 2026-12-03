import Foundation
import WeShouldGoDomain
import WeShouldGoReference

/// Bundled Reference Pack data, loaded once.
@MainActor
enum ReferenceData {
    static let airports: [String: AirportInfo] = (try? ReferencePack.airports()) ?? [:]

    static func airport(_ code: String) -> AirportInfo? {
        airports[code.uppercased()]
    }
}
