import Foundation
import SwiftUI
import Combine

final class CancelFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return value }
    func cancel() { lock.lock(); value = true; lock.unlock() }
    func reset() { lock.lock(); value = false; lock.unlock() }
}

@MainActor
final class ChatStore: ObservableObject {
    @Published var chats: [Chat] = []
    @Published var personas: [Persona] = []
    @Published var settings = AppSettings()
    @Published var streaming = false
    @Published var streamingText = ""
    @Published var streamingChatID: String?
    @Published var syncNote = ""
    @Published var loadingModel = false
    @Published var iCloudLinked = false

    let llama = LlamaService()
    private var genTask: Task<Void, Never>?
    private var currentID: String?
    private var deletedIDs: Set<String> = []
    private let cancelBox = CancelFlag()
    private let fm = FileManager.default
    private let defaults = UserDefaults.standard

    var documentsURL: URL { fm.urls(for: .documentDirectory, in: .userDomainMask)[0] }
    var localFile: URL { documentsURL.appendingPathComponent("chats.json") }
    var personasFile: URL { documentsURL.appendingPathComponent("characters.json") }

    // Models live in the linked iCloud Drive folder when there is one, so iOS can
    // free phone space and re-download on demand; Documents is the fallback.
    func modelURL(_ file: String) -> URL {
        if let folder = bookmarkFolder() {
            let dir = folder.appendingPathComponent("models", isDirectory: true)
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
            return dir.appendingPathComponent(file)
        }
        return documentsURL.appendingPathComponent(file)
    }

    init() {
        if let d = defaults.data(forKey: "app.settings"),
           let s = try? JSONDecoder().decode(AppSettings.self, from: d) {
            settings = s
        }
        deletedIDs = Set(defaults.stringArray(forKey: "chat.deleted") ?? [])
        iCloudLinked = bookmarkFolder() != nil
        loadAll()
    }

    func saveSettings() {
        if let d = try? JSONEncoder().encode(settings) { defaults.set(d, forKey: "app.settings") }
    }

    // MARK: iCloud Drive folder (user-picked, no entitlement needed)
    private func bookmarkFolder() -> URL? {
        guard let data = defaults.data(forKey: "icloud.folder.bookmark") else { return nil }
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: data, options: [], relativeTo: nil, bookmarkDataIsStale: &stale) else { return nil }
        url.startAccessingSecurityScopedResource()
        return url
    }

    func linkICloudFolder(_ url: URL) {
        do {
            let data = try url.bookmarkData()
            defaults.set(data, forKey: "icloud.folder.bookmark")
            iCloudLinked = true
            syncNote = "iCloud folder linked"
            loadAll()
        } catch {
            syncNote = "Couldn't save folder access: \(error.localizedDescription)"
        }
    }

    // MARK: storage + merge
    func loadAll() {
        var merged: [Chat] = []
        if let d = try? Data(contentsOf: localFile),
           let f = try? JSONDecoder().decode(SyncFile.self, from: d) {
            merged = f.chats
        }
        var people: [Persona] = []
        if let d = try? Data(contentsOf: personasFile),
           let f = try? JSONDecoder().decode(PersonaFile.self, from: d) {
            people = f.personas
        }
        if let folder = bookmarkFolder(),
           let items = try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) {
            for u in items where u.pathExtension == "json" && u.lastPathComponent.hasPrefix("chats") {
                if let d = try? Data(contentsOf: u),
                   let f = try? JSONDecoder().decode(SyncFile.self, from: d) {
                    merged = Self.merge(merged, f.chats)
                }
            }
            if let d = try? Data(contentsOf: folder.appendingPathComponent("characters.json")),
               let f = try? JSONDecoder().decode(PersonaFile.self, from: d) {
                for rc in f.personas {
                    if let idx = people.firstIndex(where: { $0.id == rc.id }) { people[idx] = rc }
                    else { people.append(rc) }
                }
            }
        }
        merged.removeAll { deletedIDs.contains($0.id) }
        chats = merged.sorted { $0.created > $1.created }
        personas = people.sorted { $0.created < $1.created }
        currentID = chats.first?.id
        persist()
    }

    static func merge(_ a: [Chat], _ b: [Chat]) -> [Chat] {
        var out = a
        for rc in b {
            if let idx = out.firstIndex(where: { $0.id == rc.id }) {
                if rc.messages.count > out[idx].messages.count { out[idx] = rc }
            } else {
                out.append(rc)
            }
        }
        return out
    }

    func persist() {
        let file = SyncFile(v: 1, chats: chats)
        if let d = try? JSONEncoder().encode(file) {
            try? d.write(to: localFile, options: .atomic)
            if let folder = bookmarkFolder() {
                try? d.write(to: folder.appendingPathComponent("chats.json"), options: .atomic)
                syncNote = "Saved to iCloud ✓"
            }
        }
    }

    // MARK: characters
    func persona(byID id: String?) -> Persona? {
        guard let id else { return nil }
        return personas.first { $0.id == id }
    }

    func upsertPersona(_ p: Persona) {
        if let idx = personas.firstIndex(where: { $0.id == p.id }) { personas[idx] = p }
        else { personas.append(p) }
        personas.sort { $0.created < $1.created }
        persistPersonas()
    }

    func deletePersona(at offsets: IndexSet) {
        for i in offsets { deletePersona(personas[i].id) }
    }

    func deletePersona(_ id: String) {
        personas.removeAll { $0.id == id }
        persistPersonas()
    }

    private func persistPersonas() {
        let file = PersonaFile(v: 1, personas: personas)
        if let d = try? JSONEncoder().encode(file) {
            try? d.write(to: personasFile, options: .atomic)
            if let folder = bookmarkFolder() {
                try? d.write(to: folder.appendingPathComponent("characters.json"), options: .atomic)
            }
        }
    }

    func chat(byID id: String) -> Chat? { chats.first { $0.id == id } }
    func upsert(_ c: Chat) {
        if let idx = chats.firstIndex(where: { $0.id == c.id }) { chats[idx] = c } else { chats.insert(c, at: 0) }
    }
    func newChat(for persona: Persona? = nil) -> String {
        var c = Chat(id: UUID().uuidString,
                     title: persona?.name ?? "New chat",
                     messages: [],
                     created: Date().timeIntervalSince1970,
                     updated: Date().timeIntervalSince1970,
                     characterID: persona?.id)
        if let g = persona?.greeting.trimmingCharacters(in: .whitespaces), !g.isEmpty {
            c.messages.append(ChatMessage(role: "assistant", content: g))
            c.updated = Date().timeIntervalSince1970
        }
        chats.insert(c, at: 0)
        currentID = c.id
        persist()
        return c.id
    }
    func deleteChat(_ id: String) {
        chats.removeAll { $0.id == id }
        deletedIDs.insert(id)
        defaults.set(Array(deletedIDs), forKey: "chat.deleted")
        persist()
    }

    // MARK: routing
    func decideRoute() -> ChatMode {
        switch settings.mode {
        case .offline: return .offline
        case .online: return .online
        case .auto:
            if llama.loadedPath != nil { return .offline }
            if !settings.onlineKey.isEmpty { return .online }
            return .offline
        }
    }

    private func buildMessages(_ chat: Chat) -> [(String, String)] {
        var msgs: [(String, String)] = []
        var sys = ""
        if let p = persona(byID: chat.characterID) {
            var block = "You are \(p.name)."
            let about = p.about.trimmingCharacters(in: .whitespaces)
            let pers = p.personality.trimmingCharacters(in: .whitespaces)
            if !about.isEmpty { block += " \(about)" }
            if !pers.isEmpty { block += "\nPersonality: \(pers)" }
            block += "\nAlways stay fully in character as \(p.name)."
            sys = block
        }
        let global = settings.systemPrompt.trimmingCharacters(in: .whitespaces)
        if !global.isEmpty { sys = sys.isEmpty ? global : sys + "\n\n" + global }
        if !sys.isEmpty { msgs.append(("system", sys)) }
        for m in chat.messages.suffix(16) { msgs.append((m.role, m.content)) }
        return msgs
    }

    // MARK: generation
    func send(text: String, chatID: String) {
        guard var chat = chat(byID: chatID), !text.isEmpty, genTask == nil else { return }
        chat.messages.append(ChatMessage(role: "user", content: text))
        if chat.title == "New chat" || chat.title.isEmpty { chat.title = String(text.prefix(34)) }
        chat.updated = Date().timeIntervalSince1970
        upsert(chat)
        persist()
        streaming = true
        streamingChatID = chatID
        streamingText = ""
        cancelBox.reset()

        let msgs = buildMessages(chat)
        let route = decideRoute()
        let template = MODEL_CATALOG.first { $0.file == settings.loadedModelFile }?.template ?? "chatml"

        genTask = Task { [weak self] in
            guard let self else { return }
            var reply = ""
            do {
                if route == .offline {
                    if self.llama.loadedPath == nil {
                        guard !self.settings.loadedModelFile.isEmpty else { throw AppError.noModel }
                        self.loadingModel = true
                        let path = self.modelURL(self.settings.loadedModelFile).path
                        _ = try await Task.detached {
                            try self.llama.load(path: path)
                            return true
                        }.value
                        self.loadingModel = false
                    }
                    let temperature = Float(self.settings.temperature)
                    // Generation runs off the main thread so the UI stays live and
                    // the reply streams in while the model is still thinking.
                    reply = try await Task.detached(priority: .userInitiated) {
                        try self.llama.complete(
                            messages: msgs, template: template,
                            temperature: temperature,
                            isCancelled: { self.cancelBox.isCancelled },
                            onDelta: { partial in
                                Task { @MainActor [weak self] in
                                    if self?.streaming == true { self?.streamingText = partial }
                                }
                            }
                        )
                    }.value
                } else {
                    reply = try await self.completeOnline(msgs)
                }
            } catch is CancellationError {
                // keep whatever partial reply already arrived
            } catch let e as AppError where e == .aborted {
                reply = reply.isEmpty ? "(stopped)" : reply
            } catch {
                if route == .offline && !self.settings.onlineKey.isEmpty {
                    reply = (try? await self.completeOnline(msgs)) ?? "⚠️ \(error.localizedDescription)"
                } else {
                    reply = "⚠️ \(error.localizedDescription)"
                }
            }
            if var done = self.chat(byID: chatID), !reply.isEmpty {
                done.messages.append(ChatMessage(role: "assistant", content: reply))
                done.updated = Date().timeIntervalSince1970
                self.upsert(done)
                self.persist()
            }
            self.streaming = false
            self.streamingText = ""
            self.streamingChatID = nil
            self.genTask = nil
        }
    }

    func stopGenerating() {
        cancelBox.cancel()
        genTask?.cancel()
    }

    private func completeOnline(_ msgs: [(String, String)]) async throws -> String {
        guard let base = URL(string: settings.onlineBase.trimmingCharacters(in: CharacterSet(charactersIn: "/ ")) + "/chat/completions") else {
            throw AppError.onlineFailed
        }
        var req = URLRequest(url: base)
        req.httpMethod = "POST"
        req.timeoutInterval = 120
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("Bearer \(settings.onlineKey)", forHTTPHeaderField: "Authorization")
        let body: [String: Any] = [
            "model": settings.onlineModel,
            "stream": true,
            "temperature": settings.temperature,
            "messages": msgs.map { ["role": $0.0, "content": $0.1] }
        ]
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (bytes, resp) = try await URLSession.shared.bytes(for: req)
        if let http = resp as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw AppError.onlineFailed
        }
        var reply = ""
        for try await line in bytes.lines {
            guard line.hasPrefix("data:") else { continue }
            let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
            if payload == "[DONE]" { break }
            guard let j = try? JSONSerialization.jsonObject(with: Data(payload.utf8)) as? [String: Any],
                  let choices = j["choices"] as? [[String: Any]],
                  let delta = choices.first?["delta"] as? [String: Any],
                  let content = delta["content"] as? String else { continue }
            reply += content
            await MainActor.run { self.streamingText = reply }
        }
        return reply
    }
}
