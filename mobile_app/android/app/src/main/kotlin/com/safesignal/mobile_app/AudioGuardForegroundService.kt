package com.safesignal.mobile_app

import android.Manifest
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.pm.ServiceInfo
import android.media.AudioFormat
import android.media.AudioManager
import android.media.AudioRecord
import android.media.AudioRecordingConfiguration
import android.media.MediaRecorder
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.PowerManager
import androidx.core.app.ActivityCompat
import androidx.core.app.NotificationCompat
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.concurrent.atomic.AtomicBoolean

/**
 * F-04 & F-07 Native Android Microphone Foreground Service.
 *
 * Streams 16 kHz mono PCM16 frames in 500 ms hops (8000 samples) while keeping
 * Guard Mode alive under screen lock, handling notification Stop actions, and
 * monitoring AudioManager.AudioRecordingCallback + call mode for call pauses.
 */
class AudioGuardForegroundService : Service() {

    companion object {
        const val CHANNEL_ID = "safesignal_guard_channel"
        const val NOTIFICATION_ID = 4109
        const val ACTION_START_GUARD = "com.safesignal.mobile_app.START_GUARD"
        const val ACTION_STOP_GUARD = "com.safesignal.mobile_app.STOP_GUARD"

        const val SAMPLE_RATE = 16000
        const val HOP_SAMPLES = 4000 // 250 ms hop (75% window overlap matching KWS evaluator)

        @Volatile
        var currentState: String = "off"
            private set

        @Volatile
        var onEventSink: ((Map<String, Any>) -> Unit)? = null
    }

    private val mainHandler = Handler(Looper.getMainLooper())
    private val isRunning = AtomicBoolean(false)
    private val isPausedForCall = AtomicBoolean(false)

    private var audioRecord: AudioRecord? = null
    private var captureThread: Thread? = null
    private var wakeLock: PowerManager.WakeLock? = null
    private var audioManager: AudioManager? = null
    private var recordingCallback: AudioManager.AudioRecordingCallback? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        audioManager = getSystemService(Context.AUDIO_SERVICE) as AudioManager
        createNotificationChannel()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == ACTION_STOP_GUARD) {
            stopGuardSession("user_notification_stop")
            return START_NOT_STICKY
        }

        if (ActivityCompat.checkSelfPermission(this, Manifest.permission.RECORD_AUDIO)
            != PackageManager.PERMISSION_GRANTED
        ) {
            emitState("error", "record_audio_permission_missing")
            stopSelf()
            return START_NOT_STICKY
        }

        startAsForegroundNotification("Guard Mode active · Listening on-device")
        startCaptureLoop()
        return START_STICKY
    }

    private fun createNotificationChannel() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val channel = NotificationChannel(
                CHANNEL_ID,
                "SafeSignal Guard Mode",
                NotificationManager.IMPORTANCE_LOW
            ).apply {
                description = "Keeps opt-in on-device distress listening active while screen is locked."
                setShowBadge(false)
            }
            val nm = getSystemService(NotificationManager::class.java)
            nm?.createNotificationChannel(channel)
        }
    }

    private fun buildNotification(statusText: String): Notification {
        val openIntent = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        val openPending = PendingIntent.getActivity(
            this,
            100,
            openIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

        val stopIntent = Intent(this, AudioGuardForegroundService::class.java).apply {
            action = ACTION_STOP_GUARD
        }
        val stopPending = PendingIntent.getService(
            this,
            101,
            stopIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

        return NotificationCompat.Builder(this, CHANNEL_ID)
            .setContentTitle("SafeSignal Guard Mode")
            .setContentText(statusText)
            .setSmallIcon(android.R.drawable.ic_btn_speak_now)
            .setOngoing(true)
            .setContentIntent(openPending)
            .addAction(android.R.drawable.ic_media_pause, "Stop", stopPending)
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .build()
    }

    private fun startAsForegroundNotification(text: String) {
        val notification = buildNotification(text)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            startForeground(
                NOTIFICATION_ID,
                notification,
                ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE
            )
        } else {
            startForeground(NOTIFICATION_ID, notification)
        }
    }

    private fun startCaptureLoop() {
        if (isRunning.getAndSet(true)) return

        val pm = getSystemService(Context.POWER_SERVICE) as PowerManager
        wakeLock = pm.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "SafeSignal::AudioGuardLock").apply {
            acquire(2 * 60 * 60 * 1000L) // Max 2 hr guard lock safety cap
        }

        registerRecordingMonitor()

        val minBufBytes = AudioRecord.getMinBufferSize(
            SAMPLE_RATE,
            AudioFormat.CHANNEL_IN_MONO,
            AudioFormat.ENCODING_PCM_16BIT
        )
        val hopBytes = HOP_SAMPLES * 2
        val bufBytes = maxOf(minBufBytes, hopBytes * 4)

        try {
            var candidate = AudioRecord(
                MediaRecorder.AudioSource.VOICE_RECOGNITION,
                SAMPLE_RATE,
                AudioFormat.CHANNEL_IN_MONO,
                AudioFormat.ENCODING_PCM_16BIT,
                bufBytes
            )
            if (candidate.state != AudioRecord.STATE_INITIALIZED) {
                candidate.release()
                candidate = AudioRecord(
                    MediaRecorder.AudioSource.MIC,
                    SAMPLE_RATE,
                    AudioFormat.CHANNEL_IN_MONO,
                    AudioFormat.ENCODING_PCM_16BIT,
                    bufBytes
                )
            }
            audioRecord = candidate
        } catch (e: SecurityException) {
            emitState("error", "security_exception:${e.message}")
            stopGuardSession("security_exception")
            return
        }

        if (audioRecord?.state != AudioRecord.STATE_INITIALIZED) {
            emitState("error", "audiorecord_init_failed")
            stopGuardSession("init_failed")
            return
        }

        audioRecord?.startRecording()
        emitState("listening", "foreground_service_started")

        captureThread = Thread({
            val shortBuf = ShortArray(HOP_SAMPLES)
            while (isRunning.get()) {
                val callActive = isSystemInCall()
                if (callActive) {
                    if (!isPausedForCall.getAndSet(true)) {
                        emitState("paused_for_call", "audio_mode_in_call")
                        updateNotification("Guard Mode paused for active call")
                    }
                    try {
                        Thread.sleep(500)
                    } catch (_: InterruptedException) {
                        break
                    }
                    continue
                } else if (isPausedForCall.getAndSet(false)) {
                    emitState("listening", "resumed_after_call")
                    updateNotification("Guard Mode active · Listening on-device")
                }

                val read = audioRecord?.read(shortBuf, 0, HOP_SAMPLES, AudioRecord.READ_BLOCKING) ?: -1
                if (read > 0) {
                    val allZero = isAllZeroSamples(shortBuf, read)
                    val byteBuf = ByteBuffer.allocate(read * 2).order(ByteOrder.LITTLE_ENDIAN)
                    for (i in 0 until read) {
                        byteBuf.putShort(shortBuf[i])
                    }
                    val payload = mapOf(
                        "type" to "pcm",
                        "samples" to byteBuf.array(),
                        "silenced" to (allZero || isPausedForCall.get()),
                        "timestampMs" to System.currentTimeMillis()
                    )
                    mainHandler.post { onEventSink?.invoke(payload) }
                } else {
                    try {
                        Thread.sleep(200)
                    } catch (_: InterruptedException) {
                        break
                    }
                }
            }
        }, "SafeSignalAudioCapture")
        captureThread?.start()
    }

    private fun isAllZeroSamples(samples: ShortArray, count: Int): Boolean {
        for (i in 0 until count) {
            if (samples[i].toInt() != 0) return false
        }
        return true
    }

    private fun isSystemInCall(): Boolean {
        val mode = audioManager?.mode ?: AudioManager.MODE_NORMAL
        return mode == AudioManager.MODE_IN_CALL || mode == AudioManager.MODE_IN_COMMUNICATION
    }

    private fun registerRecordingMonitor() {
        val cb = object : AudioManager.AudioRecordingCallback() {
            override fun onRecordingConfigChanged(configs: MutableList<AudioRecordingConfiguration>?) {
                super.onRecordingConfigChanged(configs)
                val myConfig = configs?.firstOrNull { cfg ->
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                        cfg.clientAudioSessionId == audioRecord?.audioSessionId
                    } else {
                        true
                    }
                }
                val silenced = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q && myConfig != null) {
                    myConfig.isClientSilenced
                } else {
                    isSystemInCall()
                }
                if (silenced) {
                    if (!isPausedForCall.getAndSet(true)) {
                        emitState("paused_for_call", "recording_silenced_by_os")
                        updateNotification("Guard Mode paused (mic in use by another app/call)")
                    }
                } else if (isPausedForCall.get() && !isSystemInCall()) {
                    isPausedForCall.set(false)
                    emitState("listening", "recording_restored")
                    updateNotification("Guard Mode active · Listening on-device")
                }
            }
        }
        recordingCallback = cb
        audioManager?.registerAudioRecordingCallback(cb, mainHandler)
    }

    private fun updateNotification(text: String) {
        val nm = getSystemService(NotificationManager::class.java)
        nm?.notify(NOTIFICATION_ID, buildNotification(text))
    }

    private fun emitState(state: String, reason: String) {
        currentState = state
        val payload = mapOf(
            "type" to "state",
            "state" to state,
            "reason" to reason,
            "timestampMs" to System.currentTimeMillis()
        )
        mainHandler.post { onEventSink?.invoke(payload) }
    }

    private fun stopGuardSession(reason: String) {
        isRunning.set(false)
        isPausedForCall.set(false)
        recordingCallback?.let { audioManager?.unregisterAudioRecordingCallback(it) }
        recordingCallback = null

        try {
            captureThread?.interrupt()
        } catch (_: Exception) {}
        captureThread = null

        try {
            audioRecord?.stop()
            audioRecord?.release()
        } catch (_: Exception) {}
        audioRecord = null

        try {
            if (wakeLock?.isHeld == true) {
                wakeLock?.release()
            }
        } catch (_: Exception) {}
        wakeLock = null

        emitState("off", reason)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
            stopForeground(STOP_FOREGROUND_REMOVE)
        } else {
            @Suppress("DEPRECATION")
            stopForeground(true)
        }
        stopSelf()
    }

    override fun onDestroy() {
        stopGuardSession("service_destroyed")
        super.onDestroy()
    }
}
