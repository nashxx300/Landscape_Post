import LandscapeCore
import LandscapeEditor
import SwiftUI

/// Die Ebenen der Variante als Liste, oben liegt vorne.
struct CombineLayerList: View {
    let app: AppModel
    @Bindable var model: CombineModel
    let project: Project

    var body: some View {
        let p = project
        return List(selection: $model.selectedLayer) {
            Section {
                ForEach(Array(p.layers.enumerated().reversed()), id: \.element.id) { i, l in
                    layerRow(l, index: i, p).tag(l.id)
                }
            } header: {
                // Kopf des Werkzeugs: verschieben, ausblenden.
                Text("Ebenen – oben liegt vorne").frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle()).toolHeader()
            } footer: {
                Text("Bilder hierher ziehen = neue Ebene")
                    .font(.caption2).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .tip(tr("Bilder aus dem Streifen oder dem Finder hierher ziehen = als Ebene hinzufügen"))
            }
        }
        .frame(height: min(max(60 + CGFloat(p.layers.count) * 58, 110), 320))
    }

    private func layerRow(_ l: Layer, index: Int, _ p: Project) -> some View {
        let f = p.frame(l.frameID)
        let stat = model.maskStats[l.id]
        let st = CombineGuide.state(l, index: index, stat)
        return HStack(spacing: 6) {
            Button {
                app.checkpoint()
                app.project?.layers[safe: index]?.visible.toggle()
            } label: {
                Image(systemName: l.visible || index == 0 ? "eye" : "eye.slash")
            }
            .buttonStyle(.borderless)
            .disabled(index == 0)
            .tip(index == 0 ? "" : tr("Ein-/ausblenden"))
            if let f { ThumbnailImage(url: f.url, size: 200).frame(width: 48, height: 34) }
            // Maskenvorschau: weiß = sichtbar.
            Group {
                if let img = stat?.image {
                    Image(decorative: img, scale: 1).resizable().interpolation(.medium)
                } else {
                    Color.white.opacity(index == 0 ? 0 : 0.9)
                }
            }
            .frame(width: 34, height: 34)
            .overlay(RoundedRectangle(cornerRadius: 2).stroke(Color.secondary.opacity(index == 0 ? 0 : 0.5), lineWidth: 0.5))
            .tip(index == 0 ? "" : tr("Maske"))
            VStack(alignment: .leading, spacing: 1) {
                Text(CombineGuide.title(l, p)).lineLimit(1).truncationMode(.middle)
                HStack(spacing: 4) {
                    if let pn = l.pano {
                        Image(systemName: "pano")
                        Text(pn.projection.title)
                    } else if let s = l.stack {
                        Image(systemName: "square.stack.3d.up")
                        Text(s.mode.title)
                    } else if let f {
                        Image(systemName: f.role.symbol)
                        Text(index == 0 ? tr("Basis") : loc(f.role.title))
                    }
                    if l.blend != .normal { Text("· " + l.blend.title).foregroundStyle(.orange) }
                    if l.opacity < 1 { Text(String(format: "· %.0f %%", l.opacity * 100)) }
                }
                .font(.caption).foregroundStyle(.secondary)
                Text(st.text)
                    .font(.caption2)
                    .foregroundStyle(st.warn ? Color.orange : Color.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
    }
}
