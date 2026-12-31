import AppKit

/// Shows one version. Both get the same moment, at the same time.
@MainActor
public protocol VersionView: NSView {
    func show(_ moment: Moment)
}

/// What one trial needs.
@MainActor
public struct Material {
    /// Without one, the pictures stand still, and there is nothing to move in.
    public var deck: Deck?
    public var left: any VersionView
    public var right: any VersionView
    public init(deck: Deck?, left: any VersionView, right: any VersionView) {
        (self.deck, self.left, self.right) = (deck, left, right)
    }
}

/// A test. This is all that a test app has to write itself.
@MainActor
public protocol Experiment: AnyObject {
    var name: String { get }
    var versions: (String, String) { get }
    var trials: [Trial] { get }
    /// Where the result is saved, as JSON.
    var results: URL { get }
    /// `left` and `right` are the versions to show. They must not be told to the user.
    func prepare(_ trial: Trial, left: String, right: String) async throws -> Material
}
