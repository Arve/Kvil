import SwiftUI

public struct SettingsView: View {
    private let session: AppSession
    public init(session: AppSession) { self.session = session }

    public var body: some View {
        @Bindable var model = session.model
        @Bindable var session = session
        Form {
            Section("Playback") {
                Toggle(
                    "Allow seeking within tracks",
                    isOn: Binding { session.player.allowsSeeking } set: {
                        session.player.setAllowsSeeking($0)
                    })
                Text("When off, the position slider shows where you are but cannot be moved.")
                    .font(.caption).foregroundStyle(.secondary)
                Toggle(
                    "Keep the display on while Now Playing is in full screen",
                    isOn: $session.keepsDisplayAwake)
            }
            Section("Appearance") {
                Picker("Appearance", selection: $session.appearance) {
                    ForEach(Appearance.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
            }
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
