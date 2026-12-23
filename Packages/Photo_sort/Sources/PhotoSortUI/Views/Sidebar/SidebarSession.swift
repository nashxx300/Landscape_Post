import AppKit
import PhotoSortCore
import SwiftUI

// Abschnitt „Sitzung“: Auswahl der aktuellen Sitzung, Menü, Sheet „Neue Sitzung“.
extension PhotoSortSidebarView {

    var sessionSection: some View {
        DKSidebarSection(L("Sitzung"), id: "session", trailing: {
            Menu {
                Button("Sitzung öffnen …", action: browser.chooseSession)
                Button("Neue Sitzung …") {
                    newSessionName = ""
                    showNewSessionSheet = true
                }
                if let s = session {
                    Divider()
                    if s.hasForeignDatabase {
                        Button("Alben aus fremder Sitzung übernehmen", action: browser.syncForeignAlbums)
                    }
                    Button("Sitzung im Finder zeigen") {
                        NSWorkspace.shared.activateFileViewerSelecting([s.root])
                    }
                    Button("Sitzung schließen") {
                        session = nil
                    }
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(DK.Font.micro.weight(.semibold))
                    .foregroundStyle(DK.Text.secondary)
                    .frame(width: DK.Size.icon, height: DK.Size.icon)
                    .contentShape(Rectangle())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help(Tip.Sidebar.sessionMenu)
            .accessibilityLabel("Sitzungsmenü")
        }) {
            sessionPickerRow
            if session == nil { noSessionHint }
        }
    }

    private var sessionPickerRow: some View {
        HStack(spacing: DK.Space.s) {
            Menu {
                if !recentSessions.isEmpty {
                    Section("Zuletzt geöffnet") {
                        ForEach(recentSessions, id: \.self) { url in
                            Button {
                                browser.openSession(at: url)
                            } label: {
                                if session?.root.standardizedFileURL == url.standardizedFileURL {
                                    Label(url.lastPathComponent, systemImage: "checkmark")
                                } else {
                                    Text(url.lastPathComponent)
                                }
                            }
                        }
                    }
                    Divider()
                }
                Button("Sitzung öffnen …", systemImage: "folder", action: browser.chooseSession)
                    .help(Tip.Sidebar.openSession)
                Button("Neue Sitzung …", systemImage: "plus") {
                    newSessionName = ""
                    showNewSessionSheet = true
                }
                .help(Tip.Sidebar.newSession)
                if session != nil {
                    Divider()
                    Button("Ohne Sitzung arbeiten") { session = nil }
                }
            } label: {
                HStack(spacing: DK.Space.xs) {
                    Text(session.map { "Sitzung: \($0.name)" } ?? "Sitzung wählen …")
                        .font(DK.Font.body)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer(minLength: DK.Space.xs)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(DK.Font.micro.weight(.semibold))
                        .foregroundStyle(DK.Text.secondary)
                }
                .padding(.horizontal, DK.Space.s)
                .padding(.vertical, DK.Space.xs)
                .background(DK.Surface.raised, in: RoundedRectangle(cornerRadius: DK.Radius.control))
                .overlay(
                    RoundedRectangle(cornerRadius: DK.Radius.control)
                        .strokeBorder(DK.Line.separator, lineWidth: DK.Size.border)
                )
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .help(Tip.Sidebar.sessionPicker)

            DKSidebarIconButton("plus", help: Tip.Sidebar.newSession) {
                newSessionName = ""
                showNewSessionSheet = true
            }
        }
        .padding(.horizontal, DK.Space.s)
        .padding(.vertical, DK.Space.xs)
    }

    private var noSessionHint: some View {
        VStack(alignment: .leading, spacing: DK.Space.s) {
            Text("Keine Sitzung geöffnet")
                .font(DK.Font.micro)
                .foregroundStyle(DK.Text.secondary)
            HStack(spacing: DK.Space.s) {
                Button("Öffnen …", action: browser.chooseSession)
                    .controlSize(.small)
                    .help(Tip.Sidebar.openSession)
                Button("Neu …") {
                    newSessionName = ""
                    showNewSessionSheet = true
                }
                .controlSize(.small)
                .help(Tip.Sidebar.newSession)
            }
        }
        .padding(.horizontal, DK.Space.m)
        .padding(.vertical, DK.Space.xs)
    }

    // MARK: Neue-Sitzung-Sheet

    var newSessionSheet: some View {
        let clean = newSessionName.trimmingCharacters(in: .whitespacesAndNewlines)
        return DKSheet(
            title: L("Neue Sitzung"), help: { HelpCenter.open(.start) },
            primary: .init(L("Anlegen"), help: Tip.Sidebar.newSession,
                           disabledReason: clean.isEmpty ? L("Zuerst einen Namen eingeben") : nil) {
                showNewSessionSheet = false
                browser.createSession(name: clean, in: newSessionParent)
            },
            cancel: { showNewSessionSheet = false }
        ) {
            Form {
                Section {
                    TextField("Name", text: $newSessionName, prompt: Text("z. B. Allgemeines 2026"))
                    LabeledContent("Speicherort") {
                        HStack {
                            Text(newSessionParent.path)
                                .font(DK.Font.micro)
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .foregroundStyle(DK.Text.secondary)
                            Button("Wählen …") {
                                let p = NSOpenPanel()
                                p.canChooseDirectories = true
                                p.canChooseFiles = false
                                p.directoryURL = newSessionParent
                                if p.runModal() == .OK, let u = p.url { newSessionParent = u }
                            }
                            .controlSize(.small)
                            .help(Tip.Sidebar.sessionLocation)
                        }
                    }
                }
            }
            .scrollDisabled(true)
            .frame(height: 130)
        }
    }
}
