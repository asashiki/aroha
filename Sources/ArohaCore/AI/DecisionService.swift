import Foundation

/// Decision models such as Jev, through OpenRouter: they pick one of several options and say how sure they are.
public struct DecisionService: Sendable {
    public struct Answer: Sendable, Equatable {
        /// The key of the option picked, and how likely it is, 0–1.
        public var choice: String
        public var likelihood: Double
        /// How likely `condition` holds, 0–1.
        public var condition: Double
    }

    private static let address = URL(string: "https://openrouter.ai/api/v1/decisions")!
    private static let model = "typesafe/jev-1.14"
    private let key: String
    private let session: URLSession

    /// `protocols` replace the network in a check.
    public init(key: String, protocols: [AnyClass] = []) {
        self.key = key
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.protocolClasses = protocols + (configuration.protocolClasses ?? [])
        session = URLSession(configuration: configuration)
    }

    /// `options`: key and description. `condition`: a yes-or-no question about `state`, asked along with it, because a
    /// choice is made even when nothing fits.
    public func choose(_ state: [String: String], question: String, options: [String: String], condition: String) async throws -> Answer {
        var request = URLRequest(url: Self.address, timeoutInterval: 5)
        request.httpMethod = "POST"
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(ArohaClientInfo.userAgent, forHTTPHeaderField: "User-Agent")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "model": Self.model, "state": state,
            "questions": ["pick": ["type": "choice", "instructions": question, "criteria": options],
                          "holds": ["type": "noul", "instructions": condition]],
        ])
        let data: Data, response: URLResponse
        do { (data, response) = try await session.data(for: request, delegate: AIService.SameOrigin()) } catch {
            if Task.isCancelled { throw CancellationError() }
            throw (error as? URLError)?.code == .timedOut ? AIProblem.slow : .unreachable
        }
        switch (response as? HTTPURLResponse)?.statusCode ?? 0 {
        case 200..<300: break
        case 401: throw AIProblem.key
        case 402: throw AIProblem.spent
        case 403: throw AIProblem.forbidden
        case 429: throw AIProblem.busy
        case 500...: throw AIProblem.broken
        case let status: throw AIProblem.refused(status)
        }
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let answers = object["answers"] as? [String: Any],
              let pick = answers["pick"] as? [String: Any], let choice = pick["choice"] as? String, options[choice] != nil,
              let condition = ((answers["holds"] as? [String: Any])?["noul"] as? NSNumber)?.doubleValue else { throw AIProblem.unreadable }
        // Some models leave the single probabilities out.
        let likelihood = ((pick["probabilities"] as? [String: Any])?[choice] ?? pick["confidence"]) as? NSNumber
        return Answer(choice: choice, likelihood: likelihood?.doubleValue ?? 0, condition: condition)
    }
}
