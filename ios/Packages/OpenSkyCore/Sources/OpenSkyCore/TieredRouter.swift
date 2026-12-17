// Tier 0-3 routing. Tier 0 is on device (`CommandParser`); Tiers 1-3 are
// cloud tiers with a bounded, ordered route plan each.
import Foundation

public enum CloudTier: Int, Sendable, Equatable, CaseIterable {
    /// Tier 1: text triage and context pruning.
    case triage = 1
    /// Tier 2: high-frequency vision grounding.
    case vision = 2
    /// Tier 3: deep planning and recovery escalation.
    case planning = 3
}

public enum SurplusTriageModel: String, Sendable, Hashable, CaseIterable {
    case gpt6Luna = "gpt-6-luna"
    case deepseekV41Flash = "deepseek-v4.1-flash-1017"
}

public enum SurplusVisionModel: String, Sendable, Hashable, CaseIterable {
    case glm53FlashX = "glm-5.3-flashx"
    case kimiK31Pro = "kimi-k3.1-pro"
}

public enum SurplusPlanningModel: String, Sendable, Hashable, CaseIterable {
    case gpt62Astra = "gpt-6.2-astra"
    case claudeSonnet55 = "claude-sonnet-5.5"
}

/// A Surplus Intelligence route. The discount floor and latency budget are
/// derived from the tier, so a Tier 3 model cannot be sent below /min55/.
public enum SurplusRoute: Sendable, Hashable {
    case triage(SurplusTriageModel)
    case ultraSpotVision(SurplusVisionModel)
    case planning(SurplusPlanningModel)

    public var model: String {
        switch self {
        case .triage(let model):
            return model.rawValue
        case .ultraSpotVision(let model):
            return model.rawValue
        case .planning(let model):
            return model.rawValue
        }
    }

    /// The N of `/zdr/min{N}/`.
    public var minDiscountFloor: Int {
        switch self {
        case .triage:
            return 50
        case .ultraSpotVision:
            return 60
        case .planning:
            return 55
        }
    }

    /// `si_route.max_latency_ms`, where the tier defines one.
    public var maxLatencyMs: Int? {
        switch self {
        case .triage:
            return 1500
        case .ultraSpotVision:
            return 3500
        case .planning:
            return nil
        }
    }
}

public enum AkashModel: String, Sendable, Hashable, CaseIterable {
    case gptOSS20B = "openai/gpt-oss-20b"
    case qwen4 = "Qwen/Qwen4-35B-A3B"
    case qwen38 = "Qwen/Qwen3.8-27B"
    case glm53 = "zai-org/GLM-5.3"

    public var reasoningEffort: String? {
        switch self {
        case .gptOSS20B:
            return "low"
        case .qwen4, .qwen38, .glm53:
            return nil
        }
    }
}

public enum RouteStep: Sendable, Hashable {
    case surplus(SurplusRoute)
    case akash(AkashModel)

    public var provider: ProviderID {
        switch self {
        case .surplus:
            return .surplusIntelligence
        case .akash:
            return .akashML
        }
    }

    public var model: String {
        switch self {
        case .surplus(let route):
            return route.model
        case .akash(let model):
            return model.rawValue
        }
    }
}

public struct RoutingOptions: Sendable, Equatable {
    public var triageModel: SurplusTriageModel
    public var planningModel: SurplusPlanningModel
    /// Non-nil turns on the optional "Surplus Ultra-Spot Vision" mode for Tier 2.
    public var ultraSpotVision: SurplusVisionModel?
    /// Escalates Tier 2 to Qwen/Qwen3.8-27B for precise tap disambiguation.
    public var precisionGrounding: Bool

    public init(
        triageModel: SurplusTriageModel = .gpt6Luna,
        planningModel: SurplusPlanningModel = .gpt62Astra,
        ultraSpotVision: SurplusVisionModel? = nil,
        precisionGrounding: Bool = false
    ) {
        self.triageModel = triageModel
        self.planningModel = planningModel
        self.ultraSpotVision = ultraSpotVision
        self.precisionGrounding = precisionGrounding
    }
}

public struct TieredRouter: Sendable {
    /// No plan is longer than this, and each step is tried at most once.
    public static let maxAttempts = 2

    public init() {}

    /// The ordered steps for a tier: the primary, then its failover target.
    public func plan(for tier: CloudTier, options: RoutingOptions = RoutingOptions()) -> [RouteStep] {
        switch tier {
        case .triage:
            return [.surplus(.triage(options.triageModel)), .akash(.gptOSS20B)]
        case .vision:
            let backbone: AkashModel = options.precisionGrounding ? .qwen38 : .qwen4
            if let model = options.ultraSpotVision {
                return [.surplus(.ultraSpotVision(model)), .akash(backbone)]
            }
            return [.akash(backbone)]
        case .planning:
            return [.surplus(.planning(options.planningModel)), .akash(.glm53)]
        }
    }
}
