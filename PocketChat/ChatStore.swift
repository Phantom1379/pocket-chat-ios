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
    @Published var drawingImage = false
    @Published var imageProgressText = ""
    @Published var imageChatID: String?

    let llama = LlamaService()
    let imageGen = ImageGenService()
    private var genTask: Task<Void, Never>?
    private var currentID: String?
    private var deletedIDs: Set<String> = []
    private let cancelBox = CancelFlag()
    private let fm = FileManager.default
    private let defaults = UserDefaults.standard

    var documentsURL: URL { fm.urls(for: .documentDirectory, in: .userDomainMask)[0] }
    var localFile: URL { documentsURL.appendingPathComponent("chats.json") }
    var personasFile: URL { documentsURL.appendingPathComponent("characters.json") }

    // Where drawn images are saved (and reloaded from on the other phone).
    static func resolveImageDir(fm: FileManager = .default) -> URL {
        var stale = false
        if let data = UserDefaults.standard.data(forKey: "icloud.folder.bookmark"),
           let folder = try? URL(resolvingBookmarkData: data, options: [], relativeTo: nil, bookmarkDataIsStale: &stale) {
            folder.startAccessingSecurityScopedResource()
            let base = folder.appendingPathComponent("images", isDirectory: true)
            try? fm.createDirectory(at: base, withIntermediateDirectories: true)
            return base
        }
        let base = fm.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("images", isDirectory: true)
        try? fm.createDirectory(at: base, withIntermediateDirectories: true)
        return base
    }

    func imageStoreDir() -> URL { Self.resolveImageDir() }

    // The Core ML image model folder, same policy as the text models.
    func imageModelFolder() -> URL {
        if let folder = bookmarkFolder() {
            let dir = folder.appendingPathComponent("models/sd15-coreml", isDirectory: true)
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
            return dir
        }
        let dir = documentsURL.appendingPathComponent("sd15-coreml", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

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
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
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

    // MARK: image generation
    // The image route for the Draw tab and the chat wand alike: on-device when the
    // Core ML engine is loaded (or offline is forced), otherwise the online engine.
    func decideImageRoute() -> ChatMode {
        switch settings.imageMode {
        case .offline: return .offline
        case .online: return .online
        case .auto:
            if imageGen.loadedFolder != nil { return .offline }
            return .online
        }
    }

    // MARK: prompt refinement for image generation
    // Turns a rough idea into a prompt an image model understands: subject, setting,
    // lighting, colour and mood, art style, camera angle. On-device model first, then
    // the online fallback; with neither, a fixed quality block is appended so the
    // idea at least carries style and lighting guidance.
    func refinePrompt(_ raw: String) async -> String {
        let idea = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !idea.isEmpty else { return raw }
        let sys = ("You rewrite the user's idea into ONE image-generation prompt. Keep their subject and intent, "
                 + "then add concrete visual detail: subject and pose, setting, lighting, colours and mood, "
                 + "art style, camera angle. Short vivid phrases separated by commas. No preamble, no quotes, "
                 + "no commentary. Reply with the prompt only, under 80 words.")
        let msgs: [(String, String)] = [("system", sys), ("user", idea)]
        do {
            var out = ""
            if llama.loadedPath != nil {
                let template = MODEL_CATALOG.first { $0.file == settings.loadedModelFile }?.template ?? "chatml"
                out = try await Task.detached(priority: .userInitiated) {
                    try self.llama.complete(messages: msgs, template: template, temperature: 0.7, maxTokens: 140,
                                            onDelta: { _ in })
                }.value
            } else if !settings.onlineKey.isEmpty {
                out = try await completeOnline(msgs)
            }
            out = out.trimmingCharacters(in: .whitespacesAndNewlines)
                .trimmingCharacters(in: CharacterSet(charactersIn: "\""))
                .replacingOccurrences(of: "\n", with: ", ")
            if !out.isEmpty { return String(out.prefix(900)) }
        } catch { }
        let base = idea.hasSuffix(".") ? String(idea.dropLast()) : idea
        return base + ", highly detailed, sharp focus, dramatic lighting, vivid colours, 4k"
    }

    func sendImage(chatID: String) {
        guard let chat = chat(byID: chatID), !drawingImage, !streaming, genTask == nil else { return }
        drawingImage = true
        imageChatID = chatID
        imageProgressText = "Writing the scene\u{2026}"
        Task { [weak self] in
            guard let self else { return }
            do {
                // 1. Turn the chat scene into an image prompt (character and recent
                //    messages feed the writer so the picture follows the scenario).
                var promptMsgs: [(String, String)] = [("system", "You are a prompt writer for an image generator. From the conversation and the character, write ONE detailed English image prompt describing the current scene: subject, look, clothing, setting, lighting, mood, art style. The image must match the character and scenario exactly. Reply with the prompt only.")]
                if let p = self.persona(byID: chat.characterID) {
                    promptMsgs[0].1 += " The character is \(p.name): \(p.about) Personality: \(p.personality)"
                }
                for m in chat.messages.suffix(6) { promptMsgs.append((m.role, m.content)) }

                var scenePrompt = ""
                if self.llama.loadedPath != nil {
                    let template = MODEL_CATALOG.first { $0.file == self.settings.loadedModelFile }?.template ?? "chatml"
                    let msgs = promptMsgs
                    scenePrompt = try await Task.detached(priority: .userInitiated) {
                        try self.llama.complete(messages: msgs, template: template, temperature: 0.8, maxTokens: 160,
                                                onDelta: { _ in })
                    }.value
                } else if !self.settings.onlineKey.isEmpty {
                    scenePrompt = try await self.completeOnline(promptMsgs)
                } else {
                    scenePrompt = chat.messages.suffix(4).map { $0.content }.joined(separator: ". ")
                }
                scenePrompt = scenePrompt
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .trimmingCharacters(in: CharacterSet(charactersIn: "\"") )
                if scenePrompt.count > 900 { scenePrompt = String(scenePrompt.prefix(900)) }

                await MainActor.run { self.imageProgressText = "Drawing\u{2026}" }

                // 2. Draw it, on-device or through the online engine
                var image: UIImage
                if self.decideImageRoute() == .offline {
                    let folder = self.imageModelFolder()
                    guard FileManager.default.fileExists(atPath: folder.appendingPathComponent("TextEncoder.mlmodelc").path) else {
                        throw AppError.noModel
                    }
                    await MainActor.run { self.imageProgressText = "Loading the image engine\u{2026}" }
                    _ = try await Task.detached { try self.imageGen.load(folder: folder) }.value
                    await MainActor.run { self.imageProgressText = "Drawing\u{2026}" }
                    let prompt = scenePrompt
                    let cg = try await Task.detached(priority: .userInitiated) {
                        try await self.imageGen.generate(prompt: prompt)
                    }.value
                    image = UIImage(cgImage: cg)
                } else {
                    image = try await OnlineImage.generate(
                        prompt: scenePrompt,
                        base: self.settings.imageBase,
                        model: self.settings.imageModel,
                        key: self.settings.imageKey
                    )
                }

                // 3. Save the picture and add it to the chat
                let name = "img-\(Int(Date().timeIntervalSince1970 * 1000)).jpg"
                let url = self.imageStoreDir().appendingPathComponent(name)
                try image.jpegData(compressionQuality: 0.9)?.write(to: url, options: .atomic)
                if var done = self.chat(byID: chatID) {
                    done.messages.append(ChatMessage(role: "assistant", content: scenePrompt, image: name))
                    done.updated = Date().timeIntervalSince1970
                    self.upsert(done)
                    self.persist()
                }
            } catch {
                if let done = self.chat(byID: chatID) {
                    var c = done
                    c.messages.append(ChatMessage(role: "assistant", content: "\u{26A0}\u{FE0F} Image failed: \(error.localizedDescription)"))
                    self.upsert(c)
                    self.persist()
                }
            }
            await MainActor.run {
                self.drawingImage = false
                self.imageProgressText = ""
                self.imageChatID = nil
            }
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
                    reply = (try? await self.completeOnline(msgs)) ?? "\u{26A0}\u{FE0F} \(error.localizedDescription)"
                } else {
                    reply = "\u{26A0}\u{FE0F} \(error.localizedDescription)"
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
