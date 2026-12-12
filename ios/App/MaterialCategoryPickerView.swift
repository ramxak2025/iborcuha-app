import BorcuhaCore
import SwiftUI

struct MaterialCategoryPickerView: View {
    @Environment(\.dismiss) private var dismiss
    let catalog: MaterialCatalog
    let selected: String
    let choose: (String) -> Void

    var body: some View {
        NavigationStack {
            page(parent: nil)
                .navigationDestination(for: MaterialCategoryNode.self) { node in page(parent: node) }
        }
        .presentationDragIndicator(.visible)
    }

    private func page(parent: MaterialCategoryNode?) -> some View {
        let nodes = parent?.children ?? catalog.roots
        let selectedNode = catalog.path(for: selected).last?.id
        return List {
            if let parent, let stored = parent.storageValue {
                Section {
                    Button { pick(stored) } label: {
                        HStack(spacing: 8) {
                            Text("Выбрать «\(parent.title)»")
                            Spacer(minLength: 4)
                            if selectedNode == parent.id { checkmark }
                        }
                        .frame(minHeight: 44)
                    }
                    .accessibilityAddTraits(selectedNode == parent.id ? .isSelected : [])
                }
            }
            Section {
                ForEach(nodes) { node in
                    if !node.children.isEmpty {
                        NavigationLink(value: node) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(node.title)
                                Text(node.children.prefix(3).map(\.title).joined(separator: ", "))
                                    .font(.subheadline)
                                    .foregroundStyle(TrainingStyle.secondaryText)
                            }
                            .padding(.vertical, 4)
                            .frame(minHeight: 44)
                        }
                    } else if let stored = node.storageValue {
                        Button { pick(stored) } label: {
                            HStack(spacing: 8) {
                                Text(node.title).foregroundStyle(.primary)
                                Spacer(minLength: 4)
                                if selectedNode == node.id { checkmark }
                            }
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                        }
                        .accessibilityAddTraits(selectedNode == node.id ? .isSelected : [])
                    }
                }
            }
            if parent == nil {
                Section {
                    NavigationLink {
                        CustomMaterialCategoryView(choose: pick)
                    } label: {
                        Label("Своя категория", systemImage: "plus").frame(minHeight: 44)
                    }
                }
            }
        }
        .navigationTitle(parent?.title ?? "Категория материала")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if parent == nil {
                ToolbarItem(placement: .cancellationAction) { Button("Отмена") { dismiss() } }
            }
        }
    }

    private var checkmark: some View {
        Image(systemName: "checkmark").fontWeight(.semibold)
            .foregroundStyle(TrainingStyle.action).accessibilityHidden(true)
    }

    private func pick(_ category: String) {
        choose(category)
        dismiss()
    }
}

private struct CustomMaterialCategoryView: View {
    @State private var name = ""
    @FocusState private var focused: Bool
    let choose: (String) -> Void

    private var valid: Bool { !name.trimmed.isEmpty && name.trimmed.utf16.count <= 160 }

    var body: some View {
        Form {
            Section("Название") {
                TextField("Название категории", text: $name)
                    .focused($focused)
                    .submitLabel(.done)
                    .onSubmit { if valid { choose(name.trimmed) } }
                    .frame(minHeight: 44)
                if name.trimmed.utf16.count > 160 {
                    Text("Максимум 160 символов.")
                        .font(.subheadline).foregroundStyle(TrainingStyle.secondaryText)
                }
            }
        }
        .navigationTitle("Своя категория")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Выбрать") { choose(name.trimmed) }.disabled(!valid)
            }
        }
        .onAppear { focused = true }
    }
}
