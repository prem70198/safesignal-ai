package com.safesignal.mobile_app

import android.content.Context
import android.database.sqlite.SQLiteDatabase
import androidx.work.Worker
import androidx.work.WorkerParameters
import java.io.OutputStreamWriter
import java.net.HttpURLConnection
import java.net.URL
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.TimeZone
import java.util.UUID

/**
 * F-11 Native Android WorkManager retry worker.
 * Survives app termination and drains pending SOS alerts stored in `safesignal_outbox.db`
 * using the original `Idempotency-Key` as soon as network connectivity returns.
 */
class OfflineOutboxWorker(
    appContext: Context,
    workerParams: WorkerParameters
) : Worker(appContext, workerParams) {

    override fun doWork(): Result {
        val dbFile = applicationContext.getDatabasePath("safesignal_outbox.db")
        if (!dbFile.exists()) return Result.success()

        val db = try {
            SQLiteDatabase.openDatabase(dbFile.path, null, SQLiteDatabase.OPEN_READWRITE)
        } catch (_: Exception) {
            return Result.retry()
        }

        var hadRetryableFailure = false
        try {
            val baseUrl = readConfig(db, "base_url") ?: "http://10.0.2.2:8000"
            val accessToken = readConfig(db, "access_token")

            val cursor = db.rawQuery(
                "SELECT idempotency_key, endpoint, method, payload_json FROM outbox_alerts WHERE status = 'pending' ORDER BY created_at ASC",
                null
            )
            cursor.use { c ->
                while (c.moveToNext()) {
                    val key = c.getString(0) ?: continue
                    val endpoint = c.getString(1) ?: "/v1/incidents"
                    val method = c.getString(2) ?: "POST"
                    val payload = c.getString(3) ?: "{}"

                    val ok = dispatchHttp(
                        baseUrl = baseUrl,
                        endpoint = endpoint,
                        method = method,
                        payloadJson = payload,
                        idempotencyKey = key,
                        accessToken = accessToken
                    )
                    if (ok) {
                        val utcFmt = SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss.SSS'Z'", Locale.US).apply {
                            timeZone = TimeZone.getTimeZone("UTC")
                        }
                        db.execSQL(
                            "UPDATE outbox_alerts SET status = 'sent', sent_at = ? WHERE idempotency_key = ?",
                            arrayOf<Any>(utcFmt.format(Date()), key)
                        )
                    } else {
                        db.execSQL(
                            "UPDATE outbox_alerts SET retry_count = retry_count + 1, last_error = 'workmanager_http_retry' WHERE idempotency_key = ?",
                            arrayOf<Any>(key)
                        )
                        hadRetryableFailure = true
                    }
                }
            }
        } catch (_: Exception) {
            hadRetryableFailure = true
        } finally {
            db.close()
        }

        return if (hadRetryableFailure) Result.retry() else Result.success()
    }

    private fun readConfig(db: SQLiteDatabase, key: String): String? {
        return try {
            db.rawQuery("SELECT value FROM outbox_config WHERE key = ? LIMIT 1", arrayOf(key)).use { c ->
                if (c.moveToFirst()) c.getString(0) else null
            }
        } catch (_: Exception) {
            null
        }
    }

    private fun dispatchHttp(
        baseUrl: String,
        endpoint: String,
        method: String,
        payloadJson: String,
        idempotencyKey: String,
        accessToken: String?
    ): Boolean {
        var conn: HttpURLConnection? = null
        return try {
            val cleanBase = baseUrl.trimEnd('/')
            val cleanEndpoint = if (endpoint.startsWith("/")) endpoint else "/$endpoint"
            val url = URL("$cleanBase$cleanEndpoint")
            conn = (url.openConnection() as HttpURLConnection).apply {
                requestMethod = method
                connectTimeout = 8000
                readTimeout = 8000
                doOutput = true
                setRequestProperty("Content-Type", "application/json")
                setRequestProperty("Accept", "application/json")
                setRequestProperty("Idempotency-Key", idempotencyKey)
                setRequestProperty("X-Request-ID", "wm_${UUID.randomUUID()}")
                if (!accessToken.isNullOrBlank()) {
                    setRequestProperty("Authorization", "Bearer $accessToken")
                }
            }
            OutputStreamWriter(conn.outputStream, Charsets.UTF_8).use { writer ->
                writer.write(payloadJson)
            }
            val code = conn.responseCode
            code in 200..299
        } catch (_: Exception) {
            false
        } finally {
            conn?.disconnect()
        }
    }
}
