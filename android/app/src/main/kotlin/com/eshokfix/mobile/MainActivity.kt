package com.eshokfix.mobile

import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.eshokfix.mobile/app_updates")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getInstalledVersionCode" -> try {
                        val info = packageManager.getPackageInfo(packageName, 0)
                        result.success(if (Build.VERSION.SDK_INT >= 28) info.longVersionCode else @Suppress("DEPRECATION") info.versionCode.toLong())
                    } catch (error: Exception) { result.error("VERSION_READ_FAILED", error.message, null) }
                    "canInstallPackages" -> result.success(Build.VERSION.SDK_INT < 26 || packageManager.canRequestPackageInstalls())
                    "requestInstallPermission" -> {
                        if (Build.VERSION.SDK_INT >= 26 && !packageManager.canRequestPackageInstalls()) {
                            startActivity(Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:$packageName")))
                        }
                        result.success(null)
                    }
                    "installApk" -> try {
                        val path = call.argument<String>("path") ?: error("Falta la ruta del APK.")
                        val apk = File(path)
                        require(apk.isFile && apk.length() > 1024) { "APK inexistente o incompleto." }
                        val candidate = packageManager.getPackageArchiveInfo(apk.absolutePath, 0) ?: error("Archivo APK inválido.")
                        require(candidate.packageName == packageName) { "El APK no pertenece a eShokFix." }
                        val current = packageManager.getPackageInfo(packageName, 0)
                        val candidateCode = if (Build.VERSION.SDK_INT >= 28) candidate.longVersionCode else @Suppress("DEPRECATION") candidate.versionCode.toLong()
                        val currentCode = if (Build.VERSION.SDK_INT >= 28) current.longVersionCode else @Suppress("DEPRECATION") current.versionCode.toLong()
                        require(candidateCode > currentCode) { "La versión descargada no es más reciente." }
                        if (Build.VERSION.SDK_INT >= 26) require(packageManager.canRequestPackageInstalls()) { "Falta permiso de instalación." }
                        val contentUri = FileProvider.getUriForFile(this, "$packageName.fileprovider", apk)
                        startActivity(Intent(Intent.ACTION_VIEW).apply {
                            setDataAndType(contentUri, "application/vnd.android.package-archive")
                            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
                        })
                        result.success(null)
                    } catch (error: Exception) { result.error("APK_INSTALL_FAILED", error.message, null) }
                    else -> result.notImplemented()
                }
            }
    }
}
