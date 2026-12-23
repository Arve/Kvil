import AppKit

/// Decides what a key without a menu shortcut does. Kept apart from AppKit events for testing.
enum KeyAction: Equatable {
    case togglePlay
    case changeVolume(Double)
    case type(String)

    static let volumeStep = 0.05

    /// Cmd with an arrow moves the cursor while editing text, so the menu must not take it.
    static func belongsToText(_ characters: String, isCommand: Bool, isEditing: Bool) -> Bool {
        guard isCommand, isEditing, let key = characters.unicodeScalars.first else { return false }
        return (NSUpArrowFunctionKey...NSRightArrowFunctionKey).contains(Int(key.value))
    }

    struct Context {
        /// A text field has the focus.
        var isEditing = false
        var isNowPlaying = false
        var acceptsTyping = false
        var isTyping = false
    }

    static func action(for characters: String, in context: Context) -> KeyAction? {
        guard !context.isEditing, let key = characters.unicodeScalars.first else { return nil }
        // Keys such as arrows arrive as private-use characters.
        switch Int(key.value) {
        case NSUpArrowFunctionKey: return context.isNowPlaying ? .changeVolume(volumeStep) : nil
        case NSDownArrowFunctionKey: return context.isNowPlaying ? .changeVolume(-volumeStep) : nil
        case 0xF700...0xF8FF: return nil
        default: break
        }
        if key == " ", !context.isTyping { return .togglePlay }
        let isText = key == " " || key.properties.generalCategory != .control
        return context.acceptsTyping && isText ? .type(characters) : nil
    }
}
