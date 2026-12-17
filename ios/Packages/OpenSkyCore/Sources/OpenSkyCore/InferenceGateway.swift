// The single entry point for inference. Tier 0 is answered on device; cloud
// tiers pass the consent gate, then walk a bounded route plan.
import Foundation

public struct FailedAttempt: Sendable, Equatable {
    public let step: RouteStep
    public let error: InferenceError
}

public struct InferenceResult: Sendable, Equatable {
    public let text: String
    public let toolCalls: [ToolCall]
    public let usage: TokenUsage?
    public let telemetry: ResponseTelemetry
    /// The route step that produced this answer.
    public let servedBy: RouteStep
    /// Earlier steps of the plan that failed before `servedBy` answered.
    public let failedAttempts: [FailedAttempt]
}

/// One recorded cloud call. Never contains prompt text, transcripts or frames.
public struct TelemetryRecord: Sendable, Equatable {
    public let tier: CloudTier
    public let provider: ProviderID
    public let model: String
    public let status: Int
    public let usage: TokenUsage?
    public let telemetry: ResponseTelemetry
}

public actor InferenceGateway {
    public static let telemetryCapacity = 100

    private let surplus: SurplusIntelligenceProvider
    private let akash: AkashMLProvider
    private let consent: AIConsentGate
    private let router: TieredRouter
    private let now: @Sendable () -> Date
    private var parser = CommandParser()
    private var cooldownUntil: [RouteStep: Date] = [:]
    private var telemetry: [TelemetryRecord] = []

    public init(
        surplus: SurplusIntelligenceProvider,
        akash: AkashMLProvider,
        consent: AIConsentGate,
        router: TieredRouter = TieredRouter(),
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.surplus = surplus
        self.akash = akash
        self.consent = consent
        self.router = router
        self.now = now
    }

    /// The most recent telemetry records, oldest first.
    public var recentTelemetry: [TelemetryRecord] { telemetry }

    // MARK: - Tier 0

    /// Tier 0: returns a deterministic command for the utterance, or nil when
    /// it is free-form speech for a cloud tier. No network, no consent needed,
    /// 0 LLM tokens.
    public func shortCircuit(_ utterance: String) -> LocalCommand? {
        parser.match(utterance, now: now().timeIntervalSinceReferenceDate)
    }

    /// Tell the gateway a local command ran, so "a little more" can follow a scroll.
    public func localCommandCompleted(_ command: LocalCommand) {
        parser.completed(command, now: now().timeIntervalSinceReferenceDate)
    }

    // MARK: - Tiers 1-3

    /// Runs one cloud turn. Throws `InferenceError.consentRequired` before
    /// any network I/O if the AI consent gate has not been accepted.
    ///
    /// Each step of the plan is tried at most once (never more than
    /// `TieredRouter.maxAttempts` requests). A step that answered with
    /// Retry-After is skipped by later turns until that time has passed.
    public func complete(
        _ request: InferenceRequest,
        tier: CloudTier,
        options: RoutingOptions = RoutingOptions()
    ) async throws -> InferenceResult {
        try await consent.requireAccepted()

        var failures: [FailedAttempt] = []
        for step in router.plan(for: tier, options: options) {
            if let until = cooldownUntil[step], until > now() {
                failures.append(FailedAttempt(step: step, error: .coolingDown(until: until)))
                continue
            }
            do {
                let payload: CompletionPayload
                switch step {
                case .surplus(let route):
                    payload = try await surplus.complete(request, route: route)
                case .akash(let model):
                    payload = try await akash.complete(request, model: model)
                }
                record(payload, tier: tier, step: step)
                return InferenceResult(
                    text: payload.text,
                    toolCalls: payload.toolCalls,
                    usage: payload.usage,
                    telemetry: payload.telemetry,
                    servedBy: step,
                    failedAttempts: failures
                )
            } catch let error as InferenceError {
                if let retryAfter = error.retryAfter {
                    cooldownUntil[step] = now().addingTimeInterval(retryAfter)
                }
                guard error.allowsFailover else {
                    throw error
                }
                failures.append(FailedAttempt(step: step, error: error))
            }
        }
        throw InferenceError.allRoutesFailed(failures.map { $0.error })
    }

    private func record(_ payload: CompletionPayload, tier: CloudTier, step: RouteStep) {
        telemetry.append(
            TelemetryRecord(
                tier: tier,
                provider: step.provider,
                model: step.model,
                status: payload.status,
                usage: payload.usage,
                telemetry: payload.telemetry
            )
        )
        if telemetry.count > Self.telemetryCapacity {
            telemetry.removeFirst(telemetry.count - Self.telemetryCapacity)
        }
    }
}
