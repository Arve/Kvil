import SwiftUI

public struct RootView: View {
    public init() {}

    public var body: some View {
        ContentUnavailableView(
            AppIdentity.name,
            systemImage: "opticaldisc",
            description: Text("Your library will appear here.")
        )
        .frame(minWidth: 640, minHeight: 420)
    }
}
