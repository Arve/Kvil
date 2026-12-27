/// Where the media server runs (SRV-002, D-067). Closed everywhere until the user opens it.
struct SharingPolicy: Equatable, Sendable {
    var place = NetworkPlace.none
    private(set) var networks: Set<String> = []

    /// Every network that this Mac is on must have sharing turned on.
    var isOpen: Bool {
        guard case .networks(let here) = place else { return false }
        return here.isSubset(of: networks)
    }
    mutating func setOpen(_ isOpen: Bool) {
        guard case .networks(let here) = place else { return }
        if isOpen { networks.formUnion(here) } else { networks.subtract(here) }
    }
}
