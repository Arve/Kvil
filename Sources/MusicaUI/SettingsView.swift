import SwiftUI

public struct SettingsView: View {
    private let session: AppSession
    public init(session: AppSession) { self.session = session }

    public var body: some View {
        @Bindable var model = session.model
        Form {
            Section("Browsing") {
                Toggle("Hide lossy music", isOn: $model.filter.hidesLossy)
                Toggle("Hide singles", isOn: $model.filter.hidesSingles)
            }
            Section("Search") {
                Toggle("Use regular expressions", isOn: $model.usesRegexSearch)
                Text("Searches use Swift's regular expression syntax and ignore upper and lower case.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 440)
        .fixedSize()
    }
}
