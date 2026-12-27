import Foundation

/// Every address the app depends on, set once.
///
/// `tools/set-backend-hosts.py` writes these three values, and the build settings, entitlements and
/// release manifest that must match them. Don't edit them by hand: `--check` runs in CI and fails when
/// any copy differs.
///
/// Google generates a gateway's host name when it creates one, so a rebuilt environment always has a
/// new one. Until an environment is built its host ends in `.invalid`, a name that can never resolve.
public enum BackendHosts {
    public static let development = "dev.pending.invalid"
    public static let staging = "staging.pending.invalid"

    /// The product's own domain: production API, passkeys, privacy and support pages.
    public static let domain = "lapluma.ai"

    public static var productionAPI: String { "api.\(domain)" }
    public static var productionWorkflowAPI: String { "workflow.\(domain)" }

    public static var website: URL { URL(string: "https://\(domain)")! }
    public static var privacyPolicy: URL { URL(string: "https://\(domain)/privacy")! }
}
