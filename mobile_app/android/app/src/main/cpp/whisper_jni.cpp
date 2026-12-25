#include <jni.h>
#include <android/asset_manager.h>
#include <android/asset_manager_jni.h>
#include <android/log.h>

#include <algorithm>
#include <chrono>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <string>
#include <vector>

#include "whisper.h"

#define TAG "SafeSignalWhisperJNI"
#define LOGI(...) __android_log_print(ANDROID_LOG_INFO, TAG, __VA_ARGS__)
#define LOGW(...) __android_log_print(ANDROID_LOG_WARN, TAG, __VA_ARGS__)

namespace {

size_t assetRead(void *ctx, void *output, size_t readSize) {
    AAsset *asset = static_cast<AAsset *>(ctx);
    uint8_t *dst = static_cast<uint8_t *>(output);
    size_t total = 0;
    while (total < readSize) {
        const size_t chunkReq = std::min<size_t>(readSize - total, 1048576);
        const int n = AAsset_read(asset, dst + total, static_cast<size_t>(chunkReq));
        if (n <= 0) break;
        total += static_cast<size_t>(n);
    }
    return total;
}

bool assetIsEof(void *ctx) {
    return AAsset_getRemainingLength64(static_cast<AAsset *>(ctx)) <= 0;
}

void assetClose(void *ctx) {
    AAsset_close(static_cast<AAsset *>(ctx));
}

// Sanitize UTF-8 byte stream so Android ART NewStringUTF never fails on truncated BPE subwords.
std::string sanitizeUtf8(const std::string &src) {
    std::string clean;
    clean.reserve(src.size());
    const size_t len = src.size();
    size_t i = 0;
    while (i < len) {
        const unsigned char b0 = static_cast<unsigned char>(src[i]);
        if (b0 < 0x80) {
            clean += static_cast<char>(b0);
            i += 1;
        } else if ((b0 & 0xE0) == 0xC0 && i + 1 < len && (src[i + 1] & 0xC0) == 0x80 && b0 >= 0xC2) {
            clean += src[i];
            clean += src[i + 1];
            i += 2;
        } else if ((b0 & 0xF0) == 0xE0 && i + 2 < len && (src[i + 1] & 0xC0) == 0x80 && (src[i + 2] & 0xC0) == 0x80) {
            clean += src[i];
            clean += src[i + 1];
            clean += src[i + 2];
            i += 3;
        } else if ((b0 & 0xF8) == 0xF0 && i + 3 < len && (src[i + 1] & 0xC0) == 0x80 && (src[i + 2] & 0xC0) == 0x80 && (src[i + 3] & 0xC0) == 0x80) {
            // Skip 4-byte supplementary UTF-8 sequences since JNI Modified UTF-8 encodes them as surrogate pairs.
            clean += ' ';
            i += 4;
        } else {
            clean += ' ';
            i += 1;
        }
    }
    return clean;
}

std::string escapeJson(const std::string &rawSrc) {
    const std::string src = sanitizeUtf8(rawSrc);
    std::string out;
    out.reserve(src.size() + 16);
    for (unsigned char c : src) {
        switch (c) {
            case '"': out += "\\\""; break;
            case '\\': out += "\\\\"; break;
            case '\b': out += "\\b"; break;
            case '\f': out += "\\f"; break;
            case '\n': out += "\\n"; break;
            case '\r': out += "\\r"; break;
            case '\t': out += "\\t"; break;
            default:
                if (c < 0x20) {
                    char buf[8];
                    std::snprintf(buf, sizeof(buf), "\\u%04x", c);
                    out += buf;
                } else {
                    out += static_cast<char>(c);
                }
                break;
        }
    }
    return out;
}

}  // namespace

extern "C" {

JNIEXPORT jlong JNICALL
Java_com_safesignal_mobile_1app_WhisperNativeBridge_nativeInitFromAsset(
        JNIEnv *env,
        jobject /*thiz*/,
        jobject assetManager,
        jstring assetPathStr) {
    if (!assetManager || !assetPathStr) {
        return 0;
    }

    const char *assetPath = env->GetStringUTFChars(assetPathStr, nullptr);
    AAssetManager *mgr = AAssetManager_fromJava(env, assetManager);
    AAsset *asset = mgr ? AAssetManager_open(mgr, assetPath, AASSET_MODE_STREAMING) : nullptr;
    if (!asset) {
        LOGW("Failed to open Whisper model asset: %s", assetPath ? assetPath : "(null)");
        env->ReleaseStringUTFChars(assetPathStr, assetPath);
        return 0;
    }

    LOGI("Loading Whisper model from asset: %s", assetPath);
    env->ReleaseStringUTFChars(assetPathStr, assetPath);

    whisper_model_loader loader{};
    loader.context = asset;
    loader.read = &assetRead;
    loader.eof = &assetIsEof;
    loader.close = &assetClose;

    whisper_context_params cparams = whisper_context_default_params();
    cparams.use_gpu = false;

    whisper_context *ctx = whisper_init_with_params(&loader, cparams);
    if (!ctx) {
        LOGW("whisper_init_with_params returned null");
        return 0;
    }
    return reinterpret_cast<jlong>(ctx);
}

JNIEXPORT jstring JNICALL
Java_com_safesignal_mobile_1app_WhisperNativeBridge_nativeTranscribe(
        JNIEnv *env,
        jobject /*thiz*/,
        jlong ctxPtr,
        jfloatArray pcmSamples,
        jint numThreads,
        jint audioCtx,
        jstring languageStr,
        jstring promptStr) {
    whisper_context *ctx = reinterpret_cast<whisper_context *>(ctxPtr);
    if (!ctx || !pcmSamples) {
        return env->NewStringUTF("{\"ok\":false,\"error\":\"invalid_context_or_samples\"}");
    }

    const jsize nSamples = env->GetArrayLength(pcmSamples);
    if (nSamples <= 0) {
        return env->NewStringUTF("{\"ok\":true,\"text\":\"\",\"segments\":[],\"inferenceMs\":0.0}");
    }

    jfloat *samples = env->GetFloatArrayElements(pcmSamples, nullptr);
    if (!samples) {
        return env->NewStringUTF("{\"ok\":false,\"error\":\"get_float_array_failed\"}");
    }

    const char *langChars = languageStr ? env->GetStringUTFChars(languageStr, nullptr) : nullptr;
    const char *promptChars = promptStr ? env->GetStringUTFChars(promptStr, nullptr) : nullptr;

    whisper_full_params params = whisper_full_default_params(WHISPER_SAMPLING_GREEDY);
    params.language = (langChars && langChars[0] != '\0') ? langChars : "auto";
    params.translate = false;
    params.n_threads = std::max(1, static_cast<int>(numThreads));
    params.audio_ctx = std::max(0, static_cast<int>(audioCtx));
    params.greedy.best_of = 1;
    params.no_context = true;
    params.single_segment = false;
    params.print_timestamps = false;
    params.print_progress = false;
    params.print_realtime = false;
    params.print_special = false;
    params.temperature = 0.0f;
    params.temperature_inc = 0.0f;
    params.no_speech_thold = 0.60f;
    params.suppress_nst = true;
    if (promptChars && promptChars[0] != '\0') {
        params.initial_prompt = promptChars;
    }

    const auto t0 = std::chrono::steady_clock::now();
    const int rc = whisper_full(ctx, params, samples, static_cast<int>(nSamples));
    const auto t1 = std::chrono::steady_clock::now();
    const double ms = std::chrono::duration<double, std::milli>(t1 - t0).count();

    if (languageStr && langChars) {
        env->ReleaseStringUTFChars(languageStr, langChars);
    }
    if (promptStr && promptChars) {
        env->ReleaseStringUTFChars(promptStr, promptChars);
    }
    env->ReleaseFloatArrayElements(pcmSamples, samples, JNI_ABORT);

    if (rc != 0) {
        char errBuf[128];
        std::snprintf(errBuf, sizeof(errBuf),
                      "{\"ok\":false,\"inferenceMs\":%.1f,\"error\":\"whisper_full_rc_%d\"}", ms, rc);
        return env->NewStringUTF(errBuf);
    }

    const int nSegments = whisper_full_n_segments(ctx);
    std::string combinedText;
    std::string segJson = "[";

    for (int i = 0; i < nSegments; ++i) {
        const char *segTextRaw = whisper_full_get_segment_text(ctx, i);
        const std::string segText = segTextRaw ? segTextRaw : "";
        if (!segText.empty()) {
            if (!combinedText.empty()) combinedText += ' ';
            combinedText += segText;
        }

        const float nsp = whisper_full_get_segment_no_speech_prob(ctx, i);
        const int nTokens = whisper_full_n_tokens(ctx, i);
        double logSum = 0.0;
        int counted = 0;
        for (int t = 0; t < nTokens; ++t) {
            const float p = whisper_full_get_token_p(ctx, i, t);
            if (p > 0.0f) {
                logSum += std::log(std::max(static_cast<double>(p), 1e-9));
                counted++;
            }
        }
        const double avgLogProb = counted > 0 ? (logSum / counted) : 0.0;

        if (i > 0) segJson += ',';
        char numBuf[128];
        std::snprintf(numBuf, sizeof(numBuf),
                      "\"no_speech_prob\":%.4f,\"avg_logprob\":%.4f}",
                      static_cast<double>(nsp), avgLogProb);
        segJson += "{\"text\":\"";
        segJson += escapeJson(segText);
        segJson += "\",";
        segJson += numBuf;
    }
    segJson += ']';

    char msBuf[64];
    std::snprintf(msBuf, sizeof(msBuf), "%.1f", ms);

    std::string outJson = "{\"ok\":true,\"text\":\"";
    outJson += escapeJson(combinedText);
    outJson += "\",\"segments\":";
    outJson += segJson;
    outJson += ",\"inferenceMs\":";
    outJson += msBuf;
    outJson += "}";

    return env->NewStringUTF(outJson.c_str());
}

JNIEXPORT void JNICALL
Java_com_safesignal_mobile_1app_WhisperNativeBridge_nativeFree(
        JNIEnv * /*env*/,
        jobject /*thiz*/,
        jlong ctxPtr) {
    whisper_context *ctx = reinterpret_cast<whisper_context *>(ctxPtr);
    if (ctx) {
        whisper_free(ctx);
    }
}

}  // extern "C"
