import Foundation
import JellyfinSDK
import JellyfinSDKTesting

struct TestMetadata: JellyfinDeviceMetadataProvider {
    var clientName = "TestClient"
    var clientVersion = "1.2.3"
    var deviceName = "Test Device"
    var deviceId = "device-1"
}

/// `UserDefaults` of one test, deleted with it.
final class TestDefaults {
    let suite = "JellyfinSDKTests.\(UUID().uuidString)"
    let defaults: UserDefaults

    init() {
        defaults = UserDefaults(suiteName: suite) ?? .standard
    }

    deinit {
        defaults.removePersistentDomain(forName: suite)
    }
}

func url(_ string: String) -> URL {
    guard let url = URL(string: string) else { fatalError("Not a URL: \(string)") }
    return url
}

func account(_ userId: String, server: String = "https://a.example", name: String = "Name") -> JellyfinAccount {
    JellyfinAccount(serverURL: url(server), serverId: "s", serverName: "S", userId: userId, username: name)
}

/// The body of a request, also when `URLSession` turned it into a stream.
func bodyText(_ request: URLRequest) -> String? {
    request.httpBody.flatMap { String(data: $0, encoding: .utf8) }
}
