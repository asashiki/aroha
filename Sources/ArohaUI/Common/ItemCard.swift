import SwiftUI
import ArohaCore
import ArohaPages
import ArohaDesign

/// A poster/wide card for a server item: opens it, right-click menu with the item actions.
struct ItemCard: View {
    let item: MediaItem
    var style: CardStyle = .poster
    var width: CGFloat?
    var onOpen: (() -> Void)?

    @Environment(\.dimens) private var dimens

    var body: some View {
        let shape = Cards.shape(for: item, style: style)
        let w = width ?? dimens.cardWidth(shape)
        PosterCard(Cards.model(item, style: style, width: w), width: w) {
            if let onOpen { onOpen() } else { AppState.shared.open(item) }
        }
        .contextMenu { ItemContextMenu(item: item) }
    }
}
