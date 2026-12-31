import SwiftUI
import AppKit
import ArohaCore
import ArohaPages
import ArohaDesign

extension ServerKind {
    var symbol: String {
        switch self {
        case .folder: "folder"
        case .smb: "externaldrive.connected.to.line.below"
        case .webdav: "network"
        default: "server.rack"
        }
    }
}

extension ServerManager {
    /// Files without a server: no ratings, no sign-in.
    func isLibrary(_ id: String) -> Bool { accounts.first { $0.id == id }?.kind.isLibrary == true }
}

// MARK: - Adding and editing

/// What is typed so far.
struct LibrarySourceDraft: Equatable {
    let kind: ServerKind
    var name = ""
    var folder: URL?
    var address = ""
    var share = ""
    var user = ""
    var password = ""

    init(_ kind: ServerKind) { self.kind = kind }

    init(_ form: LibraryEntryForm, name: String) {
        switch form {
        case .folder(let url):
            kind = .folder
            folder = url
        case .smb(let address, let share, let user, _):
            kind = .smb
            (self.address, self.share, self.user) = (address, share, user)
        case .webDAV(let address, let user, _):
            kind = .webdav
            (self.address, self.user) = (address, user)
        }
        self.name = name
    }

    /// nil while something is missing.
    var form: LibraryEntryForm? {
        func plain(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
        if kind == .folder { return folder.map(LibraryEntryForm.folder) }
        guard !plain(address).isEmpty else { return nil }
        return kind == .smb ? .smb(address: plain(address), share: plain(share), user: plain(user), password: password)
            : .webDAV(address: plain(address), user: plain(user), password: password)
    }

    var alias: String? {
        let text = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }
}

/// A folder, a share or a WebDAV address.
struct LibrarySourceForm: View {
    let isNew: Bool
    /// Throws a sentence to show.
    let submit: (LibraryEntryForm, String?) async throws -> Void

    @State private var draft: LibrarySourceDraft
    @State private var isBusy = false
    @State private var problem: String?

    init(_ draft: LibrarySourceDraft, isNew: Bool = true, submit: @escaping (LibraryEntryForm, String?) async throws -> Void) {
        self.isNew = isNew
        self.submit = submit
        _draft = State(initialValue: draft)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(spacing: 0) {
                row("显示名称") { TextField("显示名称", text: $draft.name, prompt: .example(draft.folder?.lastPathComponent ?? "可选")) }
                ArohaHairline()
                switch draft.kind {
                case .folder:
                    row("文件夹") {
                        Text(draft.folder?.path ?? "未选择")
                            .foregroundStyle(draft.folder == nil ? Theme.tertiaryText : Theme.onBackground)
                            .lineLimit(1).truncationMode(.middle)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Button("选择…", action: choose).controlSize(.small)
                    }
                case .smb:
                    row("地址") { TextField("地址", text: $draft.address, prompt: .example("nas.local")) }
                    ArohaHairline()
                    // A saved address contains it.
                    if isNew {
                        row("共享文件夹") { TextField("共享文件夹", text: $draft.share, prompt: .example("media")) }
                        ArohaHairline()
                    }
                    account
                default:
                    row("地址") { TextField("地址", text: $draft.address, prompt: .example("https://nas.example.com/dav")) }
                    ArohaHairline()
                    account
                }
            }
            .font(.system(size: FontSize.text))
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: Radius.small, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Radius.small, style: .continuous).strokeBorder(Theme.outline))

            if let problem {
                Label(problem, systemImage: "exclamationmark.triangle.fill")
                    .font(.callout).foregroundStyle(Theme.error)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack {
                Spacer()
                Button(action: send) {
                    if isBusy { ProgressView().controlSize(.small).tint(Theme.onAccent).frame(width: 40) } else { Text(isNew ? "添加" : "保存").frame(width: 40) }
                }
                .buttonStyle(SettingsAccentButtonStyle())
                .keyboardShortcut(.defaultAction)
                .opacity(draft.form == nil || isBusy ? 0.45 : 1)
                .disabled(draft.form == nil || isBusy)
            }
        }
    }

    @ViewBuilder private var account: some View {
        row("用户名") { TextField("用户名", text: $draft.user, prompt: .example("可选")) }
        ArohaHairline()
        row("密码") { SecureField("密码", text: $draft.password, prompt: .example(isNew ? "可选" : "不改就留空")) }
    }

    private func row<Field: View>(_ title: String, @ViewBuilder _ field: () -> Field) -> some View {
        HStack {
            Text(title).frame(width: 82, alignment: .leading).foregroundStyle(Theme.secondaryText)
            field().textFieldStyle(.plain).autocorrectionDisabled()
        }
        .padding(.horizontal, 12).frame(height: 38)
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.prompt = "选择"
        panel.directoryURL = draft.folder
        if panel.runModal() == .OK, let url = panel.url { draft.folder = url }
    }

    private func send() {
        guard let form = draft.form, !isBusy else { return }
        isBusy = true
        problem = nil
        Task {
            defer { isBusy = false }
            do { try await submit(form, draft.alias) } catch { problem = error.localizedDescription }
        }
    }
}

/// Everything films can come from: a media server, or files of one's own.
struct AddSourceForm: View {
    /// nil: a media server.
    @State var kind: ServerKind?
    let onDone: () -> Void

    private static let kinds: [(ServerKind?, String)] = [(nil, "媒体服务器"), (.folder, "本地文件夹"), (.smb, "SMB"), (.webdav, "WebDAV")]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ArohaSegmentedPicker(options: Self.kinds, selection: $kind, fullWidth: true)
            if let kind {
                LibrarySourceForm(LibrarySourceDraft(kind)) { form, name in
                    try await LibraryCenter.shared.add(form, name: name)
                    onDone()
                }
                .id(kind)
            } else {
                SignInForm { _ in onDone() }
            }
        }
    }
}

struct LibraryEditSheet: View {
    let account: ServerAccount
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("编辑\(account.kind.displayName)").font(.title3.weight(.semibold)).foregroundStyle(Theme.onBackground)
                Spacer()
                Button { dismiss() } label: { Image(systemName: "xmark.circle.fill").font(.title2).foregroundStyle(Theme.tertiaryText) }
                    .buttonStyle(.plain)
                    .keyboardShortcut(.cancelAction)
            }
            LibrarySourceForm(draft, isNew: false) { form, name in
                try await LibraryCenter.shared.update(account.id, form, name: name)
                AppState.shared.refresh()
                dismiss()
            }
        }
        .padding(22)
        .frame(width: 460)
        .background(Theme.background)
    }

    private var draft: LibrarySourceDraft {
        let name = account.displayName ?? ""
        return LibraryCenter.shared.form(account.id).map { LibrarySourceDraft($0, name: name) } ?? LibrarySourceDraft(account.kind)
    }
}

// MARK: - A film's file

enum LibraryFileText {
    /// `path` is below the source. The folder of a share or an address is given without where that is.
    static func rows(_ path: String, size: Int64, in account: ServerAccount) -> [(String, String)] {
        let inner = (path as NSString).deletingLastPathComponent
        let folder = account.kind == .folder ? ((account.url as NSString).appendingPathComponent(inner) as NSString).abbreviatingWithTildeInPath
            : inner.isEmpty ? account.url.removingPercentEncoding ?? account.url : inner
        return [("文件名", (path as NSString).lastPathComponent), ("所在文件夹", folder), ("大小", Format.bytes(size))]
    }
}

// MARK: - The row in the settings

extension LibraryState {
    var works: Int { shows + films }

    /// What it is doing, in a few words. nil: nothing.
    var activity: String? {
        switch work {
        case .idle: nil
        case .scanning(let files): files > 0 ? "正在扫描 · \(files) 个文件" : "正在扫描"
        case .matching(let done, let total): "正在识别 · \(done) / \(total)"
        }
    }
}

struct LibrarySourceRow<Order: View>: View {
    let account: ServerAccount
    let state: LibraryState
    let edit: () -> Void
    let remove: () -> Void
    /// Starts a scan, or stops the one that runs.
    let scan: () -> Void
    /// true: what is unmatched, false: everything.
    let match: (Bool) -> Void
    @ViewBuilder let order: Order

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Button(action: edit) {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(account.effectiveName)
                                .font(.system(size: FontSize.row, weight: .semibold))
                                .foregroundStyle(Theme.onBackground)
                                .lineLimit(1)
                            Text(account.kind.displayName)
                                .font(.system(size: FontSize.tag, weight: .medium))
                                .foregroundStyle(Theme.secondaryText)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1.5)
                                .background(Theme.surfaceHigh, in: RoundedRectangle(cornerRadius: Radius.tag, style: .continuous))
                        }
                        Text(account.url)
                            .font(.system(size: FontSize.footnote))
                            .foregroundStyle(Theme.tertiaryText)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                status
            }

            order

            let isWorking = state.activity != nil
            Button(action: scan) {
                Image(systemName: isWorking ? "stop.fill" : "arrow.clockwise")
                    .font(.system(size: FontSize.footnote, weight: .medium))
                    .foregroundStyle(Theme.tertiaryText)
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(isWorking ? "停止扫描" : "重新扫描")

            Button("编辑", action: edit).controlSize(.small)
            SettingsTrashButton(help: "移除", action: remove)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
    }

    private var status: some View {
        HStack(spacing: 10) {
            if let activity = state.activity {
                HStack(spacing: 5) {
                    ProgressView().controlSize(.mini)
                    Text(activity).monospacedDigit()
                }
            } else if state.isOffline {
                Text("暂时连不上")
            } else if let problem = state.problem {
                Text(problem).foregroundStyle(Theme.error).lineLimit(1)
            } else if state.scanned == nil {
                Text("还没有扫描")
            }
            if state.works > 0 { link("\(state.works) 部作品") { match(false) } }
            if state.unmatched > 0 { link("未识别 \(state.unmatched)", isAccent: true) { match(true) } }
        }
        .font(.system(size: FontSize.footnote, weight: .medium))
        .foregroundStyle(Theme.tertiaryText)
        .frame(minHeight: 16)
    }

    private func link(_ title: String, isAccent: Bool = false, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 3) {
                Text(title).monospacedDigit()
                Image(systemName: "chevron.right").font(.system(size: FontSize.micro, weight: .bold))
            }
            .foregroundStyle(isAccent ? Theme.accent : Theme.secondaryText)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
