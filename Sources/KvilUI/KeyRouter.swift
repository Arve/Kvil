import AppKit

/// Decides what a key without a menu shortcut does. Kept apart from AppKit events for testing.
enum KeyAction: Equatable {
    case togglePlay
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
        var acceptsTyping = false
        var isTyping = false
    }

    static func action(for characters: String, in context: Context) -> KeyAction? {
        guard !context.isEditing, let key = characters.unicodeScalars.first else { return nil }
        // Keys such as arrows arrive as private-use characters.
        if (0xF700...0xF8FF).contains(key.value) { return nil }
        if key == " ", !context.isTyping { return .togglePlay }
        let isText = key == " " || key.properties.generalCategory != .control
        return context.acceptsTyping && isText ? .type(characters) : nil
    }
}

/// Plain keys in the full window player that nothing else uses (KEY-008). macOS plays the alert sound for
/// a key that nobody takes.
enum PlayerKey: Equatable {
    case close
    /// Taken, without doing anything.
    case ignored
    /// For macOS, or the control that has the focus.
    case passed

    /// - Parameters:
    ///   - isGlobe: The Globe key is down. macOS also says so for arrows and other keys without a character.
    static func action(for characters: String, isGlobe: Bool, isOnControl: Bool) -> PlayerKey {
        // Nil for a key that waits for the next one, such as an accent.
        let key = characters.unicodeScalars.first?.value
        switch key {
        case 0x1B: return .close
        case 0x09, 0x19: return .passed  // Tab, also with Shift.
        default: break
        }
        let isNamed = key.map { (0xF700...0xF8FF).contains($0) } ?? false
        if isOnControl || isGlobe && !isNamed { return .passed }
        return .ignored
    }
}

/// Keys that have to come in the right order. A wrong one means starting again from the first.
struct HiddenKeys: Equatable {
    static let order: [String] =
        [
            NSUpArrowFunctionKey, NSUpArrowFunctionKey, NSDownArrowFunctionKey, NSDownArrowFunctionKey,
            NSLeftArrowFunctionKey, NSRightArrowFunctionKey, NSLeftArrowFunctionKey, NSRightArrowFunctionKey,
        ].map { String(UnicodeScalar($0)!) } + ["b", "a"]
    private var found = 0

    /// True when the last key is there.
    mutating func take(_ characters: String) -> Bool {
        guard characters.lowercased() == Self.order[found] else {
            found = 0
            return false
        }
        found += 1
        guard found == Self.order.count else { return false }
        found = 0
        return true
    }
}
