#import "Nara.h"
#import <JavaScriptCore/JavaScriptCore.h>
#include <onnxruntime/onnxruntime_cxx_api.h>
#include <algorithm>
#include <cmath>
#include <memory>
#include <vector>
#if defined(__arm64__) && (defined(KEYBOARD_NATIVE) || TARGET_OS_SIMULATOR)
#define NARA_MAPPED 1
#include "../Keyboard/Nara/Runtime.hpp"
#endif

namespace {
void require(bool valid) {
    if (!valid) throw std::runtime_error("Invalid Nara data");
}

void fail(NSError **error) {
    if (error) *error = [NSError errorWithDomain:@"MBoard.Nara" code:1 userInfo:nil];
}

Ort::Value vectorTensor(const Ort::MemoryInfo &memory, std::vector<float> &style) {
    int64_t shape[] = {1, (int64_t)style.size()};
    return Ort::Value::CreateTensor<float>(memory, style.data(), style.size(), shape, 2);
}

// A phrase holds channel-major token features. Expand only the current
// decoder window and its context, just as in the Android playback worker.
struct Phrase {
    std::vector<float> style, overlap;
    std::vector<int> frames;
    std::vector<Ort::Value> features;
    int position = 0;
    int64_t styleID = -1;
    float gain = 0;
    bool sentenceEnd;

    Phrase(Ort::Session &encoder, const Ort::MemoryInfo &memory, NSArray<NSNumber *> *ids,
           NSArray<NSNumber *> *values, bool last) : sentenceEnd(last) {
        require(ids.count > 0 && ids.count <= 508 && values.count == 256);
        std::vector<int64_t> tokens{0};
        for (NSNumber *number in ids) tokens.push_back(number.longLongValue);
        tokens.push_back(0);
        for (NSNumber *number in values) style.push_back(number.floatValue);
        int64_t shape[] = {1, (int64_t)tokens.size()};
        const char *names[] = {"tokens", "style"}, *outputs[] = {"durations", "prosody", "text"};
        Ort::Value inputs[] = {
            Ort::Value::CreateTensor<int64_t>(memory, tokens.data(), tokens.size(), shape, 2),
            vectorTensor(memory, style)
        };
        features = encoder.Run(Ort::RunOptions{nullptr}, names, inputs, 2, outputs, 3);
        require(features[0].GetTensorTypeAndShapeInfo().GetElementCount() == tokens.size());
        auto counts = features[0].GetTensorData<int64_t>();
        for (int i = 0; i < (int)tokens.size(); ++i) {
            require(counts[i] > 0 && counts[i] <= 6000 && frames.size() + counts[i] <= 6000);
            frames.insert(frames.end(), counts[i], i);
        }
    }

    void render(Ort::Session &decoder, const Ort::MemoryInfo &memory, int stride, std::vector<float> &output) {
        constexpr int hop = 600, fade = 240, context = 10;
        int length = (int)frames.size();
        int end = std::min(position + stride, length);
        int left = std::max(0, position - context), right = std::min(length, end + context);
        int width = right - left;
        auto expand = [&](int index, std::vector<float> &data) {
            auto shape = features[index].GetTensorTypeAndShapeInfo().GetShape();
            require(shape.size() == 3 && shape[0] == 1 && shape[1] > 0 && shape[2] == frames.back() + 1);
            auto source = features[index].GetTensorData<float>();
            data.resize(shape[1] * width);
            for (int c = 0; c < shape[1]; ++c) {
                for (int i = 0; i < width; ++i)
                    data[c * width + i] = source[c * shape[2] + frames[left + i]];
            }
            shape[2] = width;
            return Ort::Value::CreateTensor<float>(memory, data.data(), data.size(), shape.data(), 3);
        };
        std::vector<float> prosody, text;
        int64_t dims[] = {1};
        auto conditioning = styleID < 0 ? vectorTensor(memory, style)
            : Ort::Value::CreateTensor<int64_t>(memory, &styleID, 1, dims, 1);
        Ort::Value inputs[] = {std::move(conditioning), expand(1, prosody), expand(2, text)};
        const char *names[] = {styleID < 0 ? "style" : "style_id", "prosody", "text"}, *outputs[] = {"audio"};
        auto result = decoder.Run(Ort::RunOptions{nullptr}, names, inputs, 3, outputs, 1);
        require(result[0].GetTensorTypeAndShapeInfo().GetElementCount() == width * hop);
        auto audio = result[0].GetTensorMutableData<float>();
        int from = (position - left) * hop - (position ? fade : 0);
        int to = (end - left) * hop - (end < length ? fade : 0);
        for (int i = 0; i < (int)overlap.size(); ++i) {
            float t = float(i) / (2 * fade - 1);
            audio[from + i] = overlap[i] * (1 - t) + audio[from + i] * t;
        }
        if (end < length) overlap.assign(audio + to, audio + to + 2 * fade);
        output.insert(output.end(), audio + from, audio + to);
        position = end;
    }

    NSData *next(Ort::Session &decoder, const Ort::MemoryInfo &memory, int stride) {
        std::vector<float> audio;
        if (styleID >= 0) {
            // Up to 32 frames including context. Estimate gain across 34
            // frames so quiet opening syllables do not amplify later speech.
            render(decoder, memory, position ? 12 : 22, audio);
            if (!gain && position < frames.size()) render(decoder, memory, 12, audio);
        } else {
            render(decoder, memory, stride, audio);
        }
        if (!gain) {
            float peak = 0;
            for (float sample : audio) peak = std::max(peak, std::abs(sample));
            require(std::isfinite(peak) && peak > 0.0001f);
            gain = 28000 / peak;
            if (styleID >= 0) gain = std::min(gain, 58000.f);
        }
        NSMutableData *pcm = [NSMutableData dataWithLength:audio.size() * sizeof(int16_t)];
        auto samples = static_cast<int16_t *>(pcm.mutableBytes);
        for (size_t i = 0; i < audio.size(); ++i) {
            float value = audio[i] * gain;
            require(std::isfinite(value));
            samples[i] = (int16_t)std::clamp(value, -32768.f, 32767.f);
        }
        return pcm;
    }
};
}

@implementation Nara {
    std::unique_ptr<Ort::Env> _env;
#if NARA_MAPPED
    std::unique_ptr<nara::Runtime> _runtime;
#endif
    std::unique_ptr<Ort::Session> _encoder, _decoder;
    std::unique_ptr<Phrase> _phrase;
    JSValue *_prepare;
    NSArray *_styles;
    NSArray *_phrases;
    NSUInteger _index;
}

- (instancetype)initWithVoice:(NSURL *)folder resources:(NSURL *)resources
               keyboardCache:(NSURL *)cache hashes:(NSArray<NSString *> *)hashes error:(NSError **)error {
    if ((self = [super init])) {
        try {
            auto read = [](NSURL *url) {
                NSString *source = [NSString stringWithContentsOfURL:url encoding:NSUTF8StringEncoding error:nullptr];
                require(source != nil);
                return source;
            };
            // Only bundled code executes. Voice metadata and user text enter as values.
            JSContext *context = [JSContext new];
            for (NSString *file in (cache ? @[@"frontend.js"] : @[@"pack/english.js", @"frontend.js"])) {
                [context evaluateScript:read([resources URLByAppendingPathComponent:file])];
                require(!context.exception);
            }
#if NARA_MAPPED
            if (cache) nara::installDictionary(context, resources);
#else
            require(!cache);
#endif
            JSValue *factory = [context evaluateScript:@
                "(function(rules, metadata) {"
                " const phonemize = burmeseFrontend(JSON.parse(rules));"
                " const {centers, styles, vocab} = JSON.parse(metadata);"
                " return {styles, prepare(input) {"
                "   return readingPhrases(input, phonemize).map(({symbols, sentenceEnd}) => {"
                "     const ids = [...symbols.join(' ')].map(c => vocab[c]).filter(n => n != null);"
                "     const style = centers.reduce((a,b,i) => Math.abs(b-ids.length) < Math.abs(centers[a]-ids.length) ? i : a, 0);"
                "     return {ids, style, sentenceEnd};"
                "   }).filter(p => p.ids.length);"
                " }};"
                "})"];
            JSValue *frontend = [factory callWithArguments:@[
                read([resources URLByAppendingPathComponent:@"pack/rules.json"]),
                read([folder URLByAppendingPathComponent:@"voice.json"])]];
            _prepare = frontend[@"prepare"];
            _styles = [frontend[@"styles"] toArray];
            require(!context.exception && _prepare.isObject && _styles.count > 0);

            _env = std::make_unique<Ort::Env>(ORT_LOGGING_LEVEL_ERROR, "Nara");
            Ort::SessionOptions options;
            options.SetIntraOpNumThreads(3);
            options.SetInterOpNumThreads(1);
            options.DisableMemPattern();
            options.AddConfigEntry("session.intra_op.allow_spinning", "0");
#if NARA_MAPPED
            if (cache) {
                _runtime = std::make_unique<nara::Runtime>(*_env, cache, hashes);
                _runtime->configure(options);
                auto loadMapped = [&](NSData *data) {
                    return std::make_unique<Ort::Session>(*_env, data.bytes, data.length, options);
                };
                _encoder = loadMapped(_runtime->encoderMap);
                _decoder = loadMapped(_runtime->decoderMap);
#if !TARGET_OS_SIMULATOR
                require(os_proc_available_memory() >= (32ULL << 20));
#endif
                return self;
            }
#endif
            auto load = [&](NSString *name) {
                NSURL *path = [folder URLByAppendingPathComponent:name];
                return std::make_unique<Ort::Session>(*_env, path.fileSystemRepresentation, options);
            };
            _encoder = load(@"encoder.onnx");
            _decoder = load(@"decoder.onnx");
        } catch (const std::exception &) {
            fail(error);
            return nil;
        }
    }
    return self;
}

- (void)discardText {
    _phrases = nil;
    _phrase.reset();
    _index = 0;
}

- (NSData *)next:(NSString *)input wide:(BOOL)wide error:(NSError **)error {
    try {
        if (input) {
            [self discardText];
            _phrases = [[_prepare callWithArguments:@[input]] toArray];
            require(!_prepare.context.exception && _phrases != nil);
        }
        auto memory = Ort::MemoryInfo::CreateCpu(OrtArenaAllocator, OrtMemTypeDefault);
        if (!_phrase) {
            if (_index == _phrases.count) {
                [self discardText];
                return [NSData data];
            }
            NSDictionary *part = _phrases[_index++];
            NSUInteger style = [part[@"style"] unsignedIntegerValue];
            require(style < _styles.count);
            _phrase = std::make_unique<Phrase>(*_encoder, memory, part[@"ids"], _styles[style],
                                               [part[@"sentenceEnd"] boolValue]);
#if NARA_MAPPED
            if (_runtime) _phrase->styleID = style;
#endif
        }
        NSData *audio = _phrase->next(*_decoder, memory, wide ? 144 : 88);
        _phraseEnd = _phrase->position == _phrase->frames.size();
        _sentenceEnd = _phraseEnd && _phrase->sentenceEnd;
        if (_phraseEnd) _phrase.reset();
        return audio;
    } catch (const std::exception &) {
        [self discardText];
        fail(error);
        return nil;
    }
}
@end
