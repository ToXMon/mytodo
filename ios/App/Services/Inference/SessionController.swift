import Foundation
import Network
import OpenSkyCore
import Observation

enum FailoverBannerKind: Equatable, Sendable {
    case surplusToAkash
    case akashToSurplus
    case backOnSurplus
    case backOnAkash
    case unavailable
}

@MainActor
@Observable
final class SessionController {
    private(set) var subState: SharingSubState = .watching
    private(set) var statusMessage: String = ""
    private(set) var offline = false
    private(set) var showBackOnline = false
    private(set) var failoverBanner: FailoverBannerKind?
    private(set) var pendingConfirmation: ReviewedAction?
    private(set) var confirmationPreview: String = AppCopy.Destructive.detailsUnavailable
    private(set) var agentReply: String = ""
    private(set) var recentTelemetry: [TelemetryRecord] = []

    let epoch = SessionEpoch()
    let actionGuard = ActionGuard()
    let consentGate: AIConsentGate
    let gateway: InferenceGateway
    let capture = CapturePlane()
    let voice = VoicePlane()
    let webActuator: WebViewActuator
    let executor: LocalCommandExecutor
    let liveActivity = SharingActivityController()
    let modeB = ModeBBridgeClient()
    let credits = CreditStore()

    private let pathMonitor = NWPathMonitor()
    private var pathTask: Task<Void, Never>?
    private var confirmationTimeout: Task<Void, Never>?
    private var lastPrimaryProvider: ProviderID?
    private var pendingCloudUtterance: String?

    var onNeedsConsent: (() -> Void)?
    var onShowConfirmation: (() -> Void)?

    init(consentGate: AIConsentGate, gateway: InferenceGateway) {
        self.consentGate = consentGate
        self.gateway = gateway
        let actuator = WebViewActuator()
        self.webActuator = actuator
        let exec = LocalCommandExecutor(webActuator: actuator)
        self.executor = exec
        exec.onSessionControl = { [weak self] control in
            Task { @MainActor in
                await self?.handleSessionControl(control)
            }
        }
    }

    func start() {
        pathMonitor.pathUpdateHandler = { [weak self] path in
            Task { @MainActor in
                self?.handlePath(path)
            }
        }
        pathMonitor.start(queue: DispatchQueue(label: "ai.opensky.path"))
    }

    func tearDown() {
        pathMonitor.cancel()
        pathTask?.cancel()
        confirmationTimeout?.cancel()
        liveActivity.end()
        voice.stopListening()
    }

    func beginSharingSession() async {
        await capture.startSharing()
        let consentOK = await consentAllowsCloud()
        subState = consentOK ? .watching : .onDeviceOnly
        updateStatus()
        liveActivity.start(sessionID: UUID().uuidString, subState: subState)
        let uiTesting = ProcessInfo.processInfo.arguments.contains("-ui-testing")
        if !uiTesting {
            voice.startListening { [weak self] utterance in
                Task { @MainActor in
                    await self?.handleUtterance(utterance)
                }
            }
        }
    }

    func stopSharingSession() async {
        await bump(.stop)
        voice.stopListening()
        await capture.stop()
        liveActivity.end()
        subState = .watching
        pendingConfirmation = nil
    }

    func handleTypedInput(_ text: String) async {
        await handleUtterance(text)
    }

    func handleUtterance(_ utterance: String) async {
        if pendingConfirmation != nil {
            // Voice during confirmation is barge-in: cancel, never confirm.
            await cancelConfirmation(reason: "barge-in")
            return
        }

        await bump(.bargeIn)
        subState = .listening
        updateStatus()

        if let command = await gateway.shortCircuit(utterance) {
            subState = .acting
            statusMessage = "On-device: \(utterance)"
            agentReply = statusMessage
            updateStatus()
            await executor.execute(command)
            await gateway.localCommandCompleted(command)
            subState = capture.isPaused ? .paused : .watching
            updateStatus()
            return
        }

        if offline {
            statusMessage = AppCopy.Offline.cloudNeedsConnection
            subState = .offline
            updateStatus()
            return
        }

        let allowsCloud = await consentAllowsCloud()
        guard allowsCloud else {
            pendingCloudUtterance = utterance
            onNeedsConsent?()
            return
        }

        await runCloudTurn(utterance)
    }

    func resumePendingCloudIfAny() async {
        guard let utterance = pendingCloudUtterance else { return }
        pendingCloudUtterance = nil
        await runCloudTurn(utterance)
    }

    func dismissFailoverBanner() {
        failoverBanner = nil
    }

    private func runCloudTurn(_ utterance: String) async {
        subState = .thinking
        updateStatus()
        let request = InferenceRequest(
            messages: [
                ChatMessage(
                    role: .system,
                    text: "You help the user. Prefer the ios_actions tool for in-app browser actions."
                ),
                ChatMessage(role: .user, text: utterance),
            ],
            tools: [ActionSchema.tool]
        )

        do {
            let result = try await epoch.runIfCurrent {
                try await self.gateway.complete(request, tier: .triage)
            }
            guard let result else {
                subState = .watching
                updateStatus()
                return
            }
            recentTelemetry = await gateway.recentTelemetry
            handleFailover(from: result)
            agentReply = result.text
            if let call = result.toolCalls.first {
                await processToolCall(call)
            } else {
                subState = .watching
                updateStatus()
            }
        } catch let error as InferenceError {
            if case .consentRequired = error {
                pendingCloudUtterance = utterance
                onNeedsConsent?()
            } else {
                failoverBanner = .unavailable
                statusMessage = AppCopy.Failover.unavailable
                subState = .watching
                updateStatus()
            }
        } catch {
            statusMessage = error.localizedDescription
            subState = .watching
            updateStatus()
        }
    }

    private func processToolCall(_ call: ToolCall) async {
        do {
            let reviewed = try await actionGuard.review(json: Data(call.arguments.utf8)) { [webActuator] point in
                // Sync bridge: label resolution happens before authorize for taps we already know.
                _ = point
                return nil
            }
            for item in reviewed {
                if case .requiresPhysicalConfirmation = item.verdict {
                    pendingConfirmation = item
                    confirmationPreview = preview(for: item)
                    subState = .needsYou
                    updateStatus()
                    voice.isMutedForDestructiveSheet = true
                    onShowConfirmation?()
                    scheduleConfirmationTimeout()
                    return
                }
                let permit = try await actionGuard.authorize(item)
                await executePermit(permit)
            }
            subState = .watching
            updateStatus()
        } catch {
            statusMessage = "Action rejected."
            subState = .watching
            updateStatus()
        }
    }

    func confirmDestructive() async {
        guard let reviewed = pendingConfirmation else { return }
        confirmationTimeout?.cancel()
        let token = PhysicalConfirmation(userTappedConfirmFor: reviewed)
        do {
            let permit = try await actionGuard.authorize(reviewed, confirmation: token)
            pendingConfirmation = nil
            voice.isMutedForDestructiveSheet = false
            subState = .acting
            updateStatus()
            await executePermit(permit)
            subState = .watching
            updateStatus()
        } catch {
            await cancelConfirmation(reason: "authorize-failed")
        }
    }

    func cancelConfirmation(reason: String) async {
        confirmationTimeout?.cancel()
        pendingConfirmation = nil
        voice.isMutedForDestructiveSheet = false
        await actionGuard.invalidateAll()
        await bump(.bargeIn)
        subState = .watching
        updateStatus()
        _ = reason
    }

    /// Demo helper for UI tests: present a destructive sheet without a live model.
    func presentDemoDestructiveConfirmation() async {
        let json = Data(#"{"actions":[{"action":"tap","x":0.5,"y":0.5}]}"#.utf8)
        if let reviewed = try? await actionGuard.review(json: json, targetLabel: { _ in "Send" }),
           let first = reviewed.first {
            pendingConfirmation = first
            confirmationPreview = "Send message to Alex"
            subState = .needsYou
            updateStatus()
            voice.isMutedForDestructiveSheet = true
            onShowConfirmation?()
            scheduleConfirmationTimeout()
        }
    }

    private func executePermit(_ permit: ExecutionPermit) async {
        switch permit.action {
        case .tap(let point), .doubleTap(let point), .longPress(let point):
            await webActuator.tapNormalized(point)
        case .scroll(let dy):
            await webActuator.apply(.scrollBy(dy: dy))
        case .type(let text):
            await webActuator.apply(.insertText(text))
        case .open(let app):
            await AppIntentRunner.run(.openApp(app))
        case .label(let text, _):
            await webActuator.apply(.highlight(label: text))
        case .box, .wait:
            break
        }
    }

    private func handleSessionControl(_ control: SessionControl) async {
        switch control {
        case .stop:
            await stopSharingSession()
        case .pause:
            await bump(.stop)
            capture.pause()
            subState = .paused
            updateStatus()
        case .resume:
            capture.resume()
            subState = .watching
            updateStatus()
        }
    }

    private func bump(_ reason: SessionEpoch.BumpReason) async {
        await epoch.bump(reason)
        await actionGuard.invalidateAll()
    }

    private func consentAllowsCloud() async -> Bool {
        let state = await consentGate.state
        return state.permitsCloudCalls(for: AIConsentDisclosure.current)
    }

    private func handlePath(_ path: NWPath) {
        let wasOffline = offline
        offline = path.status != .satisfied
        if offline {
            subState = .offline
            updateStatus()
        } else if wasOffline {
            showBackOnline = true
            subState = capture.isCapturing ? .watching : subState
            updateStatus()
            pathTask?.cancel()
            pathTask = Task { @MainActor in
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                self.showBackOnline = false
            }
        }
    }

    private func handleFailover(from result: InferenceResult) {
        guard let failed = result.failedAttempts.first else {
            if let last = lastPrimaryProvider, last != result.servedBy.provider {
                switch result.servedBy.provider {
                case .surplusIntelligence: failoverBanner = .backOnSurplus
                case .akashML: failoverBanner = .backOnAkash
                }
            }
            lastPrimaryProvider = result.servedBy.provider
            return
        }
        switch (failed.step.provider, result.servedBy.provider) {
        case (.surplusIntelligence, .akashML):
            failoverBanner = .surplusToAkash
        case (.akashML, .surplusIntelligence):
            failoverBanner = .akashToSurplus
        default:
            break
        }
        lastPrimaryProvider = result.servedBy.provider
    }

    private func scheduleConfirmationTimeout() {
        confirmationTimeout?.cancel()
        confirmationTimeout = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 60_000_000_000)
            guard !Task.isCancelled else { return }
            await self.cancelConfirmation(reason: "timeout")
        }
    }

    private func preview(for reviewed: ReviewedAction) -> String {
        switch reviewed.verdict {
        case .requiresPhysicalConfirmation(.destructiveTarget(let keyword)):
            return "\(keyword) action"
        case .requiresPhysicalConfirmation(.unknownTarget):
            return AppCopy.Destructive.detailsUnavailable
        case .requiresPhysicalConfirmation(.submitsText):
            return "Submit typed text"
        case .allowed:
            return ""
        }
    }

    private func updateStatus() {
        liveActivity.update(subState)
    }
}

private extension RouteStep {
    var provider: ProviderID {
        switch self {
        case .surplus: return .surplusIntelligence
        case .akash: return .akashML
        }
    }
}
