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
                .tint(store.settings.backgroundPreset.accent)
        }
    }
}

struct RootView: View {
    var body: some View {
        TabView {
            ChatsView()
                .tabItem { Label("Chats", systemImage: "bubble.left.and.bubble.right.fill") }
            CharactersView()
                .tabItem { Label("World", systemImage: "sparkles.rectangle.stack.fill") }
            ImagesView()
                .tabItem { Label("Draw", systemImage: "wand.and.stars") }
            ModelsView()
                .tabItem { Label("Models", systemImage: "cpu.fill") }
            SettingsView()
                .tabItem { Label("Settings", systemImage: "slider.horizontal.3") }
        }
    }
}

// MARK: - Dreamy Emochi-style Ambient Backdrop
struct AmbientBackdrop: View {
    let preset: BackgroundPreset

    var body: some View {
        ZStack {
            preset.gradient
            RadialGradient(
                colors: [preset.accent.opacity(0.22), Color.clear],
                center: .topTrailing,
                startRadius: 20,
                endRadius: 480
            )
            RadialGradient(
                colors: [Color(red: 1.0, green: 0.38, blue: 0.72).opacity(0.14), Color.clear],
                center: .bottomLeading,
                startRadius: 30,
                endRadius: 500
            )
        }
        .ignoresSafeArea()
    }
}

// MARK: - Avatar Badge with subtle glowing ring
struct PersonaBadge: View {
    var persona: Persona?
    var size: CGFloat = 44
    var showGlow: Bool = false

    var body: some View {
        ZStack {
            if showGlow {
                Circle()
                    .fill(
                        LinearGradient(
                            colors: [Color(red: 0.85, green: 0.45, blue: 1.0), Color(red: 1.0, green: 0.45, blue: 0.70)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: size + 4, height: size + 4)
                    .opacity(0.75)
            }
            if let file = persona?.avatar, let ui = ImageCache.shared.image(named: file) {
                Image(uiImage: ui)
                    .resizable()
                    .scaledToFill()
                    .frame(width: size, height: size)
                    .clipShape(Circle())
                    .overlay(Circle().strokeBorder(Color.white.opacity(0.18), lineWidth: 1))
            } else {
                let emoji = persona?.emoji ?? ""
                ZStack {
                    Circle()
                        .fill(
                            LinearGradient(
                                colors: [Color(red: 0.62, green: 0.32, blue: 0.96), Color(red: 0.92, green: 0.36, blue: 0.68)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                    Text(emoji.isEmpty ? "✦" : emoji)
                        .font(.system(size: size * 0.48))
                }
                .frame(width: size, height: size)
                .overlay(Circle().strokeBorder(Color.white.opacity(0.16), lineWidth: 1))
            }
        }
    }
}

// MARK: - Chats View (Compact Stack + Duo Split View)
struct ChatsView: View {
    @EnvironmentObject var store: ChatStore
    @Environment(\.horizontalSizeClass) private var hSize
    @State private var path: [String] = []
    @State private var selectedID: String?
    @State private var search = ""

    private var filteredChats: [Chat] {
        let q = search.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return store.chats }
        return store.chats.filter {
            $0.title.localizedCaseInsensitiveContains(q) ||
            ($0.messages.last?.content.localizedCaseInsensitiveContains(q) ?? false)
        }
    }

    var body: some View {
        if hSize == .regular {
            splitChats
        } else {
            stackedChats
        }
    }

    private var stackedChats: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if !store.personas.isEmpty && search.isEmpty {
                        storyTray { persona in
                            path.append(store.newChat(for: persona))
                        }
                    }

                    if store.chats.isEmpty {
                        emptyChatsView {
                            path.append(store.newChat())
                        }
                    } else {
                        LazyVStack(spacing: 10) {
                            ForEach(filteredChats) { chat in
                                NavigationLink(value: chat.id) {
                                    chatCard(chat, isSelected: false)
                                }
                                .buttonStyle(.plain)
                                .contextMenu {
                                    Button(role: .destructive) {
                                        store.deleteChat(chat.id)
                                    } label: {
                                        Label("Delete chat", systemImage: "trash")
                                    }
                                }
                            }
                        }
                        .padding(.horizontal)
                    }
                }
                .padding(.vertical, 10)
            }
            .background { AmbientBackdrop(preset: store.settings.backgroundPreset) }
            .searchable(text: $search, prompt: "Search chats")
            .navigationTitle("Chats")
            .navigationDestination(for: String.self) { id in ChatView(chatID: id) }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        path.append(store.newChat())
                    } label: {
                        Image(systemName: "square.and.pencil")
                            .fontWeight(.semibold)
                    }
                    .accessibilityLabel("New chat")
                }
            }
        }
    }

    private var splitChats: some View {
        NavigationSplitView {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if !store.personas.isEmpty && search.isEmpty {
                        storyTray { persona in
                            selectedID = store.newChat(for: persona)
                        }
                    }
                    if store.chats.isEmpty {
                        ContentUnavailableView(
                            "No Chats",
                            systemImage: "bubble.left.and.bubble.right",
                            description: Text("Tap compose to start a story.")
                        )
                        .padding(.top, 24)
                    } else {
                        LazyVStack(spacing: 8) {
                            ForEach(filteredChats) { chat in
                                Button {
                                    selectedID = chat.id
                                } label: {
                                    chatCard(chat, isSelected: selectedID == chat.id)
                                }
                                .buttonStyle(.plain)
                                .contextMenu {
                                    Button(role: .destructive) {
                                        store.deleteChat(chat.id)
                                        if selectedID == chat.id { selectedID = store.chats.first?.id }
                                    } label: {
                                        Label("Delete chat", systemImage: "trash")
                                    }
                                }
                            }
                        }
                        .padding(.horizontal, 12)
                    }
                }
                .padding(.vertical, 8)
            }
            .background { AmbientBackdrop(preset: store.settings.backgroundPreset) }
            .searchable(text: $search, prompt: "Search chats")
            .navigationTitle("Chats")
            .navigationSplitViewColumnWidth(min: 280, ideal: 320, max: 360)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        selectedID = store.newChat()
                    } label: {
                        Image(systemName: "square.and.pencil")
                    }
                    .accessibilityLabel("New chat")
                }
            }
        } detail: {
            if let id = selectedID, store.chat(byID: id) != nil {
                ChatView(chatID: id)
            } else {
                emptyChatsView {
                    selectedID = store.newChat()
                }
                .background { AmbientBackdrop(preset: store.settings.backgroundPreset) }
            }
        }
        .navigationSplitViewStyle(.balanced)
        .onAppear {
            if selectedID == nil { selectedID = store.chats.first?.id }
        }
    }

    private func storyTray(onSelect: @escaping (Persona) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("QUICK START")
                .font(.caption2.weight(.bold))
                .foregroundStyle(.secondary)
                .tracking(1.0)
                .padding(.horizontal)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 14) {
                    ForEach(store.personas) { p in
                        Button { onSelect(p) } label: {
                            VStack(spacing: 6) {
                                PersonaBadge(persona: p, size: 54, showGlow: true)
                                Text(p.name)
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                    .frame(width: 66)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal)
            }
        }
    }

    private func chatCard(_ chat: Chat, isSelected: Bool) -> some View {
        HStack(spacing: 12) {
            PersonaBadge(persona: store.persona(byID: chat.characterID), size: 48)
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(chat.title)
                        .font(.body.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Spacer()
                    Text(RelativeTime.string(from: chat.updated))
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
                Text(chat.messages.last?.content.isEmpty == false ? (chat.messages.last?.content ?? "") : "Tap to begin your story…")
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .font(.subheadline)
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(isSelected ? store.settings.backgroundPreset.accent.opacity(0.22) : Color.white.opacity(0.06))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(isSelected ? store.settings.backgroundPreset.accent.opacity(0.5) : Color.white.opacity(0.09), lineWidth: 0.8)
        )
    }

    private func emptyChatsView(onNew: @escaping () -> Void) -> some View {
        VStack(spacing: 16) {
            ZStack {
                Circle()
                    .fill(store.settings.backgroundPreset.accent.opacity(0.18))
                    .frame(width: 90, height: 90)
                Image(systemName: "sparkles")
                    .font(.system(size: 38, weight: .light))
                    .foregroundStyle(store.settings.backgroundPreset.accent)
            }
            Text("Welcome to Pocket Chat")
                .font(.title3.weight(.bold))
            Text("Create a character in World or start a fresh private chat right here.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 300)
            Button(action: onNew) {
                Label("Start New Chat", systemImage: "plus")
                    .fontWeight(.semibold)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 11)
            }
            .buttonStyle(.borderedProminent)
            .clipShape(Capsule())
        }
        .padding(.vertical, 40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private enum RelativeTime {
    static func string(from timestamp: Double) -> String {
        let date = Date(timeIntervalSince1970: timestamp)
        let cal = Calendar.current
        if cal.isDateInToday(date) {
            return date.formatted(date: .omitted, time: .shortened)
        } else if cal.isDateInYesterday(date) {
            return "Yesterday"
        } else {
            return date.formatted(.dateTime.month(.abbreviated).day())
        }
    }
}

// MARK: - Chat View (Immersive Emochi-style bubbles + Duo centered layout)
struct ChatView: View {
    @EnvironmentObject var store: ChatStore
    let chatID: String
    @State private var draft = ""
    @FocusState private var composerFocused: Bool

    private var chat: Chat? { store.chat(byID: chatID) }
    private var persona: Persona? {
        guard let chat else { return nil }
        return store.persona(byID: chat.characterID)
    }
    private var assistantAvatar: UIImage? {
        ImageCache.shared.image(named: persona?.avatar)
    }
    private var isGeneratingThisChat: Bool {
        store.streamingChatID == chatID && (store.streaming || store.loadingModel)
    }
    private var isDrawingThisChat: Bool {
        store.imageChatID == chatID && store.drawingImage
    }
    private var routeLabel: String {
        store.decideRoute() == .offline ? "On-device" : "Online"
    }

    var body: some View {
        GeometryReader { geo in
            let readableWidth = min(geo.size.width, 720)
            let bubbleMax = min(readableWidth * 0.82, 520)

            VStack(spacing: 0) {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 14) {
                            if let chat, chat.messages.isEmpty, !isGeneratingThisChat, !isDrawingThisChat {
                                chatStarterCard(persona: persona)
                                    .padding(.top, 28)
                            }
                            if let chat {
                                ForEach(chat.messages) { m in
                                    Bubble(
                                        m: m,
                                        maxWidth: bubbleMax,
                                        accent: store.settings.backgroundPreset.accent,
                                        avatar: m.role == "user" ? nil : assistantAvatar
                                    )
                                }
                            }
                            if isDrawingThisChat {
                                StatusBubble(
                                    text: store.imageProgressText.isEmpty ? "Illustrating scene\u{2026}" : store.imageProgressText,
                                    icon: "wand.and.stars",
                                    avatar: assistantAvatar
                                )
                                .id("stream-bubble")
                            }
                            if isGeneratingThisChat {
                                if store.loadingModel {
                                    StatusBubble(
                                        text: "Waking up model\u{2026}",
                                        icon: "cpu",
                                        avatar: assistantAvatar
                                    )
                                    .id("stream-bubble")
                                } else {
                                    Bubble(
                                        m: ChatMessage(
                                            id: "stream",
                                            role: "assistant",
                                            content: store.streamingText.isEmpty ? "\u{2022} \u{2022} \u{2022}" : store.streamingText
                                        ),
                                        maxWidth: bubbleMax,
                                        accent: store.settings.backgroundPreset.accent,
                                        avatar: assistantAvatar
                                    )
                                    .id("stream-bubble")
                                }
                            }
                            Color.clear.frame(height: 8).id("bottom-anchor")
                        }
                        .frame(maxWidth: readableWidth)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                        .frame(maxWidth: .infinity)
                    }
                    .defaultScrollAnchor(.bottom)
                    .scrollDismissesKeyboard(.interactively)
                    .onChange(of: store.streamingText) {
                        proxy.scrollTo("stream-bubble", anchor: .bottom)
                    }
                    .onChange(of: store.imageProgressText) {
                        proxy.scrollTo("stream-bubble", anchor: .bottom)
                    }
                    .onChange(of: chat?.messages.count ?? 0) {
                        withAnimation(.easeOut(duration: 0.2)) {
                            proxy.scrollTo("bottom-anchor", anchor: .bottom)
                        }
                    }
                    .onChange(of: composerFocused) { _, isFocused in
                        if isFocused {
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                                withAnimation(.easeOut(duration: 0.2)) {
                                    proxy.scrollTo("bottom-anchor", anchor: .bottom)
                                }
                            }
                        }
                    }
                }

                composerBar
                    .frame(maxWidth: readableWidth)
                    .padding(.horizontal, 12)
                    .padding(.bottom, 10)
                    .padding(.top, 6)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background { AmbientBackdrop(preset: store.settings.backgroundPreset) }
        }
        .navigationTitle(chat?.title ?? "Chat")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Text(routeLabel)
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(store.decideRoute() == .offline ? .green : store.settings.backgroundPreset.accent)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(.ultraThinMaterial, in: Capsule())
                    .overlay(Capsule().strokeBorder(Color.white.opacity(0.14), lineWidth: 0.6))
            }
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") { composerFocused = false }
            }
        }
    }

    private var composerBar: some View {
        HStack(alignment: .bottom, spacing: 8) {
            Button {
                store.sendImage(chatID: chatID)
            } label: {
                Image(systemName: "wand.and.stars")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(store.settings.backgroundPreset.accent)
                    .frame(width: 36, height: 36)
                    .background(store.settings.backgroundPreset.accent.opacity(0.16), in: Circle())
            }
            .disabled(store.drawingImage || store.streaming)
            .accessibilityLabel("Draw scene image")

            TextField("Say something…", text: $draft, axis: .vertical)
                .focused($composerFocused)
                .lineLimit(1...5)
                .padding(.vertical, 8)
                .padding(.horizontal, 4)

            if isGeneratingThisChat {
                Button {
                    store.stopGenerating()
                } label: {
                    Image(systemName: "stop.fill")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 36, height: 36)
                        .background(Color.red.opacity(0.85), in: Circle())
                }
                .accessibilityLabel("Stop generating")
            } else {
                let canSend = !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                Button {
                    let t = draft.trimmingCharacters(in: .whitespacesAndNewlines)
                    draft = ""
                    store.send(text: t, chatID: chatID)
                } label: {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(canSend ? .white : .secondary)
                        .frame(width: 36, height: 36)
                        .background(
                            canSend
                            ? AnyShapeStyle(LinearGradient(colors: [store.settings.backgroundPreset.accent, Color(red: 0.96, green: 0.40, blue: 0.72)], startPoint: .topLeading, endPoint: .bottomTrailing))
                            : AnyShapeStyle(Color.white.opacity(0.08)),
                            in: Circle()
                        )
                }
                .disabled(!canSend)
                .accessibilityLabel("Send message")
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 26, style: .continuous)
                .strokeBorder(Color.white.opacity(0.16), lineWidth: 0.8)
        )
    }

    private func chatStarterCard(persona: Persona?) -> some View {
        VStack(spacing: 14) {
            PersonaBadge(persona: persona, size: 78, showGlow: true)
            Text(persona?.name ?? "Pocket Chat")
                .font(.title2.weight(.bold))
            Text(persona?.about.isEmpty == false ? (persona?.about ?? "") : "Immerse yourself in a story, chat freely, or tap the wand to paint the moment.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 320)
            if persona == nil {
                HStack(spacing: 10) {
                    suggestionChip("Begin a fantasy RPG")
                    suggestionChip("Tell me a secret")
                }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 24)
    }

    private func suggestionChip(_ text: String) -> some View {
        Button {
            store.send(text: text, chatID: chatID)
        } label: {
            Text(text)
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(.ultraThinMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(store.settings.backgroundPreset.accent.opacity(0.35), lineWidth: 0.8))
        }
        .buttonStyle(.plain)
    }
}

struct StatusBubble: View {
    let text: String
    let icon: String
    var avatar: UIImage? = nil

    var body: some View {
        HStack(alignment: .bottom, spacing: 8) {
            if let avatar {
                Image(uiImage: avatar)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 28, height: 28)
                    .clipShape(Circle())
            }
            HStack(spacing: 8) {
                ProgressView()
                    .controlSize(.small)
                Image(systemName: icon)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(text)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.12), lineWidth: 0.6)
            )
            Spacer(minLength: 24)
        }
    }
}

struct Bubble: View {
    let m: ChatMessage
    var maxWidth: CGFloat
    var accent: Color
    var avatar: UIImage? = nil

    private var isUser: Bool { m.role == "user" }
    private var shape: UnevenRoundedRectangle {
        UnevenRoundedRectangle(
            cornerRadii: .init(
                topLeading: 22,
                bottomLeading: isUser ? 22 : 6,
                bottomTrailing: isUser ? 6 : 22,
                topTrailing: 22
            ),
            style: .continuous
        )
    }

    var body: some View {
        HStack(alignment: .bottom, spacing: 8) {
            if isUser { Spacer(minLength: 28) }
            if !isUser, let avatar {
                Image(uiImage: avatar)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 30, height: 30)
                    .clipShape(Circle())
                    .overlay(Circle().strokeBorder(Color.white.opacity(0.16), lineWidth: 0.8))
            }
            VStack(alignment: .leading, spacing: 8) {
                if let name = m.image, let ui = ImageCache.shared.image(named: name) {
                    Image(uiImage: ui)
                        .resizable()
                        .scaledToFit()
                        .frame(maxWidth: maxWidth - 12)
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
                if !m.content.isEmpty {
                    Text(m.content)
                        .font(m.image != nil ? .caption : .body)
                        .foregroundStyle(isUser ? Color.white : (m.image != nil ? Color.secondary : Color.primary))
                        .lineSpacing(3)
                }
            }
            .padding(.horizontal, 15)
            .padding(.vertical, 11)
            .background {
                if isUser {
                    shape.fill(
                        LinearGradient(
                            colors: [accent.opacity(0.92), Color(red: 0.90, green: 0.34, blue: 0.68).opacity(0.86)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                } else {
                    shape.fill(.ultraThinMaterial)
                }
            }
            .overlay(
                shape.strokeBorder(
                    isUser ? Color.white.opacity(0.22) : Color.white.opacity(0.12),
                    lineWidth: 0.75
                )
            )
            .frame(maxWidth: maxWidth, alignment: isUser ? .trailing : .leading)
            .textSelection(.enabled)
            .contextMenu {
                if !m.content.isEmpty {
                    Button {
                        UIPasteboard.general.string = m.content
                    } label: {
                        Label("Copy text", systemImage: "doc.on.doc")
                    }
                }
            }
            if !isUser { Spacer(minLength: 28) }
        }
    }
}

// MARK: - Emochi World-style Character Gallery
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
    @Environment(\.horizontalSizeClass) private var hSize
    @State private var sheet: CharacterSheet?
    @State private var path: [String] = []

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if store.personas.isEmpty {
                    ContentUnavailableView(
                        "Build Your World",
                        systemImage: "sparkles.rectangle.stack",
                        description: Text("Create characters with rich personalities, portraits, and opening greetings.")
                    )
                } else {
                    let cols = hSize == .regular
                        ? [GridItem(.adaptive(minimum: 200), spacing: 14)]
                        : [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]
                    ScrollView {
                        LazyVGrid(columns: cols, spacing: 14) {
                            ForEach(store.personas) { p in
                                characterPosterCard(p)
                            }
                        }
                        .padding()
                    }
                }
            }
            .background { AmbientBackdrop(preset: store.settings.backgroundPreset) }
            .navigationTitle("World")
            .navigationDestination(for: String.self) { id in ChatView(chatID: id) }
            .toolbar {
                Button { sheet = .new } label: {
                    Label("New character", systemImage: "plus.circle.fill")
                }
            }
            .sheet(item: $sheet) { s in
                switch s {
                case .new: CharacterEditor(character: nil)
                case .edit(let p): CharacterEditor(character: p)
                }
            }
        }
    }

    private func characterPosterCard(_ p: Persona) -> some View {
        Button {
            path.append(store.newChat(for: p))
        } label: {
            ZStack(alignment: .bottomLeading) {
                if let file = p.avatar, let ui = ImageCache.shared.image(named: file) {
                    Image(uiImage: ui)
                        .resizable()
                        .scaledToFill()
                        .frame(height: 225)
                        .frame(maxWidth: .infinity)
                        .clipped()
                } else {
                    ZStack {
                        LinearGradient(
                            colors: [store.settings.backgroundPreset.accent.opacity(0.65), Color(red: 0.90, green: 0.34, blue: 0.68).opacity(0.55)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                        Text(p.emoji.isEmpty ? "✦" : p.emoji)
                            .font(.system(size: 56))
                    }
                    .frame(height: 225)
                    .frame(maxWidth: .infinity)
                }

                LinearGradient(
                    colors: [Color.clear, Color.black.opacity(0.25), Color.black.opacity(0.86)],
                    startPoint: .top,
                    endPoint: .bottom
                )

                VStack(alignment: .leading, spacing: 4) {
                    Text(p.name)
                        .font(.headline.weight(.bold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Text(p.personality.isEmpty ? (p.about.isEmpty ? "Tap to chat" : p.about) : p.personality)
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.82))
                        .lineLimit(2)
                }
                .padding(12)
            }
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.16), lineWidth: 0.85)
            )
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button { sheet = .edit(p) } label: { Label("Edit", systemImage: "pencil") }
            Button(role: .destructive) { store.deletePersona(p.id) } label: { Label("Delete", systemImage: "trash") }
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
                                Label("Choose portrait", systemImage: "photo.on.rectangle")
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
            .onChange(of: avatarItem) {
                guard let item = avatarItem else { return }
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
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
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
        if let img = newAvatar ?? ImageCache.shared.image(named: original?.avatar) {
            Image(uiImage: img)
                .resizable()
                .scaledToFill()
                .frame(width: 68, height: 68)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        } else {
            ZStack {
                RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.purple.opacity(0.35))
                Text(emoji.isEmpty ? "🙂" : emoji).font(.system(size: 32))
            }
            .frame(width: 68, height: 68)
        }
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
                ImageCache.shared.remove(named: old)
                try? FileManager.default.removeItem(at: ChatStore.resolveImageDir().appendingPathComponent(old))
            }
            p.avatar = nil
        }
        if let img = newAvatar {
            let dir = ChatStore.resolveImageDir()
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let file = "avatar-\(p.id).jpg"
            if let data = img.downscaled(maxSide: 768).jpegData(compressionQuality: 0.85) {
                try? data.write(to: dir.appendingPathComponent(file), options: .atomic)
                ImageCache.shared.remove(named: file)
                p.avatar = file
            }
        }
        store.upsertPersona(p)
        dismiss()
    }
}

// MARK: - Models View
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
                Section("Chat models") {
                    ForEach(MODEL_CATALOG) { entry in row(entry) }
                }
                Section {
                    Text("Models download once from Hugging Face. With an iCloud folder linked they are kept there so iOS can manage storage.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Section("Image model") {
                    ForEach(IMAGE_MODEL_CATALOG) { entry in imageRow(entry) }
                    Text("On-device Core ML drawing engine. When not loaded, the wand uses your online image engine.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background { AmbientBackdrop(preset: store.settings.backgroundPreset) }
            .navigationTitle("Models")
            .onAppear { activeFile = store.settings.loadedModelFile }
            .onChange(of: store.settings.loadedModelFile) { activeFile = store.settings.loadedModelFile }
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
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(e.label).font(.headline)
                Text(e.note).font(.footnote).foregroundStyle(.secondary)
                Text(String(format: "%.1f GB · %@", e.sizeGB, e.template.uppercased()))
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(store.settings.backgroundPreset.accent.opacity(0.85))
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
                    Label("Loaded", systemImage: "checkmark.circle.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.green)
                }
            } else if available {
                Button("Load") { load(e, at: path) }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            } else {
                Button("Download") {
                    dl.finished[e.id] = nil
                    dl.start(e, to: iCloudURL)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
        }
        .padding(.vertical, 4)
        .listRowBackground(Color.white.opacity(0.05))
    }

    @ViewBuilder
    private func imageRow(_ e: ImageModelEntry) -> some View {
        let folder = store.imageModelFolder()
        let fm = FileManager.default
        let downloaded = fm.fileExists(atPath: folder.appendingPathComponent("TextEncoder.mlmodelc").path)
            && fm.fileExists(atPath: folder.appendingPathComponent("merges.txt").path)
            && fm.fileExists(atPath: folder.appendingPathComponent("vocab.json").path)
            && (fm.fileExists(atPath: folder.appendingPathComponent("Unet.mlmodelc").path)
                || fm.fileExists(atPath: folder.appendingPathComponent("UnetChunk1.mlmodelc").path))
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(e.label).font(.headline)
                Text(e.note).font(.footnote).foregroundStyle(.secondary)
                Text(String(format: "%.1f GB · Core ML", e.sizeGB))
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(store.settings.backgroundPreset.accent.opacity(0.85))
                if let p = imageDL.progress { ProgressView(value: p) }
                if let err = imageDL.error {
                    Text(err).font(.caption).foregroundStyle(.red)
                }
            }
            Spacer()
            if imageDL.progress != nil {
                Text("\(Int((imageDL.progress ?? 0) * 100))%").font(.caption.monospacedDigit())
            } else if store.imageGen.loadedFolder == folder.path && !imageBusy {
                Label("Loaded", systemImage: "checkmark.circle.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.green)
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
                .controlSize(.small)
            } else {
                Button("Download") { imageDL.start(entry: e, to: folder) }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
            }
        }
        .padding(.vertical, 4)
        .listRowBackground(Color.white.opacity(0.05))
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

// MARK: - Settings View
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
                    Picker("Theme", selection: backgroundBinding) {
                        ForEach(BackgroundPreset.allCases) { p in Text(p.label).tag(p) }
                    }
                }
                Section("iCloud backup") {
                    Button(store.iCloudLinked ? "Change backup folder" : "Choose backup folder") {
                        showingFolderPicker = true
                    }
                    if store.iCloudLinked {
                        Label("Linked. Chats save to that iCloud Drive folder and sync across devices.", systemImage: "checkmark.icloud")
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
                Section("About") {
                    Text("Chats live on this phone and in your iCloud Drive folder. Nothing leaves the device except messages to the online endpoints you configure.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Text("Build \(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?")")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .scrollContentBackground(.hidden)
            .background { AmbientBackdrop(preset: store.settings.backgroundPreset) }
            .navigationTitle("Settings")
            .onChange(of: store.settings) { store.saveSettings() }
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

struct FolderPicker: UIViewControllerRepresentable {
    var onPick: (URL) -> Void
    var onCancel: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onPick: onPick, onCancel: onCancel) }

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

// MARK: - Draw Tab (Keyboard dismiss, Delete images, Negative prompt, Aspect Ratio, Styles)
struct ImagesView: View {
    @EnvironmentObject var store: ChatStore
    @Environment(\.horizontalSizeClass) private var hSize
    @State private var prompt = ""
    @State private var negativePrompt = "lowres, bad anatomy, blurry, watermark, text"
    @State private var selectedStyle: ImageStyle = .none
    @State private var aspectRatio: ImageAspectRatio = .square
    @State private var showNegative = false
    @State private var busy = false
    @State private var refining = false
    @State private var status = ""
    @State private var error: String?
    @State private var shots: [UIImage] = []
    @State private var selectedShotIndex: Int = 0
    @FocusState private var focusedField: Field?

    private enum Field { case prompt, negative }

    private var currentShot: UIImage? {
        guard !shots.isEmpty else { return nil }
        let safeIdx = min(max(0, selectedShotIndex), shots.count - 1)
        return shots[safeIdx]
    }

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    Group {
                        if hSize == .regular {
                            HStack(alignment: .top, spacing: 20) {
                                controlsColumn.frame(maxWidth: 360)
                                previewColumn.frame(maxWidth: .infinity)
                            }
                        } else {
                            VStack(alignment: .leading, spacing: 16) {
                                previewColumn
                                controlsColumn
                            }
                        }
                    }
                    .padding()
                    .frame(maxWidth: 940)
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        focusedField = nil
                    }
                }
                .scrollDismissesKeyboard(.interactively)
                .onChange(of: focusedField) { _, newField in
                    guard let field = newField else { return }
                    withAnimation(.easeOut(duration: 0.25)) {
                        proxy.scrollTo(field, anchor: .center)
                    }
                }
            }
            .background { AmbientBackdrop(preset: store.settings.backgroundPreset) }
            .navigationTitle("Draw")
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") {
                        focusedField = nil
                    }
                    .fontWeight(.semibold)
                }
            }
        }
    }

    private var previewColumn: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let img = currentShot {
                Image(uiImage: img)
                    .resizable()
                    .scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Color.white.opacity(0.16), lineWidth: 1))
                    .frame(maxWidth: .infinity)

                HStack(spacing: 12) {
                    ShareLink(
                        item: Image(uiImage: img),
                        preview: SharePreview("Pocket Chat drawing", image: Image(uiImage: img))
                    ) {
                        Label("Save or share", systemImage: "square.and.arrow.up")
                    }
                    .buttonStyle(.bordered)

                    Spacer()

                    Button(role: .destructive) {
                        deleteShot(at: selectedShotIndex)
                    } label: {
                        Label("Delete", systemImage: "trash")
                    }
                    .buttonStyle(.bordered)
                }
            } else {
                VStack(spacing: 10) {
                    Image(systemName: "sparkles.rectangle.stack")
                        .font(.system(size: 40, weight: .light))
                        .foregroundStyle(.secondary)
                    Text("Your artwork appears here")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, minHeight: 240)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Color.white.opacity(0.12), lineWidth: 0.75))
            }

            if shots.count > 1 {
                HStack {
                    Text("This session (\(shots.count))").font(.caption.weight(.medium)).foregroundStyle(.secondary)
                    Spacer()
                    Button("Clear all", role: .destructive) {
                        shots.removeAll()
                        selectedShotIndex = 0
                    }
                    .font(.caption)
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(shots.indices, id: \.self) { i in
                            ZStack(alignment: .topTrailing) {
                                Image(uiImage: shots[i])
                                    .resizable()
                                    .scaledToFill()
                                    .frame(width: 88, height: 88)
                                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                                            .strokeBorder(
                                                i == selectedShotIndex ? store.settings.backgroundPreset.accent : Color.white.opacity(0.15),
                                                lineWidth: i == selectedShotIndex ? 2.5 : 1
                                            )
                                    )
                                    .onTapGesture {
                                        selectedShotIndex = i
                                    }

                                Button {
                                    deleteShot(at: i)
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .font(.system(size: 18))
                                        .foregroundStyle(.white, Color.black.opacity(0.65))
                                }
                                .offset(x: 4, y: -4)
                            }
                            .padding(.top, 4)
                            .padding(.trailing, 4)
                        }
                    }
                }
            }
        }
    }

    private var controlsColumn: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let err = error {
                Text(err).font(.footnote).foregroundStyle(.red)
            }

            // Prompt input
            VStack(alignment: .leading, spacing: 6) {
                Text("PROMPT")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.secondary)
                    .tracking(0.8)
                TextField("Describe the scene\u{2026}", text: $prompt, axis: .vertical)
                    .focused($focusedField, equals: .prompt)
                    .id(Field.prompt)
                    .lineLimit(3...6)
                    .padding(12)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Color.white.opacity(0.14), lineWidth: 0.75))
            }

            // Style chips
            VStack(alignment: .leading, spacing: 6) {
                Text("STYLE")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.secondary)
                    .tracking(0.8)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(ImageStyle.allCases) { style in
                            Button {
                                selectedStyle = style
                            } label: {
                                Text(style.label)
                                    .font(.caption.weight(.semibold))
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 7)
                                    .background(
                                        selectedStyle == style
                                        ? AnyShapeStyle(store.settings.backgroundPreset.accent.opacity(0.85))
                                        : AnyShapeStyle(Color.white.opacity(0.08)),
                                        in: Capsule()
                                    )
                                    .foregroundStyle(selectedStyle == style ? .white : .primary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }

            // Aspect Ratio Picker
            VStack(alignment: .leading, spacing: 6) {
                Text("ASPECT RATIO")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.secondary)
                    .tracking(0.8)
                Picker("Aspect ratio", selection: $aspectRatio) {
                    ForEach(ImageAspectRatio.allCases) { r in
                        Text(r.label).tag(r)
                    }
                }
                .pickerStyle(.segmented)
            }

            // Negative Prompt Disclosure
            DisclosureGroup(isExpanded: $showNegative) {
                TextField("Things to avoid (e.g. blurry, bad hands)\u{2026}", text: $negativePrompt, axis: .vertical)
                    .focused($focusedField, equals: .negative)
                    .id(Field.negative)
                    .lineLimit(2...4)
                    .padding(10)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.white.opacity(0.12), lineWidth: 0.75))
                    .padding(.top, 4)
            } label: {
                Text("Negative prompt")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }

            // Action Buttons
            HStack {
                Button {
                    focusedField = nil
                    refine()
                } label: {
                    Label("Refine", systemImage: "wand.and.rays")
                }
                .buttonStyle(.bordered)
                .disabled(refining || busy || prompt.trimmingCharacters(in: .whitespaces).isEmpty)

                Spacer()

                Button {
                    focusedField = nil
                    generate()
                } label: {
                    Label("Draw", systemImage: "paintbrush.fill")
                }
                .buttonStyle(.borderedProminent)
                .disabled(busy || refining || prompt.trimmingCharacters(in: .whitespaces).isEmpty)
            }

            if refining {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Polishing prompt\u{2026}").font(.footnote).foregroundStyle(.secondary)
                }
            }
            if busy {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(status.isEmpty ? "Drawing\u{2026}" : status).font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
        .padding(.bottom, 16)
    }

    private func deleteShot(at index: Int) {
        guard shots.indices.contains(index) else { return }
        shots.remove(at: index)
        if shots.isEmpty {
            selectedShotIndex = 0
        } else if selectedShotIndex >= shots.count {
            selectedShotIndex = shots.count - 1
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
        let fullPrompt = prompt.trimmingCharacters(in: .whitespacesAndNewlines) + selectedStyle.promptSuffix
        let combinedNeg = [negativePrompt.trimmingCharacters(in: .whitespacesAndNewlines), selectedStyle.negativeSuffix]
            .filter { !$0.isEmpty }
            .joined(separator: ", ")
        let ratio = aspectRatio

        busy = true
        error = nil
        status = "Drawing (\(ratio.label))\u{2026}"
        Task {
            do {
                var image: UIImage
                if store.decideImageRoute() == .offline {
                    let folder = store.imageModelFolder()
                    await MainActor.run { status = "Loading the image engine\u{2026}" }
                    _ = try await Task.detached { try store.imageGen.load(folder: folder) }.value
                    await MainActor.run { status = "Drawing\u{2026}" }
                    let cg = try await Task.detached(priority: .userInitiated) {
                        try await store.imageGen.generate(prompt: fullPrompt, negative: combinedNeg)
                    }.value
                    image = UIImage(cgImage: cg)
                } else {
                    image = try await OnlineImage.generate(
                        prompt: fullPrompt,
                        base: store.settings.imageBase,
                        model: store.settings.imageModel,
                        key: store.settings.imageKey
                    )
                }
                await MainActor.run {
                    shots.insert(image, at: 0)
                    selectedShotIndex = 0
                    busy = false
                    status = ""
                }
            } catch {
                await MainActor.run {
                    busy = false
                    self.error = "Draw failed: \(error.localizedDescription)"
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
