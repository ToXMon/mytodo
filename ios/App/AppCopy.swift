import Foundation

/// Exact English UI copy from `design/ux-brief-and-states.md`.
/// `{App}` is resolved to the working product name.
enum AppCopy {
    static let appName = "OpenSky"

    // MARK: - Onboarding

    enum Onboarding {
        static let page1Title = "\(appName) sees what you share and hears what you say."
        static let page1Body = "It explains what is on screen and helps you through it, step by step."

        static let page2Title = "What it can do"
        static let page2Can = [
            "Guide you by voice and on-screen hints in any app",
            "Act for you inside its own browser",
            "Run Shortcuts and app actions you allow",
        ]
        static let page2CannotTitle = "What it cannot do"
        static let page2Cannot = [
            "Tap or type inside other apps",
            "See your screen unless you start sharing",
        ]

        static let page3Line1 = "Simple commands stay on your iPhone."
        static let page3Line2 = "\"Scroll down\", \"stop\" and \"pause\" never leave the device."
        static let page3Line3 = "Harder requests need cloud AI. You decide next."

        static let continueButton = "Continue"
        static let reviewAIDataUse = "Review AI data use"

        static let micPrePrompt =
            "\(appName) needs the microphone to hear your requests. Audio is transcribed on your iPhone and is not uploaded."
        static let speechPrePrompt = "Speech is turned into text on your iPhone."
        static let screenPrePrompt =
            "You choose what to share each time. Sharing stops when you tap Stop."
        static let allow = "Allow"
        static let notNow = "Not now"
        static let back = "Back"
    }

    // MARK: - Consent gate

    enum Consent {
        static let title = "Allow cloud AI?"
        static let intro =
            "To answer requests that can't be handled on your iPhone, \(appName) sends data to two AI services:"
        static let surplusName = "Surplus Intelligence (ZDR providers)"
        static let surplusDetail = "Requests are routed only to providers labelled zero data retention."
        static let akashName = "AkashML (managed non-community open-weight models)"
        static let akashDetail = "Community-hosted models are never used for your data."
        static let whatIsSent = "What is sent"
        static let sentItems = [
            "Downscaled screenshots of the screen you are sharing",
            "Text you type and transcripts of what you say",
        ]
        static let whatIsNotSent = "What is not sent"
        static let notSentItems = [
            "Audio recordings",
            "Anything while you are not sharing or have paused",
        ]
        static let footer =
            "You can withdraw this at any time in Settings > AI data use. Without it, \(appName) still works with on-device commands only."
        static let allowCloudAI = "Allow cloud AI"
        static let useOnDeviceOnly = "Use on-device only"
        static let privacyPolicy = "Privacy policy"
        static let howDataIsHandled = "How data is handled"
        static let acceptHint =
            "Sends screenshots and text to Surplus Intelligence and AkashML when needed."
        static let turnOffCloudAI = "Turn off cloud AI"
    }

    // MARK: - Live Activity / session status

    enum Status {
        static let watching = "Sharing screen"
        static let listening = "Listening"
        static let thinking = "Thinking"
        static let acting = "Acting in browser"
        static let needsYou = "Waiting for your confirmation"
        static let paused = "Paused. Nothing is being sent."
        static let offline = "Offline. On-device commands only."
        static let onDeviceOnly = "On-device only"
        static let pause = "Pause"
        static let resume = "Resume"
        static let stop = "Stop"
        static let compactSharing = "\(appName) is sharing your screen"
    }

    // MARK: - Destructive confirmation

    enum Destructive {
        static let sendTitle = "Send this?"
        static let deleteTitle = "Delete this?"
        static let payTitle = "Pay this?"
        static func body(verb: String, object: String, destination: String) -> String {
            let parts = [verb, object, destination]
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            return "\(appName) is about to \(parts.joined(separator: " "))."
        }

        static let detailsUnavailable = "Details unavailable"
        static func cannotShowPrefix(title: String) -> String {
            "\(appName) can't show what this will do."
        }

        static let footer = "This needs your tap. It can't be confirmed by voice."
        static let send = "Send"
        static let delete = "Delete"
        static func pay(_ amount: String) -> String { "Pay \(amount)" }
        static let cancel = "Cancel"
    }

    // MARK: - Offline / failover

    enum Offline {
        static let bar = "Offline. On-device commands still work."
        static let worksOfflineTitle = "Works offline"
        static let worksOffline = [
            "Scroll, open, stop, pause and other simple commands",
            "On-device speech recognition",
        ]
        static let needsConnectionTitle = "Needs a connection"
        static let needsConnection = [
            "Understanding what is on screen",
            "Multi-step help",
        ]
        static let cloudNeedsConnection =
            "That needs a connection. I'll be ready when you're back online."
        static let backOnline = "Back online"
        static let barHint = "Shows what works offline"
    }

    enum Failover {
        static let surplusToAkash =
            "Surplus Intelligence is unavailable. Using AkashML for now."
        static let akashToSurplus =
            "AkashML is unavailable. Using Surplus Intelligence for now."
        static let backOnSurplus = "Back on Surplus Intelligence."
        static let backOnAkash = "Back on AkashML."
        static let unavailable =
            "Cloud AI is unavailable right now. Your data was not sent to any other provider. On-device commands still work."
        static let tryAgain = "Try again"
        static let details = "Details"
    }

    // MARK: - Session chrome

    enum Session {
        static let startSharing = "Start sharing"
        static let typedPlaceholder = "Type a command or request"
        static let sendTyped = "Send"
        static let openBrowser = "In-app browser"
        static let settings = "Settings"
        static let idleHint =
            "Share your screen or open the in-app browser. Simple commands stay on your iPhone."
    }
}
