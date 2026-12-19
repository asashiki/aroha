import SwiftUI

/// v1's shelf: title3-semibold heading with an optional small spinner and a trailing action ("查看全部 >"), then a
/// horizontally scrolling lazy row of cards with the screen's side padding.
public struct ShelfRow<Content: View, Action: View>: View {
    let title: String
    var loading: Bool
    @ViewBuilder var action: () -> Action
    @ViewBuilder var content: () -> Content
    @Environment(\.dimens) private var dimens

    public init(_ title: String, loading: Bool = false, @ViewBuilder action: @escaping () -> Action, @ViewBuilder content: @escaping () -> Content) {
        self.title = title; self.loading = loading; self.action = action; self.content = content
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: dimens.headingGap) {
            HStack(alignment: .center, spacing: 8) {
                Text(title)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(Theme.onBackground)
                    .lineLimit(1)
                if loading { ProgressView().controlSize(.small) }
                Spacer(minLength: dimens.gutter)
                action()
            }
            .padding(.horizontal, dimens.screenPadding)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: dimens.gutter) {
                    content()
                }
                .padding(.horizontal, dimens.screenPadding)
                .padding(.top, 4)
                .padding(.bottom, max(dimens.focusRoom, 4))
            }
            .clipped()
        }
    }
}

public extension ShelfRow where Action == EmptyView {
    init(_ title: String, loading: Bool = false, @ViewBuilder content: @escaping () -> Content) {
        self.init(title, loading: loading, action: { EmptyView() }, content: content)
    }
}

/// Grey shelf while the first load runs.
public struct SkeletonShelf: View {
    let shape: CardShape
    var count = 8
    @Environment(\.dimens) private var dimens
    public init(shape: CardShape = .poster, count: Int = 8) { self.shape = shape; self.count = count }
    public var body: some View {
        VStack(alignment: .leading, spacing: dimens.headingGap) {
            RoundedRectangle(cornerRadius: 4).fill(Theme.surfaceHigh.opacity(0.7)).frame(width: 140, height: 18)
                .padding(.horizontal, dimens.screenPadding)
            HStack(alignment: .top, spacing: dimens.gutter) {
                ForEach(0..<count, id: \.self) { _ in BlankCard(shape: shape) }
            }
            .padding(.horizontal, dimens.screenPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .clipped()
        }
        .modifier(Shimmer())
    }
}

/// Gentle opacity pulse for placeholders (one animation for the whole block, not per card).
public struct Shimmer: ViewModifier {
    @State private var dim = false
    public init() {}
    public func body(content: Content) -> some View {
        content
            .opacity(dim ? 0.55 : 1)
            .onAppear { withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) { dim = true } }
            .onDisappear { dim = false }
    }
}

/// "查看全部 >" heading button.
public struct HeadingButton: View {
    let title: String
    let action: () -> Void
    public init(_ title: String = "查看全部", action: @escaping () -> Void) { self.title = title; self.action = action }
    public var body: some View {
        Button(action: action) {
            HStack(spacing: 3) {
                Text(title)
                Image(systemName: "chevron.forward").font(.caption.weight(.bold))
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(Theme.secondaryText)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
