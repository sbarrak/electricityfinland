import Foundation

/// Optional mode: use the self-hosted server (app/main.py) instead of the public feeds. Filled in below.
@MainActor
final class Server: ObservableObject {
    static let shared = Server()
    var enabled: Bool { false }
}

extension PriceStore {
    func refreshFromServer() async {}
    func sendDueMessages() async {}
}
