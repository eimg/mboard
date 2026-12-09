// SPDX-License-Identifier: Apache-2.0
// Nara contributors' inference recipe, adapted for iOS and ONNX Runtime.
#import "NaraRecognizer.h"
#include "NaraDecoder.hpp"
#include <onnxruntime_cxx_api.h>
#include <memory>

namespace {
char32_t scalar(NSString *text) {
    NSData *data = [text dataUsingEncoding:NSUTF32LittleEndianStringEncoding];
    char32_t value = 0;
    if (data.length == sizeof(value)) memcpy(&value,data.bytes,sizeof(value));
    return value;
}
void fail(NSError **error, const std::exception &e) {
    if (error) *error = [NSError errorWithDomain:@"MSpeech.Nara" code:1
        userInfo:@{NSLocalizedDescriptionKey:[NSString stringWithUTF8String:e.what()]}];
}
size_t chunkEnd(const float *audio, size_t start, size_t count) {
    size_t limit = std::min(start+160000,count);
    if (limit == count) return count;
    size_t end = limit;
    double quietest = INFINITY;
    for (size_t i=limit-32000; i<=limit-3200; i+=320) {
        double energy = 0;
        for (size_t j=i; j<i+3200; ++j) energy += double(audio[j])*audio[j];
        if (energy < quietest) { quietest = energy; end = std::max(start+128000,i+1600); }
    }
    return count-end < 4000 ? count : end;
}
}

@implementation NaraRecognizer {
    std::unique_ptr<Ort::Env> _environment;
    std::unique_ptr<Ort::Session> _session;
    NSData *_mappedLM;
    nara::LanguageModel _lm;
    std::vector<char32_t> _characters;
}

- (instancetype)initWithDirectory:(NSString *)directory error:(NSError **)error {
    if ((self = [super init])) {
        try {
            NSURL *folder = [NSURL fileURLWithPath:directory isDirectory:YES];
            NSData *config = [NSData dataWithContentsOfURL:[folder URLByAppendingPathComponent:@"sar.json"]];
            NSDictionary *metadata = config ? [NSJSONSerialization JSONObjectWithData:config options:0 error:nil] : nil;
            if (![metadata[@"checkpoint"] isEqual:@"run3-step_6000"] || [metadata[@"vocabSize"] intValue] != 9865)
                throw std::runtime_error("Incompatible Nara configuration.");
            _characters.resize(9865);
            for (NSString *key in metadata[@"id2char"]) _characters.at(key.integerValue) = scalar(metadata[@"id2char"][key]);

            _mappedLM = [NSData dataWithContentsOfURL:[folder URLByAppendingPathComponent:@"language.lm"]
                                              options:NSDataReadingMappedAlways error:nil];
            const auto *bytes = static_cast<const uint8_t *>(_mappedLM.bytes);
            if (_mappedLM.length < 12 || memcmp(bytes,"NARALM01",8)) throw std::runtime_error("Invalid Nara language model.");
            uint32_t length;
            memcpy(&length,bytes+8,4);
            if (length > _mappedLM.length-12) throw std::runtime_error("Invalid Nara LM header.");
            NSData *headerData = [NSData dataWithBytes:bytes+12 length:length];
            NSDictionary *header = [NSJSONSerialization JSONObjectWithData:headerData options:0 error:nil];
            NSArray *words = header[@"vocab"];
            if ([header[@"keyWidth"] intValue] != 1 || words.count > 256 || [header[@"blocks"] count] != 6 ||
                [words indexOfObject:@"<s>"] == NSNotFound || [words indexOfObject:@"<unk>"] == NSNotFound)
                throw std::runtime_error("Incompatible Nara language model.");
            _lm.bos = [words indexOfObject:@"<s>"]; _lm.unknown = [words indexOfObject:@"<unk>"];
            for (NSUInteger i=0; i<words.count; ++i) _lm.vocab[scalar(words[i])] = i;
            _lm.records = bytes+12+length;
            size_t available = _mappedLM.length-12-length;
            for (NSDictionary *block in header[@"blocks"]) {
                size_t offset = [block[@"offset"] unsignedLongLongValue], count = [block[@"count"] unsignedLongLongValue];
                if (offset > available || count > (available-offset)/(_lm.blocks.size()+9))
                    throw std::runtime_error("Invalid Nara LM block.");
                _lm.blocks.push_back({offset,count});
            }
            _environment = std::make_unique<Ort::Env>(ORT_LOGGING_LEVEL_WARNING,"NaraSAR");
            Ort::SessionOptions options;
            options.SetIntraOpNumThreads(2);
            options.SetInterOpNumThreads(1);
            options.DisableCpuMemArena();
            options.AddConfigEntry("session.disable_prepacking","1");
            _session = std::make_unique<Ort::Session>(*_environment,
                [[folder URLByAppendingPathComponent:@"acoustic.onnx"] fileSystemRepresentation],options);
        } catch (const std::exception &e) { fail(error,e); return nil; }
    }
    return self;
}

- (NSString *)transcribe:(NSData *)samples cancelled:(BOOL (^)(void))cancelled error:(NSError **)error {
    try {
        const float *audio = static_cast<const float *>(samples.bytes);
        size_t count = samples.length/sizeof(float);
        NSMutableArray<NSString *> *parts = [NSMutableArray array];
        Ort::AllocatorWithDefaultOptions allocator;
        auto outputName = _session->GetOutputNameAllocated(0,allocator);
        const char *inputs[] = {"audio"}, *outputs[] = {outputName.get()};
        auto memory = Ort::MemoryInfo::CreateCpu(OrtArenaAllocator,OrtMemTypeDefault);
        for (size_t start=0, end; start<count; start=end) {
            if (cancelled()) throw std::runtime_error("Cancelled.");
            end = chunkEnd(audio,start,count);
            size_t length = end-start;
            double mean = std::accumulate(audio+start,audio+end,0.0)/length;
            double variance = 0;
            for (size_t i=start; i<end; ++i) variance += std::pow(audio[i]-mean,2);
            double divisor = std::sqrt(variance/length+1e-5);
            std::vector<float> normalized(length);
            for (size_t i=0; i<length; ++i) normalized[i] = (audio[start+i]-mean)/divisor;
            if (std::none_of(normalized.begin(),normalized.end(),[](float x){return std::abs(x)>1e-5;})) continue;
            int64_t shape[] = {1,static_cast<int64_t>(length)};
            auto input = Ort::Value::CreateTensor<float>(memory,normalized.data(),length,shape,2);
            auto output = _session->Run(Ort::RunOptions{nullptr},inputs,&input,1,outputs,1);
            auto dims = output[0].GetTensorTypeAndShapeInfo().GetShape();
            if (dims.size()!=3 || dims[0]!=1 || dims[1]<=0 || dims[2]!=_characters.size())
                throw std::runtime_error("Invalid Nara output shape.");
            auto text = nara::decode(output[0].GetTensorData<float>(),dims[1],_characters,_lm,cancelled);
            NSString *part = [[NSString alloc] initWithBytes:text.data() length:text.size()*4 encoding:NSUTF32LittleEndianStringEncoding];
            part = [part stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
            if (part.length) [parts addObject:part];
        }
        return [parts componentsJoinedByString:@" "];
    } catch (const std::exception &e) { fail(error,e); return nil; }
}
@end
