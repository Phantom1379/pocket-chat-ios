import Foundation
import SwiftUI

struct ChatMessage: Codable, Identifiable, Equatable {
    var id: String = UUID().uuidString
    var role: String
    var content: String
    var image: String? = nil
}

struct Chat: Codable, Identifiable, Equatable {
    var id: String
    var title: String
    var messages: [ChatMessage]
    var created: Double
    var updated: Double
    var characterID: String?
}

struct SyncFile: Codable { var v: Int; var chats: [Chat] }

struct Persona: Codable, Identifiable, Equatable {
    var id: String = UUID().uuidString
    var name: String
    var emoji: String = "🙂"
    var about: String = ""
    var personality: String = ""
    var greeting: String = ""
    var avatar: String? = nil
    var created: Double = Date().timeIntervalSince1970
}

struct PersonaFile: Codable { var v: Int; var personas: [Persona] }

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

enum BackgroundPreset: String, CaseIterable, Identifiable {
    case midnight, charcoal, deepBlue, emerald, wine, slate
    var id: String { rawValue }
    var label: String {
        switch self {
        case .midnight: return "Midnight Velvet"
        case .charcoal: return "Obsidian"
        case .deepBlue: return "Starlight Indigo"
        case .emerald: return "Emerald Dusk"
        case .wine: return "Crimson Rose"
        case .slate: return "Moonlit Slate"
        }
    }
    var colors: [Color] {
        switch self {
        case .midnight: return [Color(red: 0.08, green: 0.04, blue: 0.14), Color(red: 0.18, green: 0.07, blue: 0.28)]
        case .charcoal: return [Color(red: 0.05, green: 0.05, blue: 0.07), Color(red: 0.12, green: 0.10, blue: 0.16)]
        case .deepBlue: return [Color(red: 0.03, green: 0.06, blue: 0.16), Color(red: 0.08, green: 0.13, blue: 0.28)]
        case .emerald: return [Color(red: 0.03, green: 0.10, blue: 0.09), Color(red: 0.07, green: 0.20, blue: 0.17)]
        case .wine: return [Color(red: 0.14, green: 0.04, blue: 0.09), Color(red: 0.25, green: 0.08, blue: 0.16)]
        case .slate: return [Color(red: 0.08, green: 0.10, blue: 0.14), Color(red: 0.16, green: 0.18, blue: 0.24)]
        }
    }
    var accent: Color {
        switch self {
        case .midnight: return Color(red: 0.78, green: 0.45, blue: 1.0)
        case .charcoal: return Color(red: 0.85, green: 0.45, blue: 0.82)
        case .deepBlue: return Color(red: 0.42, green: 0.68, blue: 1.0)
        case .emerald: return Color(red: 0.30, green: 0.88, blue: 0.68)
        case .wine: return Color(red: 1.0, green: 0.42, blue: 0.62)
        case .slate: return Color(red: 0.64, green: 0.72, blue: 1.0)
        }
    }
    var gradient: LinearGradient {
        LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)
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
    var imageMode: ChatMode = .auto
    var imageBase: String = ""
    var imageModel: String = ""
    var imageKey: String = ""
    var background: String?
    var backgroundPreset: BackgroundPreset {
        get { BackgroundPreset(rawValue: background ?? "") ?? .midnight }
        set { background = newValue.rawValue }
    }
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
    ModelEntry(id: "gemma4-e4b-heretic", repo: "igorls/gemma-4-E4B-it-heretic-GGUF",
               file: "gemma-4-E4B-it-heretic-Q4_K_M.gguf", sizeGB: 5.3, template: "gemma",
               label: "Gemma 4 · E4B Heretic", note: "Rich roleplay & storytelling, uncensored Q4_K_M. Best on high-RAM devices."),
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

// MARK: on-device image model (Core ML Stable Diffusion 1.5)
struct ImageModelEntry: Identifiable, Hashable {
    let id: String
    let repo: String
    let subfolder: String
    let tokenizerFolder: String
    let sizeGB: Double
    let label: String
    let note: String
    var zipFile: String? = nil
    var guidanceScale: Double = 7.5
}

let IMAGE_MODEL_CATALOG: [ImageModelEntry] = [
    ImageModelEntry(id: "sd15-coreml", repo: "apple/coreml-stable-diffusion-v1-5",
                    subfolder: "split_einsum/compiled", tokenizerFolder: "split_einsum/compiled",
                    sizeGB: 3.9, label: "Stable Diffusion 1.5 · Core ML",
                    note: "Base Apple Core ML drawing engine."),
    ImageModelEntry(id: "sdxl-animagine31", repo: "coreml-community/coreml-animagine-xl-3.1",
                    subfolder: "split-einsum/1024x1024", tokenizerFolder: "split-einsum/1024x1024",
                    sizeGB: 2.8, label: "Animagine XL 3.1 · SDXL Anime",
                    note: "Sharp anime & anime-3D art at 1024×1024. Much better detail than SD 1.5, slower and needs free memory.",
                    zipFile: "split-einsum/1024x1024/animagine-xl-3.1_split-einsum_6bit_1024x1024.zip",
                    guidanceScale: 5.0),
    ImageModelEntry(id: "sdxl-protovision3d", repo: "coreml-community/protovisionXLHighFidelity3D_release0630Bakedvae_8-bit",
                    subfolder: "original/768x768", tokenizerFolder: "original/768x768",
                    sizeGB: 3.5, label: "ProtoVision XL 3D · SDXL",
                    note: "High-fidelity 3D CGI renders at 768×768. Heaviest engine; close other apps while drawing.",
                    zipFile: "original/768x768/protovisionXLHighFidelity3D_release0630Bakedvae_8-bit_768x768.zip",
                    guidanceScale: 7.0)
]

enum ImageStyle: String, CaseIterable, Identifiable, Codable {
    case none, anime, realistic, cinematic, fantasy, cyberpunk, watercolor
    var id: String { rawValue }
    var label: String {
        switch self {
        case .none: return "Default"
        case .anime: return "Anime"
        case .realistic: return "Realistic"
        case .cinematic: return "Cinematic"
        case .fantasy: return "Fantasy"
        case .cyberpunk: return "Cyberpunk"
        case .watercolor: return "Watercolor"
        }
    }
    var promptSuffix: String {
        switch self {
        case .none: return ""
        case .anime: return ", anime style, vibrant colors, crisp lineart, studio quality illustration"
        case .realistic: return ", photorealistic, 8k uhd, natural lighting, detailed skin texture, DSLR"
        case .cinematic: return ", cinematic film still, dramatic lighting, shallow depth of field, color graded"
        case .fantasy: return ", high fantasy art, epic lighting, intricate armor and magic, painterly"
        case .cyberpunk: return ", cyberpunk aesthetic, neon lights, rain reflections, futuristic city"
        case .watercolor: return ", delicate watercolor painting, soft washes, textured paper"
        }
    }
    var negativeSuffix: String {
        switch self {
        case .anime: return "photo, realistic, 3d render, blurry"
        case .realistic: return "anime, cartoon, illustration, drawing, deformed"
        default: return ""
        }
    }
}

enum ImageAspectRatio: String, CaseIterable, Identifiable, Codable {
    case square, portrait, landscape
    var id: String { rawValue }
    var label: String {
        switch self {
        case .square: return "1:1"
        case .portrait: return "2:3"
        case .landscape: return "3:2"
        }
    }
    var size: (width: Int, height: Int) {
        switch self {
        case .square: return (512, 512)
        case .portrait: return (512, 768)
        case .landscape: return (768, 512)
        }
    }
}
