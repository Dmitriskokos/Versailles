// Parakeet on this computer, through the sherpa-onnx engine downloaded with the model. Nothing links to the engine: it comes
// from versailles_linux_library.

#include "versailles_win_native.h"

#include <dlfcn.h>

#include <algorithm>
#include <cctype>
#include <cmath>
#include <cstddef>
#include <cstdlib>
#include <cstring>
#include <string>
#include <vector>

namespace {

// The versions `RecognizerConfig` was tried with. The Windows files published as 1.12.37 say 1.12.36.
bool isKnownEngine(const char* version) {
    return version && (std::strcmp(version, "1.12.36") == 0 || std::strcmp(version, "1.12.37") == 0);
}

// The start of SherpaOnnxOfflineRecognizerConfig (sherpa-onnx/c-api/c-api.h, Apache 2.0). It changes between
// versions, so no other version of the engine is accepted.
struct RecognizerConfig {
    int32_t sampleRate, featureSize;
    const char *encoder, *decoder, *joiner;
    const char *paraformer, *nemoCtc;
    const char* whisper[4];
    int32_t whisperOptions[3];
    const char* tdnn;
    const char* tokens;
    int32_t threads, debug;
    const char *provider, *modelType;
    void* otherModels[55]; // and decoding options: zero is the engine's default
    float blankPenalty;
    void* rest[64]; // larger than the real one, all zero too
};
static_assert(offsetof(RecognizerConfig, blankPenalty) == 576);

// The start of SherpaOnnxOfflineRecognizerResult, in the same versions.
struct Result {
    const char* text;
    const float* timestamps; // one for each token, in seconds
    int32_t count;
    const char* tokens;
    const char* const* tokenList;
    const char *json, *language, *emotion, *event;
    const float* durations;
    const float* logProbabilities; // the natural logarithm of how likely each token is; the fields after it are not read
};

struct Engine {
    const void* recognizer = nullptr;
    void (*destroy)(const void*) = nullptr;
    const void* (*createStream)(const void*) = nullptr;
    void (*destroyStream)(const void*) = nullptr;
    void (*accept)(const void*, int32_t, const float*, int32_t) = nullptr;
    void (*decode)(const void*, const void*) = nullptr;
    const Result* (*result)(const void*) = nullptr;
    void (*destroyResult)(const Result*) = nullptr;
};

// How many bytes of `piece` are the space before a word. 0: it goes on with the word before.
size_t spaceBefore(const char* piece) {
    return piece[0] == ' ' ? 1 : std::strncmp(piece, "\xE2\x96\x81", 3) == 0 ? 3 : 0;
}

bool isWritten(const char* piece) {
    for (; *piece; ++piece) {
        const auto byte = static_cast<unsigned char>(*piece);
        if (byte >= 0x80 || std::isalnum(byte)) return true;
    }
    return false;
}

float* copied(const std::vector<float>& numbers) {
    auto* copy = static_cast<float*>(std::malloc(numbers.size() * sizeof(float)));
    if (copy) std::memcpy(copy, numbers.data(), numbers.size() * sizeof(float));
    return copy;
}

template <typename F>
bool find(void* library, const char* name, F& function) {
    function = reinterpret_cast<F>(dlsym(library, name));
    return function != nullptr;
}

} // namespace

void* versailles_linux_parakeet_load(void* library, const char* folder_utf8, int threads, float blank_penalty) {
    if (!library || !folder_utf8) return nullptr;
    const std::string folder(folder_utf8);
    Engine engine;
    const char* (*version)() = nullptr;
    const void* (*create)(const RecognizerConfig*) = nullptr;
    if (find(library, "SherpaOnnxGetVersionStr", version) && isKnownEngine(version())
        && find(library, "SherpaOnnxCreateOfflineRecognizer", create)
        && find(library, "SherpaOnnxDestroyOfflineRecognizer", engine.destroy)
        && find(library, "SherpaOnnxCreateOfflineStream", engine.createStream)
        && find(library, "SherpaOnnxDestroyOfflineStream", engine.destroyStream)
        && find(library, "SherpaOnnxAcceptWaveformOffline", engine.accept)
        && find(library, "SherpaOnnxDecodeOfflineStream", engine.decode)
        && find(library, "SherpaOnnxGetOfflineStreamResult", engine.result)
        && find(library, "SherpaOnnxDestroyOfflineRecognizerResult", engine.destroyResult)) {
        const std::string place = folder + "/";
        const std::string encoder = place + "encoder.int8.onnx", decoder = place + "decoder.int8.onnx",
                          joiner = place + "joiner.int8.onnx", tokens = place + "tokens.txt";
        RecognizerConfig config{};
        config.sampleRate = 16000;
        config.featureSize = 80;
        config.encoder = encoder.c_str();
        config.decoder = decoder.c_str();
        config.joiner = joiner.c_str();
        config.tokens = tokens.c_str();
        config.threads = threads;
        config.provider = "cpu";
        config.modelType = "nemo_transducer";
        config.blankPenalty = blank_penalty;
        engine.recognizer = create(&config);
    }
    return engine.recognizer ? new Engine(engine) : nullptr;
}

int versailles_win_parakeet_read(void* handle, const float* samples, int count, int sample_rate, char** out_text, double* out_confidence,
                                 float** out_word_marks, int* out_mark_count, float** out_word_min_log_probs) {
    if (!out_text || !out_confidence || !out_word_marks || !out_mark_count || !out_word_min_log_probs) return 0;
    *out_text = nullptr;
    *out_confidence = -1;
    *out_word_marks = *out_word_min_log_probs = nullptr;
    *out_mark_count = 0;
    auto* engine = static_cast<Engine*>(handle);
    if (!engine || !samples || count <= 0 || sample_rate <= 0) return 0;
    const void* stream = engine->createStream(engine->recognizer);
    if (!stream) return 0;
    engine->accept(stream, sample_rate, samples, count);
    engine->decode(engine->recognizer, stream);
    const Result* result = engine->result(stream);
    if (result && result->text) *out_text = strdup(result->text);
    if (*out_text && result->tokenList && result->timestamps && result->count > 0) {
        const float length = static_cast<float>(count) / static_cast<float>(sample_rate);
        std::vector<float> marks, doubts;
        double sure = 0;
        int told = 0;
        for (int32_t at = 0; at < result->count; ++at) {
            const float chance = result->logProbabilities ? result->logProbabilities[at] : NAN;
            if (std::isfinite(chance)) {
                sure += std::clamp(std::exp(static_cast<double>(chance)), 0.0, 1.0);
                ++told;
            }
            const char* piece = result->tokenList[at];
            if (!piece) continue;
            const size_t space = spaceBefore(piece);
            // A word starts at the piece that brings the space before it, which is placed about a frame (80 ms) before its sound.
            if (space || marks.empty()) {
                const float start = result->timestamps[at] + 0.08f;
                marks.push_back(std::isfinite(start) ? std::clamp(start, 0.0f, length) : marks.empty() ? 0 : marks.back());
                doubts.push_back(0);
            }
            // How sure it is of a comma says nothing of the word.
            if (std::isfinite(chance) && isWritten(piece + space)) doubts.back() = std::min(doubts.back(), chance);
        }
        if (told) *out_confidence = sure / told;
        if (!marks.empty()) {
            // Nothing says where the last word ends: as on the Mac.
            marks.push_back(std::min(length, marks.back() + 0.45f));
            *out_word_marks = copied(marks);
            if (*out_word_marks) *out_mark_count = static_cast<int>(marks.size());
            if (*out_word_marks && told) *out_word_min_log_probs = copied(doubts);
        }
    }
    if (result) engine->destroyResult(result);
    engine->destroyStream(stream);
    return *out_text != nullptr;
}

// What goes wrong inside the engine ends the program here: its files are read before it is (`WindowsVoiceModels.hasValidFiles`).
uint32_t versailles_win_parakeet_last_fault(void) { return 0; }

void versailles_win_parakeet_unload(void* handle) {
    auto* engine = static_cast<Engine*>(handle);
    if (!engine) return;
    engine->destroy(engine->recognizer); // the engine's code stays mapped: it may still have threads ending
    delete engine;
}
