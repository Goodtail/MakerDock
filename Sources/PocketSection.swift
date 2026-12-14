import SwiftUI
import PlateShelfCore

/// A dimensioned view of the empty space only. Both profiles share the roof and scale.
struct PocketSection: View {
    let original: InsertPocket
    let proposed: PocketProposal
    @Environment(\.dismiss) private var dismiss
    private var valid: Bool { proposed.valid(for: [original.width,original.height]) }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Label(L("edit.pocket"), systemImage: "viewfinder").font(Design.detailTitle)
                Spacer()
                Button(L("done")) { dismiss() }.keyboardShortcut(.cancelAction)
            }
            GeometryReader { proxy in
                let scale = min((proxy.size.width - 60) / CGFloat(original.width),
                                (proxy.size.height - 52) / CGFloat(original.height))
                ZStack(alignment: .top) {
                    Rectangle().strokeBorder(Design.secondary, style: StrokeStyle(lineWidth: 1.5, dash: [5,4]))
                        .frame(width: CGFloat(original.width)*scale, height: CGFloat(original.height)*scale)
                    if valid {
                        Rectangle().fill(Design.accent.opacity(0.15))
                            .overlay(Rectangle().strokeBorder(Design.accent, lineWidth: 2))
                            .frame(width: CGFloat(proposed.width)*scale, height: CGFloat(proposed.depth)*scale)
                    }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            }.frame(height: 178).background(Design.canvas, in: RoundedRectangle(cornerRadius: 12))
            Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 9) {
                row(L("edit.original"), PocketProposal(width: original.width, depth: original.height), Design.secondary)
                if valid { row(L("edit.preview"), proposed, Design.accent) }
            }.monospacedDigit().textSelection(.enabled)
            Text(L(valid ? "edit.sectionInfo" : "edit.invalid")).foregroundStyle(Design.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }.padding(22).frame(width: 490)
    }

    private func row(_ name: String, _ size: PocketProposal, _ color: Color) -> some View {
        GridRow {
            Text(name).foregroundStyle(color)
            Text(size.label)
            Text(String(format: "Z %.3f – %.3f mm", original.roof - size.depth, original.roof))
        }
    }
}
