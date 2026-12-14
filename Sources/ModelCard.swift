import SwiftUI
import PlateShelfCore

struct CoverArt: View {
    let url: URL?
    var body: some View {
        Rectangle().fill(Design.preview).overlay {
            if let url, let image = ThumbnailCache.shared.image(at: url) {
                let ratio = image.size.width / max(1, image.size.height)
                let photo = Image(nsImage: image).resizable().interpolation(.high)
                if ratio < 0.85 || ratio > 2.1 {
                    photo.scaledToFit()
                } else {
                    photo.scaledToFill()
                }
            } else {
                Image(systemName: "cube").font(.system(size: 28, weight: .light)).foregroundStyle(Design.secondary)
            }
        }.clipped()
    }
}

struct ModelCard: View {
    let item: ShelfItem
    let imageURL: URL?
    let selected: Bool
    let printed: Bool
    let estimate: PrintEstimate?
    let selectionMode: Bool
    let versions: Int
    let imageHeight: CGFloat
    let select: () -> Void
    let showVersions: () -> Void
    let inspect: () -> Void
    let favorite: () -> Void
    @State private var hover = false
    @Environment(\.accessibilityReduceMotion) private var reduced

    private var cover: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        return CoverArt(url: imageURL)
            .frame(height: imageHeight)
            .clipShape(shape)
            .overlay(shape.strokeBorder(Design.ink.opacity(0.065)))
            .overlay {
                if selected {
                    shape.inset(by: -2.5).stroke(Design.accent, lineWidth: 2)
                }
            }
            .overlay(alignment: .topLeading) {
                if selectionMode {
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .symbolRenderingMode(.palette).foregroundStyle(selected ? Design.accent : Design.ink, Color.white)
                        .font(.system(size: 21)).background(.white, in: Circle()).padding(9)
                }
            }
            .overlay(alignment: .bottomLeading) {
                if let estimate {
                    HStack(spacing: 4) {
                        Image(systemName: "clock").font(.system(size: 10))
                        Text(timeText(estimate.seconds)).monospacedDigit()
                    }.font(.system(size: 11, weight: .medium)).foregroundStyle(.white)
                        .padding(.horizontal, 8).frame(height: 22).background(.black.opacity(0.58), in: Capsule()).padding(9)
                        .help(estimate.explanation)
                }
            }
    }

    private func chip(_ symbol: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 13, weight: .medium))
                .foregroundStyle(.white).frame(width: 28, height: 28)
                .background(.black.opacity(0.58), in: Circle())
        }.buttonStyle(.plain).help(label).accessibilityLabel(label)
    }

    var body: some View {
        Button(action: select) {
            VStack(alignment: .leading, spacing: 0) {
                cover
                Text(item.title).font(.system(size: 14, weight: .semibold)).tracking(-0.18)
                    .lineLimit(2).multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 10).padding(.bottom, 5)
                HStack(spacing: 6) {
                    if let material = item.materials.first {
                        Text(material).lineLimit(1)
                        Text("·")
                    }
                    Text(item.plates.isEmpty ? "3MF" : item.plates.count == 1 ? L("plates.single") : String(format: L("plates.count"), item.plates.count))
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    if printed { Image(systemName: "checkmark.circle.fill").foregroundStyle(Design.accent).help(L("출력 완료")) }
                }.font(Design.caption).foregroundStyle(Design.secondary)
            }.contentShape(Rectangle())
        }.buttonStyle(.plain)
            .overlay(alignment: .topLeading) {
                if !selectionMode && !item.isTrashed && versions > 1 {
                    Button(action: showVersions) {
                        HStack(spacing: 4) {
                            Image(systemName: "square.stack").font(.system(size: 11, weight: .medium))
                            Text("\(versions)").monospacedDigit()
                        }.font(.system(size: 12, weight: .semibold)).foregroundStyle(.white)
                            .padding(.horizontal, 8).frame(height: 23).background(.black.opacity(0.58), in: Capsule())
                            .help(L("project.versions"))
                    }.buttonStyle(.plain).padding(9).accessibilityLabel(L("project.versions") + " \(versions)")
                }
            }
            .overlay(alignment: .topTrailing) {
                if !selectionMode && !item.isTrashed {
                    VStack(spacing: 0) {
                        if item.favorite || hover {
                            chip(item.favorite ? "star.fill" : "star", item.favorite ? L("favorite.remove") : L("favorite.add"), action: favorite)
                        }
                        Spacer()
                        if hover { chip("cube", L("mesh.preview"), action: inspect) }
                    }.padding(8).frame(height: imageHeight)
                }
            }.help(item.title).onHover { hover = $0 }
            .animation(reduced ? nil : .easeOut(duration: 0.14), value: hover)
    }
}
