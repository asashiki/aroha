import ArohaDesign
import SwiftUI

/// The bottom bar. Pulled up it opens into all pages, and from there one can be dragged into the bar.
struct Dock: View {
    private var shell: Shell { .shared }
    @State private var pull: (start: Double, moved: Bool)?
    @State private var lifted: (place: Place, at: CGPoint)?
    /// A drag that began on a button is not a tap on it.
    @State private var ignoresTap = false
    @State private var area = CGSize.zero

    private static let bar = 58.0, tile = 76.0, space = "dock"

    var body: some View {
        GeometryReader { room in
            let width = room.size.width, others = shell.others
            let rows = Double((others.count + 2 + 3) / 4)
            let content = 48 + rows * Self.tile + 20
            let full = min(content, room.size.height * 0.68)
            let open = min(max(shell.drawer, 0), 1)
            ZStack(alignment: .bottom) {
                Theme.Artwork.shade.opacity(0.5 * open)
                    .ignoresSafeArea()
                    .onTapGesture { shell.close() }
                    .allowsHitTesting(open > 0.05)
                HStack(spacing: 0) {
                    panel(others, full: full, isLong: content > full)
                        .frame(width: width - 28 - 66 * (1 - open), height: Self.bar + full * max(0, shell.drawer), alignment: .bottom)
                        .glass(RoundedRectangle(cornerRadius: 29, style: .continuous), strength: 0.66 + 0.26 * open)
                        .clipShape(RoundedRectangle(cornerRadius: 29, style: .continuous))
                        .simultaneousGesture(pulling(full))
                    Spacer(minLength: 0)
                }
                .overlay(alignment: .bottomTrailing) { search.opacity(1 - min(1, open * 2.5)).allowsHitTesting(open < 0.1) }
                .padding(.horizontal, 14)
                .padding(.bottom, room.safeAreaInsets.bottom > 0 ? 0 : 12)
                if let lifted {
                    tile(lifted.place)
                        .frame(width: 78, height: Self.tile)
                        .background(Theme.surfaceHigh.opacity(0.96), in: RoundedRectangle(cornerRadius: Radius.panel, style: .continuous))
                        .shadow(color: Theme.shadow.opacity(0.5), radius: 17, y: 14)
                        .position(x: lifted.at.x, y: lifted.at.y - 14)
                        .allowsHitTesting(false)
                }
            }
            .frame(width: width, height: room.size.height, alignment: .bottom)
            .coordinateSpace(.named(Self.space))
            .onChange(of: room.size, initial: true) { area = $1 }
            .offset(y: shell.path.isEmpty ? 0 : 140)
            .opacity(shell.path.isEmpty ? 1 : 0)
            .animation(.spring(response: 0.38, dampingFraction: 0.86), value: shell.path.isEmpty)
        }
        .allowsHitTesting(shell.path.isEmpty)
    }

    private var search: some View {
        Button { shell.go(.search) } label: {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(shell.place == .search ? Theme.Panel.text : Theme.Panel.text.opacity(0.76))
                .frame(width: Self.bar, height: Self.bar)
                .glass(Circle(), strength: 0.66)
                .contentShape(Circle())
        }
        .buttonStyle(PressStyle(scale: 0.92))
        .accessibilityLabel("搜索")
    }

    private func panel(_ others: [Place], full: Double, isLong: Bool) -> some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                // Only while it is open: closed and transparent, the tiles would still be there for VoiceOver.
                if shell.drawer > 0 {
                    Capsule().fill(Theme.Panel.ink.opacity(0.28)).frame(width: 34, height: 4).frame(maxWidth: .infinity).padding(.top, 8)
                    Text("全部页面").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.tertiaryText).padding(.horizontal, 8).padding(.top, 10).padding(.bottom, 6)
                    if isLong { ScrollView { tiles(others) }.scrollIndicators(.hidden) } else { tiles(others) }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            .frame(height: full)
            // What comes in moves with the panel, instead of waiting where the panel will end.
            .geometryGroup()
            .opacity(min(max(shell.drawer * 1.6 - 0.4, 0), 1))
            .allowsHitTesting(shell.drawer > 0.5)
            slots.frame(height: Self.bar)
        }
    }

    // MARK: The bar

    private var slots: some View {
        GeometryReader { space in
            let width = (space.size.width - 10) / 4, places = [Place.home] + shell.slots
            let chosen = shell.drawer > 0.5 ? 3 : places.firstIndex(of: shell.place)
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.Panel.ink.opacity(0.14))
                    .frame(width: width, height: 48)
                    .offset(x: 5 + width * Double(chosen ?? 0))
                    .opacity(chosen == nil ? 0 : 1)
                    .animation(.spring(response: 0.36, dampingFraction: 0.82), value: chosen)
                HStack(spacing: 0) {
                    ForEach(Array(places.enumerated()), id: \.offset) { index, place in
                        slot(place.title, place.symbol, isOn: chosen == index, isAimed: aimed == index) { shell.go(place) }
                    }
                    slot("全部", "square.grid.2x2.fill", isOn: chosen == 3, isAimed: false) { if shell.drawer > 0.5 { shell.close() } else { shell.open() } }
                }
                .padding(.horizontal, 5)
            }
            .frame(maxHeight: .infinity)
        }
    }

    private func slot(_ title: String, _ symbol: String, isOn: Bool, isAimed: Bool, action: @escaping () -> Void) -> some View {
        Button { if !ignoresTap { action() } } label: {
            VStack(spacing: 3) {
                Image(systemName: symbol).font(.system(size: 18, weight: .medium)).frame(height: 22)
                Text(title).font(.system(size: 10, weight: .semibold)).lineLimit(1)
            }
            .foregroundStyle(isOn || isAimed ? Theme.Panel.text : Theme.Panel.text.opacity(0.76))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.Panel.ink.opacity(isAimed ? 0.2 : 0), in: Capsule().inset(by: 5))
            .contentShape(Rectangle())
            // Icon and name move as one while the bar changes its width.
            .geometryGroup()
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private func pulling(_ full: Double) -> some Gesture {
        DragGesture(minimumDistance: 7, coordinateSpace: .global)
            .onChanged { drag in
                guard lifted == nil else { return }
                if pull == nil {
                    guard abs(drag.translation.height) > abs(drag.translation.width) else { return }
                    pull = (shell.drawer, true)
                    ignoresTap = true
                }
                let raw = pull!.start - drag.translation.height / full
                shell.drawer = raw > 1 ? 1 + (raw - 1) * 0.15 : max(0, raw)
            }
            .onEnded { drag in
                guard pull != nil else { return }
                pull = nil
                let aim = shell.drawer - drag.velocity.height / full * 0.15
                if aim > 0.5 { shell.open() } else { shell.close() }
                // After the button has seen the end of the touch.
                Task { ignoresTap = false }
            }
    }

    // MARK: All pages

    private func tiles(_ others: [Place]) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: 4), spacing: 0) {
            ForEach(others, id: \.self) { place in
                tile(place)
                    .opacity(lifted?.place == place ? 0.25 : 1)
                    .contentShape(Rectangle())
                    .onTapGesture { shell.go(place) }
                    .gesture(lifting(place))
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction(named: "放到底栏") { shell.put(place, inSlot: 1) }
            }
            tile("打开文件", "folder.fill") { shell.picksFile = true }
            tile("设置", "gearshape.fill") { shell.showsSettings = true }
        }
    }

    private func tile(_ place: Place) -> some View { tile(place.title, place.symbol) }

    private func tile(_ title: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        tile(title, symbol)
            .contentShape(Rectangle())
            .onTapGesture {
                shell.close()
                action()
            }
            .accessibilityAddTraits(.isButton)
    }

    private func tile(_ title: String, _ symbol: String) -> some View {
        VStack(spacing: 8) {
            Image(systemName: symbol).font(.system(size: 21, weight: .medium)).frame(height: 25)
            Text(title).font(.system(size: 12, weight: .medium)).lineLimit(1)
        }
        .foregroundStyle(Theme.Panel.text)
        .padding(.horizontal, 2)
        .frame(maxWidth: .infinity).frame(height: Self.tile)
        .accessibilityElement().accessibilityLabel(title)
    }

    private func lifting(_ place: Place) -> some Gesture {
        LongPressGesture(minimumDuration: 0.3)
            .sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .named(Self.space)))
            .onChanged { value in
                guard case .second(true, let drag) = value, let drag else { return }
                if lifted == nil { UIImpactFeedbackGenerator(style: .medium).impactOccurred() }
                lifted = (place, drag.location)
            }
            .onEnded { _ in
                if let index = aimed { shell.put(place, inSlot: index - 1) }
                lifted = nil
            }
    }

    /// The slot below the lifted page: 1 or 2. 首页 and 全部 stay.
    private var aimed: Int? {
        guard let lifted, lifted.at.y > area.height - 110 else { return nil }
        let index = Int((lifted.at.x - 19) / ((area.width - 38) / 4))
        return index == 1 || index == 2 ? index : nil
    }
}
