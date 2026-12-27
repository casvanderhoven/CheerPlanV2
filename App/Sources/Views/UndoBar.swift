import CheerPlanKit
import SwiftUI

/// A short message at the bottom of the screen after a change that removes something.
struct UndoBar: View {
    @Environment(RaceStore.self) private var store

    var body: some View {
        if let undo = store.undo {
            HStack(spacing: 12) {
                Text(undo.text).font(.subheadline).frame(maxWidth: .infinity, alignment: .leading)
                Button(t("Undo", "Herstel")) { store.useUndo() }.font(.subheadline.weight(.semibold)).frame(minWidth: 44, minHeight: 44)
            }
            .padding(.horizontal, 16).background(.regularMaterial, in: .rect(cornerRadius: 12)).padding(.horizontal, 16).padding(.bottom, 8)
            .task(id: undo.id) {
                try? await Task.sleep(for: .seconds(15))
                if !Task.isCancelled { store.forgetUndo(undo.id) }
            }
        }
    }
}
