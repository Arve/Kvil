import AppKit
import KvilNetwork

/// Asks whether a device may browse the library (SRV-003). An AppKit sheet, because it waits its turn
/// when another sheet, such as Edit Info, is open.
@MainActor
final class SharingPrompt {
    typealias Answer = (DeviceQuestion.ID, Bool) -> Void
    weak var window: NSWindow?
    private var wanted: (question: DeviceQuestion, answer: Answer)?
    /// Lets the icon in the Dock bounce, until the user comes to Kvil or the question is gone.
    private var call: (id: DeviceQuestion.ID, request: Int)?
    private let startCalling: () -> Int
    private let stopCalling: (Int) -> Void
    /// Nil in tests that do not need it.
    let notices: (any NoticeCenter)?
    private let isInFront: () -> Bool
    private var shown: (id: DeviceQuestion.ID, alert: NSAlert, window: NSWindow)?

    init(
        notices: (any NoticeCenter)? = nil, isInFront: @escaping () -> Bool = { NSApp?.isActive == true },
        startCalling: @escaping () -> Int = { NSApp?.requestUserAttention(.criticalRequest) ?? 0 },
        stopCalling: @escaping (Int) -> Void = { NSApp?.cancelUserAttentionRequest($0) }
    ) {
        (self.notices, self.isInFront) = (notices, isInFront)
        (self.startCalling, self.stopCalling) = (startCalling, stopCalling)
    }

    /// Nil takes the question away again.
    func show(_ question: DeviceQuestion?, answer: @escaping Answer) {
        wanted = question.map { ($0, answer) }
        update()
    }

    private func update() {
        if let call, call.id != wanted?.question.id {
            stopCalling(call.request)
            notices?.remove()
            self.call = nil
        }
        if let shown {
            // The next question follows when this sheet is gone. AppKit gets stuck otherwise.
            if shown.id != wanted?.question.id {
                shown.window.endSheet(shown.alert.window, returnCode: .abort)
            }
            return
        }
        guard let (question, answer) = wanted else { return }
        // The user is probably looking at the other device.
        if call == nil {
            call = (question.id, startCalling())
            // The Dock does nothing while Kvil is in front, also when it has no window.
            if window == nil || !isInFront() {
                notices?.show(Self.title(question), String(localized: "Click to open Kvil and answer."))
            }
        }
        // Without a window the question waits until there is one.
        guard let window else { return }
        let alert = Self.alert(question)
        shown = (question.id, alert, window)
        alert.beginSheetModal(for: window) { [weak self] response in
            if response == .alertFirstButtonReturn { answer(question.id, true) }
            if response == .alertSecondButtonReturn { answer(question.id, false) }
            Task {
                self?.shown = nil
                self?.update()
            }
        }
        if window.isMiniaturized { window.deminiaturize(nil) }
    }

    private static func title(_ question: DeviceQuestion) -> String {
        String(localized: "“\(question.name)” is trying to connect")
    }

    static func alert(_ question: DeviceQuestion) -> NSAlert {
        let alert = NSAlert()
        alert.messageText = title(question)
        alert.informativeText =
            String(localized: """
            It wants to browse your music library. The name comes from the network and can be false, \
            so only allow a device that you are using right now. Kvil remembers your answer for this device.
            """)
        // The question can appear while the user types, so neither Return nor Space allows anything.
        alert.addButton(withTitle: String(localized: "Allow")).keyEquivalent = ""
        let refusal = alert.addButton(withTitle: String(localized: "Don’t Allow"))
        refusal.keyEquivalent = "\u{1b}"
        alert.window.initialFirstResponder = refusal
        return alert
    }
}
