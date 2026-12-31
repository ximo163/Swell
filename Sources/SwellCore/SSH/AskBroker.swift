import Foundation
import Observation

/// 需要用户回答的一个问题。
public struct Question: Identifiable, Sendable {
    public enum Kind: Sendable, Equatable {
        /// 第一次连接，确认服务器指纹。
        case hostKey(algorithm: String, fingerprint: String)
        case password(wasWrong: Bool)
        case passphrase(wasWrong: Bool)
        case code(prompt: String)
    }

    public let id = UUID()
    public let server: Server
    public let kind: Kind
    let owner: UUID
}

public struct Answer: Sendable {
    public var text: String
    public var remember: Bool
    public init(text: String, remember: Bool = false) {
        self.text = text
        self.remember = remember
    }
}

/// 排队等用户回答的问题。界面显示 `current`，用 `answer` / `cancel` 回应。
@MainActor @Observable
public final class AskBroker {
    public private(set) var questions: [Question] = []
    @ObservationIgnored private var waiting: [UUID: CheckedContinuation<Answer?, Never>] = [:]

    public init() {}

    public var current: Question? { questions.first }

    func ask(_ question: Question) async -> Answer? {
        await withCheckedContinuation { continuation in
            waiting[question.id] = continuation
            questions.append(question)
        }
    }

    public func answer(_ id: UUID, _ answer: Answer) { finish(id, answer) }
    public func cancel(_ id: UUID) { finish(id, nil) }

    /// 连接已经结束，它的问题不用再答。
    func dropAll(owner: UUID) {
        for question in questions where question.owner == owner { finish(question.id, nil) }
    }

    private func finish(_ id: UUID, _ answer: Answer?) {
        questions.removeAll { $0.id == id }
        waiting.removeValue(forKey: id)?.resume(returning: answer)
    }
}
