import BorcuhaCore
import SwiftUI

struct AuthArrow: View {
    var backward = false

    var body: some View {
        Canvas { context, size in
            let mid = size.height / 2
            let end = size.width - 1
            var arrow = Path()
            arrow.move(to: CGPoint(x: 1, y: mid))
            arrow.addLine(to: CGPoint(x: end, y: mid))
            arrow.move(to: CGPoint(x: end - mid + 1, y: 1))
            arrow.addLine(to: CGPoint(x: end, y: mid))
            arrow.addLine(to: CGPoint(x: end - mid + 1, y: size.height - 1))
            context.stroke(arrow, with: .foreground, style: StrokeStyle(lineWidth: 1.65, lineCap: .square, lineJoin: .miter))
        }
        .frame(width: 23, height: 15)
        .rotationEffect(.degrees(backward ? 180 : 0))
        .accessibilityHidden(true)
    }
}

struct AuthRule: View {
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.displayScale) private var scale
    var emphasized = false

    var body: some View {
        Rectangle()
            .fill(emphasized ? TrainingStyle.action : TrainingStyle.posterInk.opacity(contrast == .increased ? 0.72 : 0.45))
            .frame(height: emphasized ? 2 : 1 / scale)
            .accessibilityHidden(true)
    }
}

struct AuthTextActionStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(isEnabled ? TrainingStyle.action : TrainingStyle.secondaryText)
            .underline(configuration.isPressed)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
    }
}

struct AuthPrimaryAction: View {
    let title: String
    var busy = false
    var workingTitle = ""
    var identifier = "auth.submit"
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Text(busy ? workingTitle : title)
                    .font(TrainingStyle.display(size: 18, relativeTo: .headline))
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                if busy { ProgressView().tint(TrainingStyle.onPrimary) }
                else { AuthArrow() }
            }
            .padding(.horizontal, 4)
            .frame(minHeight: 32)
        }
        .buttonStyle(SportPrimaryButtonStyle())
        .disabled(busy)
        .accessibilityLabel(busy ? workingTitle : title)
        .accessibilityIdentifier(identifier)
    }
}

struct AuthInputLine<Control: View>: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .body) private var labelWidth: CGFloat = 66
    let label: String
    let focused: Bool
    let error: String?
    let errorColor: Color
    var recovery: (() -> Void)? = nil
    let activate: () -> Void
    @ViewBuilder let input: Control

    private var recoveryButton: some View {
        Button("Забыли?") { recovery?() }
            .buttonStyle(AuthTextActionStyle())
            .accessibilityLabel("Забыли пароль?")
            .accessibilityIdentifier("auth.forgot")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            let stacked = typeSize >= .xxLarge
            HStack(alignment: .center, spacing: 12) {
                let arrangement = stacked
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                    : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 12))
                arrangement {
                    Text(label)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(TrainingStyle.posterInk)
                        .frame(width: stacked ? nil : labelWidth, alignment: .leading)
                        .accessibilityHidden(true)
                    input
                        .font(.body)
                        .foregroundStyle(TrainingStyle.posterInk)
                        .textFieldStyle(.plain)
                        .frame(maxWidth: .infinity, minHeight: 38, alignment: .leading)
                }
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
                .simultaneousGesture(TapGesture().onEnded { _ in activate() })
                if recovery != nil && !stacked { recoveryButton }
            }
            .padding(.vertical, stacked ? 8 : 5)
            if let error {
                Text(error)
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(errorColor)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, 8)
            }
            if recovery != nil && stacked { recoveryButton }
            AuthRule(emphasized: focused)
        }
    }
}

extension Role {
    var registrationTitle: String {
        switch self {
        case .athlete: "Спортсмен"
        case .coach: "Тренер"
        }
    }

    fileprivate var registrationDetail: String {
        switch self {
        case .athlete: "Мои тренировки и прогресс"
        case .coach: "Мои группы и расписание"
        }
    }
}

struct AuthRoleChoices: View {
    let select: (Role) -> Void

    var body: some View {
        VStack(spacing: 0) {
            AuthRule()
            ForEach([Role.athlete, .coach], id: \.self) { role in
                Button { select(role) } label: {
                    HStack(spacing: 18) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(role.registrationTitle)
                                .font(TrainingStyle.display(size: 29, relativeTo: .title2))
                                .tracking(-0.7)
                            Text(role.registrationDetail)
                                .font(.subheadline)
                                .foregroundStyle(TrainingStyle.secondaryText)
                        }
                        Spacer(minLength: 0)
                        AuthArrow().foregroundStyle(TrainingStyle.action)
                    }
                    .multilineTextAlignment(.leading)
                    .padding(.vertical, 19)
                    .frame(maxWidth: .infinity, minHeight: 82, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(role.registrationTitle)
                .accessibilityHint(role.registrationDetail)
                .accessibilityIdentifier("auth.role.\(role.rawValue)")
                AuthRule()
            }
        }
    }
}
