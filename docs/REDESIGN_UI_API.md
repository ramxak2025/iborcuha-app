# Native SwiftUI primitives

All existing shared interfaces remain available.

- `TrainingStyle.canvas`, `.surface`, `.elevated`, `.divider`, `.secondaryText`, `.success` are adaptive `Color` values. `.action` is the action tint. `TrainingStyle.display(_ style: Font.TextStyle)` returns a Dynamic Type–scaled Golos Text `Font`.
- `SportPage { ... }` is a vertical ScrollView with a leading content column, page insets and canvas background. Apply refreshable, navigation title and toolbar outside the page.
- `SportCard(padding: CGFloat = 16) { ... }` applies an adaptive surface and rounded corners. It is a full-width content container.
- `SportSectionHeader(_ title: String, subtitle: String? = nil)` is a leading display section heading.
- `.buttonStyle(SportPrimaryButtonStyle())` applies an adaptive purple fill and contrasting text, Dynamic Type-friendly spacing and press feedback.
- `SportChip(_ title: String, symbol: String? = nil, selected: Bool = false)` is an inline label. For filters wrap in a Button and apply a 44pt minimum interactive frame to the chip within the label.
- `InitialsAvatar(name: String, size: CGFloat = 36)` renders initials and uses a system person icon for a missing name.

- `BrandSignature` displays the supplied light or reverse Matori horizontal master. `BrandLogo` displays the standalone mark. The session uses the approved upper-ribbon crop beside its date.
- `TrainingTextButtonStyle` gives inline actions a minimum 44-point target and press feedback.
- The home view sends an independent athlete to the existing Progress tab and a connected athlete to Schedule. First-group and first-session actions reuse the same native editors as Team and Schedule.
