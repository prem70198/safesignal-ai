package com.safesignal.mobile_app

import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.PowerManager
import android.provider.Settings
import androidx.core.content.ContextCompat
import androidx.work.BackoffPolicy
import androidx.work.Constraints
import androidx.work.ExistingWorkPolicy
import androidx.work.NetworkType
import androidx.work.OneTimeWorkRequestBuilder
import androidx.work.WorkManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.TimeUnit

class MainActivity : FlutterActivity() {
    companion object {
        private const val METHOD_CHANNEL = "com.safesignal.app/audio_guard"
        private const val EVENT_CHANNEL = "com.safesignal.app/audio_frames"
        private const val WHISPER_CHANNEL = "com.safesignal.app/whisper_verifier"
        private const val UPDATE_CHANNEL = "com.safesignal.app/app_updater"
    }

    @Volatile
    private var whisperBridge: WhisperNativeBridge? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, METHOD_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "startGuard" -> {
                        val intent = Intent(this, AudioGuardForegroundService::class.java).apply {
                            action = AudioGuardForegroundService.ACTION_START_GUARD
                        }
                        ContextCompat.startForegroundService(this, intent)
                        result.success(true)
                    }
                    "stopGuard" -> {
                        val intent = Intent(this, AudioGuardForegroundService::class.java).apply {
                            action = AudioGuardForegroundService.ACTION_STOP_GUARD
                        }
                        startService(intent)
                        result.success(true)
                    }
                    "getGuardStatus" -> {
                        result.success(AudioGuardForegroundService.currentState)
                    }
                    "isIgnoringBatteryOptimizations" -> {
                        val pm = getSystemService(Context.POWER_SERVICE) as PowerManager
                        result.success(pm.isIgnoringBatteryOptimizations(packageName))
                    }
                    "requestIgnoreBatteryOptimizations" -> {
                        val intent = Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS).apply {
                            data = Uri.parse("package:$packageName")
                        }
                        startActivity(intent)
                        result.success(true)
                    }
                    "openSmsComposerFallback" -> {
                        val phone = call.argument<String>("phone") ?: ""
                        val body = call.argument<String>("body") ?: ""
                        val uri = Uri.parse("smsto:${Uri.encode(phone)}")
                        val smsIntent = Intent(Intent.ACTION_SENDTO, uri).apply {
                            putExtra("sms_body", body)
                        }
                        startActivity(smsIntent)
                        result.success(true)
                    }
                    "scheduleOutboxSync" -> {
                        val constraints = Constraints.Builder()
                            .setRequiredNetworkType(NetworkType.CONNECTED)
                            .build()
                        val req = OneTimeWorkRequestBuilder<OfflineOutboxWorker>()
                            .setConstraints(constraints)
                            .setBackoffCriteria(BackoffPolicy.EXPONENTIAL, 15, TimeUnit.SECONDS)
                            .build()
                        WorkManager.getInstance(applicationContext).enqueueUniqueWork(
                            "safesignal_outbox_sync",
                            ExistingWorkPolicy.REPLACE,
                            req
                        )
                        result.success(true)
                    }
                    else -> result.notImplemented()
                }
            }

        EventChannel(flutterEngine.dartExecutor.binaryMessenger, EVENT_CHANNEL)
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    AudioGuardForegroundService.onEventSink = { event ->
                        events?.success(event)
                    }
                }

                override fun onCancel(arguments: Any?) {
                    AudioGuardForegroundService.onEventSink = null
                }
            })

        whisperBridge?.disposeAsync()
        val bridge = WhisperNativeBridge(applicationContext)
        whisperBridge = bridge

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, WHISPER_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "initWhisper" -> {
                        val assetPath = call.argument<String>("assetPath")
                            ?: "flutter_assets/assets/ml/ggml-hinglish-base-q5_1.bin"
                        val threads = call.argument<Int>("threads") ?: 4
                        val audioCtx = call.argument<Int>("audioCtx") ?: 512
                        val language = call.argument<String>("language") ?: "auto"
                        bridge.initAsync(assetPath, threads, audioCtx, language) { ok ->
                            result.success(ok)
                        }
                    }
                    "verifyUtterance" -> {
                        val pcmFloatBytes = call.argument<ByteArray>("pcmFloatBytes")
                        val prompt = call.argument<String>("prompt") ?: ""
                        if (pcmFloatBytes == null) {
                            result.success(
                                mapOf(
                                    "ok" to false,
                                    "text" to "",
                                    "segments" to emptyList<Any>(),
                                    "error" to "missing_pcm_bytes"
                                )
                            )
                            return@setMethodCallHandler
                        }
                        bridge.transcribeAsync(pcmFloatBytes, prompt) { response ->
                            result.success(response)
                        }
                    }
                    "disposeWhisper" -> {
                        bridge.disposeAsync {
                            result.success(true)
                        }
                    }
                    else -> result.notImplemented()
                }
            }

        val appUpdateInstaller = AppUpdateInstaller(this)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, UPDATE_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getAppVersion" -> {
                        result.success(appUpdateInstaller.getAppVersion())
                    }
                    "getUpdatesDir" -> {
                        result.success(appUpdateInstaller.getUpdatesDir().canonicalPath)
                    }
                    "canRequestPackageInstalls" -> {
                        result.success(appUpdateInstaller.canRequestPackageInstalls())
                    }
                    "openUnknownAppSourcesSettings" -> {
                        result.success(appUpdateInstaller.openUnknownAppSourcesSettings())
                    }
                    "clearCachedApks" -> {
                        result.success(appUpdateInstaller.clearCachedApks())
                    }
                    "installApk" -> {
                        val filePath = call.argument<String>("filePath")
                        if (filePath.isNullOrBlank()) {
                            result.success(mapOf("ok" to false, "error" to "missing_file_path"))
                        } else {
                            result.success(appUpdateInstaller.installApk(filePath))
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }

    override fun onDestroy() {
        whisperBridge?.disposeAsync()
        whisperBridge = null
        super.onDestroy()
    }
}
