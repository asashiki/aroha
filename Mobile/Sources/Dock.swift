import ArohaCore
import ArohaDesign
import ArohaPages
import ArohaPluginSDK
import SwiftUI

/// The bar with the pages. At the foot of a phone it is slid along to change pages, and pulled up it opens into the
/// modules: first the pages, which can be dragged into the bar, and pulled further everything. In a wide window it stands
/// at the left, and is pulled to the right. A module's options slide over the list, at the height they need.
struct Dock: View {
    let isWide: Bool

    private typealias Page = PhoneModules.Page
    private struct Lifted { let page: Page, isFromBar: Bool, start: CGPoint; var at: CGPoint, aim: Int?, hasMoved = false }

    private var shell: Shell { .shared }
    private var modules: PhoneModules { .shared }

    /// Of what stands above the bar. In a wide window, the width of what stands beside it.
    @State private var height = 0.0
    /// It is there, open or on its way.
    @State private var isThere = false
    @State private var room = CGRect.zero
    @State private var foot = 0.0
    @State private var optionsHeight = 300.0
    /// The height and the level a pull began at.
    @State private var pull: (height: Double, level: Int)?
    /// How far the options are pushed off to the right.
    @State private var push: Double?
    /// The finger on the bar, from its left end.
    @State private var slide: Double?
    @State private var lifted: Lifted?

    private static let bar = 58.0, header = 60.0
    /// In a wide window: the bar, its distance from the edge, one page in it, and what comes out beside it.
    private static let rail = 72.0, edge = 16.0, cell = 62.0, drawer = 360.0

    /// Options opened from a page have a place of their own in a wide window, below the button that opened them.
    private var card: Shell.Panel? { isWide && shell.isPanelAlone && shell.level > 0 ? shell.panel : nil }
    private var isDeep: Bool { shell.panel != nil && !shell.isPanelAlone }

    var body: some View {
        GeometryReader { space in
            let width = space.size.width, open = min(max(height / 180, 0), 1)
            let isAway = shell.isPosing || !isWide && (!shell.path.isEmpty || shell.isTucked && shell.level == 0)
            ZStack(alignment: isWide ? .leading : .bottomLeading) {
                Theme.Artwork.shade.opacity(0.5 * (card == nil ? open : 0.7))
                    .ignoresSafeArea()
                    .onTapGesture { shell.close() }
                    .allowsHitTesting(open > 0.05 || card != nil)
                if isWide { upright(open) } else { flat(width, open) }
                search
                    .opacity(1 - min(1, open * 2.5)).allowsHitTesting(open < 0.1)
                    .padding(isWide ? .leading : .trailing, isWide ? Self.edge + (Self.rail - Self.bar) / 2 : 14).padding(.bottom, isWide ? Self.edge : foot)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: isWide ? .bottomLeading : .bottomTrailing)
                if let card { self.card(card, space.size).transition(.scale(scale: 0.94, anchor: .topTrailing).combined(with: .opacity)) }
                if let lifted { ghost(lifted) }
            }
            .frame(width: width, height: space.size.height, alignment: isWide ? .leading : .bottomLeading)
            .animation(Shell.drawerSpring, value: card)
            .offset(x: isAway && isWide ? -120 : 0, y: isAway && !isWide ? 120 : 0).opacity(isAway ? 0 : 1).allowsHitTesting(!isAway)
            .animation(Shell.barSpring, value: isAway)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { room = $0 }
            .onChange(of: space.safeAreaInsets.bottom, initial: true) { foot = $1 > 0 ? 0 : 12 }
            .onChange(of: target(shell.level)) { settle() }
        }
        .sensoryFeedback(.selection, trigger: lifted?.aim)
        .sensoryFeedback(.impact(weight: .medium), trigger: lifted != nil) { _, isLifted in isLifted }
    }

    private func flat(_ width: Double, _ open: Double) -> some View {
        let barWidth = width - 94 + 78 * open, shape = RoundedRectangle(cornerRadius: 29, style: .continuous)
        return VStack(spacing: 0) {
            ZStack(alignment: .top) { if isThere { panel(width: width - 16) } }
                .frame(height: max(height, 0), alignment: .top)
                .clipped()
                .opacity(min(max(open * 2.2 - 0.3, 0), 1))
                .allowsHitTesting(open > 0.5)
            slots(length: barWidth).frame(height: Self.bar)
        }
        .frame(width: barWidth)
        .clipShape(shape)
        .glass(shape, cover: 0.92 * open)
        .padding(.leading, 14 - 6 * open).padding(.bottom, foot)
    }

    /// The pages keep their places in the middle while the panel grows around them.
    private func upright(_ open: Double) -> some View {
        let low = length(slots.count), tall = tall, shape = RoundedRectangle(cornerRadius: 29, style: .continuous)
        return HStack(spacing: 0) {
            slots(length: low).frame(width: Self.rail, height: low)
            ZStack(alignment: .topLeading) { if isThere { panel(width: Self.drawer) } }
                .frame(width: max(height, 0), height: tall, alignment: .topLeading)
                .clipped()
                .opacity(min(max(open * 2.2 - 0.3, 0), 1))
                .allowsHitTesting(open > 0.5)
        }
        .frame(height: low + (tall - low) * open)
        .clipShape(shape)
        .glass(shape, cover: 0.92 * open)
        .animation(Shell.panelSpring, value: tall)
        .padding(.leading, Self.edge)
    }

    private func card(_ panel: Shell.Panel, _ size: CGSize) -> some View {
        let shape = RoundedRectangle(cornerRadius: 24, style: .continuous)
        return options(panel, Self.drawer)
            .frame(width: Self.drawer, height: min(Self.header + optionsHeight + 22, size.height - 58 - Self.edge))
            .clipShape(shape)
            .glass(shape, cover: 0.92)
            .padding(.top, 58).padding(.trailing, 14)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
    }

    private var search: some View {
        Button { shell.go(.search) } label: {
            Glyph(.search, size: 22)
                .foregroundStyle(Theme.Panel.text.opacity(shell.place == .search ? 1 : 0.76))
                .frame(width: Self.bar, height: Self.bar)
                .glass(Circle())
                .contentShape(Circle())
        }
        .buttonStyle(PressStyle(scale: 0.92))
        .accessibilityLabel("搜索")
    }

    // MARK: Heights

    private var most: Double { max(room.height - foot - Self.bar - 6, 100) }
    /// Of the bar at the left, with so many places in it.
    private func length(_ count: Int) -> Double { Double(count) * Self.cell + 10 }
    /// Of the list beside it, and of what is shown there.
    private var listTall: Double { max(min(720, room.height - 28), length(slots.count)) }
    private var tall: Double { isDeep ? max(min(Self.header + optionsHeight + 24, room.height - 28), length(slots.count)) : listTall }
    /// Those in the bar are not shown here again.
    private var pages: [Page] {
        let all = [.home, .libraries, .settings] + modules.all.map(Page.module).filter(modules.opens), bar = modules.bar
        return all.filter { !bar.contains($0) }
    }

    private func target(_ level: Int) -> Double {
        guard level > 0 else { return 0 }
        if isWide { return shell.isPanelAlone ? 0 : Self.drawer }
        let pages = pages, rows = Double((pages.count + 3) / 4)
        // The lower height shows the pages, and that something follows. With all of them in the bar it shows the modules.
        let need = shell.panel != nil ? Self.header + optionsHeight + 24 : level > 1 || pages.isEmpty ? most : 140 + rows * 82
        return min(need, level > 1 ? most : most * 0.66)
    }

    private func settle() {
        guard pull == nil else { return }
        let height = target(shell.level)
        if height > 0 { isThere = true }
        withAnimation(Shell.drawerSpring) { self.height = height } completion: {
            guard shell.level == 0, pull == nil else { return }
            isThere = false
            shell.forgetPanel()
        }
    }

    /// How far a drag goes towards closing the panel.
    private func closing(_ size: CGSize) -> Double { isWide ? -size.width : size.height }

    private func pulled(_ y: Double) {
        guard card == nil else { return }
        if pull == nil {
            // Whatever was open before is on its way out.
            if shell.level == 0 { shell.forgetPanel() }
            pull = (height, shell.level)
            isThere = true
        }
        let wanted = pull!.height - y, top = target(2)
        height = wanted > top ? top + (wanted - top) * 0.12 : max(0, wanted)
    }

    private func letGo(_ speed: Double) {
        guard let began = pull else { return }
        pull = nil
        let low = target(1), top = target(2), half = (low + top) / 2, aim = height - speed * 0.15
        var level = aim < low / 2 ? 0 : aim < half ? 1 : 2
        // A flick opens the lower height, only a long pull goes all the way.
        if level > 1, top - low < 8 ? began.level < 2 : began.level == 0 && height < half { level = 1 }
        let before = target(shell.level)
        shell.level = level
        // Another height settles by itself. Twice would end the animation at once.
        if target(level) == before { settle() }
    }

    /// Pushes the panel back from the top of what it shows, or from anywhere where it stands beside the bar, and the options
    /// off to the right.
    private func pulling(_ width: Double) -> ScrollPull {
        ScrollPull { speed, isAtTop in
            guard lifted == nil, shell.level > 0, card == nil else { return false }
            if speed.width > abs(speed.height) { return isDeep }
            return isWide ? -speed.width > abs(speed.height) : isAtTop && speed.height > abs(speed.width)
        } drag: { drag in
            switch drag.phase {
            case .began, .moved:
                if pull == nil, push == nil, isDeep, drag.speed.width > abs(drag.speed.height) { push = 0 }
                if push != nil { push = min(max(drag.moved.width, 0), width) } else { pulled(closing(drag.moved)) }
            case .ended, .cancelled:
                if let push {
                    if push + drag.speed.width * 0.15 > width * 0.4 { shell.closePanel() }
                    withAnimation(Shell.panelSpring) { self.push = nil }
                }
                letGo(closing(drag.speed))
            }
        }
    }

    private func pulled(by drag: TouchArea.Drag) {
        if drag.phase == .began || drag.phase == .moved { pulled(closing(drag.moved)) } else { letGo(closing(drag.speed)) }
    }

    // MARK: The bar

    private enum Slot: Hashable { case page(Page), gap, modules }

    /// While a page is lifted, the others make room for it. In a full bar one of them gives up its place.
    private var slots: [Slot] {
        guard let lifted, lifted.isFromBar || lifted.hasMoved else { return modules.bar.map(Slot.page) + [.modules] }
        var all = modules.bar.filter { $0 != lifted.page }.map(Slot.page)
        if let aim = lifted.aim, all.count < modules.window.barRoom { all.insert(.gap, at: min(aim, all.count)) }
        return all + [.modules]
    }

    private var chosen: Slot? {
        if shell.level > 0, !shell.isPanelAlone { return .modules }
        guard case .page(let page) = shell.place else { return nil }
        return .page(page)
    }

    private func slots(length: Double) -> some View {
        let all = slots, one = (length - 10) / Double(all.count), under = slide.map { index(at: $0, one, all.count) }
        let chosen = under ?? all.firstIndex { $0 == self.chosen }
        let isFull = lifted != nil && !all.contains(.gap) && all.count > modules.window.barRoom
        let layout = isWide ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 0))
        let mark = 5 + (slide.map { min(max($0 - 5 - one / 2, 0), length - 10 - one) } ?? one * Double(chosen ?? 0))
        return ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 24, style: .continuous).fill(Theme.Panel.ink.opacity(slide == nil ? 0.13 : 0.2))
                .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(Theme.Panel.ink.opacity(0.1), lineWidth: 0.5))
                .frame(width: isWide ? Self.rail - 10 : one, height: isWide ? one - 4 : 48)
                .scaleEffect(slide == nil ? 1 : 1.08)
                .offset(x: isWide ? 5 : mark, y: isWide ? mark + 2 : 5)
                .opacity(chosen == nil || lifted != nil ? 0 : 1)
            layout {
                ForEach(Array(all.enumerated()), id: \.element) { index, slot in
                    self.slot(slot, isOn: index == chosen, isAimed: isFull && index == lifted?.aim).frame(width: isWide ? nil : one, height: isWide ? one : nil)
                }
            }
            .padding(isWide ? .vertical : .horizontal, 5)
        }
        .frame(maxHeight: .infinity)
        .animation(.spring(response: 0.36, dampingFraction: 0.82), value: all)
        .animation(slide == nil ? .spring(response: 0.36, dampingFraction: 0.82) : nil, value: chosen)
        .overlay {
            TouchArea(delay: 0.34, tap: { choose(all[index(at: along($0, all.count), one, all.count)]) },
                      hold: { phase, at in
                          let slot = all[index(at: along(at, all.count), one, all.count)]
                          if phase == .began {
                              if case .page(let page) = slot { lift(page, at, isFromBar: true) }
                          } else if lifted != nil { carry(phase, at) } else if phase == .ended { choose(slot) }
                      },
                      drag: { slid($0, one, all) })
        }
        .sensoryFeedback(.selection, trigger: under) { $1 != nil }
    }

    private var left: Double { room.minX + 14 - 6 * min(max(height / 180, 0), 1) }
    /// From the beginning of the bar, with so many places in it.
    private func along(_ at: CGPoint, _ count: Int) -> Double { isWide ? at.y - room.midY + length(count) / 2 : at.x - left }
    private func index(at x: Double, _ one: Double, _ count: Int) -> Int { min(max(Int((x - 5) / one), 0), count - 1) }

    private func slot(_ slot: Slot, isOn: Bool, isAimed: Bool) -> some View {
        VStack(spacing: 3) {
            switch slot {
            case .page(let page): icon(page.mark, page.title)
            case .modules: icon(.own(.modules), "模块")
            case .gap: RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Theme.Panel.ink.opacity(0.5), style: StrokeStyle(lineWidth: 1.5, dash: [5, 4])).padding(.vertical, 7).padding(.horizontal, 4)
            }
        }
        .foregroundStyle(Theme.Panel.text.opacity(isOn || isAimed ? 1 : 0.76))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.Panel.ink.opacity(isAimed ? 0.24 : 0), in: Capsule().inset(by: 5))
        // Icon and name move as one while the bar changes its width.
        .geometryGroup()
        .transition(.opacity)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isOn ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { choose(slot) }
        .accessibilityActions {
            if case .page(let page) = slot { Button("移出底栏") { withAnimation(Motion.edit) { modules.takeOut(page) } } }
        }
    }

    @ViewBuilder private func icon(_ mark: Mark.Kind, _ title: String) -> some View {
        Mark(mark, size: 22)
        Text(title).font(.system(size: 10, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8)
    }

    private func choose(_ slot: Slot) {
        switch slot {
        case .page(let page): shell.go(.page(page))
        case .modules:
            if shell.level > 0, shell.panel != nil, !shell.isPanelAlone { shell.closePanel() } else if shell.level > 0 { shell.close() } else {
                shell.forgetPanel()
                shell.level = 1
            }
        case .gap: break
        }
    }

    private func slid(_ drag: TouchArea.Drag, _ one: Double, _ all: [Slot]) {
        let isAlong = isWide ? abs(drag.moved.height) > abs(drag.moved.width) : abs(drag.moved.width) > abs(drag.moved.height)
        switch drag.phase {
        case .began, .moved:
            if slide == nil, pull == nil {
                if isAlong, shell.level == 0 { slide = along(drag.at, all.count) } else if !isAlong { pulled(closing(drag.moved)) }
            } else if slide != nil { slide = along(drag.at, all.count) } else { pulled(closing(drag.moved)) }
        case .ended, .cancelled:
            if let slide {
                if drag.phase == .ended { choose(all[index(at: slide, one, all.count)]) }
                withAnimation(.spring(response: 0.36, dampingFraction: 0.82)) { self.slide = nil }
            }
            letGo(closing(drag.speed))
        }
    }

    // MARK: Moving a page

    private func lift(_ page: Page, _ at: CGPoint, isFromBar: Bool) {
        var now = Lifted(page: page, isFromBar: isFromBar, start: at, at: at, aim: nil)
        // One from the bar leaves its own place open.
        if isFromBar { now.aim = aim(now) }
        lifted = now
    }

    private func carry(_ phase: TouchArea.Phase, _ at: CGPoint) {
        guard var now = lifted else { return }
        switch phase {
        case .began, .moved:
            now.at = at
            if hypot(at.x - now.start.x, at.y - now.start.y) > 8 { now.hasMoved = true }
            now.aim = aim(now)
            lifted = now
        case .ended, .cancelled:
            withAnimation(Motion.edit) {
                if phase == .ended, now.hasMoved {
                    if let aim = now.aim { modules.put(now.page, at: aim) } else if now.isFromBar {
                        modules.takeOut(now.page)
                        shell.message = "\(now.page.title)移出\(isWide ? "导航栏" : "底栏")了，在「模块」里还能找到"
                    }
                }
                lifted = nil
            }
        }
    }

    /// The place in the bar below the finger.
    private func aim(_ lifted: Lifted) -> Int? {
        let places = modules.window.barRoom, others = modules.bar.filter { $0 != lifted.page }.count, isFull = others >= places
        let count = others + (isFull ? 1 : 2), x = along(lifted.at, count)
        let end = isWide ? length(count) : room.width - 94 + 78 * min(max(height / 180, 0), 1)
        let isNear = isWide ? lifted.at.x < room.minX + Self.edge + Self.rail + 20 : lifted.at.y > room.maxY - foot - Self.bar - 34
        guard isNear, x > 0, x < end else { return nil }
        return min(max(Int((x - 5) / ((end - 10) / Double(count))), 0), isFull ? places - 1 : others)
    }

    private func ghost(_ lifted: Lifted) -> some View {
        tile(lifted.page)
            .frame(width: 78, height: 74)
            .background(Theme.surfaceHigh.opacity(0.96), in: RoundedRectangle(cornerRadius: Radius.panel, style: .continuous))
            .shadow(color: Theme.shadow.opacity(0.5), radius: 17, y: 14)
            .position(x: lifted.at.x - room.minX, y: lifted.at.y - room.minY - 20)
            .allowsHitTesting(false).accessibilityHidden(true)
    }

    // MARK: The panel

    private func panel(width: Double) -> some View {
        let tall = isWide ? tall : max(height, target(1))
        return ZStack(alignment: .top) {
            if !shell.isPanelAlone {
                list(width).frame(height: isWide ? listTall : tall)
                    .offset(x: isDeep ? -width * 0.3 + (push ?? 0) * 0.3 : 0).opacity(isDeep ? 0.4 : 1)
                    .accessibilityHidden(isDeep)
            }
            if let panel = shell.panel, !isWide || isDeep {
                options(panel, width).frame(height: tall)
                    .background { if !shell.isPanelAlone { Theme.Panel.surface.shadow(color: Theme.shadow.opacity(0.35), radius: 15, x: -7) } }
                    .offset(x: push ?? 0)
                    .transition(.move(edge: .trailing))
            }
            // Beside the bar there is only one width.
            if !isWide {
                Capsule().fill(Theme.Panel.ink.opacity(0.34)).frame(width: 36, height: 5).frame(width: 120, height: 24)
                    .overlay { TouchArea(tap: { _ in shell.level = shell.level > 1 ? 1 : 2 }, drag: pulled(by:)) }
                    .accessibilityElement().accessibilityLabel(shell.level > 1 ? "收拢" : "展开").accessibilityAddTraits(.isButton)
                    .accessibilityAction { shell.level = shell.level > 1 ? 1 : 2 }
            }
        }
        .frame(width: width)
    }

    /// The bar's own colour and grip, from which the panel is pulled at any time.
    private func head(_ title: String, goesBack: Bool) -> some View {
        HStack(spacing: 2) {
            if goesBack { headButton(.back, "返回模块") { shell.closePanel() } }
            Text(title).font(.system(size: 22, weight: .bold)).foregroundStyle(Theme.Panel.text).lineLimit(1).accessibilityAddTraits(.isHeader).allowsHitTesting(false)
            Spacer(minLength: 0)
            // The list below a module's options has none: hidden and even invisible, it was still found instead of theirs.
            if goesBack || !isDeep { headButton(.close, "收起") { shell.close() } }
        }
        .padding(.leading, goesBack ? 6 : 20).padding(.trailing, 8).padding(.top, 8)
        .frame(height: Self.header)
        .background { TouchArea(drag: pulled(by:)) }
    }

    private func headButton(_ glyph: Glyph.Kind, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Glyph(glyph, size: 22).foregroundStyle(Theme.Panel.text.opacity(0.76)).frame(width: 44, height: 44).contentShape(Rectangle()) }
            .buttonStyle(PressStyle(scale: 0.88)).accessibilityLabel(label)
    }

    private func list(_ width: Double) -> some View {
        VStack(spacing: 0) {
            head("模块", goesBack: false)
            ScrollViewReader { reader in
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        tiles
                        OptionHeading("已安装")
                        OptionBox {
                            let all = modules.all
                            ForEach(all, id: \.self) { module in
                                if module != all.first { OptionLine() }
                                row(module)
                            }
                        }
                        ModuleStore()
                    }
                    .animation(Motion.edit, value: modules.all)
                    .padding(.horizontal, 14).padding(.top, 4).padding(.bottom, 18).id("top")
                    .background(pulling(width))
                }
                .scrollIndicators(.hidden).scrollBounceBehavior(.basedOnSize)
                .onChange(of: shell.level) { old, new in if old == 2, new == 1 { withAnimation(Shell.drawerSpring) { reader.scrollTo("top", anchor: .top) } } }
            }
        }
    }

    private var tiles: some View {
        let all = pages, rows = stride(from: 0, to: all.count, by: 4).map { Array(all[$0..<min($0 + 4, all.count)]) }
        return Grid(horizontalSpacing: 8, verticalSpacing: 8) {
            ForEach(rows, id: \.self) { row in
                GridRow {
                    ForEach(row, id: \.self) { page in
                        tile(page)
                            .frame(maxWidth: .infinity).frame(height: 74)
                            .background(Theme.Panel.ink.opacity(0.07), in: RoundedRectangle(cornerRadius: Radius.panel, style: .continuous))
                            .opacity(lifted?.page == page ? 0.3 : 1)
                            .overlay { TouchArea(tap: { _ in shell.go(.page(page)) }, hold: { $0 == .began ? lift(page, $1, isFromBar: false) : carry($0, $1) }) }
                            .accessibilityElement().accessibilityLabel(page.title).accessibilityAddTraits(.isButton)
                            .accessibilityAction { shell.go(.page(page)) }
                            .accessibilityAction(named: "放到底栏") { withAnimation(Motion.edit) { modules.put(page) } }
                            .transition(.scale(scale: 0.7).combined(with: .opacity))
                    }
                    ForEach(row.count..<4, id: \.self) { _ in Color.clear.frame(height: 74) }
                }
            }
        }
    }

    private func tile(_ page: Page) -> some View {
        VStack(spacing: 8) {
            Mark(page.mark, size: 24)
            Text(page.title).font(.system(size: 12, weight: .medium)).lineLimit(1).minimumScaleFactor(0.8)
        }
        .foregroundStyle(Theme.Panel.text)
    }

    /// One with options leads to them, any other is simply switched.
    private func row(_ module: PhoneModules.Module) -> some View {
        let isOn = modules.isOn(module)
        func act() { if module.hasOptions { shell.open(.module(module)) } else { shell.set(module, on: !isOn) } }
        return HStack(spacing: 10) {
            HStack(spacing: 13) {
                Mark(module.mark, size: 22).foregroundStyle(Theme.Panel.text.opacity(isOn ? 1 : 0.5))
                VStack(alignment: .leading, spacing: 2) {
                    Text(module.title).font(.system(size: 16, weight: .medium)).foregroundStyle(Theme.Panel.text).lineLimit(1)
                    Text(module.about).font(.system(size: 12.5)).foregroundStyle(Theme.tertiaryText).lineLimit(1)
                }
                Spacer(minLength: 0)
                if module.hasOptions { Chevron() }
            }
            .frame(maxHeight: .infinity)
            .overlay {
                TouchArea(tap: { _ in act() }, hold: { phase, at in
                    if phase == .began {
                        if modules.hasPage(module) { lift(.module(module), at, isFromBar: false) }
                    } else if lifted != nil { carry(phase, at) } else if phase == .ended { act() }
                })
            }
            .accessibilityElement(children: .combine).accessibilityAddTraits(.isButton).accessibilityAction(.default, act)
            Toggle(module.title, isOn: Binding(get: { isOn }, set: { shell.set(module, on: $0) })).toggleStyle(SwitchStyle(isBare: true))
        }
        .padding(.horizontal, 14).frame(height: 62)
    }

    private func options(_ panel: Shell.Panel, _ width: Double) -> some View {
        VStack(spacing: 0) {
            head(title(panel), goesBack: !shell.isPanelAlone)
            ScrollView {
                Group {
                    switch panel {
                    case .module(let module): ModuleOptions(module: module)
                    case .install(let plugin): InstallOptions(plugin: plugin)
                    case .service(let use): ServiceOptions(use: use)
                    case .editHome: HomeOptions()
                    case .editLibraries: LibraryOptions()
                    }
                }
                .padding(.horizontal, 14).padding(.top, 4)
                .onGeometryChange(for: Double.self) { $0.size.height } action: { optionsHeight = $0 }
                .padding(.bottom, 18)
                .background(pulling(width))
            }
            .scrollIndicators(.hidden).scrollBounceBehavior(.basedOnSize)
        }
    }

    private func title(_ panel: Shell.Panel) -> String {
        switch panel {
        case .module(let module): module.title
        case .install(let plugin): plugin.manifest.name
        case .service(let use): use.title
        case .editHome: "编辑首页"
        case .editLibraries: "编辑媒体库"
        }
    }
}
