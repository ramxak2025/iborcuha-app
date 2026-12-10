import HealthKit
import UIKit

@main
@MainActor
final class FixtureApp: UIResponder, UIApplicationDelegate {
    var window: UIWindow?
    private let store = HKHealthStore()
    private let button = UIButton(type: .system)
    private let status = UILabel()

    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        let controller = UIViewController()
        controller.view.backgroundColor = .systemBackground
        status.text = "Данные для локальной проверки Matori"
        status.textAlignment = .center
        status.numberOfLines = 0
        button.setTitle("Записать тестовые данные", for: .normal)
        button.addTarget(self, action: #selector(start), for: .touchUpInside)
        let layout = UIStackView(arrangedSubviews: [status, button])
        layout.axis = .vertical
        layout.spacing = 16
        layout.translatesAutoresizingMaskIntoConstraints = false
        controller.view.addSubview(layout)
        NSLayoutConstraint.activate([
            layout.centerXAnchor.constraint(equalTo: controller.view.centerXAnchor),
            layout.centerYAnchor.constraint(equalTo: controller.view.centerYAnchor),
            layout.leadingAnchor.constraint(greaterThanOrEqualTo: controller.view.safeAreaLayoutGuide.leadingAnchor, constant: 24),
            layout.trailingAnchor.constraint(lessThanOrEqualTo: controller.view.safeAreaLayoutGuide.trailingAnchor, constant: -24)
        ])
        let window = UIWindow(frame: UIScreen.main.bounds)
        window.rootViewController = controller
        window.makeKeyAndVisible()
        self.window = window
        return true
    }

    @objc private func start() {
        button.isEnabled = false
        Task {
            defer { button.isEnabled = true }
            do {
                try await seed()
                status.text = "Тестовые данные сохранены"
            } catch {
                status.text = "Данные не сохранены. Проверьте разрешение Apple Health."
            }
        }
    }

    private func seed() async throws {
        guard HKHealthStore.isHealthDataAvailable(),
              let steps = HKQuantityType.quantityType(forIdentifier: .stepCount),
              let distance = HKQuantityType.quantityType(forIdentifier: .distanceWalkingRunning) else {
            throw FixtureError.unavailable
        }
        try await store.requestAuthorization(toShare: [steps, distance], read: [])
        guard store.authorizationStatus(for: steps) == .sharingAuthorized,
              store.authorizationStatus(for: distance) == .sharingAuthorized else {
            throw FixtureError.permission
        }

        let calendar = Calendar.current
        let now = Date()
        let today = calendar.startOfDay(for: now)
        let rows: [(offset: Int, steps: Double, meters: Double?)] = [
            (0, 6420, 4870),
            (-1, 3120, nil),
            (-3, 8100, 6100),
            (-5, 4700, 3520)
        ]
        let samples = try rows.flatMap { row -> [HKQuantitySample] in
            guard let day = calendar.date(byAdding: .day, value: row.offset, to: today),
                  let midday = calendar.date(bySettingHour: 12, minute: 0, second: 0, of: day) else {
                throw FixtureError.calendar
            }
            let end = min(now, midday)
            let start = max(day, end.addingTimeInterval(-1))
            let dayKey = calendar.dateComponents([.year, .month, .day], from: day)
            let id = "matori-health-fixture-\(dayKey.year ?? 0)-\(dayKey.month ?? 0)-\(dayKey.day ?? 0)"
            func sample(type: HKQuantityType, unit: HKUnit, amount: Double) -> HKQuantitySample {
                HKQuantitySample(
                    type: type,
                    quantity: HKQuantity(unit: unit, doubleValue: amount),
                    start: start,
                    end: end,
                    metadata: [
                        HKMetadataKeySyncIdentifier: "\(id)-\(type.identifier)",
                        HKMetadataKeySyncVersion: 1
                    ]
                )
            }
            var output = [sample(type: steps, unit: .count(), amount: row.steps)]
            if let meters = row.meters {
                output.append(sample(type: distance, unit: .meter(), amount: meters))
            }
            return output
        }
        try await store.save(samples)
        let result = URL.applicationSupportDirectory.appending(path: "seed-result.txt")
        try FileManager.default.createDirectory(at: result.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("success\n".utf8).write(to: result, options: .atomic)
    }

    enum FixtureError: Error {
        case unavailable
        case permission
        case calendar
    }
}
