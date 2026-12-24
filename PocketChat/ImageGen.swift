import Foundation
import CoreML
import CoreGraphics
import UIKit
import StableDiffusion

// MARK: - Downloading the Core ML image model, one file at a time from the HF repo tree
final class ImageModelDownloader: ObservableObject {
    @Published var progress: Double? = nil
    @Published var error: String? = nil

    private let session = URLSession.shared

    func start(entry: ImageModelEntry, to folder: URL) {
        Task { @MainActor in
            self.progress = 0
            self.error = nil
        }
        Task {
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                var files: [(path: String, size: Int)] = []

                // Every compiled model file under the split-einsum folder
                let treeURL = URL(string: "https://huggingface.co/api/models/\(entry.repo)/tree/main/\(entry.subfolder)?recursive=true")!
                let (data, _) = try await session.data(from: treeURL)
                guard let list = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
                    throw NSError(domain: "imagedl", code: 1)
                }
                for item in list {
                    guard item["type"] as? String == "file" else { continue }
                    let p = item["path"] as! String
                    if p.contains("SafetyChecker") { continue }
                    files.append((p, item["size"] as? Int ?? 0))
                }

                // Tokenizer files live next to the original compiled set
                let tokURL = URL(string: "https://huggingface.co/api/models/\(entry.repo)/tree/main/\(entry.tokenizerFolder)")!
                let (tdata, _) = try await session.data(from: tokURL)
                let tlist = try JSONSerialization.jsonObject(with: tdata) as? [[String: Any]] ?? []
                for item in tlist {
                    guard item["type"] as? String == "file" else { continue }
                    let p = item["path"] as! String
                    if p.hasSuffix("vocab.json") || p.hasSuffix("merges.txt") {
                        files.append((p, item["size"] as? Int ?? 0))
                    }
                }

                // Fallback: if either tokenizer file is still missing (a rate-limited or
                // reshaped API reply can come back as an empty list), sweep the whole repo
                // for them instead of finishing the download without them. Without
                // vocab.json and merges.txt the pipeline cannot load at all.
                let hasVocab = files.contains { $0.path.hasSuffix("vocab.json") }
                let hasMerges = files.contains { $0.path.hasSuffix("merges.txt") }
                if !hasVocab || !hasMerges {
                    let allURL = URL(string: "https://huggingface.co/api/models/\(entry.repo)/tree/main?recursive=true")!
                    let (adata, _) = try await session.data(from: allURL)
                    let alist = try JSONSerialization.jsonObject(with: adata) as? [[String: Any]] ?? []
                    for item in alist {
                        guard item["type"] as? String == "file" else { continue }
                        let p = item["path"] as! String
                        if !hasVocab && p.hasSuffix("vocab.json") { files.append((p, item["size"] as? Int ?? 0)) }
                        if !hasMerges && p.hasSuffix("merges.txt") { files.append((p, item["size"] as? Int ?? 0)) }
                    }
                }

                let total = Double(max(1, files.reduce(0) { $0 + $1.size }))
                var done = 0.0
                let base = "https://huggingface.co/\(entry.repo)/resolve/main/"
                for f in files {
                    let rel: String
                    if f.path.hasPrefix("\(entry.subfolder)/") {
                        rel = String(f.path.dropFirst(entry.subfolder.count + 1))
                    } else {
                        rel = (f.path as NSString).lastPathComponent
                    }
                    let dest = folder.appendingPathComponent(rel)
                    try FileManager.default.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
                    if let attrs = try? FileManager.default.attributesOfItem(atPath: dest.path),
                       (attrs[.size] as? Int ?? 0) == f.size, f.size > 0 {
                        done += Double(f.size)
                        await MainActor.run { self.progress = done / total }
                        continue
                    }
                    let encoded = f.path.addingPercentEncoding(withAllowedCharacters: CharacterSet.urlPathAllowed) ?? f.path
                    let (bytes, resp) = try await session.bytes(from: URL(string: base + encoded)!)
                    if let http = resp as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                        throw NSError(domain: "imagedl", code: 2)
                    }
                    FileManager.default.createFile(atPath: dest.path, contents: nil)
                    let fh = try FileHandle(forWritingTo: dest)
                    var buf = Data(capacity: 1 << 20)
                    for try await b in bytes {
                        buf.append(b)
                        if buf.count >= 1 << 20 {
                            done += Double(buf.count)
                            try fh.write(contentsOf: buf)
                            buf.removeAll(keepingCapacity: true)
                            await MainActor.run { self.progress = done / total }
                        }
                    }
                    if !buf.isEmpty {
                        done += Double(buf.count)
                        try fh.write(contentsOf: buf)
                        await MainActor.run { self.progress = done / total }
                    }
                    try fh.close()
                }
                await MainActor.run { self.progress = nil }
            } catch {
                await MainActor.run {
                    self.progress = nil
                    self.error = "Image model download failed: \(error.localizedDescription)"
                }
            }
        }
    }
}

// MARK: - On-device image generation (Apple ml-stable-diffusion, Metal, no safety filter)
final class ImageGenService {
    private var pipeline: StableDiffusionPipelineProtocol?
    private(set) var loadedFolder: String?

    func load(folder: URL) throws {
        // Preflight: a partial download shows as "Load" otherwise, and Core ML reports
        // it as a cryptic missing-file error. Name what is missing instead.
        let fm = FileManager.default
        var missing = ["vocab.json", "merges.txt", "TextEncoder.mlmodelc", "VAEDecoder.mlmodelc"].filter {
            !fm.fileExists(atPath: folder.appendingPathComponent($0).path)
        }
        let unet = folder.appendingPathComponent("Unet.mlmodelc").path
        let unetChunk = folder.appendingPathComponent("UnetChunk1.mlmodelc").path
        if !fm.fileExists(atPath: unet) && !fm.fileExists(atPath: unetChunk) { missing.append("Unet") }
        if !missing.isEmpty {
            throw NSError(domain: "imagegen", code: 3, userInfo: [
                NSLocalizedDescriptionKey: "Download incomplete (missing \(missing.joined(separator: ", "))). Tap Download to resume; it keeps what is already there."
            ])
        }
        let config = MLModelConfiguration()
        config.computeUnits = .cpuAndGPU
        let p = try StableDiffusionPipeline(
            resourcesAt: folder,
            controlNet: [],
            configuration: config,
            disableSafety: true,
            reduceMemory: true
        )
        try p.loadResources()
        pipeline = p
        loadedFolder = folder.path
    }

    func unload() {
        pipeline?.unloadResources()
        pipeline = nil
        loadedFolder = nil
    }

    func generate(prompt: String, negative: String = "blurry, low quality, deformed, watermark, text", steps: Int = 25) async throws -> CGImage {
        guard let pipeline else { throw AppError.notLoaded }
        var config = StableDiffusionPipeline.Configuration(prompt: prompt)
        config.negativePrompt = negative
        config.stepCount = steps
        config.guidanceScale = 7.5
        config.seed = UInt32.random(in: 0...UInt32.max)
        config.schedulerType = .dpmSolverMultistepScheduler
        config.rngType = .numpyRNG
        let images = try pipeline.generateImages(configuration: config) { _ in true }
        guard let image = images.compactMap({ $0 }).first else { throw AppError.decodeFailed }
        return image
    }
}

// MARK: - Online image generation
enum OnlineImage {
    static func generate(prompt: String, base: String, model: String, key: String) async throws -> UIImage {
        let trimmed = base.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty {
            // Free keyless route: a plain GET that works from any phone, no account.
            var comps = URLComponents(string: "https://image.pollinations.ai/prompt/\(prompt.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? prompt)")!
            comps.queryItems = [
                URLQueryItem(name: "width", value: "512"),
                URLQueryItem(name: "height", value: "512"),
                URLQueryItem(name: "model", value: model.isEmpty ? "flux" : model),
                URLQueryItem(name: "nologo", value: "true"),
            ]
            let (data, resp) = try await URLSession.shared.data(from: comps.url!)
            guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode),
                  let img = UIImage(data: data) else { throw AppError.onlineFailed }
            return img
        }
        // Any OpenAI-style images endpoint, self-hosted engines included
        var req = URLRequest(url: URL(string: trimmed.trimmingCharacters(in: CharacterSet(charactersIn: "/ ")) + "/images/generations")!)
        req.httpMethod = "POST"
        req.timeoutInterval = 180
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if !key.isEmpty { req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }
        req.httpBody = try JSONSerialization.data(withJSONObject: [
            "model": model, "prompt": prompt, "n": 1, "size": "512x512"
        ])
        let (data, resp) = try await URLSession.shared.data(for: req)
        guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw AppError.onlineFailed
        }
        let j = try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
        if let arr = j["data"] as? [[String: Any]] {
            if let b64 = arr.first?["b64_json"] as? String,
               let img = UIImage(data: Data(base64Encoded: b64) ?? Data()) {
                return img
            }
            if let u = arr.first?["url"] as? String, let url = URL(string: u) {
                let (d2, _) = try await URLSession.shared.data(from: url)
                if let img = UIImage(data: d2) { return img }
            }
        }
        throw AppError.onlineFailed
    }
}
