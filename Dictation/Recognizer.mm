#import "Recognizer.h"
#include <onnxruntime/onnxruntime_cxx_api.h>
#include <memory>

static void reportError(NSError **outError, const std::exception &error) {
    if (outError) {
        *outError = [NSError errorWithDomain:@"BurmeseSpeech.Inference" code:1
                                    userInfo:@{NSLocalizedDescriptionKey: [NSString stringWithUTF8String:error.what()] ?: @"Recognition failed."}];
    }
}

@implementation Recognizer {
    // Release the session before its environment.
    NSData *_mappedGraph;
    std::unique_ptr<Ort::Env> _environment;
    std::unique_ptr<Ort::Session> _session;
}
- (instancetype)initWithModel:(NSString *)path error:(NSError **)error {
    if ((self = [super init])) {
        try {
            _environment = std::make_unique<Ort::Env>(ORT_LOGGING_LEVEL_WARNING, "BurmeseSpeech");
            Ort::SessionOptions options;
            options.SetIntraOpNumThreads(2);
            // Keep weights file-backed for the shorter memory budget of a keyboard extension.
            _mappedGraph = [NSData dataWithContentsOfFile:path options:NSDataReadingMappedAlways error:error];
            if (!_mappedGraph) return nil;
            options.SetGraphOptimizationLevel(GraphOptimizationLevel::ORT_DISABLE_ALL);
            options.DisableCpuMemArena();
            options.DisableMemPattern();
            options.AddConfigEntry("session.load_model_format", "ORT");
            options.AddConfigEntry("session.use_ort_model_bytes_directly", "1");
            options.AddConfigEntry("session.use_ort_model_bytes_for_initializers", "1");
            options.AddConfigEntry("session.disable_prepacking", "1");
            _session = std::make_unique<Ort::Session>(*_environment, _mappedGraph.bytes, _mappedGraph.length, options);
        } catch (const std::exception &exception) {
            reportError(error, exception);
            return nil;
        }
    }
    return self;
}

- (NSArray<NSNumber *> *)frameIDsForSamples:(NSData *)samples error:(NSError **)error {
    try {
        int64_t length = static_cast<int64_t>(samples.length / sizeof(float));
        int64_t shape[] = {1, length};
        auto memory = Ort::MemoryInfo::CreateCpu(OrtArenaAllocator, OrtMemTypeDefault);
        // Run reads this input synchronously. NSData owns the bytes throughout the call.
        auto input = Ort::Value::CreateTensor<float>(memory, (float *)samples.bytes, length, shape, 2);
        const char *inputs[] = {"audio"}, *outputs[] = {"ids"};
        auto result = _session->Run(Ort::RunOptions{nullptr}, inputs, &input, 1, outputs, 1);
        auto &tensor = result.at(0);
        auto count = tensor.GetTensorTypeAndShapeInfo().GetElementCount();
        auto ids = tensor.GetTensorData<int64_t>();
        NSMutableArray *frames = [NSMutableArray arrayWithCapacity:count];
        for (size_t i = 0; i < count; ++i) [frames addObject:@(ids[i])];
        return frames;
    } catch (const std::exception &exception) {
        reportError(error, exception);
        return nil;
    }
}
@end
