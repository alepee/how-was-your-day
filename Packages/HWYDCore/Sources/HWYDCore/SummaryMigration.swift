import Foundation

/// Upgrade from the versions that could summarize through a local OpenAI-compatible server or a
/// hosted API (Mistral, OpenAI, Anthropic, Gemini). Only ACP agents remain.
///
/// A user whose summaries went to a removed provider finds them turned off, automatic summaries
/// included, with a reason saying to choose an agent: no transcript goes to an agent they did not
/// choose. A user who already used an agent keeps every setting. Either way the obsolete
/// preferences and the stored API keys are deleted. Runs once: it removes what makes it run.
public enum SummaryProviderMigration {
    /// Keychain service of the hosted providers' API keys, one account per provider.
    static let keyService = "dev.lepee.hwyd.summary-api-key"
    static let hostedProviders = ["mistral", "openai", "anthropic", "gemini"]
    static let serviceKey = "summary.service"
    static let obsoleteKeys = [serviceKey, "summary.endpoint", "summary.model", "summary.contextTokens", "summary.reasoningDisabled"]
        + hostedProviders.map { "summary.model." + $0 }

    /// Whether a preference of the removed providers is still stored.
    public static func isNeeded(_ store: SettingsStore) -> Bool {
        obsoleteKeys.contains { store.storedValue(forKey: $0) != nil }
    }

    /// Applies the upgrade. Returns true when the summary was turned off because its provider was removed.
    @discardableResult
    public static func run(store: SettingsStore, secrets: any SecretVault) -> Bool {
        guard isNeeded(store) else { return false }
        // Earlier versions stored the provider on every save; nothing stored meant the local server.
        let service = store.storedValue(forKey: serviceKey) as? String ?? "local"
        let removed = service != "agent" && store.value(.summaryEnabled)
        if removed {
            store.set(false, for: .summaryEnabled)
            store.set(false, for: .summaryAutomatic)
            store.remove(.summaryAutomaticSince)
            store.set(true, for: .summaryProviderRemoved)
        }
        for key in hostedProviders {
            // A key the keychain refuses to delete now stays; it is never read again.
            try? secrets.remove(SecretItem(service: keyService, account: key))
        }
        for name in obsoleteKeys { store.setStoredValue(nil, forKey: name) }
        return removed
    }
}
