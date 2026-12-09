#import "RajRecognizer.h"
#include <llama.h>
#include <mtmd-helper.h>
#include <memory>
#include <stdexcept>
#include <string>
#include <vector>

// Keep model prompts and inference diagnostics out of device logs.
static void discardModelLog(enum ggml_log_level, const char *, void *) {}

static void reportError(NSError **outError, const std::exception &error) {
    if (outError) {
        *outError = [NSError errorWithDomain:@"BurmeseSpeech.Raj" code:1
                                    userInfo:@{NSLocalizedDescriptionKey: [NSString stringWithUTF8String:error.what()]}];
    }
}

@implementation RajRecognizer {
    llama_model *_model;
    mtmd_context *_encoder;
}

- (instancetype)initWithModel:(NSString *)modelPath projector:(NSString *)encoderPath error:(NSError **)error {
    if ((self = [super init])) {
        try {
            static dispatch_once_t once;
            dispatch_once(&once, ^{
                llama_log_set(discardModelLog, nullptr);
                mtmd_helper_log_set(discardModelLog, nullptr);
                llama_backend_init();
            });
            auto params = llama_model_default_params();
            ggml_backend_dev_t cpuOnly[] = {nullptr};
            params.devices = cpuOnly;
            params.n_gpu_layers = 0;
            // Keep weights file-backed instead of making another full CPU-repacked copy.
            params.use_extra_bufts = false;
            _model = llama_model_load_from_file(modelPath.fileSystemRepresentation, params);
            if (!_model) throw std::runtime_error("Cannot load the Raj decoder.");
            auto audio = mtmd_context_params_default();
            audio.use_gpu = false;
            audio.warmup = false;
            audio.n_threads = 4;
            _encoder = mtmd_init_from_file(encoderPath.fileSystemRepresentation, _model, audio);
            if (!_encoder || mtmd_get_audio_sample_rate(_encoder) != 16000)
                throw std::runtime_error("Cannot load the Raj 16 kHz audio encoder.");
        } catch (const std::exception &e) { reportError(error, e); return nil; }
    }
    return self;
}

- (void)dealloc {
    if (_encoder) mtmd_free(_encoder);
    if (_model) llama_model_free(_model);
}

- (NSString *)transcribe:(NSData *)samples cancelled:(BOOL (^)(void))cancelled error:(NSError **)error {
    try {
        if (cancelled()) throw std::runtime_error("Cancelled.");
        auto params = llama_context_default_params();
        params.n_ctx = 1536;  // 20 s capture limit plus up to 1100 generated tokens
        params.n_batch = 128;
        params.n_ubatch = 128;
        params.n_threads = 4;
        params.n_threads_batch = 4;
        params.offload_kqv = false;
        params.op_offload = false;
        // A fresh context per phrase prevents previous audio or text entering the next prompt.
        std::unique_ptr<llama_context, decltype(&llama_free)> ctx(llama_init_from_model(_model, params), llama_free);
        if (!ctx) throw std::runtime_error("Cannot create the Raj inference context.");
        mtmd::bitmap_ptr audio(mtmd_bitmap_init_from_audio(samples.length / sizeof(float), (const float *)samples.bytes));
        if (!audio) throw std::runtime_error("Cannot prepare Raj audio.");
        // Raj's published empty-system Qwen template. mtmd supplies the audio boundary tokens.
        std::string prompt = std::string("<|im_start|>system\n<|im_end|>\n<|im_start|>user\n")
            + mtmd_get_marker(_encoder) + "<|im_end|>\n<|im_start|>assistant\n";
        mtmd_input_text input{prompt.data(), prompt.size(), false, true};
        mtmd::input_chunks_ptr chunks(mtmd_input_chunks_init());
        const mtmd_bitmap *media[] = {audio.get()};
        if (!chunks || mtmd_tokenize(_encoder, chunks.get(), &input, media, 1) != 0)
            throw std::runtime_error("Cannot tokenize Raj audio.");
        llama_pos position = 0;
        if (mtmd_helper_eval_chunks(_encoder, ctx.get(), chunks.get(), 0, 0, params.n_batch, true, &position) != 0)
            throw std::runtime_error("Raj audio encoding failed.");

        const llama_vocab *vocab = llama_model_get_vocab(_model);
        std::unique_ptr<llama_sampler, decltype(&llama_sampler_free)> sampler(llama_sampler_init_greedy(), llama_sampler_free);
        std::string result;
        std::vector<char> piece(128);
        for (int step = 0; step < 1100; ++step) {
            if (cancelled()) throw std::runtime_error("Cancelled.");
            llama_token token = llama_sampler_sample(sampler.get(), ctx.get(), -1);
            if (llama_vocab_is_eog(vocab, token)) {
                NSString *text = [[NSString alloc] initWithBytes:result.data() length:result.size() encoding:NSUTF8StringEncoding];
                if (!text) throw std::runtime_error("Raj returned invalid text.");
                return text;
            }
            int length = llama_token_to_piece(vocab, token, piece.data(), (int)piece.size(), 0, true);
            if (length < 0) {
                piece.resize(-length);
                length = llama_token_to_piece(vocab, token, piece.data(), (int)piece.size(), 0, true);
            }
            if (length < 0) throw std::runtime_error("Invalid Raj token.");
            result.append(piece.data(), length);
            if (llama_decode(ctx.get(), llama_batch_get_one(&token, 1)) != 0)
                throw std::runtime_error("Raj decoding failed.");
        }
        throw std::runtime_error("Raj reached its transcript limit.");
    } catch (const std::exception &e) { reportError(error, e); return nil; }
}
@end
