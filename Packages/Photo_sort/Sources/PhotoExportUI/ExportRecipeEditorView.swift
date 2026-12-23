import PhotoExport
import SwiftUI

/// Wiederverwendbare Rezeptliste + Einstellungs-Editor für Export-Rezepte (Photo_sort und Landscape Post).
public struct ExportRecipeEditorView: View {
    @Binding public var book: ExportRecipeBook

    public init(book: Binding<ExportRecipeBook>) {
        self._book = book
    }

    private var selectedIndex: Int { book.selectedIndex }

    public var body: some View {
        HStack(alignment: .top, spacing: 14) {
            recipeList
                .frame(width: 240)
            Divider()
            if book.recipes.indices.contains(selectedIndex) {
                recipeForm(index: selectedIndex)
                    .id(book.recipes[selectedIndex].id)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private var recipeList: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text("Export-Rezepte").font(.headline)
                Spacer()
                Button {
                    book.add()
                } label: {
                    Image(systemName: "plus")
                        .frame(width: 14, height: 14)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Neues Rezept als Kopie anlegen")

                Button {
                    book.removeSelected()
                } label: {
                    Image(systemName: "minus")
                        .frame(width: 14, height: 14)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(book.recipes.count <= 1)
                .help("Gewähltes Rezept entfernen")
            }

            List(selection: Binding<UUID?>(
                get: { book.recipes.indices.contains(selectedIndex) ? book.recipes[selectedIndex].id : nil },
                set: { id in
                    if let id { book.selected = id }
                }
            )) {
                ForEach($book.recipes) { $recipe in
                    HStack(spacing: 8) {
                        Toggle("", isOn: $recipe.enabled)
                            .labelsHidden()
                            .toggleStyle(.checkbox)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(recipe.name).font(.body.weight(.medium)).lineLimit(1)
                            Text(recipe.summary).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                    .tag(recipe.id)
                    .contextMenu {
                        Button("Duplizieren") {
                            book.selected = recipe.id
                            book.add()
                        }
                        Button("Löschen", role: .destructive) {
                            book.selected = recipe.id
                            book.removeSelected()
                        }
                        .disabled(book.recipes.count <= 1)
                    }
                }
            }
            .listStyle(.bordered)
            .onDeleteCommand {
                book.removeSelected()
            }

            Text("Angehakte Rezepte werden beim Export alle in einem Durchgang geschrieben.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func recipeForm(index idx: Int) -> some View {
        let recipe = $book.recipes[idx]
        let current = book.recipes[idx]
        let limitSize = Binding<Bool>(
            get: { book.recipes.indices.contains(idx) && book.recipes[idx].longSide != nil },
            set: { on in
                guard book.recipes.indices.contains(idx) else { return }
                book.recipes[idx].longSide = on ? (book.recipes[idx].longSide ?? 2048) : nil
            }
        )
        let longSideValue = Binding<Int>(
            get: { book.recipes.indices.contains(idx) ? (book.recipes[idx].longSide ?? 2048) : 2048 },
            set: { val in
                guard book.recipes.indices.contains(idx) else { return }
                book.recipes[idx].longSide = max(100, val)
            }
        )

        return Form {
            Section("Rezept") {
                TextField("Name", text: recipe.name)

                Picker("Format", selection: recipe.format) {
                    ForEach(ExportFormat.allCases) { f in
                        Text(f.title).tag(f)
                    }
                }

                Picker("Farbraum", selection: recipe.colorSpace) {
                    ForEach(ExportColorSpace.allCases) { cs in
                        Text(cs.title).tag(cs)
                    }
                }

                if current.format.supportsQuality {
                    LabeledContent("Qualität") {
                        HStack(spacing: 8) {
                            Slider(value: recipe.quality, in: 0.5...1.0, step: 0.01)
                            Text("\(Int((current.quality * 100).rounded())) %")
                                .monospacedDigit()
                                .frame(width: 42, alignment: .trailing)
                        }
                    }
                }
            }

            Section("Größe & Schärfung") {
                Toggle("Lange Seite begrenzen", isOn: limitSize)
                if current.longSide != nil {
                    LabeledContent("Lange Seite (px)") {
                        HStack(spacing: 6) {
                            TextField("", value: longSideValue, format: .number)
                                .labelsHidden()
                                .frame(width: 80)
                                .multilineTextAlignment(.trailing)
                            Menu("Vorgaben") {
                                ForEach([1200, 1600, 2048, 2560, 3840], id: \.self) { px in
                                    Button("\(px) px") {
                                        if book.recipes.indices.contains(idx) {
                                            book.recipes[idx].longSide = px
                                        }
                                    }
                                }
                            }
                            .fixedSize()
                        }
                    }
                }

                Picker("Ausgabeschärfung", selection: recipe.sharpening) {
                    ForEach(OutputSharpening.allCases) { s in
                        Text(s.title).tag(s)
                    }
                }

                if current.sharpening != .none {
                    LabeledContent("Schärfungsstärke") {
                        HStack(spacing: 8) {
                            Slider(value: recipe.sharpenAmount, in: 0.3...1.8, step: 0.1)
                            Text(String(format: "%.1f", current.sharpenAmount))
                                .monospacedDigit()
                                .frame(width: 34, alignment: .trailing)
                        }
                    }
                }

                TextField("Unterordner (optional)", text: recipe.folder, prompt: Text("z. B. Web oder Druck"))
            }

            if book.recipes.count > 1 {
                Section {
                    Button("Rezept „\(current.name)“ löschen", role: .destructive) {
                        book.removeSelected()
                    }
                }
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
    }
}
