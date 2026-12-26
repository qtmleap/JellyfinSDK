import Foundation

/// Reading the stored accounts without ever losing one that cannot be read.
extension JellyfinCredentialStore {
    /// The readable accounts. Anything else is moved to the quarantine first, so that the next save cannot erase it.
    func loadRows() -> [JellyfinAccountFormat.Row] {
        guard let stored = defaults.object(forKey: configuration.accountsKey) else { return [] }
        guard let data = stored as? Data,
              let elements = (try? JSONSerialization.jsonObject(with: data)) as? [Any]
        else {
            // Not a list at all: keep the bytes exactly as they are.
            let bytes = stored as? Data
                ?? (try? PropertyListSerialization.data(fromPropertyList: stored, format: .binary, options: 0))
            quarantine(bytes.map { [$0] } ?? [])
            defaults.removeObject(forKey: configuration.accountsKey)
            return []
        }
        var rows: [JellyfinAccountFormat.Row] = []
        var unreadable: [Data] = []
        for element in elements {
            if let row = configuration.format.row(from: element) {
                rows.append(row)
            } else if let data = try? JSONSerialization.data(
                withJSONObject: element, options: [.fragmentsAllowed, .sortedKeys],
            ) {
                unreadable.append(data)
            }
        }
        if !unreadable.isEmpty {
            quarantine(unreadable)
            saveRows(rows)
        }
        return rows
    }

    func saveRows(_ rows: [JellyfinAccountFormat.Row]) {
        guard let elements = try? rows.map(configuration.format.json),
              let data = try? JSONSerialization.data(withJSONObject: elements, options: [.sortedKeys])
        else { return }
        defaults.set(data, forKey: configuration.accountsKey)
    }

    /// How many stored accounts have each user ID. Unreadable ones count too: the ID, or an old token under it, may be
    /// theirs. Call it after `loadRows()`, which fills the quarantine.
    func userIdCounts(_ accounts: [JellyfinAccount]) -> [String: Int] {
        let unreadable = quarantinedAccounts.compactMap(configuration.format.userId(inUnreadable:))
        return Dictionary(grouping: accounts.map(\.userId) + unreadable, by: \.self).mapValues(\.count)
    }

    private var quarantinedAccounts: [Data] {
        defaults.array(forKey: configuration.quarantinedAccountsKey) as? [Data] ?? []
    }

    private func quarantine(_ records: [Data]) {
        var all = quarantinedAccounts
        for record in records where !all.contains(record) {
            all.append(record)
        }
        defaults.set(all, forKey: configuration.quarantinedAccountsKey)
    }
}
