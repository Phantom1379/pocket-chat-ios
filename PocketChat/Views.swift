import SwiftUI
import UniformTypeIdentifiers
import UIKit
import PhotosUI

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
            CharactersView().tabItem { Label("Characters", systemImage: "person.crop.circle") }
            ImagesView().tabItem { Label("Draw", systemImage: "paintbrush.pointed") }
            ModelsView().tabItem { Label("Models", systemImage: "square.stack.3d.down.right") }
            SettingsView().tabItem { Label("Settings", systemImage: "gearshape") }
        }
    }
}

// Character badge: their photo when they have one, the emoji otherwise.
struct PersonaBadge: View {
    var persona: Persona?
    var size: CGFloat = 36

    var body: some View {
        if let p = persona, let file = p.avatar,
           let ui = UIImage(contentsOfFile: ChatStore.resolveImageDir().appendingPathComponent(file).path) {
            Image(uiImage: ui)
                .resizable()
                .scaledToFill()
                .frame(width: size, height: size)
                .clipShape(Circle())
        } else {
            let emoji = persona?.emoji ?? ""
            Text(emoji.isEmpty ? "🙂" : emoji)
                .font(.system(size: size * 0.6))
                .frame(width: size, height: size)
        }
    }
}

struct ChatsView: View {
    @EnvironmentObject var store: ChatStore
    @Environment(\.horizontalSizeClass) private var hSize
    @State private var path: [String] = []
    @State private var selectedID: String?

    var body: some View {
        if hSize == .regular {
            splitChats
        } else {
            stackedChats
        }
    }

    // Compact width (portrait iPhone, Duo outer display): one column, push navigation.
    private var stackedChats: some View {
        NavigationStack(path: $path) {
            List {
                ForEach(store.chats) { chat in
                    NavigationLink(value: chat.id) { chatRow(chat) }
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
                } label: { Label("New chat", systemImage: "square.and.pencil") }
            }
        }
    }

    // Regular width (Duo inner display): the chat list sits beside the open chat.
    private var splitChats: some View {
        NavigationSplitView {
            List(selection: $selectedID) {
                ForEach(store.chats) { chat in
                    chatRow(chat).tag(chat.id)
                }
                .onDelete { indexes in
                    for i in indexes { store.deleteChat(store.chats[i].id) }
                    if let id = selectedID, store.chat(byID: id) == nil { selectedID = store.chats.first?.id }
                }
            }
            .navigationTitle("Chats")
            .toolbar {
                Button {
                    selectedID = store.newChat()
                } label: { Label("New chat", systemImage: "square.and.pencil") }
            }
        } detail: {
            if let id = selectedID, store.chat(byID: id) != nil {
                ChatView(chatID: id)
            } else {
                ContentUnavailableView("No chat selected",
                                       systemImage: "bubble.left.and.bubble.right",
                                       description: Text("Pick a chat from the list, or start a new one."))
            }
        }
        .onAppear {
            if selectedID == nil { selectedID = store.chats.first?.id }
        }
    }

    private func chatRow(_ chat: Chat) -> some View {
        HStack(spacing: 10) {
            PersonaBadge(persona: store.persona(byID: chat.characterID))
            VStack(alignment: .leading, spacing: 3) {
                Text(chat.title).lineLimit(1)
                Text(chat.messages.last?.content ?? "")
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .font(.footnote)
            }
        }
    }
}

struct ChatView: View {
    @EnvironmentObject var store: ChatStore
    let chatID: String
    @State private var draft = ""

    private var chat: Chat? { store.chat(byID: chatID) }
    private var persona: Persona? {
        guard let chat else { return nil }
        return store.persona(byID: chat.characterID)
    }
    private var assistantAvatar: UIImage? {
        guard let file = persona?.avatar else { return nil }
        return UIImage(contentsOfFile: ChatStore.resolveImageDir().appendingPathComponent(file).path)
    }

    var body: some View {
        GeometryReader { geo in
            VStack(spacing: 0) {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 10) {
                            if let chat {
                                ForEach(chat.messages) { m in
                                    Bubble(m: m,
                                           maxWidth: min(geo.size.width * 0.84, 520),
                                           avatar: m.role == "user" ? nil : assistantAvatar)
                                }
                            }
                            if store.imageChatID == chatID && store.drawingImage {
                                Bubble(m: ChatMessage(id: "drawing", role: "assistant",
                                                      content: store.imageProgressText.isEmpty ? "Drawing\u{2026}" : store.imageProgressText),
                                       maxWidth: min(geo.size.width * 0.84, 520),
                                       avatar: assistantAvatar)
                                    .id("stream-bubble")
                            }
                            if store.streamingChatID == chatID && (store.streaming || store.loadingModel) {
                                Bubble(m: ChatMessage(id: "stream", role: "assistant",
                                                      content: store.loadingModel ? "Loading the model\u{2026}" :
                                                        (store.streamingText.isEmpty ? "\u{2026}" : store.streamingText)),
                                       maxWidth: min(geo.size.width * 0.84, 520),
                                       avatar: assistantAvatar)
                                    .id("stream-bubble")
                            }
                            Color.clear.frame(height: 1).id("bottom-anchor")
                        }
                        .padding(.horizontal)
                        .padding(.vertical, 8)
                    }
                    .defaultScrollAnchor(.bottom)
                    .scrollDismissesKeyboard(.interactively)
                    .onChange(of: store.streamingText) { _ in
                        proxy.scrollTo("stream-bubble", anchor: .bottom)
                    }
                    .onChange(of: store.imageProgressText) { _ in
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
                    if store.streaming && store.streamingChatID == chatID {
                        Button { store.stopGenerating() } label: {
                            Image(systemName: "stop.circle.fill").font(.title2)
                        }
                    } else {
                        Button {
                            store.sendImage(chatID: chatID)
                        } label: {
                            Image(systemName: "wand.and.stars").font(.title3)
                        }
                        .disabled(store.drawingImage || store.streaming)
                        .accessibilityLabel("Draw a scene image")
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
            .background {
                store.settings.backgroundPreset.gradient.ignoresSafeArea()
            }
        }
        .navigationTitle(chat?.title ?? "Chat")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") {
                    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                }
            }
        }
    }
}

struct Bubble: View {
    let m: ChatMessage
    var maxWidth: CGFloat
    var avatar: UIImage? = nil
    var body: some View {
        HStack(alignment: .bottom, spacing: 8) {
            if m.role == "user" { Spacer(minLength: 12) }
            if m.role != "user", let avatar {
                Image(uiImage: avatar)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 30, height: 30)
                    .clipShape(Circle())
            }
            VStack(alignment: .leading, spacing: 6) {
                if let name = m.image,
                   let ui = UIImage(contentsOfFile: ChatStore.resolveImageDir().appendingPathComponent(name).path) {
                    Image(uiImage: ui)
                        .resizable()
                        .scaledToFit()
                        .frame(maxWidth: maxWidth)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                }
                if !m.content.isEmpty {
                    Text(m.content)
                        .font(m.image != nil ? .caption : .body)
                }
            }
            .padding(12)
            .background(m.role == "user" ? Color.purple.opacity(0.45) : Color(.secondarySystemBackground))
            .cornerRadius(16)
            .frame(maxWidth: maxWidth, alignment: m.role == "user" ? .trailing : .leading)
            .textSelection(.enabled)
            if m.role != "user" { Spacer(minLength: 12) }
        }
    }
}

enum CharacterSheet: Identifiable {
    case new
    case edit(Persona)
    var id: String {
        switch self {
        case .new: return "new"
        case .edit(let p): return p.id
        }
    }
}

struct CharactersView: View {
    @EnvironmentObject var store: ChatStore
    @State private var sheet: CharacterSheet?
    @State private var path: [String] = []

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if store.personas.isEmpty {
                    ContentUnavailableView("No characters yet",
                                           systemImage: "person.crop.circle.badge.plus",
                                           description: Text("Create one, give it a personality, and every chat with them stays in character."))
                } else {
                    List {
                        ForEach(store.personas) { p in
                            Button {
                                path.append(store.newChat(for: p))
                            } label: {
                                HStack(spacing: 12) {
                                    PersonaBadge(persona: p, size: 40)
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(p.name).font(.headline).foregroundStyle(.primary)
                                        if !p.personality.isEmpty {
                                            Text(p.personality).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                                        }
                                    }
                                }
                            }
                            .swipeActions(edge: .trailing) {
                                Button {
                                    sheet = .edit(p)
                                } label: { Label("Edit", systemImage: "pencil") }
                                .tint(.orange)
                            }
                        }
                        .onDelete { store.deletePersona(at: $0) }
                    }
                }
            }
            .navigationTitle("Characters")
            .navigationDestination(for: String.self) { id in ChatView(chatID: id) }
            .toolbar {
                Button { sheet = .new } label: { Label("New character", systemImage: "plus") }
            }
            .sheet(item: $sheet) { s in
                switch s {
                case .new: CharacterEditor(character: nil)
                case .edit(let p): CharacterEditor(character: p)
                }
            }
        }
    }
}

struct CharacterEditor: View {
    @EnvironmentObject var store: ChatStore
    @Environment(\.dismiss) private var dismiss
    let original: Persona?
    @State private var name: String
    @State private var emoji: String
    @State private var about: String
    @State private var personality: String
    @State private var greeting: String
    @State private var avatarItem: PhotosPickerItem?
    @State private var newAvatar: UIImage?
    @State private var removeAvatar = false

    init(character: Persona?) {
        self.original = character
        _name = State(initialValue: character?.name ?? "")
        let startEmoji = character?.emoji ?? ""
        _emoji = State(initialValue: startEmoji.isEmpty ? "🙂" : startEmoji)
        _about = State(initialValue: character?.about ?? "")
        _personality = State(initialValue: character?.personality ?? "")
        _greeting = State(initialValue: character?.greeting ?? "")
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Character") {
                    HStack(spacing: 14) {
                        avatarPreview
                        VStack(alignment: .leading, spacing: 6) {
                            PhotosPicker(selection: $avatarItem, matching: .images) {
                                Label("Choose photo", systemImage: "photo.on.rectangle")
                            }
                            if newAvatar != nil || original?.avatar != nil {
                                Button("Remove photo", role: .destructive) {
                                    newAvatar = nil
                                    removeAvatar = true
                                }
                                .font(.footnote)
                            }
                        }
                        Spacer()
                    }
                    TextField("Name", text: $name)
                    TextField("Emoji", text: $emoji)
                }
                Section("Who they are") {
                    TextEditor(text: $about).frame(minHeight: 70)
                }
                Section("Personality") {
                    TextEditor(text: $personality).frame(minHeight: 70)
                }
                Section("Greeting (their first message)") {
                    TextEditor(text: $greeting).frame(minHeight: 70)
                }
            }
            .onChange(of: avatarItem) { item in
                guard let item else { return }
                Task {
                    if let data = try? await item.loadTransferable(type: Data.self),
                       let img = UIImage(data: data) {
                        await MainActor.run { newAvatar = img; removeAvatar = false }
                    }
                }
            }
            .navigationTitle(original == nil ? "New character" : "Edit character")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") {
                        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var avatarPreview: some View {
        if let img = newAvatar ?? loadedAvatar {
            Image(uiImage: img)
                .resizable()
                .scaledToFill()
                .frame(width: 64, height: 64)
                .clipShape(Circle())
        } else {
            ZStack {
                Circle().fill(Color.purple.opacity(0.35))
                Text(emoji.isEmpty ? "🙂" : emoji).font(.system(size: 30))
            }
            .frame(width: 64, height: 64)
        }
    }

    private var loadedAvatar: UIImage? {
        guard let file = original?.avatar else { return nil }
        return UIImage(contentsOfFile: ChatStore.resolveImageDir().appendingPathComponent(file).path)
    }

    private func save() {
        var p = original ?? Persona(name: "")
        p.name = name.trimmingCharacters(in: .whitespaces)
        let e = emoji.trimmingCharacters(in: .whitespaces)
        p.emoji = e.isEmpty ? "🙂" : String(e.prefix(4))
        p.about = about
        p.personality = personality
        p.greeting = greeting
        if removeAvatar {
            if let old = p.avatar {
                try? FileManager.default.removeItem(at: ChatStore.resolveImageDir().appendingPathComponent(old))
            }
            p.avatar = nil
        }
        if let img = newAvatar {
            let dir = ChatStore.resolveImageDir()
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let file = "avatar-\(p.id).jpg"
            if let data = img.downscaled(maxSide: 512).jpegData(compressionQuality: 0.85) {
                try? data.write(to: dir.appendingPathComponent(file), options: .atomic)
                p.avatar = file
            }
        }
        store.upsertPersona(p)
        dismiss()
    }
}

struct ModelsView: View {
    @EnvironmentObject var store: ChatStore
    @StateObject private var dl = ModelDownloader()
    @StateObject private var imageDL = ImageModelDownloader()
    @State private var activeFile = ""
    @State private var busy = false
    @State private var imageBusy = false

    var body: some View {
        NavigationStack {
            List {
                ForEach(MODEL_CATALOG) { entry in row(entry) }
                Section {
                    Text("Models download once from Hugging Face. With an iCloud folder linked they are kept there, so iOS can free phone space and re-download on demand. Smaller is faster and lighter on battery.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Section("Image model") {
                    ForEach(IMAGE_MODEL_CATALOG) { entry in imageRow(entry) }
                    Text("This is the on-device drawing engine. When it is not loaded, the wand button in a chat uses the free online engine instead.")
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
        let iCloudURL = store.modelURL(e.file)
        let docsURL = store.documentsURL.appendingPathComponent(e.file)
        let fm = FileManager.default
        let inICloud = fm.fileExists(atPath: iCloudURL.path)
        let available = inICloud || fm.fileExists(atPath: docsURL.path)
        let path = inICloud ? iCloudURL.path : docsURL.path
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
            } else if available {
                Button("Load") { load(e, at: path) }
                    .buttonStyle(.bordered)
            } else {
                Button("Download") {
                    dl.start(e, to: iCloudURL)
                }
                .buttonStyle(.borderedProminent)
            }
        }
    }

    @ViewBuilder
    private func imageRow(_ e: ImageModelEntry) -> some View {
        let folder = store.imageModelFolder()
        let fm = FileManager.default
        // "Load" only when the download is actually complete (tokenizer files included);
        // otherwise show Download, which resumes and keeps what is already there.
        let downloaded = fm.fileExists(atPath: folder.appendingPathComponent("TextEncoder.mlmodelc").path)
            && fm.fileExists(atPath: folder.appendingPathComponent("merges.txt").path)
            && fm.fileExists(atPath: folder.appendingPathComponent("vocab.json").path)
            && (fm.fileExists(atPath: folder.appendingPathComponent("Unet.mlmodelc").path)
                || fm.fileExists(atPath: folder.appendingPathComponent("UnetChunk1.mlmodelc").path))
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text(e.label).font(.headline)
                Text(e.note).font(.footnote).foregroundStyle(.secondary)
                Text(String(format: "%.1f GB", e.sizeGB)).font(.caption).foregroundStyle(.secondary)
                if let p = imageDL.progress { ProgressView(value: p) }
                if let err = imageDL.error {
                    Text(err).font(.caption).foregroundStyle(.red)
                }
            }
            Spacer()
            if imageDL.progress != nil {
                Text("\(Int((imageDL.progress ?? 0) * 100))%").font(.caption.monospacedDigit())
            } else if store.imageGen.loadedFolder == folder.path && !imageBusy {
                Text("Loaded ✓").font(.callout).foregroundStyle(.green)
            } else if imageBusy {
                ProgressView()
            } else if downloaded {
                Button("Load") {
                    imageBusy = true
                    let svc = store.imageGen
                    let f = folder
                    Task.detached {
                        do {
                            try svc.load(folder: f)
                            await MainActor.run { imageBusy = false }
                        } catch {
                            await MainActor.run {
                                imageBusy = false
                                imageDL.error = "Load failed: \(error.localizedDescription)"
                            }
                        }
                    }
                }
                .buttonStyle(.bordered)
            } else {
                Button("Download") {
                    imageDL.start(entry: e, to: folder)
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
    @State private var showingFolderPicker = false

    private var backgroundBinding: Binding<BackgroundPreset> {
        Binding(
            get: { store.settings.backgroundPreset },
            set: { store.settings.backgroundPreset = $0 }
        )
    }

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
                Section("Appearance") {
                    Picker("Chat background", selection: backgroundBinding) {
                        ForEach(BackgroundPreset.allCases) { p in Text(p.label).tag(p) }
                    }
                }
                Section("iCloud backup") {
                    Button(store.iCloudLinked ? "Change backup folder" : "Choose backup folder") {
                        showingFolderPicker = true
                    }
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
                Section("Image generation") {
                    Picker("Engine", selection: $store.settings.imageMode) {
                        Text("Auto (on-device first)").tag(ChatMode.auto)
                        Text("On-device only").tag(ChatMode.offline)
                        Text("Online only").tag(ChatMode.online)
                    }
                    TextField("Images API base (empty = free built-in engine)",
                              text: $store.settings.imageBase)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                    TextField("Images model name", text: $store.settings.imageModel)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                    SecureField("Images API key", text: $store.settings.imageKey)
                    Text("The free built-in engine needs no account. A custom base calls any OpenAI-style images endpoint. Tap the wand in a chat and the character draws the current scene.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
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
                    Text("Chats live on this phone and in your iCloud Drive folder. Nothing leaves the device except messages to the online endpoints you configure.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Text("Build \(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?")")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Settings")
            .onChange(of: store.settings) { _ in store.saveSettings() }
            .sheet(isPresented: $showingFolderPicker) {
                FolderPicker { url in
                    store.syncNote = "Picked folder: \(url.lastPathComponent)"
                    store.linkICloudFolder(url)
                } onCancel: {
                    store.syncNote = "Folder pick cancelled"
                }
            }
        }
    }
}

// UIKit folder picker: SwiftUI's fileImporter on iOS 27.1 lights up Open but never
// hands the picked folder back to the app (no dismissal, no callback). This wraps
// UIDocumentPickerViewController directly and implements BOTH delegate callbacks
// (singular and plural) so the commit always lands, and reports cancellation too.
struct FolderPicker: UIViewControllerRepresentable {
    var onPick: (URL) -> Void
    var onCancel: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onPick: onPick, onCancel: onCancel)
    }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.folder], asCopy: false)
        picker.allowsMultipleSelection = false
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {}

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let onPick: (URL) -> Void
        let onCancel: () -> Void

        init(onPick: @escaping (URL) -> Void, onCancel: @escaping () -> Void) {
            self.onPick = onPick
            self.onCancel = onCancel
        }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            if let u = urls.first { onPick(u) }
        }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentAt url: URL) {
            onPick(url)
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            onCancel()
        }
    }
}

// MARK: Draw tab: standalone image generation with a prompt refiner.
// Uses the same engines as the chat wand: the on-device Core ML pipeline when loaded,
// otherwise the free online engine (or a custom OpenAI-style endpoint).
struct ImagesView: View {
    @EnvironmentObject var store: ChatStore
    @State private var prompt = ""
    @State private var busy = false
    @State private var refining = false
    @State private var status = ""
    @State private var error: String?
    @State private var shots: [UIImage] = []

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let err = error {
                        Text(err).font(.footnote).foregroundStyle(.red)
                    }
                    if let first = shots.first {
                        Image(uiImage: first)
                            .resizable()
                            .scaledToFit()
                            .clipShape(RoundedRectangle(cornerRadius: 14))
                            .frame(maxWidth: .infinity)
                        HStack {
                            ShareLink(item: Image(uiImage: first),
                                      preview: SharePreview("Pocket Chat drawing", image: Image(uiImage: first))) {
                                Label("Save or share", systemImage: "square.and.arrow.up")
                            }
                            .buttonStyle(.bordered)
                            Spacer()
                        }
                    }
                    TextField("Describe the picture", text: $prompt, axis: .vertical)
                        .lineLimit(2...5)
                        .padding(10)
                        .background(Color(.secondarySystemBackground))
                        .cornerRadius(14)
                    HStack {
                        Button {
                            refine()
                        } label: {
                            Label("Refine prompt", systemImage: "wand.and.rays")
                        }
                        .buttonStyle(.bordered)
                        .disabled(refining || busy || prompt.trimmingCharacters(in: .whitespaces).isEmpty)
                        Spacer()
                        Button {
                            generate()
                        } label: {
                            Label("Draw", systemImage: "paintbrush.fill")
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(busy || refining || prompt.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                    if refining {
                        Text("Polishing the prompt\u{2026}").font(.footnote).foregroundStyle(.secondary)
                    }
                    if busy {
                        HStack(spacing: 8) {
                            ProgressView()
                            Text(status.isEmpty ? "Drawing\u{2026}" : status)
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    if shots.count > 1 {
                        Text("This session").font(.footnote).foregroundStyle(.secondary)
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 10) {
                                ForEach(shots.indices, id: \.self) { i in
                                    Image(uiImage: shots[i])
                                        .resizable()
                                        .scaledToFill()
                                        .frame(width: 110, height: 110)
                                        .clipShape(RoundedRectangle(cornerRadius: 10))
                                }
                            }
                        }
                    }
                }
                .padding()
            }
            .navigationTitle("Draw")
        }
    }

    private func refine() {
        let raw = prompt
        refining = true
        Task {
            let better = await store.refinePrompt(raw)
            await MainActor.run {
                prompt = better
                refining = false
            }
        }
    }

    private func generate() {
        let p = prompt
        busy = true
        error = nil
        status = "Drawing\u{2026}"
        Task {
            do {
                var image: UIImage
                if store.decideImageRoute() == .offline {
                    let folder = store.imageModelFolder()
                    await MainActor.run { status = "Loading the image engine\u{2026}" }
                    _ = try await Task.detached { try store.imageGen.load(folder: folder) }.value
                    await MainActor.run { status = "Drawing\u{2026}" }
                    let cg = try await Task.detached(priority: .userInitiated) {
                        try await store.imageGen.generate(prompt: p)
                    }.value
                    image = UIImage(cgImage: cg)
                } else {
                    image = try await OnlineImage.generate(
                        prompt: p,
                        base: store.settings.imageBase,
                        model: store.settings.imageModel,
                        key: store.settings.imageKey
                    )
                }
                await MainActor.run {
                    shots.insert(image, at: 0)
                    busy = false
                    status = ""
                }
            } catch {
                await MainActor.run {
                    busy = false
                    error = "Draw failed: \(error.localizedDescription)"
                }
            }
        }
    }
}

private extension UIImage {
    func downscaled(maxSide: CGFloat) -> UIImage {
        let longest = max(size.width, size.height)
        guard longest > maxSide else { return self }
        let scale = maxSide / longest
        let newSize = CGSize(width: size.width * scale, height: size.height * scale)
        let format = UIGraphicsImageRendererFormat.default()
        return UIGraphicsImageRenderer(size: newSize, format: format).image { _ in
            draw(in: CGRect(origin: .zero, size: newSize))
        }
    }
}
