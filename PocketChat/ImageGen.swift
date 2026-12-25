import Foundation
import CoreML
import CoreGraphics
import UIKit
import StableDiffusion
import ZIPFoundation

final class ImageModelDownloader: ObservableObject {
    @Published var progress: Double? = nil
    @Published var error: String? = nil

    private let session = URLSession.shared
    // only one image-model download runs at a time, app-wide
    private static let gate = NSCondition()
    private static var busy = false

    func start(entry: ImageModelEntry, to folder: URL) {
        Task { @MainActor in
            self.progress = 0
            self.error = nil
        }
        Task {
            // queue behind any download already running
            Self.gate.lock()
            while Self.busy { Self.gate.wait() }
            Self.busy = true
            Self.gate.unlock()
            defer {
                Self.gate.lock()
                Self.busy = false
                Self.gate.signal()
                Self.gate.unlock()
            }
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                if let zipPath = entry.zipFile {
                    try await downloadAndInstallZip(zipPath, entry: entry, folder: folder)
                    return
                }
                var files: [(path: String, size: Int)] = []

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

    /// Downloads a single packaged .zip Core ML bundle (SDXL community builds),
    /// unpacks it into `folder`, and records the model's tuning values.
    private func downloadAndInstallZip(_ zipPath: String, entry: ImageModelEntry, folder: URL) async throws {
        let fm = FileManager.default
        let encoded = zipPath.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? zipPath
        guard let url = URL(string: "https://huggingface.co/\(entry.repo)/resolve/main/\(encoded)") else {
            throw NSError(domain: "imagedl", code: 4)
        }
        let (bytes, resp) = try await session.bytes(from: url)
        if let http = resp as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw NSError(domain: "imagedl", code: 2)
        }
        let total = (resp as? HTTPURLResponse)?.expectedContentLength ?? 0
        let dest = folder.appendingPathComponent((zipPath as NSString).lastPathComponent)
        fm.createFile(atPath: dest.path, contents: nil)
        let fh = try FileHandle(forWritingTo: dest)
        defer { try? fh.close() }
        var done = 0.0
        var buf = Data(capacity: 1 << 20)
        for try await b in bytes {
            buf.append(b)
            if buf.count >= 1 << 20 {
                try fh.write(contentsOf: buf)
                done += Double(buf.count)
                buf.removeAll(keepingCapacity: true)
                if total > 0 { await MainActor.run { self.progress = done / Double(total) } }
            }
        }
        if !buf.isEmpty {
            try fh.write(contentsOf: buf)
        }
        await MainActor.run { self.progress = 1.0 }
        try unzipInto(dest, folder: folder)
        try? fm.removeItem(at: dest)
        // safety net: make sure the tokenizer files made it out of the zip
        if !fm.fileExists(atPath: folder.appendingPathComponent("vocab.json").path) ||
           !fm.fileExists(atPath: folder.appendingPathComponent("merges.txt").path) {
            try await fetchTokenizerFallback(entry: entry, folder: folder)
        }
        writeInstallMeta(folder, guidance: entry.guidanceScale)
        await MainActor.run { self.progress = nil }
    }

    private func unzipInto(_ zipURL: URL, folder: URL) throws {
        let fm = FileManager.default
        try fm.unzipItem(at: zipURL, to: folder)
        if let entries = try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) {
            for item in entries where item.lastPathComponent == "__MACOSX" {
                try? fm.removeItem(at: item)
            }
        }
        if let en = fm.enumerator(at: folder, includingPropertiesForKeys: nil) {
            for case let f as URL in en where f.lastPathComponent.hasPrefix("._") {
                try? fm.removeItem(at: f)
            }
        }
        let root = try fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey])
        let dirs = root.filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
        let rootHasModel = fm.fileExists(atPath: folder.appendingPathComponent("TextEncoder.mlmodelc").path)
        if dirs.count == 1 && !rootHasModel {
            let inner = dirs[0]
            for child in try fm.contentsOfDirectory(at: inner, includingPropertiesForKeys: nil) {
                _ = try? fm.moveItem(at: child, to: folder.appendingPathComponent(child.lastPathComponent))
            }
            try? fm.removeItem(at: inner)
        }
    }

    private func fetchTokenizerFallback(entry: ImageModelEntry, folder: URL) async throws {
        let tokURL = URL(string: "https://huggingface.co/api/models/\(entry.repo)/tree/main/\(entry.tokenizerFolder)")!
        let (data, _) = try await session.data(from: tokURL)
        let list = (try? JSONSerialization.jsonObject(with: data) as? [[String: Any]]) ?? []
        for item in list {
            guard item["type"] as? String == "file" else { continue }
            let p = item["path"] as! String
            guard p.hasSuffix("vocab.json") || p.hasSuffix("merges.txt") else { continue }
            let encoded = p.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? p
            let (bytes, resp) = try await session.bytes(from: URL(string: "https://huggingface.co/\(entry.repo)/resolve/main/\(encoded)")!)
            guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else { continue }
            var data2 = Data()
            for try await b in bytes { data2.append(b) }
            FileManager.default.createFile(atPath: folder.appendingPathComponent((p as NSString).lastPathComponent).path, contents: data2)
        }
    }

    private func writeInstallMeta(_ folder: URL, guidance: Double) {
        if let data = try? JSONSerialization.data(withJSONObject: ["guidance": guidance]) {
            FileManager.default.createFile(atPath: folder.appendingPathComponent("model.json").path, contents: data)
        }
    }
}

final class ImageGenService {
    private var pipeline: StableDiffusionPipelineProtocol?
    private(set) var loadedFolder: String?
    private(set) var guidanceScale: Double = 7.5

    func load(folder: URL) throws {
        let fm = FileManager.default
        var missing = ["vocab.json", "merges.txt", "TextEncoder.mlmodelc", "VAEDecoder.mlmodelc"].filter {
            !fm.fileExists(atPath: folder.appendingPathComponent($0).path)
        }
        var zipInstall = false
        if let meta = fm.contents(atPath: folder.appendingPathComponent("model.json").path),
           let obj = (try? JSONSerialization.jsonObject(with: meta)) as? [String: Any] {
            zipInstall = true
            if let g = obj["guidance"] as? Double, g >= 2, g <= 15 {
                guidanceScale = g
            }
        }
        if zipInstall && !fm.fileExists(atPath: folder.appendingPathComponent("TextEncoder2.mlmodelc").path) {
            missing.append("TextEncoder2")
        }
        let unet = folder.appendingPathComponent("Unet.mlmodelc").path
        let unetChunk = folder.appendingPathComponent("UnetChunk1.mlmodelc").path
        if !fm.fileExists(atPath: unet) && !fm.fileExists(atPath: unetChunk) { missing.append("Unet") }
        if !missing.isEmpty {
            throw NSError(domain: "imagegen", code: 3, userInfo: [
                NSLocalizedDescriptionKey: "Download incomplete (missing \(missing.joined(separator: ", "))). Tap Download to resume; it keeps what is already there."
            ])
        }
        // free whatever engine is already loaded before building a new one,
        // then try the compute units in turn (older compiled models can fail
        // to build their execution plan on one setting and load on another)
        unload()
        let isXL = fm.fileExists(atPath: folder.appendingPathComponent("TextEncoder2.mlmodelc").path)
        var lastError: Error?
        for units in [MLComputeUnits.cpuAndGPU, .all, .cpuOnly] {
            do {
                let config = MLModelConfiguration()
                config.computeUnits = units
                let p: StableDiffusionPipelineProtocol = try isXL
                    ? StableDiffusionXLPipeline(resourcesAt: folder, configuration: config, reduceMemory: true)
                    : StableDiffusionPipeline(resourcesAt: folder, controlNet: [], configuration: config, disableSafety: true, reduceMemory: true)
                try p.loadResources()
                pipeline = p
                loadedFolder = folder.path
                return
            } catch {
                lastError = error
            }
        }
        throw lastError ?? AppError.loadFailed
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
        config.guidanceScale = Float(guidanceScale)
        config.seed = UInt32.random(in: 0...UInt32.max)
        config.schedulerType = .dpmSolverMultistepScheduler
        config.rngType = .numpyRNG
        let images = try pipeline.generateImages(configuration: config) { _ in true }
        guard let image = images.compactMap({ $0 }).first else { throw AppError.decodeFailed }
        return image
    }
}

enum OnlineImage {
    static func generate(prompt: String, base: String, model: String, key: String) async throws -> UIImage {
        let trimmed = base.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty {
            let encoded = prompt.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? prompt
            guard var comps = URLComponents(string: "https://image.pollinations.ai/prompt/\(encoded)") else {
                throw AppError.onlineFailed
            }
            comps.queryItems = [
                URLQueryItem(name: "width", value: "512"),
                URLQueryItem(name: "height", value: "512"),
                URLQueryItem(name: "model", value: model.isEmpty ? "flux" : model),
                URLQueryItem(name: "nologo", value: "true"),
            ]
            guard let url = comps.url else { throw AppError.onlineFailed }
            let (data, resp) = try await URLSession.shared.data(from: url)
            guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode),
                  let img = UIImage(data: data) else { throw AppError.onlineFailed }
            return img
        }
        let endpoint = trimmed.trimmingCharacters(in: CharacterSet(charactersIn: "/ ")) + "/images/generations"
        guard let url = URL(string: endpoint) else { throw AppError.onlineFailed }
        var req = URLRequest(url: url)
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
               let raw = Data(base64Encoded: b64),
               let img = UIImage(data: raw) {
                return img
            }
            if let u = arr.first?["url"] as? String, let imgURL = URL(string: u) {
                let (d2, _) = try await URLSession.shared.data(from: imgURL)
                if let img = UIImage(data: d2) { return img }
            }
        }
        throw AppError.onlineFailed
    }
}
