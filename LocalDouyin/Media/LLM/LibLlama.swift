#if LLAMA_CPP_LINKED
import Foundation
import llama

enum LlamaError: Error {
    case couldNotInitializeContext
    case decodeFailed
}

func llama_batch_clear(_ batch: inout llama_batch) {
    batch.n_tokens = 0
}

@discardableResult
func llama_batch_add(
    _ batch: inout llama_batch,
    capacity: Int32,
    _ id: llama_token,
    _ pos: llama_pos,
    _ seq_ids: [llama_seq_id],
    _ logits: Bool
) -> Bool {
    let index = Int(batch.n_tokens)
    guard index < Int(capacity) else { return false }

    batch.token[index] = id
    batch.pos[index] = pos
    if seq_ids.isEmpty {
        batch.n_seq_id[index] = 0
    } else {
        batch.n_seq_id[index] = Int32(seq_ids.count)
        if let seqPtr = batch.seq_id[index] {
            for i in 0..<seq_ids.count {
                seqPtr[i] = seq_ids[i]
            }
        }
    }
    batch.logits[index] = logits ? 1 : 0
    batch.n_tokens += 1
    return true
}

final class LlamaContext {
    private var model: OpaquePointer
    private var context: OpaquePointer
    private var vocab: OpaquePointer
    private var sampling: UnsafeMutablePointer<llama_sampler>
    private var batch: llama_batch
    private var batchCapacity: Int32
    private var tokens_list: [llama_token]
    var is_done: Bool = false

    private var temporary_invalid_cchars: [CChar]

    var n_len: Int32 = 1024
    var n_cur: Int32 = 0
    private var maxNewTokens: Int32 = 256

    var n_decode: Int32 = 0
    private var decodeFailed = false

    init(model: OpaquePointer, context: OpaquePointer) {
        self.model = model
        self.context = context
        self.tokens_list = []
        self.batchCapacity = 512
        self.batch = llama_batch_init(batchCapacity, 0, 4)
        self.temporary_invalid_cchars = []
        let sparams = llama_sampler_chain_default_params()
        self.sampling = llama_sampler_chain_init(sparams)
        llama_sampler_chain_add(self.sampling, llama_sampler_init_temp(0.4))
        llama_sampler_chain_add(self.sampling, llama_sampler_init_dist(1234))
        vocab = llama_model_get_vocab(model)
    }

    deinit {
        llama_sampler_free(sampling)
        llama_batch_free(batch)
        llama_model_free(model)
        llama_free(context)
        llama_backend_free()
    }

    static func create_context(path: String) throws -> LlamaContext {
        llama_backend_init()
        var model_params = llama_model_default_params()

#if targetEnvironment(simulator)
        model_params.n_gpu_layers = 0
#else
        model_params.n_gpu_layers = 99
#endif
        let model = llama_model_load_from_file(path, model_params)
        guard let model else {
            print("Could not load model at \(path)")
            throw LlamaError.couldNotInitializeContext
        }

        let n_threads = max(1, min(4, ProcessInfo.processInfo.processorCount - 2))

        var ctx_params = llama_context_default_params()
        ctx_params.n_ctx = 2048
        ctx_params.n_batch = 512
        ctx_params.n_threads = Int32(n_threads)
        ctx_params.n_threads_batch = Int32(n_threads)

        let context = llama_init_from_model(model, ctx_params)
        guard let context else {
            print("Could not load context!")
            throw LlamaError.couldNotInitializeContext
        }

        return LlamaContext(model: model, context: context)
    }

    func model_info() -> String {
        let result = UnsafeMutablePointer<Int8>.allocate(capacity: 256)
        result.initialize(repeating: Int8(0), count: 256)
        defer { result.deallocate() }

        let nChars = llama_model_desc(model, result, 256)
        let bufferPointer = UnsafeBufferPointer(start: result, count: Int(nChars))

        var SwiftString = ""
        for char in bufferPointer {
            SwiftString.append(Character(UnicodeScalar(UInt8(char))))
        }

        return SwiftString
    }

    func get_n_tokens() -> Int32 {
        batch.n_tokens
    }

    func completion_init(text: String) {
        tokens_list = tokenize(text: text)
        preparePromptForDecode()
    }

    private func preparePromptForDecode() {
        temporary_invalid_cchars = []
        decodeFailed = false
        is_done = false
        n_decode = 0

        guard !tokens_list.isEmpty else {
            decodeFailed = true
            is_done = true
            return
        }

        let n_ctx = Int(llama_n_ctx(context))
        let reserved = Int(maxNewTokens) + 16
        let maxPromptTokens = max(64, n_ctx - reserved)

        if tokens_list.count > maxPromptTokens {
            tokens_list = Array(tokens_list.suffix(maxPromptTokens))
        }

        let required = tokens_list.count + Int(maxNewTokens)
        if required > n_ctx {
            decodeFailed = true
            is_done = true
            return
        }

        llama_memory_clear(llama_get_memory(context), false)

        let batchLimit = max(1, Int(llama_n_batch(context)))
        var pos = 0
        while pos < tokens_list.count {
            llama_batch_clear(&batch)
            let chunkEnd = min(pos + batchLimit, tokens_list.count)
            for index in pos..<chunkEnd {
                let wantsLogits = index == tokens_list.count - 1
                guard llama_batch_add(
                    &batch,
                    capacity: batchCapacity,
                    tokens_list[index],
                    Int32(index),
                    [0],
                    wantsLogits
                ) else {
                    decodeFailed = true
                    is_done = true
                    return
                }
            }

            if llama_decode(context, batch) != 0 {
                decodeFailed = true
                is_done = true
                return
            }
            pos = chunkEnd
        }

        n_cur = Int32(tokens_list.count)
    }

    func completion_loop() -> String {
        if decodeFailed || batch.n_tokens == 0 {
            is_done = true
            return ""
        }

        let new_token_id = llama_sampler_sample(sampling, context, -1)

        if llama_vocab_is_eog(vocab, new_token_id) || n_decode >= maxNewTokens {
            is_done = true
            let new_token_str = flushTemporaryCharacters()
            return new_token_str
        }

        let new_token_cchars = token_to_piece(token: new_token_id)
        temporary_invalid_cchars.append(contentsOf: new_token_cchars)

        let new_token_str: String
        if let string = String(validatingUTF8: temporary_invalid_cchars + [0]) {
            temporary_invalid_cchars.removeAll()
            new_token_str = string
        } else {
            new_token_str = ""
        }

        n_decode += 1

        if n_cur >= llama_n_ctx(context) {
            decodeFailed = true
            is_done = true
            return new_token_str
        }

        llama_batch_clear(&batch)
        guard llama_batch_add(&batch, capacity: batchCapacity, new_token_id, n_cur, [0], true) else {
            decodeFailed = true
            is_done = true
            return new_token_str
        }
        n_cur += 1

        if llama_decode(context, batch) != 0 {
            decodeFailed = true
            is_done = true
        }

        return new_token_str
    }

    func bench(pp: Int, tg: Int, pl: Int, nr: Int = 1) -> String {
        var pp_avg: Double = 0
        var tg_avg: Double = 0

        var pp_std: Double = 0
        var tg_std: Double = 0

        for _ in 0..<nr {
            llama_batch_clear(&batch)

            let n_tokens = pp

            for i in 0..<n_tokens {
                _ = llama_batch_add(&batch, capacity: batchCapacity, 0, Int32(i), [0], false)
            }
            if batch.n_tokens > 0 {
                batch.logits[Int(batch.n_tokens) - 1] = 1
            }

            llama_memory_clear(llama_get_memory(context), false)

            let t_pp_start = DispatchTime.now().uptimeNanoseconds / 1000

            if llama_decode(context, batch) != 0 {
                print("llama_decode() failed during prompt")
            }
            llama_synchronize(context)

            let t_pp_end = DispatchTime.now().uptimeNanoseconds / 1000

            llama_memory_clear(llama_get_memory(context), false)

            let t_tg_start = DispatchTime.now().uptimeNanoseconds / 1000

            for i in 0..<tg {
                llama_batch_clear(&batch)

                for j in 0..<pl {
                    _ = llama_batch_add(&batch, capacity: batchCapacity, 0, Int32(i), [Int32(j)], true)
                }

                if llama_decode(context, batch) != 0 {
                    print("llama_decode() failed during text generation")
                }
                llama_synchronize(context)
            }

            let t_tg_end = DispatchTime.now().uptimeNanoseconds / 1000

            llama_memory_clear(llama_get_memory(context), false)

            let t_pp = Double(t_pp_end - t_pp_start) / 1_000_000.0
            let t_tg = Double(t_tg_end - t_tg_start) / 1_000_000.0

            let speed_pp = Double(pp) / t_pp
            let speed_tg = Double(pl * tg) / t_tg

            pp_avg += speed_pp
            tg_avg += speed_tg

            pp_std += speed_pp * speed_pp
            tg_std += speed_tg * speed_tg

            print("pp \(speed_pp) t/s, tg \(speed_tg) t/s")
        }

        pp_avg /= Double(nr)
        tg_avg /= Double(nr)

        if nr > 1 {
            pp_std = sqrt(pp_std / Double(nr - 1) - pp_avg * pp_avg * Double(nr) / Double(nr - 1))
            tg_std = sqrt(tg_std / Double(nr - 1) - tg_avg * tg_avg * Double(nr) / Double(nr - 1))
        } else {
            pp_std = 0
            tg_std = 0
        }

        let model_desc = model_info()
        let model_size = String(format: "%.2f GiB", Double(llama_model_size(model)) / 1024.0 / 1024.0 / 1024.0)
        let model_n_params = String(format: "%.2f B", Double(llama_model_n_params(model)) / 1e9)
        let backend = "Metal"
        let pp_avg_str = String(format: "%.2f", pp_avg)
        let tg_avg_str = String(format: "%.2f", tg_avg)
        let pp_std_str = String(format: "%.2f", pp_std)
        let tg_std_str = String(format: "%.2f", tg_std)

        var result = ""

        result += String("| model | size | params | backend | test | t/s |\n")
        result += String("| --- | --- | --- | --- | --- | --- |\n")
        result += String("| \(model_desc) | \(model_size) | \(model_n_params) | \(backend) | pp \(pp) | \(pp_avg_str) ± \(pp_std_str) |\n")
        result += String("| \(model_desc) | \(model_size) | \(model_n_params) | \(backend) | tg \(tg) | \(tg_avg_str) ± \(tg_std_str) |\n")

        return result
    }

    func clear() {
        tokens_list.removeAll()
        temporary_invalid_cchars.removeAll()
        decodeFailed = false
        is_done = false
        n_decode = 0
        n_cur = 0
        llama_memory_clear(llama_get_memory(context), true)
        llama_batch_clear(&batch)
    }

    func generateComplete(prompt: String, maxTokens: Int32 = 256) throws -> String {
        maxNewTokens = max(16, maxTokens)
        clear()
        completion_init(text: prompt)
        if decodeFailed {
            throw LlamaError.decodeFailed
        }
        var output = ""
        while !is_done {
            output += completion_loop()
            if decodeFailed { break }
        }
        let trimmed = output.trimmingCharacters(in: .whitespacesAndNewlines)
        if decodeFailed, trimmed.isEmpty {
            throw LlamaError.decodeFailed
        }
        return trimmed
    }

    private func flushTemporaryCharacters() -> String {
        guard !temporary_invalid_cchars.isEmpty else { return "" }
        let text = String(cString: temporary_invalid_cchars + [0])
        temporary_invalid_cchars.removeAll()
        return text
    }

    private func tokenize(text: String) -> [llama_token] {
        let utf8Count = text.utf8.count
        var capacity = max(256, utf8Count + 64)

        while capacity <= 1_048_576 {
            let tokens = UnsafeMutablePointer<llama_token>.allocate(capacity: capacity)
            defer { tokens.deallocate() }

            let tokenCount = llama_tokenize(
                vocab,
                text,
                Int32(utf8Count),
                tokens,
                Int32(capacity),
                false,
                false
            )

            if tokenCount == Int32.min {
                return []
            }
            if tokenCount < 0 {
                capacity = max(capacity * 2, Int(-tokenCount))
                continue
            }
            if tokenCount == 0 {
                return []
            }
            return Array(UnsafeBufferPointer(start: tokens, count: Int(tokenCount)))
        }

        return []
    }

    private func token_to_piece(token: llama_token) -> [CChar] {
        var bufferSize = 8
        while bufferSize <= 4096 {
            let result = UnsafeMutablePointer<Int8>.allocate(capacity: bufferSize)
            result.initialize(repeating: Int8(0), count: bufferSize)
            defer { result.deallocate() }

            let byteCount = llama_token_to_piece(vocab, token, result, Int32(bufferSize), 0, false)
            if byteCount >= 0 {
                return Array(UnsafeBufferPointer(start: result, count: Int(byteCount)))
            }
            bufferSize = max(bufferSize * 2, Int(-byteCount))
        }
        return []
    }
}
#endif
