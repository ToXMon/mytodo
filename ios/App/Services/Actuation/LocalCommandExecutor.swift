import Foundation
import OpenSkyCore
import UIKit

@MainActor
final class LocalCommandExecutor {
    let webActuator: WebViewActuator
    var onSessionControl: ((SessionControl) -> Void)?

    init(webActuator: WebViewActuator) {
        self.webActuator = webActuator
    }

    func execute(_ command: LocalCommand) async {
        switch command {
        case .webView(let action):
            await webActuator.apply(action)
        case .intent(let intent):
            await AppIntentRunner.run(intent)
        case .session(let control):
            onSessionControl?(control)
        }
    }
}

enum AppIntentRunner {
    @MainActor
    static func run(_ intent: SystemIntent) async {
        switch intent {
        case .openApp(let target):
            guard let url = url(for: target) else { return }
            await UIApplication.shared.open(url)
        }
    }

    private static func url(for target: AppTarget) -> URL? {
        switch target {
        case .calendar: return URL(string: "calshow://")
        case .mail: return URL(string: "message://")
        case .calculator: return URL(string: "calc://")
        case .notes: return URL(string: "mobilenotes://")
        case .files: return URL(string: "shareddocuments://")
        case .browser: return URL(string: "https://")
        case .settings: return URL(string: UIApplication.openSettingsURLString)
        case .music: return URL(string: "music://")
        case .camera: return URL(string: "camera://")
        }
    }
}
