package com.safesignal.mobile_app

import android.app.Activity
import android.content.Intent
import android.content.pm.PackageInfo
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.core.content.FileProvider
import androidx.core.content.pm.PackageInfoCompat
import java.io.File

/**
 * Handles in-place APK update installation on Android using FileProvider and
 * ACTION_VIEW (no external plugin dependency).
 */
class AppUpdateInstaller(private val activity: Activity) {

    fun getUpdatesDir(): File {
        val dir = File(activity.cacheDir, "updates")
        if (!dir.exists()) {
            dir.mkdirs()
        }
        return dir
    }

    fun getAppVersion(): Map<String, Any> {
        val info = getInstalledPackageInfo()
        val versionCode = PackageInfoCompat.getLongVersionCode(info)
        val versionName = info.versionName ?: "0.0.0"
        val supportedAbis = Build.SUPPORTED_ABIS?.toList() ?: emptyList()
        return mapOf(
            "packageName" to activity.packageName,
            "versionName" to versionName,
            "versionCode" to versionCode,
            "supportedAbis" to supportedAbis
        )
    }

    fun canRequestPackageInstalls(): Boolean {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            activity.packageManager.canRequestPackageInstalls()
        } else {
            true
        }
    }

    fun openUnknownAppSourcesSettings(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) {
            return true
        }
        return try {
            val intent = Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES).apply {
                data = Uri.parse("package:${activity.packageName}")
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            activity.startActivity(intent)
            true
        } catch (_: Exception) {
            false
        }
    }

    fun clearCachedApks(): Int {
        val dir = getUpdatesDir()
        var deleted = 0
        dir.listFiles()?.forEach { file ->
            if (file.isFile && (file.name.endsWith(".apk") || file.name.endsWith(".part"))) {
                if (file.delete()) {
                    deleted++
                }
            }
        }
        return deleted
    }

    fun installApk(filePath: String): Map<String, Any> {
        val updatesDir = getUpdatesDir().canonicalFile
        val apkFile = File(filePath).canonicalFile

        if (!apkFile.path.startsWith(updatesDir.path + File.separator)) {
            return mapOf("ok" to false, "error" to "invalid_apk_path")
        }
        if (!apkFile.exists() || !apkFile.isFile || apkFile.length() == 0L) {
            return mapOf("ok" to false, "error" to "apk_file_missing")
        }

        val archiveInfo = getArchivePackageInfo(apkFile.path)
            ?: return mapOf("ok" to false, "error" to "invalid_apk_archive")

        if (archiveInfo.packageName != activity.packageName) {
            return mapOf(
                "ok" to false,
                "error" to "package_name_mismatch",
                "expected" to activity.packageName,
                "actual" to archiveInfo.packageName
            )
        }

        if (!canRequestPackageInstalls()) {
            return mapOf("ok" to false, "error" to "install_permission_required")
        }

        return try {
            val authority = "${activity.packageName}.fileprovider"
            val apkUri = FileProvider.getUriForFile(activity, authority, apkFile)
            val installIntent = Intent(Intent.ACTION_VIEW).apply {
                setDataAndType(apkUri, "application/vnd.android.package-archive")
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            activity.startActivity(installIntent)
            mapOf("ok" to true)
        } catch (e: Exception) {
            mapOf("ok" to false, "error" to (e.message ?: "install_intent_failed"))
        }
    }

    private fun getInstalledPackageInfo(): PackageInfo {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            activity.packageManager.getPackageInfo(
                activity.packageName,
                PackageManager.PackageInfoFlags.of(0)
            )
        } else {
            @Suppress("DEPRECATION")
            activity.packageManager.getPackageInfo(activity.packageName, 0)
        }
    }

    private fun getArchivePackageInfo(apkPath: String): PackageInfo? {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            activity.packageManager.getPackageArchiveInfo(
                apkPath,
                PackageManager.PackageInfoFlags.of(0)
            )
        } else {
            @Suppress("DEPRECATION")
            activity.packageManager.getPackageArchiveInfo(apkPath, 0)
        }
    }
}
