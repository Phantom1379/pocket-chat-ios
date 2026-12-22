import Foundation

struct ChatMessage: Codable, Identifiable, Equatable {
    var id: String = UUID().uuidString
    var role: String
    var content: String
}

struct Chat: Codable, Identifiable, Equatable {
    var id: String
    var title: String
    var messages: [ChatMessage]
    var created: Double
    var updated: Double
}

struct SyncFile: Codable { var v: Int; var chats: [Chat] }

enum ChatMode: String, Codable, CaseIterable, Identifiable {
    case auto, offline, online
    var id: String { rawValue }
    var label: String {
        switch self {
        case .auto: return "Auto (on-device first)"
        case .offline: return "On-device only"
        case .online: return "Online only"
        }
    }
}

struct AppSettings: Codable, Equatable {
    var mode: ChatMode = .auto
    var systemPrompt: String = ""
    var temperature: Double = 0.7
    var onlineBase: String = "https://api.openai.com/v1"
    var onlineModel: String = "gpt-4o-mini"
    var onlineKey: String = ""
    var loadedModelFile: String = ""
}

enum AppError: LocalizedError, Equatable {
    case noModel, loadFailed, notLoaded, tokenizeFailed, decodeFailed, onlineFailed, aborted
    var errorDescription: String? {
        switch self {
        case .noModel: return "No model downloaded yet (Models tab)"
        case .loadFailed: return "The model failed to load"
        case .notLoaded: return "Model not loaded"
        case .tokenizeFailed: return "Could not tokenize the prompt"
        case .decodeFailed: return "The model failed while generating"
        case .onlineFailed: return "The online request failed"
        case .aborted: return "stopped"
        }
    }
}

struct ModelEntry: Identifiable, Hashable {
    let id: String
    let repo: String
    let file: String
    let sizeGB: Double
    let template: String
    let label: String
    let note: String
    var url: URL { URL(string: "https://huggingface.co/\(repo)/resolve/main/\(file)")! }
}

let MODEL_CATALOG: [ModelEntry] = [
    ModelEntry(id: "hermes3-3b", repo: "NousResearch/Hermes-3-Llama-3.2-3B-GGUF",
               file: "Hermes-3-Llama-3.2-3B.Q4_K_M.gguf", sizeGB: 2.0, template: "chatml",
               label: "Hermes 3 · 3B", note: "Uncensored by default, good all-rounder."),
    ModelEntry(id: "qwen25-3b", repo: "Qwen/Qwen2.5-3B-Instruct-GGUF",
               file: "qwen2.5-3b-instruct-q4_k_m.gguf", sizeGB: 2.0, template: "chatml",
               label: "Qwen 2.5 · 3B", note: "Fast, strong general chat."),
    ModelEntry(id: "llama32-1b", repo: "bartowski/Llama-3.2-1B-Instruct-GGUF",
               file: "Llama-3.2-1B-Instruct-Q4_K_M.gguf", sizeGB: 0.8, template: "llama3",
               label: "Llama 3.2 · 1B", note: "Tiny and quick, easiest on battery."),
]
