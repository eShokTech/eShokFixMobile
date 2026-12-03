package com.eshokfix.mobile

import android.content.Intent
import android.content.pm.PackageInfo
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : FlutterActivity() {
    private fun PackageInfo.compatVersionCode(): Long {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            longVersionCode
        } else {
            @Suppress("DEPRECATION")
            versionCode.toLong()
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "com.eshokfix.mobile/app_updates",
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "getInstalledVersionCode" -> try {
                    result.success(packageManager.getPackageInfo(packageName, 0).compatVersionCode())
                } catch (error: Exception) {
                    result.error("VERSION_READ_FAILED", error.message, null)
                }
                "canInstallPackages" -> {
                    result.success(
                        Build.VERSION.SDK_INT < Build.VERSION_CODES.O ||
                            packageManager.canRequestPackageInstalls(),
                    )
                }
                "requestInstallPermission" -> {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
                        !packageManager.canRequestPackageInstalls()
                    ) {
                        startActivity(
                            Intent(
                                Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                                Uri.parse("package:$packageName"),
                            ),
                        )
                    }
                    result.success(null)
                }
                "installApk" -> try {
                    val path = call.argument<String>("path")
                        ?: throw IllegalArgumentException("Falta la ruta del APK.")
                    val apk = File(path)
                    require(apk.isFile && apk.length() > 1024L) {
                        "APK inexistente o incompleto."
                    }
                    val candidate = packageManager.getPackageArchiveInfo(apk.absolutePath, 0)
                        ?: throw IllegalArgumentException("Archivo APK inválido.")
                    require(candidate.packageName == packageName) {
                        "El APK no pertenece a eShokFix."
                    }
                    val installed = packageManager.getPackageInfo(packageName, 0)
                    require(candidate.compatVersionCode() > installed.compatVersionCode()) {
                        "La versión descargada no es más reciente."
                    }
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                        require(packageManager.canRequestPackageInstalls()) {
                            "Falta permiso de instalación."
                        }
                    }
                    // Android Package Installer validates the signing certificate before update.
                    val contentUri = FileProvider.getUriForFile(
                        this,
                        "$packageName.fileprovider",
                        apk,
                    )
                    startActivity(
                        Intent(Intent.ACTION_VIEW).apply {
                            setDataAndType(contentUri, "application/vnd.android.package-archive")
                            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        },
                    )
                    result.success(null)
                } catch (error: Exception) {
                    result.error("APK_INSTALL_FAILED", error.message, null)
                }
                else -> result.notImplemented()
            }
        }
    }
}
