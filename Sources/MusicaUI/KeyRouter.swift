import AppKit

/// Decides what a key without a menu shortcut does. Kept apart from AppKit events for testing.
enum KeyAction: Equatable {
    case togglePlay
    case changeVolume(Double)
    case type(String)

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
        case NSUpArrowFunctionKey: return context.isNowPlaying ? .changeVolume(0.05) : nil
        case NSDownArrowFunctionKey: return context.isNowPlaying ? .changeVolume(-0.05) : nil
        case 0xF700...0xF8FF: return nil
        default: break
        }
        if key == " ", !context.isTyping { return .togglePlay }
        let isText = key == " " || key.properties.generalCategory != .control
        return context.acceptsTyping && isText ? .type(characters) : nil
    }
}
