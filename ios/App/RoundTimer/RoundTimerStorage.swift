import BorcuhaCore
import CryptoKit
import Foundation

struct RoundTimerPreferences: Codable, Equatable {
    var soundEnabled = true
    var hapticsEnabled = true
    var warningsEnabled = true
    var keepAwakeEnabled = true
    var lockScreenAlertsEnabled = false
}

struct RoundTimerPreset: Codable, Equatable, Identifiable {
    let id: UUID
    let name: String
    let plan: RoundPlan
    let isBuiltIn: Bool

    static let builtIns: [Self] = [
        .init(id: UUID(uuidString: "56FC875D-C2A9-47F2-ADF2-BF9005614733")!,
              name: "BJJ", plan: try! RoundPlan(rounds: 5, workSeconds: 300, restSeconds: 60, preparationSeconds: 10),
              isBuiltIn: true),
        .init(id: UUID(uuidString: "540A947D-40DF-47D6-A36C-CAF5398C71F2")!,
              name: "Открытый ковёр", plan: try! RoundPlan(rounds: 8, workSeconds: 360, restSeconds: 60, preparationSeconds: 10),
              isBuiltIn: true),
        .init(id: UUID(uuidString: "24FDB713-E5DE-4DDD-A695-4D913D01966A")!,
              name: "Короткие раунды", plan: try! RoundPlan(rounds: 4, workSeconds: 120, restSeconds: 30, preparationSeconds: 5),
              isBuiltIn: true)
    ]
    static let defaultPlan = builtIns[0].plan
    static let maximumCustomPresets = 24
    static let maximumNameLength = 48

    static func cleanedName(_ name: String) -> String {
        String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(maximumNameLength))
    }
}

struct RoundTimerStorage {
    private struct Configuration: Codable {
        let version: Int
        let plan: RoundPlan
        let customPresets: [RoundTimerPreset]
        let selectedPresetID: UUID?
        let preferences: RoundTimerPreferences

        var isValid: Bool {
            let ids = Set(customPresets.map(\.id))
            let selectedPreset = (RoundTimerPreset.builtIns + customPresets).first { $0.id == selectedPresetID }
            return version == 1
                && (selectedPresetID == nil || selectedPreset?.plan == plan)
                && customPresets.count <= RoundTimerPreset.maximumCustomPresets
                && ids.count == customPresets.count
                && ids.isDisjoint(with: RoundTimerPreset.builtIns.map(\.id))
                && customPresets.allSatisfy { !$0.isBuiltIn && !$0.name.isEmpty && $0.name == RoundTimerPreset.cleanedName($0.name) }
        }
    }

    struct LocalRun: Codable {
        private let version = 1
        let owner: String
        let session: RoundTimerSession
        let preferences: RoundTimerPreferences

        private enum CodingKeys: String, CodingKey {
            case version, owner, session, preferences
        }

        init(owner: String, session: RoundTimerSession, preferences: RoundTimerPreferences) {
            self.owner = owner
            self.session = session
            self.preferences = preferences
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            let version = try container.decode(Int.self, forKey: .version)
            owner = try container.decode(String.self, forKey: .owner)
            session = try container.decode(RoundTimerSession.self, forKey: .session)
            preferences = try container.decode(RoundTimerPreferences.self, forKey: .preferences)
            let isAccountKey = owner.utf8.count == 64 && owner.utf8.allSatisfy {
                (48...57).contains($0) || (97...102).contains($0)
            }
            guard version == 1, (owner == RoundTimerStorage.guestKey || isAccountKey), session.status != .idle else {
                throw DecodingError.dataCorruptedError(
                    forKey: .version, in: container, debugDescription: "Invalid local timer state"
                )
            }
        }
    }

    static let guestKey = "guest"

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    static func accountKey(origin: URL, accountID: String) -> String {
        // Hash a length-delimited identity so values cannot form an ambiguous pair.
        let address = origin.absoluteString
        let identity = "\(address.utf8.count):\(address)\(accountID)"
        return SHA256.hash(data: Data(identity.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    func configuration(for account: String) -> (RoundPlan, [RoundTimerPreset], UUID?, RoundTimerPreferences) {
        guard let configuration = read(Configuration.self, kind: "configuration", account: account),
              configuration.isValid else {
            return (RoundTimerPreset.defaultPlan, [], RoundTimerPreset.builtIns.first?.id, RoundTimerPreferences())
        }
        return (configuration.plan, configuration.customPresets, configuration.selectedPresetID, configuration.preferences)
    }

    func saveConfiguration(
        plan: RoundPlan,
        customPresets: [RoundTimerPreset],
        selectedPresetID: UUID?,
        preferences: RoundTimerPreferences,
        for account: String
    ) {
        let configuration = Configuration(
            version: 1, plan: plan, customPresets: customPresets,
            selectedPresetID: selectedPresetID, preferences: preferences
        )
        write(configuration, kind: "configuration", account: account)
    }

    func deleteConfiguration(for account: String) {
        defaults.removeObject(forKey: key(kind: "configuration", account: account))
    }

    func localRun() -> LocalRun? {
        read(LocalRun.self, kind: "run", account: "device")
    }

    func saveLocalRun(_ run: LocalRun?) {
        if let run {
            write(run, kind: "run", account: "device")
        } else {
            defaults.removeObject(forKey: key(kind: "run", account: "device"))
        }
    }

    private func key(kind: String, account: String) -> String {
        "matori.round-timer.\(kind).\(account)"
    }

    private func read<Value: Decodable>(_ type: Value.Type, kind: String, account: String) -> Value? {
        guard let data = defaults.data(forKey: key(kind: kind, account: account)),
              data.count <= 64 * 1024 else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    private func write<Value: Encodable>(_ value: Value, kind: String, account: String) {
        guard let data = try? JSONEncoder().encode(value) else { return }
        defaults.set(data, forKey: key(kind: kind, account: account))
    }
}
