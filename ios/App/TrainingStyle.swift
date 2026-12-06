import BorcuhaCore
import SwiftUI

enum TrainingStyle {
    static let action = adaptive(light: 0x743890, dark: 0xd5a3ef)
    static let canvas = adaptive(light: 0xf6f4f6, dark: 0x16141a)
    static let surface = adaptive(light: 0xfffdff, dark: 0x221f28)
    static let elevated = adaptive(light: 0xebe6ed, dark: 0x302a35)
    static let divider = adaptive(light: 0xcfc7d1, dark: 0x453e4a)
    static let secondaryText = adaptive(light: 0x625a65, dark: 0xc2bac7)
    static let success = adaptive(light: 0x1b6950, dark: 0x84d8ad)
    static let beltPurple = Color(red: 115 / 255, green: 61 / 255, blue: 139 / 255)
    static let primaryFill = adaptive(light: 0x733d8b, dark: 0xcca0e4)
    static let onPrimary = adaptive(light: 0xffffff, dark: 0x24172d)
    static let printInk = Color(red: 35 / 255, green: 26 / 255, blue: 40 / 255)
    static let chalk = Color(red: 249 / 255, green: 246 / 255, blue: 250 / 255)
    static let paper = Color(red: 237 / 255, green: 232 / 255, blue: 229 / 255)
    static let display = display(.largeTitle)

    static func display(_ style: Font.TextStyle) -> Font {
        let size: CGFloat
        switch style {
        case .largeTitle: size = 40
        case .title: size = 32
        case .title2: size = 26
        case .title3: size = 23
        default: size = 18
        }
        return display(size: size, relativeTo: style)
    }

    static func display(size: CGFloat, relativeTo style: Font.TextStyle) -> Font {
        let name = "RobotoCondensed-ExtraBold"
        if UIFont(name: name, size: size) != nil {
            return .custom(name, size: size, relativeTo: style)
        }
        return .system(style, design: .default, weight: .black).width(.condensed)
    }

    private static func adaptive(light: UInt32, dark: UInt32) -> Color {
        Color(uiColor: UIColor { traits in
            let value = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(
                red: CGFloat((value >> 16) & 0xff) / 255,
                green: CGFloat((value >> 8) & 0xff) / 255,
                blue: CGFloat(value & 0xff) / 255,
                alpha: 1
            )
        })
    }
}

struct BrandLogo: View {
    let size: CGFloat

    var body: some View {
        Image("BrandMark")
            .resizable()
            .renderingMode(.original)
            .scaledToFit()
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: size * 0.19))
            .accessibilityHidden(true)
    }
}

struct BrandSignature: View {
    var large = false

    var body: some View {
        HStack(spacing: large ? 14 : 9) {
            BrandLogo(size: large ? 76 : 43)
            Text("iBorcuha")
                .font(TrainingStyle.display(size: large ? 40 : 24, relativeTo: large ? .largeTitle : .title3))
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("iBorcuha")
    }
}

/// A pair of stitched bands echoes the belt in the supplied artwork.
struct BeltPrint: View {
    var body: some View {
        Canvas { context, size in
            let unit = min(size.width * 0.53, size.height * 1.12)
            let x = size.width - 0.70 * unit
            let y = -0.10 * unit
            func point(_ dx: CGFloat, _ dy: CGFloat) -> CGPoint {
                CGPoint(x: x + dx * unit, y: y + dy * unit)
            }
            for offset in [-0.38, 0.04] {
                var band = Path()
                band.move(to: point(0.65 + offset, -0.35))
                band.addLine(to: point(0.15 + offset, 0.59))
                band.addQuadCurve(to: point(0.23 + offset, 0.85), control: point(0.08 + offset, 0.73))
                band.addLine(to: point(1.16 + offset, 1.74))
                context.stroke(band, with: .color(TrainingStyle.chalk.opacity(0.12)), lineWidth: unit * 0.15)
                for stitch in [-0.042, 0.042] {
                    var seamContext = context
                    seamContext.translateBy(x: stitch * unit, y: 0)
                    seamContext.stroke(band, with: .color(TrainingStyle.beltPurple.opacity(0.80)),
                                       style: StrokeStyle(lineWidth: max(0.85, unit * 0.006), lineCap: .round,
                                                          dash: [unit * 0.023, unit * 0.014]))
                }
            }
        }
        .clipped()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

extension View {
    @ViewBuilder
    func trainingZoom(id: String, in namespace: Namespace.ID, enabled: Bool) -> some View {
        if enabled {
            navigationTransition(.zoom(sourceID: id, in: namespace))
        } else {
            self
        }
    }
}

struct SportPage<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) { content }
                .padding(.horizontal, 20)
                .padding(.top, 8)
                .padding(.bottom, 32)
                .frame(maxWidth: 700)
                .frame(maxWidth: .infinity)
        }
        .background(TrainingStyle.canvas.ignoresSafeArea())
        .toolbarBackground(TrainingStyle.canvas, for: .navigationBar)
    }
}

struct SportCard<Content: View>: View {
    var padding: CGFloat = 16
    @ViewBuilder let content: Content

    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(TrainingStyle.surface, in: RoundedRectangle(cornerRadius: 14))
    }
}

struct SportSectionHeader: View {
    let title: String
    let subtitle: String?

    init(_ title: String, subtitle: String? = nil) {
        self.title = title
        self.subtitle = subtitle
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(TrainingStyle.display(.title2))
                .accessibilityAddTraits(.isHeader)
            if let subtitle {
                Text(subtitle).font(.subheadline).foregroundStyle(TrainingStyle.secondaryText)
            }
        }
    }
}

struct SportPrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 16)
            .padding(.vertical, 11)
            .frame(maxWidth: .infinity, minHeight: 48)
            .foregroundStyle(isEnabled ? TrainingStyle.onPrimary : TrainingStyle.secondaryText)
            .background(isEnabled ? TrainingStyle.primaryFill : TrainingStyle.elevated, in: RoundedRectangle(cornerRadius: 10))
            .contentShape(RoundedRectangle(cornerRadius: 10))
            .opacity(configuration.isPressed ? 0.78 : 1)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.985 : 1)
            .animation(reduceMotion ? nil : .spring(response: 0.23, dampingFraction: 0.84), value: configuration.isPressed)
    }
}

struct TrainingTextButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .frame(minWidth: 44, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
            .foregroundStyle(isEnabled ? TrainingStyle.action : TrainingStyle.secondaryText)
            .opacity(configuration.isPressed ? 0.65 : 1)
    }
}

struct SportChip: View {
    let title: String
    let symbol: String?
    let selected: Bool

    init(_ title: String, symbol: String? = nil, selected: Bool = false) {
        self.title = title
        self.symbol = symbol
        self.selected = selected
    }

    var body: some View {
        Group {
            if let symbol { Label(title, systemImage: symbol) } else { Text(title) }
        }
        .font(.subheadline.weight(.semibold))
        .padding(.horizontal, 11)
        .padding(.vertical, 6)
        .foregroundStyle(selected ? TrainingStyle.onPrimary : TrainingStyle.secondaryText)
        .background(selected ? TrainingStyle.primaryFill : TrainingStyle.surface, in: Capsule())
    }
}

struct InitialsAvatar: View {
    let name: String
    var size: CGFloat = 36

    private var initials: String {
        name.split(whereSeparator: \.isWhitespace).prefix(2).compactMap(\.first)
            .map(String.init).joined().uppercased()
    }

    var body: some View {
        Group {
            if initials.isEmpty {
                Image(systemName: "person.fill")
            } else {
                Text(initials)
            }
        }
        .font(.system(size: size * 0.35, weight: .bold, design: .default).width(.condensed))
        .lineLimit(1)
        .minimumScaleFactor(0.65)
        .foregroundStyle(.primary)
        .frame(width: size, height: size)
        .background(TrainingStyle.elevated, in: Circle())
        .accessibilityHidden(true)
    }
}

struct SportRow<Content: View>: View {
    var disclosure = true
    @ViewBuilder let content: Content

    var body: some View {
        HStack(spacing: 12) {
            content
            Spacer(minLength: 0)
            if disclosure {
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(TrainingStyle.secondaryText)
                    .accessibilityHidden(true)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .contentShape(Rectangle())
    }
}

struct ProblemRow: View {
    let message: String
    var retry: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(message, systemImage: "exclamationmark.circle")
                .foregroundStyle(.secondary)
                .font(.subheadline)
            if let retry {
                Button("Повторить", action: retry)
                    .frame(minHeight: 44, alignment: .leading)
            }
        }
    }
}

struct EmptyRow: View {
    let title: String
    let description: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.headline)
            Text(description).foregroundStyle(.secondary)
        }
        .padding(.vertical, 8)
    }
}

@MainActor @Observable
final class ActionState {
    var busy = false
    var error: String?

    func run(_ operation: () async throws -> Void) async {
        guard !busy else { return }
        busy = true
        error = nil
        defer { busy = false }
        do { try await operation() }
        catch is CancellationError {}
        catch { self.error = readableError(error) }
    }
}

struct MutationButton: View {
    let title: String
    var state: ActionState
    var disabled = false
    let operation: () async throws -> Void

    var body: some View {
        Button {
            Task { await state.run(operation) }
        } label: {
            HStack {
                Text(title)
                Spacer(minLength: 0)
                if state.busy { ProgressView() }
            }
            .frame(minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .disabled(disabled || state.busy)
    }
}

struct EditSheet<Content: View>: View {
    @Environment(\.dismiss) private var dismiss
    @State private var confirmClose = false
    let title: String
    var action: ActionState? = nil
    var uncertain = false
    @ViewBuilder let content: Content

    var body: some View {
        NavigationStack {
            Form { content }
                .scrollContentBackground(.hidden)
                .background(TrainingStyle.canvas)
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Закрыть") {
                            if uncertain { confirmClose = true } else { dismiss() }
                        }
                        .disabled(action?.busy == true)
                    }
                }
        }
        .interactiveDismissDisabled(action?.busy == true || uncertain)
        .confirmationDialog("Закрыть форму?", isPresented: $confirmClose, titleVisibility: .visible) {
            Button("Закрыть форму", role: .destructive) { dismiss() }
        } message: {
            Text("Сервер мог сохранить запись. Проверьте раздел «Финансы», прежде чем вводить её заново.")
        }
    }
}

extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
    var optionalValue: String? { trimmed.isEmpty ? nil : trimmed }
}

func trainingDate(_ value: String) -> String {
    let timeZone = TimeZone.current
    guard let date = APIDate.parse(value, timeZone: timeZone) else { return value }
    var format = Date.FormatStyle.dateTime.day().month(.wide).year().locale(Locale(identifier: "ru_RU"))
    format.timeZone = timeZone
    return date.formatted(format)
}

func trainingTime(_ value: String) -> String {
    APIDate.parse(value)?.formatted(.dateTime.hour().minute().locale(Locale(identifier: "ru_RU"))) ?? "—"
}

func sessionDay(_ value: String) -> String {
    guard let date = APIDate.parse(value) else { return value }
    let calendar = Calendar.current
    let locale = Locale(identifier: "ru_RU")
    var style = Date.FormatStyle.dateTime.day().month(.wide).locale(locale)
    if !calendar.isDate(date, equalTo: .now, toGranularity: .year) { style = style.year() }
    let day = date.formatted(style)
    if calendar.isDateInToday(date) { return "Сегодня, \(day)" }
    if calendar.isDateInTomorrow(date) { return "Завтра, \(day)" }
    let weekday = date.formatted(.dateTime.weekday(.wide).locale(locale)).capitalized(with: locale)
    return "\(weekday), \(day)"
}

@MainActor @Observable
final class RemoteList<Item> {
    private(set) var items: [Item] = []
    private(set) var loading = false
    private(set) var loaded = false
    private(set) var error: String?
    private var generation = 0

    @discardableResult
    func load(_ operation: () async throws -> [Item]) async -> Bool {
        generation += 1
        let request = generation
        loading = true
        error = nil
        defer { if request == generation { loading = false } }
        do {
            let result = try await operation()
            guard request == generation, !Task.isCancelled else { return false }
            items = result
            loaded = true
            return true
        } catch is CancellationError {
        } catch {
            guard request == generation, !Task.isCancelled else { return false }
            self.error = readableError(error)
        }
        return false
    }
}

struct RemoteRows<Item, Content: View>: View {
    let source: RemoteList<Item>
    var emptyTitle: String
    var emptyDescription: String
    let retry: () async -> Void
    @ViewBuilder let content: ([Item]) -> Content

    var body: some View {
        if let error = source.error {
            ProblemRow(message: error) { Task { await retry() } }
        }
        if source.loading && !source.loaded {
            ProgressView("Загрузка…")
        }
        if source.loaded && source.items.isEmpty && source.error == nil {
            EmptyRow(title: emptyTitle, description: emptyDescription)
        }
        if !source.items.isEmpty {
            content(source.items)
        }
    }
}

struct StatusText: View {
    let message: String

    var body: some View {
        Label(message, systemImage: "checkmark.circle")
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .accessibilityAddTraits(.updatesFrequently)
    }
}
