// Ports the action validation and review rules of saadkamal/opensky
// (app/commands.js `tool`, `maxSteps`, `validate`; app/controls/guard.js
// `needsReview` and its "a model cannot grant itself permission" rule;
// app/controls/review.js one-time approval), commit 555e011, MIT licence.
// Redesigned for iOS: coordinates are normalized to [0,1] instead of 0-1000,
// desktop actions (press, move, line, record, copy_region) are dropped and
// clicks become taps.
import Foundation

// MARK: - Normalized coordinates

public struct ViewportSize: Sendable, Equatable {
    public let width: Double
    public let height: Double

    /// Nil unless both sides are finite and positive.
    public init?(width: Double, height: Double) {
        guard width.isFinite, height.isFinite, width > 0, height > 0 else {
            return nil
        }
        self.width = width
        self.height = height
    }
}

public struct ViewportPoint: Sendable, Equatable {
    public let x: Double
    public let y: Double
}

public struct ViewportRect: Sendable, Equatable {
    public let x: Double
    public let y: Double
    public let width: Double
    public let height: Double
}

/// A display-agnostic point: both axes in [0,1], origin top left.
public struct NormalizedPoint: Sendable, Equatable {
    public let x: Double
    public let y: Double

    /// Nil for NaN, infinity or anything outside [0,1].
    public init?(x: Double, y: Double) {
        guard NormalizedPoint.isUnit(x), NormalizedPoint.isUnit(y) else {
            return nil
        }
        self.x = x
        self.y = y
    }

    static func isUnit(_ value: Double) -> Bool {
        value.isFinite && value >= 0 && value <= 1
    }

    /// Maps to viewport units. 1.0 lands on the last unit, not past the edge.
    public func mapped(to viewport: ViewportSize) -> ViewportPoint {
        ViewportPoint(
            x: min(x * viewport.width, max(0, viewport.width - 1)),
            y: min(y * viewport.height, max(0, viewport.height - 1))
        )
    }
}

/// A display-agnostic rectangle that lies fully inside the unit square.
public struct NormalizedRect: Sendable, Equatable {
    public let x: Double
    public let y: Double
    public let width: Double
    public let height: Double

    public init?(x: Double, y: Double, width: Double, height: Double) {
        let slack = 1e-9
        guard NormalizedPoint.isUnit(x), NormalizedPoint.isUnit(y),
              width.isFinite, height.isFinite, width > 0, height > 0,
              x + width <= 1 + slack, y + height <= 1 + slack else {
            return nil
        }
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    public func mapped(to viewport: ViewportSize) -> ViewportRect {
        ViewportRect(
            x: x * viewport.width,
            y: y * viewport.height,
            width: width * viewport.width,
            height: height * viewport.height
        )
    }
}

// MARK: - Actions and schema

/// A validated, model-proposed action. Plain values, no framework types.
public enum AgentAction: Sendable, Equatable {
    case tap(NormalizedPoint)
    case doubleTap(NormalizedPoint)
    case longPress(NormalizedPoint)
    /// Positive scrolls down.
    case scroll(dy: Int)
    case type(text: String)
    case open(AppTarget)
    case label(text: String, at: NormalizedPoint)
    case box(NormalizedRect)
    case wait

    /// The point a tap-like action lands on.
    public var tapPoint: NormalizedPoint? {
        switch self {
        case .tap(let point), .doubleTap(let point), .longPress(let point):
            return point
        case .scroll, .type, .open, .label, .box, .wait:
            return nil
        }
    }
}

public enum ActionGuardError: Error, Equatable, Sendable {
    case invalidJSON
    case invalidSchema
    case invalidBatchSize(Int)
    case unsupportedAction(String)
    case unknownField(String)
    case missingField(String)
    case invalidText
    case unsupportedApp(String)
    case invalidScroll
    case invalidPosition
    case invalidRegion
    /// A destructive action was submitted without a physical confirmation.
    case confirmationRequired
    /// The confirmation was minted for a different action.
    case confirmationMismatch
    /// The action is not from the current batch, or was already authorized.
    case staleReview
}

public enum ActionSchema {
    public static let maxActionsPerBatch = 8
    public static let maxTextLength = 5000
    public static let maxScroll = 3000
    public static let toolName = "ios_actions"

    /// Every field listed for an action is required; any other field is rejected.
    static let fields: [String: [String]] = [
        "tap": ["x", "y"],
        "double_tap": ["x", "y"],
        "long_press": ["x", "y"],
        "scroll": ["dy"],
        "type": ["text"],
        "open": ["text"],
        "label": ["text", "x", "y"],
        "box": ["x", "y", "w", "h"],
        "wait": [],
    ]

    /// The function tool offered to the models.
    public static var tool: FunctionTool {
        let appList: String = AppTarget.allCases.map { $0.rawValue }.joined(separator: ", ")
        let actionNames: [JSONValue] = fields.keys.sorted().map { JSONValue.string($0) }
        let unit: JSONValue = .object([
            "type": .string("number"),
            "minimum": .number(0),
            "maximum": .number(1),
        ])
        let actionField: JSONValue = .object([
            "type": .string("string"),
            "enum": .array(actionNames),
        ])
        let textField: JSONValue = .object([
            "type": .string("string"),
            "description": .string("Literal typing, label or app name: " + appList),
        ])
        let scrollField: JSONValue = .object([
            "type": .string("integer"),
            "description": .string("Scroll amount. Positive down."),
        ])
        let itemProperties: [String: JSONValue] = [
            "action": actionField,
            "x": unit,
            "y": unit,
            "w": unit,
            "h": unit,
            "text": textField,
            "dy": scrollField,
        ]
        let item: JSONValue = .object([
            "type": .string("object"),
            "required": .array([.string("action")]),
            "additionalProperties": .bool(false),
            "properties": .object(itemProperties),
        ])
        let actionsField: JSONValue = .object([
            "type": .string("array"),
            "minItems": .number(1),
            "maxItems": .number(Double(maxActionsPerBatch)),
            "items": item,
        ])
        let parameters: JSONValue = .object([
            "type": .string("object"),
            "required": .array([.string("actions")]),
            "additionalProperties": .bool(false),
            "properties": .object(["actions": actionsField]),
        ])
        let description: String = "Perform 1-\(maxActionsPerBatch) ordered actions per call. "
            + "All positions and dimensions use 0 to 1 on each axis. "
            + "Inspect the new screen before the next batch."
        return FunctionTool(name: toolName, description: description, parameters: parameters)
    }

    /// Decodes and validates `{"actions":[...]}`. Rejects unknown action
    /// types, unknown and missing fields, wrong value types, more than
    /// `maxActionsPerBatch` actions and out-of-range coordinates.
    public static func validate(json: Data) throws -> [AgentAction] {
        guard let root = try? JSONDecoder().decode(JSONValue.self, from: json) else {
            throw ActionGuardError.invalidJSON
        }
        guard case .object(let top) = root else {
            throw ActionGuardError.invalidSchema
        }
        for key in top.keys.sorted() where key != "actions" {
            throw ActionGuardError.unknownField(key)
        }
        guard let value = top["actions"] else {
            throw ActionGuardError.missingField("actions")
        }
        guard let items = value.arrayValue else {
            throw ActionGuardError.invalidSchema
        }
        guard (1...maxActionsPerBatch).contains(items.count) else {
            throw ActionGuardError.invalidBatchSize(items.count)
        }
        var actions: [AgentAction] = []
        for item in items {
            actions.append(try action(from: item))
        }
        return actions
    }

    private static func action(from item: JSONValue) throws -> AgentAction {
        guard case .object(let object) = item else {
            throw ActionGuardError.invalidSchema
        }
        guard let name = object["action"]?.stringValue else {
            throw ActionGuardError.missingField("action")
        }
        guard let expected = fields[name] else {
            throw ActionGuardError.unsupportedAction(name)
        }
        for key in object.keys.sorted() where key != "action" && !expected.contains(key) {
            throw ActionGuardError.unknownField(key)
        }
        for key in expected where object[key] == nil {
            throw ActionGuardError.missingField(key)
        }
        switch name {
        case "tap":
            return .tap(try point(in: object))
        case "double_tap":
            return .doubleTap(try point(in: object))
        case "long_press":
            return .longPress(try point(in: object))
        case "scroll":
            guard let dy = object["dy"]?.numberValue, dy.isFinite, dy == dy.rounded(),
                  abs(dy) <= Double(maxScroll) else {
                throw ActionGuardError.invalidScroll
            }
            return .scroll(dy: Int(dy))
        case "type":
            return .type(text: try text(in: object))
        case "open":
            let appName = try text(in: object)
            guard let app = AppTarget.resolve(appName) else {
                throw ActionGuardError.unsupportedApp(appName)
            }
            return .open(app)
        case "label":
            return .label(text: try text(in: object), at: try point(in: object))
        case "box":
            guard let x = object["x"]?.numberValue, let y = object["y"]?.numberValue,
                  let w = object["w"]?.numberValue, let h = object["h"]?.numberValue else {
                throw ActionGuardError.invalidPosition
            }
            guard NormalizedPoint(x: x, y: y) != nil else {
                throw ActionGuardError.invalidPosition
            }
            guard let rect = NormalizedRect(x: x, y: y, width: w, height: h) else {
                throw ActionGuardError.invalidRegion
            }
            return .box(rect)
        case "wait":
            return .wait
        default:
            throw ActionGuardError.unsupportedAction(name)
        }
    }

    private static func point(in object: [String: JSONValue]) throws -> NormalizedPoint {
        guard let x = object["x"]?.numberValue, let y = object["y"]?.numberValue,
              let point = NormalizedPoint(x: x, y: y) else {
            throw ActionGuardError.invalidPosition
        }
        return point
    }

    private static func text(in object: [String: JSONValue]) throws -> String {
        guard let text = object["text"]?.stringValue, !text.isEmpty,
              text.utf16.count <= maxTextLength else {
            throw ActionGuardError.invalidText
        }
        return text
    }
}

// MARK: - Destructive-action classification

public enum ConfirmationReason: Sendable, Equatable {
    /// The tap target's label contains a destructive word (send, delete, pay...).
    case destructiveTarget(keyword: String)
    /// The tap target could not be identified. Unknown targets get the same
    /// review as explicitly destructive ones.
    case unknownTarget
    /// The typed text contains a line break, which submits most forms.
    case submitsText
}

public enum ActionVerdict: Sendable, Equatable {
    case allowed
    case requiresPhysicalConfirmation(ConfirmationReason)
}

public enum DestructiveClassifier {
    /// Word stems that mark a control as destructive. A word matches when it
    /// starts with a stem, so "Sending", "Deleted" and "Payment" all match.
    public static let stems: [String] = [
        "send", "sent", "delet", "pay", "buy", "purchas", "order", "checkout",
        "submit", "remov", "eras", "discard", "transfer", "post", "publish",
        "subscrib", "donat", "confirm", "reset", "unsend", "trash",
    ]

    public static func destructiveKeyword(in label: String) -> String? {
        let words = label.lowercased().split(whereSeparator: { !$0.isLetter })
        for word in words {
            for stem in stems where word.hasPrefix(stem) {
                return stem
            }
        }
        return nil
    }

    /// `targetLabel` is the label of the control under a tap, resolved by the
    /// caller from the DOM or accessibility tree. It is never taken from the
    /// model's own proposal.
    public static func classify(_ action: AgentAction, targetLabel: String?) -> ActionVerdict {
        switch action {
        case .tap, .doubleTap, .longPress:
            guard let targetLabel, targetLabel.contains(where: { $0.isLetter }) else {
                return .requiresPhysicalConfirmation(.unknownTarget)
            }
            if let keyword = destructiveKeyword(in: targetLabel) {
                return .requiresPhysicalConfirmation(.destructiveTarget(keyword: keyword))
            }
            return .allowed
        case .type(let text):
            if text.contains(where: { $0.isNewline }) {
                return .requiresPhysicalConfirmation(.submitsText)
            }
            return .allowed
        case .scroll, .open, .label, .box, .wait:
            return .allowed
        }
    }
}

// MARK: - Review, confirmation and permits

/// An action that passed validation, with its verdict. Only `ActionGuard`
/// can create one.
public struct ReviewedAction: Sendable, Equatable {
    public let id: UUID
    public let action: AgentAction
    public let verdict: ActionVerdict

    init(id: UUID, action: AgentAction, verdict: ActionVerdict) {
        self.id = id
        self.action = action
        self.verdict = verdict
    }
}

/// Proof that the user physically tapped Confirm for one specific action.
///
/// There is deliberately no Bool, no Codable conformance and no way to build
/// one from model output. The only initializer is main-actor isolated and
/// must be called from the confirmation sheet's button handler. A token is
/// bound to one `ReviewedAction` and is good for one authorization.
public struct PhysicalConfirmation: Sendable {
    let reviewID: UUID

    @MainActor
    public init(userTappedConfirmFor reviewed: ReviewedAction) {
        self.reviewID = reviewed.id
    }
}

/// The only value an executor should accept. Only `ActionGuard.authorize`
/// can create one.
public struct ExecutionPermit: Sendable, Equatable {
    public let action: AgentAction

    init(action: AgentAction) {
        self.action = action
    }
}

public actor ActionGuard {
    private var outstanding: Set<UUID> = []

    public init() {}

    /// Validates a model tool call and classifies every action. A new batch
    /// invalidates every action of the previous one.
    public func review(
        json: Data,
        targetLabel: @Sendable (NormalizedPoint) -> String? = { _ in nil }
    ) throws -> [ReviewedAction] {
        let actions = try ActionSchema.validate(json: json)
        var reviewed: [ReviewedAction] = []
        for action in actions {
            var label: String?
            if let point = action.tapPoint {
                label = targetLabel(point)
            }
            reviewed.append(
                ReviewedAction(
                    id: UUID(),
                    action: action,
                    verdict: DestructiveClassifier.classify(action, targetLabel: label)
                )
            )
        }
        outstanding = Set(reviewed.map { $0.id })
        return reviewed
    }

    /// Turns a reviewed action into a permit, once. A destructive action
    /// needs a `PhysicalConfirmation` minted for that exact action; there is
    /// no flag that skips this.
    public func authorize(
        _ reviewed: ReviewedAction,
        confirmation: PhysicalConfirmation? = nil
    ) throws -> ExecutionPermit {
        guard outstanding.contains(reviewed.id) else {
            throw ActionGuardError.staleReview
        }
        if case .requiresPhysicalConfirmation = reviewed.verdict {
            guard let confirmation else {
                throw ActionGuardError.confirmationRequired
            }
            guard confirmation.reviewID == reviewed.id else {
                throw ActionGuardError.confirmationMismatch
            }
        }
        outstanding.remove(reviewed.id)
        return ExecutionPermit(action: reviewed.action)
    }

    /// Call when the session epoch is bumped: pending actions become stale.
    public func invalidateAll() {
        outstanding.removeAll()
    }
}
