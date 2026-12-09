// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Nara contributors. Native port of sar_decoder.py and sar_syllables.py.
#pragma once
#include <algorithm>
#include <array>
#include <cmath>
#include <cstring>
#include <map>
#include <numeric>
#include <set>
#include <stdexcept>
#include <string>
#include <string_view>
#include <vector>

namespace nara {
using Text = std::u32string;
inline bool contains(std::u32string_view set, char32_t ch) { return set.find(ch) != std::u32string_view::npos; }
inline bool base(char32_t c) {
    return (c >= U'က' && c <= U'အ') || (c >= U'ဣ' && c <= U'ဪ') ||
        c == U'ဿ' || (c >= U'ၐ' && c <= U'ၙ');
}
inline bool onset(char32_t c) { return base(c) || contains(U"၌၍၎၏", c); }
inline bool medial(char32_t c) { return contains(U"ျြွှ", c); }
inline bool tone(char32_t c) { return c == U'့' || c == U'း'; }
inline bool feasible(const Text &s) {
    if (s.empty() || s.size() > 10 || !onset(s.front())) return false;
    char32_t lastMedial = 0;
    int asats = 0;
    for (size_t i = 1; i < s.size(); ++i) {
        const auto c = s[i], prev = s[i-1];
        if ((prev == c && contains(U"ါာိီုူေဲံ့းျြွှ်္", c)) || (prev == U'်' && onset(c))) return false;
        for (auto group : {U"ုူ", U"ိီ", U"ာါ", U"ေဲ"})
            if (contains(group, prev) && contains(group, c)) return false;
        if (medial(c)) {
            if (c <= lastMedial) return false;
            lastMedial = c;
        }
        if (c == U'်') {
            if (++asats > 2) return false;
            // Upstream searches each prefix ending at an asat for a legal asat.
            if (asats == 1) {
                size_t j = i;
                if (j && tone(s[j-1])) --j;
                if (j && contains(U"ာါ", s[j-1])) continue;
                while (j && medial(s[j-1])) --j;
                if (!j || !base(s[j-1])) return false;
            }
        }
    }
    return true;
}
using Syllable = std::pair<Text, bool>;
using Gate = std::set<Syllable>;
inline bool done(const Syllable &state) {
    const auto &s = state.first;
    if (s.empty()) return true;
    if (s.back() == U'္') return false;
    if (state.second) {
        size_t i = 1;
        while (i < s.size() && medial(s[i])) ++i;
        if (i < s.size() && s[i] == U'်' &&
            (i+1 == s.size() || (i+2 == s.size() && tone(s.back())))) return false;
    }
    return true; // Only feasible prefixes are retained.
}
inline Gate step(const Gate &states, char32_t c) {
    Gate next;
    if (!onset(c) && !(c >= U'ါ' && c <= U'ှ')) {
        if (std::any_of(states.begin(), states.end(), done))
            next.emplace(Text(), contains(U" \t\n\r\u00a0\u200b။၊", c));
        return next;
    }
    for (const auto &state : states) {
        auto grown = state.first + c;
        if (feasible(grown)) next.emplace(std::move(grown), state.second);
        if (done(state) && onset(c)) next.emplace(Text(1,c), state.first.empty() && state.second);
    }
    return next;
}

struct Block { size_t offset, count; };
struct LanguageModel {
    const uint8_t *records;
    std::vector<Block> blocks;
    std::map<char32_t,uint8_t> vocab;
    uint8_t bos, unknown;

    // Keys in this pinned 6-gram model are sorted sequences of one-byte token IDs.
    bool lookup(const std::string &key, float &score, float &backoff) const {
        const auto &block = blocks.at(key.size()-1);
        size_t low = 0, high = block.count;
        while (low < high) {
            size_t mid = low + (high-low)/2;
            const auto *record = records + block.offset + mid * (key.size()+8);
            int order = memcmp(record, key.data(), key.size());
            if (order < 0) low = mid+1;
            else if (order > 0) high = mid;
            else {
                memcpy(&score, record + key.size(), 4);
                memcpy(&backoff, record + key.size()+4, 4);
                return true;
            }
        }
        return false;
    }

    double advance(std::string &state, char32_t ch) const {
        auto it = vocab.find(ch == U' ' ? U'▁' : ch);
        char token = static_cast<char>(it == vocab.end() ? unknown : it->second);
        std::string context = state;
        double adjustment = 0;
        float score, backoff;
        while (!lookup(context + token, score, backoff)) {
            if (context.empty()) throw std::runtime_error("Missing Nara LM unigram.");
            if (lookup(context, score, backoff)) adjustment += backoff;
            context.erase(0,1);
        }
        state += token;
        if (state.size() > 5) state.erase(0,1);
        return adjustment + score;
    }
};

inline double logSum(double a, double b) {
    if (a == -INFINITY) return b;
    if (b == -INFINITY) return a;
    return std::max(a,b) + std::log1p(std::exp(-std::abs(a-b)));
}

struct Beam {
    Text prefix;
    double blank = -INFINITY, nonblank = -INFINITY, language = 0;
    std::string context;
    Gate gate;
    double rank() const { return logSum(blank, nonblank) + 0.6 * language; }
};

inline Text decode(const float *logits, size_t frames, const std::vector<char32_t> &characters,
                   const LanguageModel &lm, BOOL (^cancelled)(void)) {
    std::vector<Beam> beams(1);
    beams[0].blank = 0;
    beams[0].context.assign(1, static_cast<char>(lm.bos));
    beams[0].gate.emplace(Text(), true);
    std::vector<size_t> indices(characters.size());
    for (size_t frame = 0; frame < frames; ++frame) {
        if (cancelled()) throw std::runtime_error("Cancelled.");
        const float *row = logits + frame * indices.size();
        if (!std::all_of(row,row+indices.size(),[](float x){return std::isfinite(x);}))
            throw std::runtime_error("Invalid Nara logits.");
        std::iota(indices.begin(), indices.end(), 0);
        std::partial_sort(indices.begin(), indices.begin()+10, indices.end(), [&](size_t a,size_t b) {
            return row[a] == row[b] ? a < b : row[a] > row[b];
        });
        std::vector<Beam> next;
        std::map<Text,size_t> positions;
        auto target = [&](const Text &prefix, const std::string &context, const Gate &gate, double language) -> Beam& {
            auto place = positions.emplace(prefix,next.size());
            if (place.second) {
                Beam beam;
                beam.prefix = prefix; beam.context = context; beam.gate = gate; beam.language = language;
                next.push_back(std::move(beam));
            }
            return next[place.first->second];
        };
        for (const Beam &beam : beams) {
            const double total = logSum(beam.blank,beam.nonblank);
            for (size_t i = 0; i < 10; ++i) {
                size_t token = indices[i];
                double lp = static_cast<double>(row[token]) - row[indices[0]];
                if (!token) {
                    auto &same = target(beam.prefix,beam.context,beam.gate,beam.language);
                    same.blank = logSum(same.blank,total+lp);
                    continue;
                }
                char32_t c = characters[token];
                if (!c) continue;
                auto gate = step(beam.gate,c);
                if (gate.empty()) continue;
                double previous = total;
                if (!beam.prefix.empty() && c == beam.prefix.back()) {
                    auto &same = target(beam.prefix,beam.context,beam.gate,beam.language);
                    same.nonblank = logSum(same.nonblank,beam.nonblank+lp);
                    previous = beam.blank;
                }
                auto context = beam.context;
                double language = beam.language + lm.advance(context,c);
                auto &extended = target(beam.prefix+c,context,gate,language);
                extended.nonblank = logSum(extended.nonblank,previous+lp);
            }
        }
        if (next.empty()) throw std::runtime_error("No legal Nara beam.");
        std::stable_sort(next.begin(),next.end(),[](const Beam &a,const Beam &b){return a.rank()>b.rank();});
        if (next.size()>16) next.resize(16);
        beams = std::move(next);
    }
    for (const auto &beam : beams)
        if (std::any_of(beam.gate.begin(),beam.gate.end(),done)) return beam.prefix;
    return beams.front().prefix;
}
}
