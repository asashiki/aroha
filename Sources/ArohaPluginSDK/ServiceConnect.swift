#if os(macOS)
import SwiftUI
import ArohaCore
import ArohaDesign

/// Puts the connect window over the page while the service asks for an address.
struct ServiceConnect: View {
    @Bindable var service: AniRssService

    var body: some View {
        Color.clear
            .sheet(item: $service.prompt) { ServiceConnectSheet(service: service, prompt: $0) }
            // Left open, it would come up again with the page, long after anyone asked for it.
            .onDisappear { service.prompt = nil }
    }
}

/// Asks which ani-rss to use. The key goes to `AniRssService` and nowhere else.
struct ServiceConnectSheet: View {
    let service: AniRssService
    @State private var address: String
    @State private var key = ""
    @State private var problem: String?
    @State private var attempt: Task<Void, Never>?
    @FocusState private var focus: Field?
    private enum Field { case address, key }

    init(service: AniRssService, prompt: AniRssService.ConnectPrompt) {
        self.service = service
        _address = State(initialValue: prompt.address)
        _problem = State(initialValue: prompt.message)
    }

    private var isReady: Bool {
        attempt == nil && ![address, key].contains { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("连接你的 ani-rss").font(.title3.weight(.semibold)).foregroundStyle(Theme.onBackground)
            field("地址") {
                // Verbatim: an address in a localized string becomes a blue link.
                TextField("地址", text: $address, prompt: Text(verbatim: "http://192.168.1.2:7789")).focused($focus, equals: .address)
            }
            field("密钥") {
                SecureField("在 ani-rss 的设置里复制 API Key", text: $key).focused($focus, equals: .key)
            }
            if let problem {
                Text(problem)
                    .font(.system(size: FontSize.body))
                    .foregroundStyle(Theme.error)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 8) {
                if attempt != nil { ProgressView().controlSize(.small) }
                Spacer()
                Button("取消") { service.prompt = nil }.keyboardShortcut(.cancelAction)
                Button("连接", action: connect).keyboardShortcut(.defaultAction).disabled(!isReady)
            }
        }
        .textFieldStyle(.roundedBorder)
        .padding(20)
        .frame(width: 400)
        .background(Theme.background)
        .tint(Theme.accent)
        .onAppear { focus = address.isEmpty ? .address : .key }
        .onDisappear { attempt?.cancel() }
    }

    private func field<Input: View>(_ title: String, @ViewBuilder _ input: () -> Input) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.system(size: FontSize.control, weight: .medium)).foregroundStyle(Theme.secondaryText)
            input().accessibilityLabel(title)
        }
    }

    /// One try per click: an ani-rss that is asked too often with a wrong key locks its owner out as well.
    private func connect() {
        guard isReady else { return }
        problem = nil
        attempt = Task {
            do {
                try await service.connect(address: address.trimmingCharacters(in: .whitespacesAndNewlines),
                                          key: key.trimmingCharacters(in: .whitespacesAndNewlines))
                if !Task.isCancelled { service.prompt = nil }
            } catch {
                if !Task.isCancelled { problem = error.localizedDescription }
            }
            attempt = nil
        }
    }
}
#endif
