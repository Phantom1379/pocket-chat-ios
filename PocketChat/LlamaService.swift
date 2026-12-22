import Foundation

final class LlamaService {
    private var model: OpaquePointer?
    private var ctx: OpaquePointer?
    private(set) var loadedPath: String?

    func load(path: String, context: Int32 = 4096) throws {
        unload()
        llama_backend_init()
        var mp = llama_model_default_params()
        mp.n_gpu_layers = 0
        guard let m = llama_model_load_from_file(path, mp) else { throw AppError.loadFailed }
        var cp = llama_context_default_params()
        cp.n_ctx = UInt32(context)
        cp.n_batch = 512
        let cores = Int32(ProcessInfo.processInfo.activeProcessorCount)
        cp.n_threads = max(2, cores - 2)
        cp.n_threads_batch = cp.n_threads
        guard let c = llama_init_from_model(m, cp) else {
            llama_model_free(m)
            throw AppError.loadFailed
        }
        model = m
        ctx = c
        loadedPath = path
    }

    func unload() {
        if let c = ctx { llama_free(c); ctx = nil }
        if let m = model { llama_model_free(m); model = nil }
        loadedPath = nil
    }

    private func prompt(for messages: [(String, String)], template: String) -> String {
        var p = ""
        if template == "llama3" {
            for (r, c) in messages { p += "<|start_header_id|>\(r)<|end_header_id|>\n\n\(c)<|eot_id|>" }
            p += "<|start_header_id|>assistant<|end_header_id|>\n\n"
        } else {
            for (r, c) in messages { p += "<|im_start|>\(r)\n\(c)<|im_end|>\n" }
            p += "<|im_start|>assistant\n"
        }
        return p
    }

    func complete(messages: [(String, String)], template: String, temperature: Float,
                  maxTokens: Int = 512, isCancelled: @escaping () -> Bool = { false },
                  onDelta: @escaping (String) -> Void) throws -> String {
        guard let m = model, let c = ctx else { throw AppError.notLoaded }
        let text = prompt(for: messages, template: template)
        let vocab = llama_model_get_vocab(m)
        let byteCount = Int32(text.utf8CString.count)
        let required = -llama_tokenize(vocab, text, byteCount, nil, 0, true, true)
        guard required > 0 else { throw AppError.tokenizeFailed }
        var tokens = [llama_token](repeating: 0, count: Int(required))
        let nTok = llama_tokenize(vocab, text, byteCount, &tokens, required, true, true)
        guard nTok > 0 else { throw AppError.tokenizeFailed }

        var i = 0
        while i < Int(nTok) {
            let end = min(i + 512, Int(nTok))
            var chunk = Array(tokens[i..<end])
            if llama_decode(c, llama_batch_get_one(&chunk, Int32(chunk.count))) != 0 {
                throw AppError.decodeFailed
            }
            i = end
        }

        let chainParams = llama_sampler_chain_default_params()
        let smpl = llama_sampler_chain_init(chainParams)
        llama_sampler_chain_add(smpl, llama_sampler_init_temp(temperature))
        llama_sampler_chain_add(smpl, llama_sampler_init_dist(UInt32.random(in: 0...UInt32.max)))

        var out = ""
        let stops = ["<|im_end|>", "<|eot_id|>", "<|end_of_text|>"]
        for _ in 0..<maxTokens {
            if isCancelled() { break }
            let tok = llama_sampler_sample(smpl, c, -1)
            if llama_vocab_is_eog(vocab, tok) { break }
            var buf = [CChar](repeating: 0, count: 512)
            let n = llama_token_to_piece(vocab, tok, &buf, 512, 0, true)
            if n > 0 {
                let bytes = buf.prefix(Int(n)).map { UInt8(bitPattern: $0) }
                out += String(decoding: bytes, as: UTF8.self)
                for s in stops {
                    if let r = out.range(of: s) {
                        out = String(out[..<r.lowerBound])
                        llama_sampler_free(smpl)
                        onDelta(out)
                        return out
                    }
                }
                onDelta(out)
            }
            var one = [tok]
            if llama_decode(c, llama_batch_get_one(&one, 1)) != 0 { break }
        }
        llama_sampler_free(smpl)
        return out
    }
}
