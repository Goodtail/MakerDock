import SwiftUI

struct RecentWorkshopFiles: View {
    @ObservedObject var model: LibraryViewModel
    let choose: (ShelfItem) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    private var recent: [ShelfItem] {
        model.items.filter { !$0.isTrashed && !$0.hasGCode && (query.isEmpty || $0.title.localizedStandardContains(query) || $0.filename.localizedStandardContains(query)) }
            .sorted { $0.importedAt > $1.importedAt }
    }
    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Text(L("edit.recent")).font(Design.detailTitle)
                Spacer()
                Button(L("done")) { dismiss() }.keyboardShortcut(.cancelAction)
            }
            TextField(L("edit.find"), text: $query).textFieldStyle(.roundedBorder)
            ScrollView {
                LazyVStack(spacing: 3) {
                    ForEach(recent) { item in
                        Button { choose(item) } label: {
                            HStack(spacing: 12) {
                                ModelImage(url: model.imageURL(item)).frame(width: 62, height: 52)
                                VStack(alignment: .leading,spacing: 4) {
                                    Text(item.title).lineLimit(1)
                                    Text(item.readableName).lineLimit(1).truncationMode(.middle).foregroundStyle(Design.secondary)
                                }
                                Spacer()
                                Text(item.importedAt, style: .relative).foregroundStyle(Design.secondary)
                            }.padding(6).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                }
            }
        }.padding(20).frame(width: 540, height: 490)
    }
}
