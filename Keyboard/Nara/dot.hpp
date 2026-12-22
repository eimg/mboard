#pragma once
#include <arm_neon.h>
#include <onnxruntime/onnxruntime_cxx_api.h>
namespace nara {
struct Job {
    const int8_t *x, *weights;
    const float *scale;
    const int32_t *bias;
    int8_t *out;
    int frames, channels, width, dilation;
    __attribute__((target("dotprod"))) void tile(int start) const {
        // Pack eight time positions in 4-channel groups, padding only at signal edges.
        alignas(64) int32_t a[11 * 256 * 8 / 4];
        for (int tap = 0; tap < width; tap++) {
            int pos = start + (tap - width / 2) * dilation;
            for (int r = 0; r < 8; r++) {
                int32_t *dst = a + tap * channels * 2 + r;
                if (pos + r >= 0 && pos + r < frames) {
                    auto src = x + (pos + r) * channels;
                    for (int k = 0; k < channels / 4; k++)
                        __builtin_memcpy(dst + k * 8, src + k * 4, 4);
                } else
                    for (int k = 0; k < channels / 4; k++)
                        dst[k * 8] = 0;
            }
        }
        for (int c = 0; c < channels; c += 8) {
            auto b = weights + c * channels * width;
            int32x4_t lo[8], hi[8];
#pragma clang loop unroll(full)
            for (int r = 0; r < 8; r++) {
                lo[r] = vld1q_s32(bias + c);
                hi[r] = vld1q_s32(bias + c + 4);
            }
            for (int k = 0; k < channels * width / 4; k++, b += 32) {
                auto w0 = vld1q_s8(b), w1 = vld1q_s8(b + 16);
                auto x0 = vreinterpretq_s8_s32(vld1q_s32(a + k * 8)),
                     x1 = vreinterpretq_s8_s32(vld1q_s32(a + k * 8 + 4));
#define ACC(r, v, l)                                                                                         \
    lo[r] = vdotq_laneq_s32(lo[r], w0, v, l);                                                                \
    hi[r] = vdotq_laneq_s32(hi[r], w1, v, l)
                ACC(0, x0, 0);
                ACC(1, x0, 1);
                ACC(2, x0, 2);
                ACC(3, x0, 3);
                ACC(4, x1, 0);
                ACC(5, x1, 1);
                ACC(6, x1, 2);
                ACC(7, x1, 3);
#undef ACC
            }
            auto s0 = vld1q_f32(scale + c), s1 = vld1q_f32(scale + c + 4);
#pragma clang loop unroll(full)
            for (int r = 0; r < 8; r++) {
                if (start + r < frames) {
                    auto l = vcvtnq_s32_f32(vmulq_f32(vcvtq_f32_s32(lo[r]), s0));
                    auto h = vcvtnq_s32_f32(vmulq_f32(vcvtq_f32_s32(hi[r]), s1));
                    vst1_s8(out + (start + r) * channels + c,
                            vqmovn_s16(vcombine_s16(vqmovn_s32(l), vqmovn_s32(h))));
                }
            }
        }
    }
};
struct Kernel {
    int dilation;
    explicit Kernel(const OrtKernelInfo *info)
        : dilation(static_cast<int>(Ort::ConstKernelInfo(info).GetAttribute<int64_t>("dilation"))) {}
    void Compute(OrtKernelContext *raw) {
        Ort::KernelContext ctx(raw);
        auto x = ctx.GetInput(0), w = ctx.GetInput(1), s = ctx.GetInput(2), b = ctx.GetInput(3);
        auto shape = x.GetTensorTypeAndShapeInfo().GetShape();
        auto ws = w.GetTensorTypeAndShapeInfo().GetShape();
        auto c = shape.at(2), k = ws.at(1);
        if ((c != 128 && c != 256) || k > 11 || k < 1 || ws != std::vector<int64_t>{c / 8, k, c / 4, 8, 4} ||
            shape[0] != 1 || s.GetTensorTypeAndShapeInfo().GetElementCount() != c ||
            b.GetTensorTypeAndShapeInfo().GetElementCount() != c)
            throw std::runtime_error("unexpected decoder shape");
        auto y = ctx.GetOutput(0, shape);
        Job job{x.GetTensorData<int8_t>(),
                w.GetTensorData<int8_t>(),
                s.GetTensorData<float>(),
                b.GetTensorData<int32_t>(),
                y.GetTensorMutableData<int8_t>(),
                int(shape[1]),
                static_cast<int>(c),
                static_cast<int>(k),
                dilation};
        ctx.ParallelFor([](void *arg, size_t i) { static_cast<Job *>(arg)->tile(int(i) * 8); },
                        (job.frames + 7) / 8, 0, &job);
    }
};
struct Op : Ort::CustomOpBase<Op, Kernel> {
    void *CreateKernel(const OrtApi &, const OrtKernelInfo *info) const { return new Kernel(info); }
    const char *GetName() const { return "DotConv"; }
    size_t GetInputTypeCount() const { return 4; }
    size_t GetOutputTypeCount() const { return 1; }
    ONNXTensorElementDataType GetInputType(size_t i) const {
        return i == 2   ? ONNX_TENSOR_ELEMENT_DATA_TYPE_FLOAT
               : i == 3 ? ONNX_TENSOR_ELEMENT_DATA_TYPE_INT32
                        : ONNX_TENSOR_ELEMENT_DATA_TYPE_INT8;
    }
    ONNXTensorElementDataType GetOutputType(size_t) const { return ONNX_TENSOR_ELEMENT_DATA_TYPE_INT8; }
};
struct Extension {
    Op op;
    Ort::CustomOpDomain domain{"voice.lab"};
    Extension() { domain.Add(&op); }
};
} // namespace nara
