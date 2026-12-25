import Foundation
import Testing
import os

@testable import MusicaNetwork

struct KnownNetworksTests {
    private func service(
        _ interface: String, _ address: String = "192.168.1.5", router: String? = nil
    ) -> [String: Any] {
        var service: [String: Any] = ["InterfaceName": interface, "Addresses": [address]]
        service["ARPResolvedHardwareAddress"] = router
        return service
    }

    @Test("WIIM-030: a network is recognised by its router")
    func place() {
        let home = NetworkPlace(services: [service("en0", router: "02:00:00:00:00:01")])
        #expect(home == NetworkPlace(services: [service("en5", "192.168.1.9", router: "02:00:00:00:00:01")]))
        // The same addresses, as in many homes and cafés.
        #expect(home != NetworkPlace(services: [service("en0", router: "02:00:00:00:00:02")]))
        // Wi-Fi and cable at home are one network, and a tunnel is not one.
        #expect(home == NetworkPlace(services: [
            service("en0", router: "02:00:00:00:00:01"), service("en5", router: "02:00:00:00:00:01"),
            service("utun4", "10.0.0.2"),
        ]))
        #expect(NetworkPlace(services: []) == .none)
        #expect(NetworkPlace(services: [service("en0", "169.254.3.4")]) == .none)
        #expect(NetworkPlace(services: [service("en0")]) == .unidentified)
        // One network that cannot be recognised is enough.
        #expect(NetworkPlace(services: [
            service("en0", router: "02:00:00:00:00:01"), service("en5"),
        ]) == .unidentified)
    }

    @Test("WIIM-030: an unknown network is searched only on request")
    func permission() {
        var permission = SearchPermission(known: ["home"], place: .networks(["home"]))
        #expect(permission.search == .automatic && permission.allowsSearch)
        permission.move(to: .networks(["cafe"]))
        #expect(permission.search == .waiting && !permission.allowsSearch)
        permission.request()
        #expect(permission.search == .requested && permission.allowsSearch)
        // A short loss keeps the request, another network ends it.
        permission.move(to: .none)
        #expect(!permission.allowsSearch)
        permission.move(to: .networks(["cafe"]))
        #expect(permission.search == .requested)
        permission.move(to: .networks(["home"]))
        #expect(permission.search == .automatic)
        permission.move(to: .networks(["cafe"]))
        #expect(permission.search == .waiting)
        // Being at home as well does not make the other one known.
        permission.move(to: .networks(["home", "cafe"]))
        #expect(permission.search == .waiting)
    }

    @Test("WIIM-030: a network is remembered only after a search that the user asked for")
    func remembering() {
        var permission = SearchPermission(known: [], place: .networks(["home"]))
        var isNew = permission.remember()
        #expect(!isNew)
        permission.request()
        isNew = permission.remember()
        #expect(isNew && permission.known == ["home"])
        #expect(permission.search == .automatic)
        isNew = permission.remember()
        #expect(!isNew)

        permission.move(to: .unidentified)
        #expect(permission.search == .waiting)
        permission.request()
        isNew = permission.remember()
        #expect(permission.allowsSearch && !isNew)
        permission.move(to: .none)
        permission.move(to: .unidentified)
        #expect(permission.search == .waiting)
    }

    private final class FakeNetwork: NetworkSource {
        let state = OSAllocatedUnfairLock<(NetworkPlace, (@Sendable () -> Void)?)>(
            uncheckedState: (.networks(["cafe"]), nil))
        var place: NetworkPlace { state.withLockUnchecked { $0.0 } }
        func onChange(_ handler: @escaping @Sendable () -> Void) {
            state.withLockUnchecked { $0.1 = handler }
        }
        func move(to place: NetworkPlace) {
            state.withLockUnchecked {
                $0.0 = place
                return $0.1
            }?()
        }
    }

    @Test("WIIM-030: the finder follows the network, and waits on an unknown one")
    func finder() async throws {
        let suite = "musica-test-\(UUID())"
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        let network = FakeNetwork()
        // Never on a known network here, because that would search the real one (TEST-001).
        let finder = WiiMFinder(networks: network, defaults: UserDefaults(suiteName: suite)!)
        #expect(finder.search == .waiting && finder.devices.isEmpty)
        var changes = finder.changes().makeAsyncIterator()
        network.move(to: .none)
        await changes.next()
        #expect(finder.search == .automatic)
        network.move(to: .unidentified)
        await changes.next()
        #expect(finder.search == .waiting)
        finder.remember()
        #expect(UserDefaults(suiteName: suite)!.stringArray(forKey: WiiMFinder.knownNetworks) == nil)
    }
}
