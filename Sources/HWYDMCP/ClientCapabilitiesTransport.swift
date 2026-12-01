import Foundation
import Logging
import MCP

/// HWYD uses no experimental client capabilities. Strip their map during initialization
/// until the Swift MCP SDK can decode object-valued entries (0.12.1 expects strings).
actor ClientCapabilitiesTransport: Transport {
    private let stdio = StdioTransport()
    nonisolated var logger: Logger { stdio.logger }

    func connect() async throws { try await stdio.connect() }
    func disconnect() async { await stdio.disconnect() }
    func send(_ data: Data) async throws { try await stdio.send(data) }

    func receive() -> AsyncThrowingStream<Data, Error> {
        AsyncThrowingStream { continuation in
            let reader = Task {
                do {
                    for try await data in await stdio.receive() {
                        continuation.yield(Self.removingExperimentalCapabilities(from: data))
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in reader.cancel() }
        }
    }

    private static func removingExperimentalCapabilities(from data: Data) -> Data {
        guard var message = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              message["method"] as? String == "initialize",
              var params = message["params"] as? [String: Any],
              var capabilities = params["capabilities"] as? [String: Any],
              capabilities["experimental"] is [String: Any] else { return data }

        capabilities.removeValue(forKey: "experimental")
        params["capabilities"] = capabilities
        message["params"] = params
        return (try? JSONSerialization.data(withJSONObject: message)) ?? data
    }
}
