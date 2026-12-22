#pragma once
#include <CommonCrypto/CommonDigest.h>
#include <os/proc.h>
#include <string_view>
#include <sys/mman.h>
#include "dot.hpp"
#include "workspace.hpp"

namespace nara {
// The process can also have an ORT environment for offline dictation. The
// speech allocator must be unregistered even when session setup throws.
struct Registration {
    Workspace pool;
    Ort::Env &env;
    explicit Registration(Ort::Env &owner) : env(owner) { env.RegisterAllocator(&pool); }
    ~Registration() {
        auto &api = Ort::GetApi();
        if (auto status = api.UnregisterAllocator(env, pool.info))
            api.ReleaseStatus(status);
    }
};

inline NSData *verifiedMapping(NSURL *url, NSString *expected) {
    NSData *data = [NSData dataWithContentsOfURL:url options:NSDataReadingMappedAlways error:nullptr];
    if (!data.length || data.length > 100 << 20)
        throw std::runtime_error("Invalid keyboard model");
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(data.bytes, static_cast<CC_LONG>(data.length), digest);
    NSMutableString *hex = [NSMutableString string];
    for (auto byte : digest)
        [hex appendFormat:@"%02x", byte];
    if (![hex isEqualToString:expected])
        throw std::runtime_error("Keyboard model changed");
    return data;
}

// Mappings, operator registrations and scratch storage outlive both sessions.
struct Runtime {
    Registration allocator;
    Extension extension;
    __strong NSData *encoderMap, *decoderMap;

    Runtime(Ort::Env &env, NSURL *cache, NSArray<NSString *> *hashes) : allocator(env) {
        if (hashes.count != 2)
            throw std::runtime_error("Missing model checksums");
        encoderMap = verifiedMapping([cache URLByAppendingPathComponent:@"encoder.ort"], hashes[0]);
        decoderMap = verifiedMapping([cache URLByAppendingPathComponent:@"decoder.ort"], hashes[1]);
    }

    void configure(Ort::SessionOptions &options) {
        options.Add(extension.domain);
        options.DisableCpuMemArena();
        options.AddConfigEntry("session.use_env_allocators", "1");
        options.AddConfigEntry("session.disable_prepacking", "1");
        options.AddConfigEntry("session.use_ort_model_bytes_directly", "1");
        options.AddConfigEntry("session.use_ort_model_bytes_for_initializers", "1");
        options.SetGraphOptimizationLevel(ORT_DISABLE_ALL);
    }
};

// Use the same sorted CMUdict entries without parsing the large JS string.
inline void installDictionary(JSContext *context, NSURL *resources) {
    NSData *dictionary = [NSData dataWithContentsOfURL:[resources URLByAppendingPathComponent:@"pack/english.js"]
                                               options:NSDataReadingMappedAlways
                                                 error:nullptr];
    if (!dictionary.length)
        throw std::runtime_error("Missing dictionary");
    context[@"pronunciation"] = ^NSString *(NSString *word) {
      std::string_view table((const char *)dictionary.bytes, dictionary.length);
      std::string_view key(word.UTF8String);
      // The build verifies that the JS string escapes only tabs and newlines.
      size_t left = table.find('"') + 1, right = table.rfind('"');
      if (!left || right == std::string_view::npos)
          return nil;
      while (left < right) {
          size_t mid = (left + right) / 2;
          size_t prev = table.rfind("\\n", mid - 2);
          size_t start = prev == std::string_view::npos ? left : prev + 2;
          size_t tab = table.find("\\t", start), end = table.find("\\n", tab);
          if (tab == std::string_view::npos || end == std::string_view::npos)
              break;
          auto entry = table.substr(start, tab - start);
          if (key < entry)
              right = start;
          else if (key > entry)
              left = end + 2;
          else
              return [[NSString alloc] initWithBytes:table.data() + tab + 2
                                              length:end - tab - 2
                                            encoding:NSUTF8StringEncoding];
      }
      return nil;
    };
}
} // namespace nara
