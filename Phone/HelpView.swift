import SwiftUI
import ContactsUI
import MessageUI

/// Choose one person to ask, what to say, and how it is sent.
struct HelpView: View {
    @ObservedObject var app: Controller
    @ObservedObject var prefs: Prefs
    let look: Look

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Text("One tap, or saying call for help, asks somebody you trust to check on you.")
                Text("This is not an emergency service. In an emergency, call your local emergency number.").bold()
                heading("Who to ask")
                Button { ContactChoice.show { name, number in prefs.helpName = name; prefs.helpNumber = number } } label: {
                    BigLabel("Choose from my contacts", look: look, filled: !prefs.helpReady)
                }
                field("Their name", $prefs.helpName)
                field("Their phone number", $prefs.helpNumber).keyboardType(.phonePad)
                heading("What to say")
                field("Message", $prefs.helpMessage)
                heading("How to send it")
                choice("I tap Send myself", on: !prefs.helpAlone) { prefs.helpAlone = false }
                choice("Send it for me after 5 seconds", on: prefs.helpAlone) { prefs.helpAlone = true }
                if prefs.helpAlone { steps }
                Button { app.callForHelp(test: true) } label: { BigLabel("Send a test message", look: look, filled: prefs.helpReady) }
                    .disabled(!prefs.helpReady)
                Text("The test really sends. It says that you don't need help right now.")
            }
            .font(.system(size: padded(26), weight: .semibold))
            .padding(22)
        }
        .background(look.back).foregroundStyle(look.ink)
        .bigBack(look)
    }

    @ViewBuilder private var steps: some View {
        heading("Set this up once")
        Text("Only Apple's Shortcuts app can send a message without a tap. Somebody can help you with this part.")
        ForEach(Array(["Open Shortcuts and tap the plus sign to make a new one.",
                       "Name it exactly \(HelpCall.shortcut).",
                       "Add the action called Send Message.",
                       "For the message, choose Shortcut Input. For the recipient, choose the same person as above.",
                       "Open the action's details and turn off Show When Run.",
                       "Come back here and send a test. If it asks for permission, choose Always Allow."].enumerated()), id: \.offset) { i, s in
            Text("\(i + 1). \(s)")
        }
        Button { UIPasteboard.general.string = HelpCall.shortcut; app.speak("Copied the name") } label: { BigLabel("Copy the name", look: look) }
        Button { if let u = URL(string: "shortcuts://create-shortcut") { UIApplication.shared.open(u) } } label: { BigLabel("Open Shortcuts", look: look) }
        Text("If it can't send by itself, your message opens, ready for you to tap Send.")
    }

    private func heading(_ t: String) -> some View {
        Text(t).font(.system(size: padded(34), weight: .heavy)).accessibilityAddTraits(.isHeader)
    }

    private func field(_ prompt: String, _ text: Binding<String>) -> some View {
        TextField(prompt, text: text, prompt: hint(prompt, look), axis: .vertical)
            .font(.system(size: padded(28))).padding(16)
            .background(look.key, in: RoundedRectangle(cornerRadius: 12))
            .accessibilityLabel(prompt)
    }

    private func choice(_ name: String, on: Bool, _ act: @escaping () -> Void) -> some View {
        Button(action: act) { BigLabel(name, look: look, filled: on) }.accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// The whole screen cancels, so it can't be missed.
struct HelpCountdown: View {
    let app: Controller
    let seconds: Int
    let look: Look

    var body: some View {
        Button { app.cancelHelp() } label: {
            VStack(spacing: 16) {
                Text("Asking for help in").font(.system(size: padded(38), weight: .heavy))
                Text("\(seconds)").font(.system(size: padded(120), weight: .heavy)).monospacedDigit()
                Text("Tap anywhere to cancel").font(.system(size: padded(38), weight: .heavy))
            }
            .multilineTextAlignment(.center).minimumScaleFactor(0.4).padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(look.accent).foregroundStyle(look.onAccent)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Cancel asking for help")
        .accessibilityAddTraits(.isModal)
    }
}

@MainActor private func topScreen() -> UIViewController? {
    let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
    var top = scene?.keyWindow?.rootViewController
    while let next = top?.presentedViewController, !next.isBeingDismissed { top = next }
    return top
}

/// Apple's own message screen, already filled in.
final class HelpMessage: NSObject, MFMessageComposeViewControllerDelegate {
    private static var open: HelpMessage?
    private let done: (Bool) -> Void
    private init(_ done: @escaping (Bool) -> Void) { self.done = done }

    @MainActor static func show(to number: String, text: String, done: @escaping (Bool) -> Void) -> Bool {
        guard MFMessageComposeViewController.canSendText(), let top = topScreen() else { return false }
        let keeper = HelpMessage(done)
        let screen = MFMessageComposeViewController()
        screen.recipients = [number]
        screen.body = text
        screen.messageComposeDelegate = keeper
        open = keeper
        top.present(screen, animated: true)
        return true
    }

    func messageComposeViewController(_ c: MFMessageComposeViewController, didFinishWith result: MessageComposeResult) {
        c.dismiss(animated: true)
        done(result == .sent)
        Self.open = nil
    }
}

/// Apple's own contact list. DuoMac only ever sees the one number that is chosen.
final class ContactChoice: NSObject, CNContactPickerDelegate {
    private static var open: ContactChoice?
    private let done: (String, String) -> Void
    private init(_ done: @escaping (String, String) -> Void) { self.done = done }

    @MainActor static func show(done: @escaping (String, String) -> Void) {
        guard let top = topScreen() else { return }
        let keeper = ContactChoice(done)
        let screen = CNContactPickerViewController()
        screen.displayedPropertyKeys = [CNContactPhoneNumbersKey]
        screen.predicateForEnablingContact = NSPredicate(format: "phoneNumbers.@count > 0")
        screen.predicateForSelectionOfContact = NSPredicate(value: false)      // so a number is always chosen
        screen.delegate = keeper
        open = keeper
        top.present(screen, animated: true)
    }

    func contactPicker(_ picker: CNContactPickerViewController, didSelect p: CNContactProperty) {
        if let n = p.value as? CNPhoneNumber {
            let name = p.contact.givenName.isEmpty ? CNContactFormatter.string(from: p.contact, style: .fullName) ?? "" : p.contact.givenName
            done(name, n.stringValue)
        }
        Self.open = nil
    }

    func contactPickerDidCancel(_ picker: CNContactPickerViewController) { Self.open = nil }
}
