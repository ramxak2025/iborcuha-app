import BorcuhaCore
import SwiftUI

struct AuthTextActionStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.medium))
            .foregroundStyle(isEnabled ? TrainingStyle.action : TrainingStyle.secondaryText)
            .underline(configuration.isPressed)
            .frame(minWidth: 44, minHeight: 44)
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
            HStack(spacing: 10) {
                if busy { ProgressView().tint(TrainingStyle.secondaryText) }
                Text(busy ? workingTitle : title)
                    .font(TrainingStyle.display(size: 18, relativeTo: .headline))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(minHeight: 32)
        }
        .buttonStyle(SportPrimaryButtonStyle())
        .disabled(busy)
        .accessibilityLabel(busy ? workingTitle : title)
        .accessibilityIdentifier(identifier)
    }
}

struct AuthSecondaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.colorSchemeContrast) private var contrast

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        configuration.label
            .font(.body.weight(.semibold))
            .foregroundStyle(isEnabled ? TrainingStyle.posterInk : TrainingStyle.secondaryText)
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, minHeight: 52)
            .background(TrainingStyle.posterInk.opacity(configuration.isPressed ? 0.1 : 0), in: shape)
            .overlay { shape.strokeBorder(TrainingStyle.posterInk.opacity(contrast == .increased ? 1 : 0.48)) }
            .contentShape(shape)
    }
}

struct AuthFieldError: View {
    let message: String
    let color: Color

    var body: some View {
        Text(message)
            .font(.footnote.weight(.medium))
            .foregroundStyle(color)
            .fixedSize(horizontal: false, vertical: true)
    }
}

struct AuthInput<Control: View>: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.dynamicTypeSize) private var typeSize

    let label: String
    let hint: String?
    let focused: Bool
    let error: String?
    let errorColor: Color
    @ViewBuilder let input: Control

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        let outline = error != nil ? errorColor : (focused ? TrainingStyle.action : TrainingStyle.secondaryText.opacity(contrast == .increased ? 1 : 0.67))
        VStack(alignment: .leading, spacing: 6) {
            let layout = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
                : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 7))
            layout {
                Text(label)
                    .font(.subheadline.weight(.semibold))
                    .accessibilityHidden(true)
                if let hint {
                    Text(hint)
                        .font(.footnote)
                        .foregroundStyle(TrainingStyle.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityHidden(true)
                }
            }
            input
                .font(.body)
                .textFieldStyle(.plain)
                .foregroundStyle(TrainingStyle.posterInk)
                .frame(maxWidth: .infinity, minHeight: 50, alignment: .leading)
                .background(Color.white.opacity(scheme == .dark ? 0.055 : 0.84), in: shape)
                .overlay { shape.strokeBorder(outline, lineWidth: focused || error != nil ? 2 : 1).allowsHitTesting(false) }
            if let error { AuthFieldError(message: error, color: errorColor) }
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
        case .athlete: "Тренируюсь"
        case .coach: "Веду занятия"
        }
    }
}

struct AuthRoleChoices: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.colorSchemeContrast) private var contrast
    let selection: Role?
    let narrow: Bool
    let select: (Role) -> Void

    var body: some View {
        let stacked = typeSize >= .xLarge || narrow
        let layout = stacked
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(spacing: 10))
        layout {
            ForEach([Role.athlete, .coach], id: \.self) { role in
                let selected = selection == role
                let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
                Button { select(role) } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(role.registrationTitle)
                                .font(.body.weight(.semibold))
                                .fixedSize(horizontal: false, vertical: true)
                            Text(role.registrationDetail)
                                .font(.footnote)
                                .foregroundStyle(TrainingStyle.secondaryText)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                            .font(.body.weight(.medium))
                            .foregroundStyle(selected ? TrainingStyle.action : TrainingStyle.secondaryText)
                            .accessibilityHidden(true)
                    }
                    .foregroundStyle(TrainingStyle.posterInk)
                    .multilineTextAlignment(.leading)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .frame(maxWidth: .infinity, minHeight: 59, alignment: .leading)
                    .background(TrainingStyle.action.opacity(selected ? 0.10 : 0), in: shape)
                    .overlay {
                        shape.strokeBorder(selected ? TrainingStyle.action : TrainingStyle.secondaryText.opacity(contrast == .increased ? 1 : 0.67),
                                           lineWidth: selected ? 2 : 1)
                    }
                    .contentShape(shape)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(role.registrationTitle)
                .accessibilityHint(role.registrationDetail)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityIdentifier("auth.role.\(role.rawValue)")
            }
        }
    }
}
