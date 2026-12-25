package com.safesignal.mobile_app

import android.content.Context
import android.content.res.AssetManager
import android.os.Handler
import android.os.Looper
import org.json.JSONObject
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicInteger
import kotlin.math.max
import kotlin.math.min

/**
 * Serialized background worker owning the native `whisper.cpp` context.
 * Loads the bundled quantized GGML asset directly via `AAssetManager` (zero temp audio/model files).
 */
class WhisperNativeBridge(context: Context) {
    private val appContext = context.applicationContext
    private val executor = Executors.newSingleThreadExecutor { r ->
        Thread(r, "SafeSignalWhisperWorker").apply { priority = Thread.NORM_PRIORITY }
    }
    private val mainHandler = Handler(Looper.getMainLooper())
    private val pendingJobs = AtomicInteger(0)

    @Volatile
    private var ctxPtr: Long = 0L

    @Volatile
    private var configuredThreads: Int = 4

    @Volatile
    private var configuredAudioCtx: Int = 512

    @Volatile
    private var configuredLanguage: String = "auto"

    companion object {
        private var libLoaded = false

        init {
            try {
                System.loadLibrary("whisper_jni")
                libLoaded = true
            } catch (_: UnsatisfiedLinkError) {
                libLoaded = false
            }
        }
    }

    private external fun nativeInitFromAsset(assetManager: AssetManager, assetPath: String): Long
    private external fun nativeTranscribe(
        ctxPtr: Long,
        pcmSamples: FloatArray,
        numThreads: Int,
        audioCtx: Int,
        language: String,
        prompt: String,
    ): String
    private external fun nativeFree(ctxPtr: Long)

    fun initAsync(
        assetPath: String,
        requestedThreads: Int,
        audioCtx: Int,
        language: String = "auto",
        callback: (Boolean) -> Unit,
    ) {
        if (!libLoaded) {
            mainHandler.post { callback(false) }
            return
        }
        executor.execute {
            if (ctxPtr != 0L) {
                nativeFree(ctxPtr)
                ctxPtr = 0L
            }
            val cores = Runtime.getRuntime().availableProcessors()
            configuredThreads = min(max(2, requestedThreads), max(2, cores))
            configuredAudioCtx = max(0, audioCtx)
            configuredLanguage = language.ifBlank { "auto" }
            val ptr = nativeInitFromAsset(appContext.assets, assetPath)
            ctxPtr = ptr
            val ok = ptr != 0L
            mainHandler.post { callback(ok) }
        }
    }

    fun transcribeAsync(
        pcmFloatBytes: ByteArray,
        prompt: String,
        callback: (Map<String, Any?>) -> Unit,
    ) {
        if (!libLoaded || ctxPtr == 0L) {
            mainHandler.post {
                callback(mapOf("ok" to false, "text" to "", "segments" to emptyList<Any>(), "error" to "whisper_not_ready"))
            }
            return
        }
        if (pendingJobs.get() >= 3) {
            mainHandler.post {
                callback(mapOf("ok" to false, "text" to "", "segments" to emptyList<Any>(), "error" to "whisper_queue_full"))
            }
            return
        }
        pendingJobs.incrementAndGet()

        executor.execute {
            try {
                val ptr = ctxPtr
                if (ptr == 0L) {
                    mainHandler.post {
                        callback(mapOf("ok" to false, "text" to "", "segments" to emptyList<Any>(), "error" to "whisper_disposed"))
                    }
                    return@execute
                }

                val sampleCount = pcmFloatBytes.size / 4
                val floats = FloatArray(sampleCount)
                ByteBuffer.wrap(pcmFloatBytes).order(ByteOrder.LITTLE_ENDIAN).asFloatBuffer().get(floats)

                val rawJson = nativeTranscribe(ptr, floats, configuredThreads, configuredAudioCtx, configuredLanguage, prompt)
                val obj = JSONObject(rawJson)
                val segList = mutableListOf<Map<String, Any>>()
                val segArr = obj.optJSONArray("segments")
                if (segArr != null) {
                    for (i in 0 until segArr.length()) {
                        val s = segArr.optJSONObject(i) ?: continue
                        segList.add(
                            mapOf(
                                "text" to s.optString("text", ""),
                                "no_speech_prob" to s.optDouble("no_speech_prob", 0.0),
                                "avg_logprob" to s.optDouble("avg_logprob", 0.0),
                            )
                        )
                    }
                }
                val result = mapOf<String, Any?>(
                    "ok" to obj.optBoolean("ok", false),
                    "text" to obj.optString("text", ""),
                    "segments" to segList,
                    "inferenceMs" to obj.optDouble("inferenceMs", 0.0),
                    "error" to if (obj.has("error")) obj.optString("error") else null,
                )
                mainHandler.post { callback(result) }
            } catch (e: Exception) {
                mainHandler.post {
                    callback(
                        mapOf(
                            "ok" to false,
                            "text" to "",
                            "segments" to emptyList<Any>(),
                            "error" to (e.message ?: "jni_exception"),
                        )
                    )
                }
            } finally {
                pendingJobs.decrementAndGet()
            }
        }
    }

    fun disposeAsync(callback: (() -> Unit)? = null) {
        executor.execute {
            val ptr = ctxPtr
            ctxPtr = 0L
            if (ptr != 0L) {
                nativeFree(ptr)
            }
            callback?.let { mainHandler.post(it) }
        }
    }
}
