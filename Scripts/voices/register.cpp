#define ORT_API_MANUAL_INIT
#include "dot.hpp"
extern "C" OrtStatus *RegisterCustomOps(OrtSessionOptions *opt, const OrtApiBase *base) {
    auto api = base->GetApi(ORT_API_VERSION);
    Ort::InitApi(api);
    static nara::Extension ext;
    return api->AddCustomOpDomain(opt, ext.domain);
}
