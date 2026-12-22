import SwiftUI
import UniformTypeIdentifiers

@main
struct PocketChatApp: App {
    @StateObject private var store = ChatStore()
    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(store)
                .preferredColorScheme(.dark)
                .tint(Color.purple)
        }
    }
}

struct RootView: View {
    var body: some View {
        TabView {
            ChatsView().tabItem { Label("Chats", systemImage: "bubble.left.and.bubble.right") }
            ModelsView().tabItem { Label("Models", systemImage: "square.stack.3d.down.right") }
            SettingsView().tabItem { Label("Settings", systemImage: "gearshape") }
        }
    }
}

struct ChatsView: View {
    @EnvironmentObject var store: ChatStore
    @State private var path: [String] = []
    var body: some View {
        NavigationStack(path: $path) {
            List {
                ForEach(store.chats) { chat in
                    NavigationLink(value: chat.id) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(chat.title).lineLimit(1)
                            Text(chat.messages.last?.content ?? "")
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .font(.footnote)
                        }
                    }
                }
                .onDelete { indexes in
                    for i in indexes { store.deleteChat(store.chats[i].id) }
                }
            }
            .navigationTitle("Chats")
            .navigationDestination(for: String.self) { id in ChatView(chatID: id) }
            .toolbar {
                Button {
                    path.append(store.newChat())
                } label: { Image(systemName: "square.and.pencil") }
            }
        }
    }
}

struct ChatView: View {
    @EnvironmentObject var store: ChatStore
    let chatID: String
    @State private var draft = ""

    private var chat: Chat? { store.chat(byID: chatID) }

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        if let chat {
                            ForEach(chat.messages) { m in Bubble(m: m) }
                        }
                        if store.streaming || store.loadingModel {
                            Bubble(m: ChatMessage(id: "stream", role: "assistant",
                                                  content: store.loadingModel ? "Loading the model…" :
                                                    (store.streamingText.isEmpty ? "…" : store.streamingText)))
                                .id("stream-bubble")
                        }
                        Color.clear.frame(height: 1).id("bottom-anchor")
                    }
                    .padding(.horizontal)
                    .padding(.vertical, 8)
                }
                .onChange(of: store.streamingText) { _ in
                    proxy.scrollTo("stream-bubble", anchor: .bottom)
                }
                .onChange(of: chat?.messages.count ?? 0) { _ in
                    proxy.scrollTo("bottom-anchor", anchor: .bottom)
                }
            }
            HStack(alignment: .bottom, spacing: 8) {
                TextField("Message", text: $draft, axis: .vertical)
                    .lineLimit(1...5)
                    .padding(10)
                    .background(Color(.secondarySystemBackground))
                    .cornerRadius(18)
                if store.streaming {
                    Button { store.stopGenerating() } label: {
                        Image(systemName: "stop.circle.fill").font(.title2)
                    }
                } else {
                    Button {
                        let t = draft
                        draft = ""
                        store.send(text: t, chatID: chatID)
                    } label: {
                        Image(systemName: "arrow.up.circle.fill").font(.title2)
                    }
                    .disabled(draft.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .padding(8)
        }
        .navigationTitle(chat?.title ?? "Chat")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct Bubble: View {
    let m: ChatMessage
    var body: some View {
        HStack {
            if m.role == "user" { Spacer(minLength: 40) }
            Text(m.content)
                .padding(12)
                .background(m.role == "user" ? Color.purple.opacity(0.35) : Color(.secondarySystemBackground))
                .cornerRadius(16)
            if m.role != "user" { Spacer(minLength: 40) }
        }
    }
}

struct ModelsView: View {
    @EnvironmentObject var store: ChatStore
    @StateObject private var dl = ModelDownloader()
    @State private var activeFile = ""
    @State private var busy = false

    var body: some View {
        NavigationStack {
            List {
                ForEach(MODEL_CATALOG) { entry in row(entry) }
                Section {
                    Text("Models download once from Hugging Face, then live on this phone and work offline. Smaller is faster and lighter on battery.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Models")
            .onAppear { activeFile = store.settings.loadedModelFile }
            .onChange(of: store.settings.loadedModelFile) { activeFile = $0 }
        }
    }

    @ViewBuilder
    private func row(_ e: ModelEntry) -> some View {
        let path = store.documentsURL.appendingPathComponent(e.file).path
        let downloaded = FileManager.default.fileExists(atPath: path)
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text(e.label).font(.headline)
                Text(e.note).font(.footnote).foregroundStyle(.secondary)
                Text(String(format: "%.1f GB", e.sizeGB)).font(.caption).foregroundStyle(.secondary)
                if let p = dl.progress[e.id] { ProgressView(value: p) }
                if let msg = dl.finished[e.id], msg.hasPrefix("error") {
                    Text(msg).font(.caption).foregroundStyle(.red)
                }
            }
            Spacer()
            if let p = dl.progress[e.id] {
                Text("\(Int(p * 100))%").font(.caption.monospacedDigit())
            } else if activeFile == e.file {
                if busy || store.loadingModel {
                    ProgressView()
                } else {
                    Text("Loaded ✓").font(.callout).foregroundStyle(.green)
                }
            } else if downloaded {
                Button("Load") { load(e, at: path) }
                    .buttonStyle(.bordered)
            } else {
                Button("Download") {
                    dl.start(e, to: store.documentsURL.appendingPathComponent(e.file))
                }
                .buttonStyle(.borderedProminent)
            }
        }
    }

    private func load(_ e: ModelEntry, at path: String) {
        busy = true
        let svc = store.llama
        Task.detached {
            do {
                try svc.load(path: path)
                await MainActor.run {
                    store.settings.loadedModelFile = e.file
                    store.saveSettings()
                    busy = false
                }
            } catch {
                await MainActor.run { busy = false }
            }
        }
    }
}

struct SettingsView: View {
    @EnvironmentObject var store: ChatStore
    var body: some View {
        NavigationStack {
            Form {
                Section("Chat engine") {
                    Picker("Connection", selection: $store.settings.mode) {
                        ForEach(ChatMode.allCases) { m in Text(m.label).tag(m) }
                    }
                    HStack {
                        Text("Temperature")
                        Slider(value: $store.settings.temperature, in: 0...2, step: 0.1)
                        Text(String(format: "%.1f", store.settings.temperature))
                            .font(.caption.monospacedDigit())
                    }
                    TextField("System prompt (empty = model's raw behaviour)",
                              text: $store.settings.systemPrompt, axis: .vertical)
                        .lineLimit(2...6)
                }
                Section("iCloud backup") {
                    FolderPicker { url in store.linkICloudFolder(url) }
                        .frame(height: 44)
                    if store.iCloudLinked {
                        Label("Linked. Chats save to that iCloud Drive folder and sync to your other iPhone.", systemImage: "checkmark.icloud")
                            .font(.footnote)
                    } else {
                        Label("Pick a folder in your iCloud Drive (create one called Pocket Chat first).", systemImage: "icloud")
                            .font(.footnote)
                    }
                    if !store.syncNote.isEmpty {
                        Text(store.syncNote).font(.footnote).foregroundStyle(.secondary)
                    }
                }
                Section("Online fallback") {
                    TextField("API base URL", text: $store.settings.onlineBase)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                    TextField("Model name", text: $store.settings.onlineModel)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                    SecureField("API key", text: $store.settings.onlineKey)
                }
                Section {
                    Button("Save settings") { store.saveSettings() }
                }
                Section("About") {
                    Text("Chats live on this phone and in your iCloud Drive folder. Nothing leaves the device except messages to the online endpoint you configure.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Settings")
            .onChange(of: store.settings) { _ in store.saveSettings() }
        }
    }
}

struct FolderPicker: UIViewControllerRepresentable {
    var onPick: (URL) -> Void

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let p = UIDocumentPickerViewController(forOpeningContentTypes: [.folder], asCopy: false)
        p.delegate = context.coordinator
        return p
    }
    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(onPick: onPick) }

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let onPick: (URL) -> Void
        init(onPick: @escaping (URL) -> Void) { self.onPick = onPick }
        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            if let u = urls.first { onPick(u) }
        }
    }
}
