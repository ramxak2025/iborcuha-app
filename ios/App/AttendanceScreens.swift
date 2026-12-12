@preconcurrency import AVFoundation
import BorcuhaCore
import CoreImage.CIFilterBuiltins
import SwiftUI

struct AttendanceRosterScreen: View {
    private struct UnconfirmedMark {
        let present: Bool
        let message: String
    }

    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var roster = RemoteList<AttendanceMember>()
    @State private var updates: [String: AttendanceMember] = [:]
    @State private var pending: Set<String> = []
    @State private var failures: [String: UnconfirmedMark] = [:]
    @State private var revision = 0
    @State private var feedback = 0
    @State private var qr = false
    let session: TrainingSession
    let didChange: () async -> Void

    private var members: [AttendanceMember] { roster.items.map { updates[$0.athleteId] ?? $0 } }

    var body: some View {
        SportPage {
            summary
            VStack(alignment: .leading, spacing: 10) {
                SportSectionHeader("Спортсмены")
                RemoteRows(source: roster, emptyTitle: "В группе пока нет спортсменов",
                           emptyDescription: "Добавьте участников в разделе «Команда».", retry: load) { _ in
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(members, id: \.athleteId) { member in
                            athleteRow(member)
                            if member.athleteId != members.last?.athleteId {
                                Divider().overlay(TrainingStyle.divider)
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("Посещаемость")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $qr, onDismiss: { Task { await load(); await didChange() } }) {
            AttendanceQRScreen(session: session)
        }
        .sensoryFeedback(.selection, trigger: feedback)
        .task { await load() }
        .refreshable { await load() }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            Task { await load() }
        }
    }

    private var summary: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(session.groupName)
                .font(TrainingStyle.display(.largeTitle))
                .accessibilityAddTraits(.isHeader)
            Text("\(sessionDay(session.startsAt)) · \(trainingTime(session.startsAt))")
                .font(.subheadline)
                .foregroundStyle(TrainingStyle.secondaryText)
            Divider()
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) { rosterControls }
                VStack(alignment: .leading, spacing: 6) { rosterControls }
            }
        }
    }

    @ViewBuilder private var rosterControls: some View {
        if roster.loaded {
            let present = members.filter(\.present).count
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                Text("\(present) / \(members.count)")
                    .font(TrainingStyle.display(.title2).monospacedDigit())
                    .contentTransition(.numericText())
                Text("в зале").font(.subheadline)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Присутствуют: \(present) из \(members.count)")
            .accessibilityAddTraits(.updatesFrequently)
        }
        if session.status == .scheduled {
            Button("Показать QR", systemImage: "qrcode") { qr = true }
                .buttonStyle(TrainingTextButtonStyle())
        } else {
            Label("Занятие отменено", systemImage: "calendar.badge.exclamationmark")
                .foregroundStyle(TrainingStyle.secondaryText)
        }
    }

    private func athleteRow(_ member: AttendanceMember) -> some View {
        let working = pending.contains(member.athleteId)
        return VStack(alignment: .leading, spacing: 4) {
            Button {
                Task { await change(member) }
            } label: {
                HStack(spacing: 10) {
                    InitialsAvatar(name: member.name)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(member.name).font(.headline)
                        if let remaining = member.remainingVisits {
                            Text("Остаток посещений: \(remaining)")
                                .font(.subheadline)
                                .foregroundStyle(TrainingStyle.secondaryText)
                        }
                    }
                    Spacer(minLength: 0)
                    Group {
                        if working {
                            ProgressView()
                        } else {
                            Image(systemName: member.present ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(member.present ? TrainingStyle.success : TrainingStyle.secondaryText)
                                .font(.title2)
                                .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
                        }
                    }
                    .frame(minWidth: 32, minHeight: 44)
                    .accessibilityHidden(true)
                }
                .padding(.vertical, 7)
                .frame(minHeight: 52)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(working ? "Сохраняется" : (member.present ? "Присутствует" : "Не отмечен"))
            .accessibilityHint(session.status == .cancelled ? "" : (member.present ? "Снять отметку" : "Отметить присутствие"))
            .disabled(working || session.status == .cancelled)
            if let failure = failures[member.athleteId] {
                ProblemRow(message: failure.message)
                    .padding(.bottom, 8)
            }
        }
    }

    private func change(_ member: AttendanceMember) async {
        let id = member.athleteId
        guard session.status == .scheduled, !pending.contains(id),
              let current = members.first(where: { $0.athleteId == id }),
              current.present == member.present else { return }
        let intended = !current.present
        revision += 1
        pending.insert(id)
        failures[id] = nil
        do {
            let committed = try await model.requireClient().setAttendance(
                sessionId: session.id, athleteId: id, present: intended
            )
            withAnimation(reduceMotion ? nil : .spring(response: 0.26, dampingFraction: 0.83)) {
                updates[id] = committed
                pending.remove(id)
            }
            feedback += 1
        } catch {
            pending.remove(id)
            failures[id] = UnconfirmedMark(present: intended, message: readableError(error))
        }
        if pending.isEmpty {
            // A transport failure can follow a commit. Reconcile against the server.
            if !failures.isEmpty { await load() }
            await didChange()
        }
    }

    private func load() async {
        guard pending.isEmpty else { return }
        let startedAt = revision
        let accepted = await roster.load { try await model.requireClient().attendance(sessionId: session.id) }
        guard accepted, startedAt == revision, pending.isEmpty else { return }
        updates = [:]
        let currentMarks = Dictionary(roster.items.map { ($0.athleteId, $0.present) }, uniquingKeysWith: { _, latest in latest })
        failures = failures.filter { id, failure in
            guard let committed = currentMarks[id] else { return false }
            return committed != failure.present
        }
    }
}

struct AttendanceQRScreen: View {
    @Environment(AppModel.self) private var model
    @State private var code: AttendanceQR?
    @State private var image: UIImage?
    @State private var action = ActionState()
    let session: TrainingSession

    var body: some View {
        EditSheet(title: "QR для посещаемости", action: action) {
            Section {
                Text(session.groupName).font(.headline)
                Text("\(trainingDate(session.startsAt)) · \(trainingTime(session.startsAt))")
                    .foregroundStyle(.secondary)
            }
            if let code {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    if let expiry = APIDate.parse(code.expiresAt), expiry > context.date {
                        VStack(alignment: .center, spacing: 12) {
                            if let image {
                                Image(uiImage: image)
                                    .interpolation(.none)
                                    .resizable()
                                    .scaledToFit()
                                    .frame(maxWidth: 250)
                                    .padding(18)
                                    .background(.white, in: RoundedRectangle(cornerRadius: 12))
                                    .accessibilityLabel("QR-код посещаемости")
                            }
                            Text("Действует до \(trainingTime(code.expiresAt))")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity)
                    } else {
                        EmptyRow(title: "Срок QR истёк", description: "Создайте новый код для этой тренировки.")
                    }
                }
            }
            if let error = action.error { ProblemRow(message: error) }
            MutationButton(title: code == nil ? "Создать QR" : "Обновить QR", state: action, operation: generate)
        }
        .task { await action.run(generate) }
    }

    private func generate() async throws {
        let latest = try await model.requireClient().attendanceQR(sessionId: session.id)
        guard let qr = qrImage(latest.token) else {
            throw AppIssue.message("Не удалось показать QR-код. Создайте новый.")
        }
        code = latest
        image = qr
    }

    private func qrImage(_ token: String) -> UIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(token.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage,
              let result = CIContext().createCGImage(output, from: output.extent) else { return nil }
        return UIImage(cgImage: result)
    }
}

struct CheckInScreen: View {
    private enum Camera { case pending, ready, denied, unavailable }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(AppModel.self) private var model
    @State private var camera = Camera.pending
    @State private var action = ActionState()
    @State private var success = false
    @State private var scanID = UUID()
    @State private var showManual = false
    @State private var manualToken = ""
    var onCheckIn: (String) async -> Void = { _ in }

    var body: some View {
        EditSheet(title: "Отметить присутствие", action: action) {
            if success {
                StatusText(message: "Присутствие отмечено")
                Button("Готово") { dismiss() }.frame(minHeight: 44)
            } else {
                if action.busy { ProgressView("Отмечаем присутствие…") }
                if let error = action.error {
                    ProblemRow(message: error) {
                        action.error = nil
                        scanID = UUID()
                    }
                }
                switch camera {
                case .pending:
                    ProgressView("Проверяем доступ к камере…")
                case .ready:
                    if !action.busy && action.error == nil {
                        CameraPreview { code in
                            Task { await action.run { try await submit(code) } }
                        } onError: {
                            camera = .unavailable
                        }
                        .id(scanID)
                        .aspectRatio(4.0 / 3.0, contentMode: .fit)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                        .accessibilityHidden(true)
                        Text("Наведите камеру на QR-код тренера.")
                            .foregroundStyle(.secondary)
                    }
                case .denied:
                    Text("Разрешите доступ к камере в настройках iOS, чтобы отсканировать код.")
                    Button("Открыть настройки iOS") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                    }
                    .frame(minHeight: 44)
                case .unavailable:
                    EmptyRow(title: "Камера недоступна", description: "Можно ввести текст QR-кода или попросить тренера отметить вас вручную.")
                }
                DisclosureGroup("Ввести текст QR-кода", isExpanded: $showManual) {
                    TextField("Текст QR-кода", text: $manualToken)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .frame(minHeight: 44)
                    MutationButton(title: "Отметить присутствие", state: action, disabled: manualToken.trimmed.isEmpty) {
                        try await submit(manualToken)
                    }
                }
                .frame(minHeight: 44)
            }
        }
        .sensoryFeedback(.success, trigger: success)
        .task { await requestCamera() }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            if camera == .denied { Task { await requestCamera() } }
        }
    }

    private func requestCamera() async {
        guard AVCaptureDevice.default(for: .video) != nil else { camera = .unavailable; return }
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: camera = .ready
        case .notDetermined:
            let allowed = await AVCaptureDevice.requestAccess(for: .video)
            camera = allowed ? .ready : .denied
        default: camera = .denied
        }
    }

    private func submit(_ value: String) async throws {
        let trimmed = value.trimmed
        let parsed = URLComponents(string: trimmed)
        let token = parsed?.scheme == "iborcuha" && parsed?.host == "check-in"
            ? parsed?.queryItems?.first(where: { $0.name == "token" })?.value
            : trimmed
        guard let token, !token.isEmpty else { throw AppIssue.message("Не удалось прочитать QR-код. Попросите тренера показать новый.") }
        let result = try await model.requireClient().checkIn(token: token)
        success = true
        await onCheckIn(result.sessionId)
    }
}

private struct CameraPreview: UIViewRepresentable {
    let onCode: @MainActor (String) -> Void
    let onError: @MainActor @Sendable () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onCode: onCode) }

    func makeUIView(context: Context) -> Preview {
        let view = Preview()
        let coordinator = context.coordinator
        view.previewLayer.session = coordinator.capture.session
        view.previewLayer.videoGravity = .resizeAspectFill
        let onError = onError
        coordinator.capture.start(delegate: coordinator) {
            Task { @MainActor in onError() }
        }
        return view
    }

    func updateUIView(_ uiView: Preview, context: Context) {}

    static func dismantleUIView(_ uiView: Preview, coordinator: Coordinator) {
        coordinator.capture.stop()
    }

    final class Preview: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }

        var previewLayer: AVCaptureVideoPreviewLayer {
            guard let layer = layer as? AVCaptureVideoPreviewLayer else {
                preconditionFailure("AVCaptureVideoPreviewLayer")
            }
            return layer
        }
    }

    @MainActor
    final class Coordinator: NSObject, AVCaptureMetadataOutputObjectsDelegate {
        let capture = Capture()
        let onCode: @MainActor (String) -> Void
        private var delivered = false

        init(onCode: @escaping @MainActor (String) -> Void) { self.onCode = onCode }

        nonisolated func metadataOutput(
            _ output: AVCaptureMetadataOutput,
            didOutput metadataObjects: [AVMetadataObject],
            from connection: AVCaptureConnection
        ) {
            guard let code = (metadataObjects.first as? AVMetadataMachineReadableCodeObject)?.stringValue else { return }
            MainActor.assumeIsolated {
                guard !delivered else { return }
                delivered = true
                onCode(code)
            }
        }
    }

    // The serial queue owns capture setup and run state. The delegate delivers metadata on main.
    final class Capture: @unchecked Sendable {
        let session = AVCaptureSession()
        private let queue = DispatchQueue(label: "app.iborcuha.camera")

        func start(delegate: Coordinator, onError: @escaping @Sendable () -> Void) {
            queue.async { [self] in
                guard configure(delegate: delegate) else { onError(); return }
                session.startRunning()
            }
        }

        func stop() { queue.async { [self] in session.stopRunning() } }

        private func configure(delegate: Coordinator) -> Bool {
            guard let device = AVCaptureDevice.default(for: .video),
                  let input = try? AVCaptureDeviceInput(device: device),
                  session.canAddInput(input) else { return false }
            session.beginConfiguration()
            defer { session.commitConfiguration() }
            session.addInput(input)
            let output = AVCaptureMetadataOutput()
            guard session.canAddOutput(output) else { return false }
            session.addOutput(output)
            guard output.availableMetadataObjectTypes.contains(.qr) else { return false }
            output.setMetadataObjectsDelegate(delegate, queue: .main)
            output.metadataObjectTypes = [.qr]
            return true
        }
    }
}
