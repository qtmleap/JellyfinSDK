import dnssd
import Foundation
import Network

/// Reads what `URLSession` and Network say about a failed connection beyond the error code.
enum JellyfinConnectionFailure {
    /// Whether the server got as far as showing a certificate. `URLSession` also reports some refused certificates, such
    /// as those that App Transport Security finds too weak, as a general TLS failure. A port that does not speak TLS never
    /// shows one.
    static func involvesCertificate(_ error: URLError) -> Bool {
        let keys = [NSURLErrorFailingURLPeerTrustErrorKey, "NSErrorPeerCertificateChainKey"]
        return keys.contains { error.userInfo[$0] != nil } || certificateStatuses.contains(streamStatus(of: error))
    }

    /// Secure Transport's names for what can be wrong with a certificate.
    private static let certificateStatuses: Set<OSStatus> = [
        errSSLXCertChainInvalid, errSSLBadCert, errSSLUnknownRootCert, errSSLNoRootCert, errSSLCertExpired,
        errSSLCertNotYetValid, errSSLHostNameMismatch, errSSLPeerBadCert, errSSLPeerUnsupportedCert,
        errSSLPeerCertRevoked, errSSLPeerCertExpired, errSSLPeerCertUnknown, errSSLPeerUnknownCA,
    ]

    private static func streamStatus(of error: URLError) -> OSStatus {
        (error.userInfo["_kCFStreamErrorCodeKey"] as? Int).flatMap(OSStatus.init(exactly:)) ?? errSecSuccess
    }

    /// Whether the system kept the app off the local network. There is no error code for that: the path of the failed
    /// connection says so, or the resolver refuses to look up a `.local` name.
    static func isLocalNetworkDenial(_ error: any Error) -> Bool {
        var next: NSError? = error as NSError
        // Chains are two or three errors long; the limit only guards against one that loops.
        for _ in 0 ..< 8 {
            guard let current = next else { return false }
            if isPolicyDenial(current) || hasProhibitedPath(current) { return true }
            next = current.userInfo[NSUnderlyingErrorKey] as? NSError
        }
        return false
    }

    private static func isPolicyDenial(_ error: NSError) -> Bool {
        let code = Int(kDNSServiceErr_PolicyDenied)
        return error.code == code || error.userInfo["_kCFStreamErrorCodeKey"] as? Int == code
    }

    /// The path is an opaque object whose description is not localized: "unsatisfied (Local network prohibited), …".
    private static func hasProhibitedPath(_ error: NSError) -> Bool {
        error.userInfo.contains { key, value in
            key.hasSuffix("NWPathKey") && "\(value)".range(of: "local network prohibited", options: .caseInsensitive) != nil
        }
    }
}
