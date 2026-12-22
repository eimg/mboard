#pragma once
#include <mutex>
#include <map>
namespace nara {
/// Best-fit scratch space shared by sequential encoder and decoder runs.
/// Reserve address space up front and charge new pages only on first use.
struct Workspace : OrtAllocator {
    Ort::MemoryInfo info = Ort::MemoryInfo::CreateCpu(OrtDeviceAllocator, OrtMemTypeDefault);
    std::mutex guard;
    size_t high = 0;
    static constexpr size_t capacity = 30 << 20;
    char *slab = (char *)mmap(nullptr, capacity, PROT_READ | PROT_WRITE, MAP_ANON | MAP_PRIVATE, -1, 0);
    std::map<char *, size_t> gaps{{slab, capacity}};
    ~Workspace() { munmap(slab, capacity); }
    Workspace() : OrtAllocator{} {
        if (slab == MAP_FAILED)
            throw std::bad_alloc();
        version = ORT_API_VERSION;
        Alloc = Reserve = [](OrtAllocator *p, size_t bytes) -> void * {
            auto &a = *(Workspace *)p;
            std::lock_guard<std::mutex> lock(a.guard);
            if (bytes > capacity - 64)
                return nullptr;
            size_t n = (bytes + 127) & ~size_t(63);
            auto best = a.gaps.end();
            for (auto i = a.gaps.begin(); i != a.gaps.end(); ++i) {
                if (i->second >= n && (best == a.gaps.end() || i->second < best->second))
                    best = i;
            }
            if (best == a.gaps.end())
                return nullptr;
            auto [v, len] = *best;
            size_t top = size_t(v + n - a.slab);
#if !TARGET_OS_SIMULATOR
            // The visible keyboard received warnings near 15 MiB remaining.
            if (top > a.high && os_proc_available_memory() < top - a.high + (17 << 20))
                return nullptr;
#endif
            a.gaps.erase(best);
            if (len > n)
                a.gaps.emplace(v + n, len - n);

            a.high = std::max(a.high, top);
            *(size_t *)v = n;
            return v + 64;
        };
        Free = [](OrtAllocator *p, void *x) {
            if (!x)
                return;
            auto &a = *(Workspace *)p;
            std::lock_guard<std::mutex> lock(a.guard);
            char *v = (char *)x - 64;
            size_t n = *(size_t *)v;

            auto it = a.gaps.lower_bound(v);
            if (it != a.gaps.end() && it->first == v + n) {
                n += it->second;
                it = a.gaps.erase(it);
            }
            if (it != a.gaps.begin()) {
                --it;
                if (it->first + it->second == v) {
                    it->second += n;
                    return;
                }
            }
            a.gaps.emplace(v, n);
        };
        Info = [](const OrtAllocator *p) -> const OrtMemoryInfo * { return ((const Workspace *)p)->info; };
    }
};
} // namespace nara
