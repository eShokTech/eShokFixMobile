package com.eshokfix.mobile

import android.app.Activity
import android.content.Intent
import android.content.pm.PackageInfo
import android.content.pm.PackageManager
import android.net.Uri
import android.media.MediaPlayer
import android.os.Build
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import android.provider.Settings
import android.content.ContentValues
import android.os.Environment
import android.provider.MediaStore
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.security.KeyPairGenerator
import java.security.KeyStore
import java.security.MessageDigest
import java.security.PrivateKey
import java.security.Signature
import java.security.spec.ECGenParameterSpec

class MainActivity : FlutterFragmentActivity() {

    private var hasResumedOnce = false

    /**
     * Persist a pending logout whenever this Activity leaves the foreground.
     * Returning to this same Activity (camera, picker, WhatsApp, Home) cancels
     * the marker in onResume. If Android destroys the task/process while it is
     * away, the marker survives and the next cold start logs out.
     */
    override fun onStop() {
        if (!isChangingConfigurations) {
            val preferences = getSharedPreferences(SESSION_LIFECYCLE_PREFS, MODE_PRIVATE)
            val editor = preferences.edit()
            if (preferences.getBoolean(EXTERNAL_ACTIVITY_ACTIVE, false)) {
                // eShokFix deliberately launched a system picker, print sheet
                // or installer. Returning from that flow must keep the session.
                editor.remove(SESSION_EXIT_MARKER)
            } else {
                editor.putBoolean(SESSION_EXIT_MARKER, true)
            }
            editor.commit()
        }
        super.onStop()
    }

    override fun onResume() {
        super.onResume()
        if (hasResumedOnce) {
            getSharedPreferences(SESSION_LIFECYCLE_PREFS, MODE_PRIVATE)
                .edit()
                .remove(SESSION_EXIT_MARKER)
                .commit()
        } else {
            // Do not erase a marker left by the previous app process before
            // Flutter has had a chance to consume it during AuthGate startup.
            hasResumedOnce = true
        }
    }

    private fun consumeSessionExitMarker(): Boolean {
        val preferences = getSharedPreferences(SESSION_LIFECYCLE_PREFS, MODE_PRIVATE)
        val shouldExpire = preferences.getBoolean(SESSION_EXIT_MARKER, false)
        // Clear stale operation state after process recreation. If Android
        // killed the task while an external workflow was open, the session is
        // retained, but the next ordinary background must again expire it.
        preferences.edit()
            .remove(SESSION_EXIT_MARKER)
            .putBoolean(EXTERNAL_ACTIVITY_ACTIVE, false)
            .commit()
        return shouldExpire
    }

    private var backupResult: MethodChannel.Result? = null
    private var externalIntentResult: MethodChannel.Result? = null
    private var backupAction: String? = null
    private var backupSourcePath: String? = null
    private var soundPlayer: MediaPlayer? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            INVENTORY_EXPORT_CHANNEL_NAME
        ).setMethodCallHandler { call, result ->
            if (call.method != "saveToDownloads" && call.method != "saveFileToDownloads") {
                result.notImplemented()
                return@setMethodCallHandler
            }
            try {
                val fileName = call.argument<String>("fileName")
                    ?.replace(Regex("[^A-Za-z0-9._-]"), "_")
                    ?.takeIf { it.isNotBlank() }
                    ?: throw IllegalArgumentException("Nombre de archivo no válido.")
                val mimeType = call.argument<String>("mimeType") ?: "application/octet-stream"
                val sourceFile = if (call.method == "saveFileToDownloads") {
                    val rawPath = call.argument<String>("sourcePath")
                        ?: throw IllegalArgumentException("No se indicó el archivo que se va a guardar.")
                    val source = File(rawPath).canonicalFile
                    val allowedRoot = cacheDir.canonicalFile.path + File.separator
                    if (!source.path.startsWith(allowedRoot) ||
                        !source.isFile ||
                        source.length() !in 1L..(250L * 1024 * 1024)) {
                        throw IllegalArgumentException("El archivo temporal no es válido o supera el tamaño permitido.")
                    }
                    source
                } else null
                val bytes = if (call.method == "saveToDownloads") {
                    call.argument<ByteArray>("bytes")
                        ?: throw IllegalArgumentException("No se recibieron datos del archivo.")
                } else null

                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                    val existing = contentResolver.query(
                        MediaStore.Downloads.EXTERNAL_CONTENT_URI,
                        arrayOf(MediaStore.Downloads._ID),
                        MediaStore.Downloads.DISPLAY_NAME + "=? AND " + MediaStore.Downloads.RELATIVE_PATH + "=?",
                        arrayOf(fileName, Environment.DIRECTORY_DOWNLOADS + "/"),
                        null
                    )?.use { cursor ->
                        if (cursor.moveToFirst()) Uri.withAppendedPath(
                            MediaStore.Downloads.EXTERNAL_CONTENT_URI,
                            cursor.getLong(cursor.getColumnIndexOrThrow(MediaStore.Downloads._ID)).toString()
                        ) else null
                    }
                    if (existing != null) {
                        if (sourceFile == null) {
                            result.success(existing.toString())
                            return@setMethodCallHandler
                        }
                        contentResolver.openOutputStream(existing, "wt")?.use { output ->
                            sourceFile.inputStream().use { input -> input.copyTo(output) }
                        } ?: throw IllegalStateException("No se pudo actualizar el archivo en Descargas.")
                        result.success(existing.toString())
                        return@setMethodCallHandler
                    }

                    val values = ContentValues().apply {
                        put(MediaStore.Downloads.DISPLAY_NAME, fileName)
                        put(MediaStore.Downloads.MIME_TYPE, mimeType)
                        put(MediaStore.Downloads.RELATIVE_PATH, Environment.DIRECTORY_DOWNLOADS)
                        put(MediaStore.Downloads.IS_PENDING, 1)
                    }
                    val uri = contentResolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values)
                        ?: throw IllegalStateException("Android no pudo crear el archivo en Descargas.")
                    try {
                        contentResolver.openOutputStream(uri)?.use { output ->
                            if (sourceFile != null) {
                                sourceFile.inputStream().use { input -> input.copyTo(output) }
                            } else {
                                output.write(bytes!!)
                            }
                        } ?: throw IllegalStateException("No se pudo escribir el archivo descargado.")
                        values.clear()
                        values.put(MediaStore.Downloads.IS_PENDING, 0)
                        contentResolver.update(uri, values, null, null)
                        result.success(uri.toString())
                    } catch (error: Exception) {
                        contentResolver.delete(uri, null, null)
                        throw error
                    }
                } else {
                    @Suppress("DEPRECATION")
                    val directory = Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS)
                    if (!directory.exists() && !directory.mkdirs()) {
                        throw IllegalStateException("No se pudo crear la carpeta Descargas.")
                    }
                    val destination = File(directory, fileName)
                    if (sourceFile != null) {
                        sourceFile.inputStream().use { input ->
                            destination.outputStream().use { output -> input.copyTo(output) }
                        }
                    } else if (!destination.exists()) {
                        destination.writeBytes(bytes!!)
                    }
                    result.success(destination.absolutePath)
                }
            } catch (error: Exception) {
                result.error("INVENTORY_EXPORT_FAILED", error.message, null)
            }
        }
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            SOUND_CHANNEL_NAME
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "play" -> {
                    val sound = call.argument<String>("sound")
                    val allowedSounds = setOf(
                        "scan_success", "scan_error", "sale_complete",
                        "order_delivered", "item_created", "notification"
                    )
                    if (sound !in allowedSounds) {
                        result.error("SOUND_UNKNOWN", "Sonido no reconocido.", null)
                        return@setMethodCallHandler
                    }
                    try {
                        soundPlayer?.release()
                        val player = MediaPlayer()
                        val descriptor = assets.openFd("flutter_assets/assets/sounds/$sound.wav")
                        descriptor.use { file ->
                            player.setDataSource(file.fileDescriptor, file.startOffset, file.length)
                        }
                        player.setVolume(0.85f, 0.85f)
                        player.setOnCompletionListener { completed ->
                            completed.release()
                            if (soundPlayer === completed) soundPlayer = null
                        }
                        soundPlayer = player
                        player.prepare()
                        player.start()
                        result.success(true)
                    } catch (error: Exception) {
                        soundPlayer?.release()
                        soundPlayer = null
                        result.error("SOUND_PLAYBACK_FAILED", error.message, null)
                    }
                }
                else -> result.notImplemented()
            }
        }
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            CHANNEL_NAME
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "exportDatabaseBackup" -> {
                    if (backupResult != null) {
                        result.error("BACKUP_BUSY", "Ya hay una operación de respaldo en curso.", null)
                        return@setMethodCallHandler
                    }
                    val sourcePath = call.argument<String>("sourcePath")
                    if (sourcePath.isNullOrBlank() || !File(sourcePath).exists()) {
                        result.error("BACKUP_SOURCE", "No se encontró el archivo de la base de datos.", null)
                        return@setMethodCallHandler
                    }
                    backupResult = result
                    backupAction = ACTION_EXPORT
                    backupSourcePath = sourcePath
                    val title = call.argument<String>("fileName") ?: "eShokFix-backup.db"
                    val intent = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                        addCategory(Intent.CATEGORY_OPENABLE)
                        type = "application/octet-stream"
                        putExtra(Intent.EXTRA_TITLE, title)
                    }
                    try {
                        startActivityForResult(intent, REQUEST_EXPORT)
                    } catch (error: Exception) {
                        clearPending()
                        result.error("BACKUP_PICKER", error.message, null)
                    }
                }
                "exportEvidence" -> {
                    if (backupResult != null) {
                        result.error("BACKUP_BUSY", "Ya hay una operación de archivos en curso.", null)
                        return@setMethodCallHandler
                    }
                    val sourcePath = call.argument<String>("sourcePath")
                    if (sourcePath.isNullOrBlank()) {
                        result.error("EVIDENCE_SOURCE", "No se indicó la fotografía que se va a exportar.", null)
                        return@setMethodCallHandler
                    }
                    val source = File(sourcePath)
                    if (!source.exists() || !source.isFile || source.length() !in 1L..(20L * 1024 * 1024)) {
                        result.error("EVIDENCE_SOURCE", "La fotografía no existe o supera el tamaño permitido.", null)
                        return@setMethodCallHandler
                    }
                    val mimeType = call.argument<String>("mimeType") ?: "application/octet-stream"
                    if (mimeType !in setOf("image/jpeg", "image/png", "image/webp")) {
                        result.error("EVIDENCE_MIME", "El formato de imagen no está permitido para exportar.", null)
                        return@setMethodCallHandler
                    }
                    val requestedName = call.argument<String>("fileName").orEmpty()
                    val fileName = requestedName
                        .substringAfterLast('/')
                        .substringAfterLast('\\')
                        .takeIf { it.isNotBlank() } ?: source.name

                    backupResult = result
                    backupAction = ACTION_EXPORT_EVIDENCE
                    backupSourcePath = source.absolutePath
                    val intent = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                        addCategory(Intent.CATEGORY_OPENABLE)
                        type = mimeType
                        putExtra(Intent.EXTRA_TITLE, fileName)
                    }
                    try {
                        startActivityForResult(intent, REQUEST_EXPORT_EVIDENCE)
                    } catch (error: Exception) {
                        clearPending()
                        result.error("EVIDENCE_PICKER", error.message, null)
                    }
                }
                "pickDatabaseBackup" -> {
                    if (backupResult != null) {
                        result.error("BACKUP_BUSY", "Ya hay una operación de respaldo en curso.", null)
                        return@setMethodCallHandler
                    }
                    backupResult = result
                    backupAction = ACTION_IMPORT
                    val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                        addCategory(Intent.CATEGORY_OPENABLE)
                        type = "application/octet-stream"
                        putExtra(Intent.EXTRA_MIME_TYPES, arrayOf(
                            "application/octet-stream",
                            "application/vnd.sqlite3",
                            "application/x-sqlite3"
                        ))
                    }
                    try {
                        startActivityForResult(intent, REQUEST_IMPORT)
                    } catch (error: Exception) {
                        clearPending()
                        result.error("BACKUP_PICKER", error.message, null)
                    }
                }
                else -> result.notImplemented()
            }
        }
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            DEVICE_IDENTITY_CHANNEL_NAME
        ).setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "getOrCreateIdentity" -> result.success(getOrCreateDeviceIdentity())
                    "sign" -> {
                        val encoded = call.argument<String>("data")
                            ?: throw IllegalArgumentException("Falta el documento que se va a firmar.")
                        result.success(signDeviceDocument(encoded))
                    }
                    else -> result.notImplemented()
                }
            } catch (error: Exception) {
                result.error(
                    "DEVICE_IDENTITY_FAILED",
                    error.message ?: "No se pudo acceder a Android Keystore.",
                    null
                )
            }
        }
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "com.eshokfix.mobile/share"
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "shareQuotationImage" -> {
                    try {
                        val rawRecipient = call.argument<String>("recipient").orEmpty()
                        val digits = rawRecipient.filter { it.isDigit() }
                        val international = when {
                            digits.length == 10 -> "52$digits"
                            digits.length == 12 && digits.startsWith("52") -> digits
                            digits.length == 13 && digits.startsWith("521") -> "52" + digits.substring(3)
                            else -> throw IllegalArgumentException(
                                "El cliente no tiene un número mexicano válido registrado para WhatsApp."
                            )
                        }
                        val path = call.argument<String>("path")
                            ?: throw IllegalArgumentException("No se indicó el comprobante que se va a compartir.")
                        val image = File(path)
                        if (!image.exists() || !image.isFile || image.length() !in 256L..(15L * 1024 * 1024)) {
                            throw IllegalArgumentException("La imagen del comprobante no existe o supera el tamaño permitido.")
                        }

                        val whatsappTargets = listOf("com.whatsapp.w4b", "com.whatsapp")
                        val whatsappPackage = whatsappTargets.firstOrNull { target ->
                            try {
                                @Suppress("DEPRECATION")
                                packageManager.getPackageInfo(target, 0)
                                true
                            } catch (_: PackageManager.NameNotFoundException) {
                                false
                            }
                        } ?: throw IllegalStateException(
                            "Instala WhatsApp o WhatsApp Business para compartir el comprobante."
                        )

                        val uri = FileProvider.getUriForFile(
                            this,
                            "$packageName.fileprovider",
                            image
                        )
                        val jid = "$international@s.whatsapp.net"
                        val sendIntent = Intent(Intent.ACTION_SEND).apply {
                            setPackage(whatsappPackage)
                            type = "image/png"
                            putExtra(Intent.EXTRA_STREAM, uri)
                            putExtra(Intent.EXTRA_TEXT, call.argument<String>("text").orEmpty())
                            putExtra("jid", jid)
                            clipData = android.content.ClipData.newUri(
                                contentResolver,
                                "Comprobante digital de recepción",
                                uri
                            )
                            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                        }
                        grantUriPermission(
                            whatsappPackage,
                            uri,
                            Intent.FLAG_GRANT_READ_URI_PERMISSION
                        )
                        startActivity(sendIntent)
                        result.success(true)
                    } catch (error: Exception) {
                        result.error("WHATSAPP_MEDIA_SHARE_FAILED", error.message, null)
                    }
                }
                else -> result.notImplemented()
            }
        }
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            SESSION_LIFECYCLE_CHANNEL_NAME
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "consumeExitMarker" -> result.success(consumeSessionExitMarker())
                "setExternalActivityActive" -> {
                    val active = call.argument<Boolean>("active") ?: false
                    getSharedPreferences(SESSION_LIFECYCLE_PREFS, MODE_PRIVATE)
                        .edit()
                        .putBoolean(EXTERNAL_ACTIVITY_ACTIVE, active)
                        .commit()
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        }
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            UPDATE_CHANNEL_NAME
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "getInstalledVersionCode" -> {
                    val packageInfo = packageManager.getPackageInfo(packageName, 0)
                    result.success(if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                        packageInfo.longVersionCode
                    } else {
                        @Suppress("DEPRECATION")
                        packageInfo.versionCode.toLong()
                    })
                }
                "getInstalledApkPath" -> result.success(applicationInfo.sourceDir)
                "canInstallPackages" -> result.success(
                    Build.VERSION.SDK_INT < Build.VERSION_CODES.O ||
                        packageManager.canRequestPackageInstalls()
                )
                "requestInstallPermission" -> {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
                        !packageManager.canRequestPackageInstalls()) {
                        if (externalIntentResult != null) {
                            result.error("EXTERNAL_ACTIVITY_BUSY", "Ya hay una actividad externa abierta.", null)
                            return@setMethodCallHandler
                        }
                        externalIntentResult = result
                        try {
                            startActivityForResult(
                                Intent(
                                    Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                                    Uri.parse("package:$packageName")
                                ),
                                REQUEST_INSTALL_PERMISSION
                            )
                        } catch (error: Exception) {
                            externalIntentResult = null
                            result.error("INSTALL_PERMISSION_SETTINGS", error.message, null)
                        }
                    } else {
                        result.success(true)
                    }
                }
                "installApk" -> {
                    try {
                        val path = call.argument<String>("path")
                            ?: throw IllegalArgumentException("Falta la ruta del APK.")
                        val apk = File(path)
                        if (!apk.exists() || apk.length() < 1024) {
                            throw IllegalArgumentException("El APK no existe o está incompleto.")
                        }
                        val signingFlags = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                            PackageManager.GET_SIGNING_CERTIFICATES
                        } else {
                            @Suppress("DEPRECATION")
                            PackageManager.GET_SIGNATURES
                        }
                        val archiveInfo = packageManager.getPackageArchiveInfo(
                            apk.absolutePath,
                            signingFlags
                        ) ?: throw IllegalArgumentException("Android no reconoce el archivo como APK instalable.")
                        if (archiveInfo.packageName != packageName) {
                            throw IllegalArgumentException("El APK pertenece a otra aplicación.")
                        }
                        val installedInfo = packageManager.getPackageInfo(packageName, signingFlags)
                        val archiveSigners = archiveInfo.signerFingerprints()
                        val installedSigners = installedInfo.signerFingerprints()
                        require(
                            archiveSigners.isNotEmpty() &&
                                installedSigners.isNotEmpty() &&
                                archiveSigners == installedSigners
                        ) {
                            "El certificado de firma del APK no coincide con eShokFix instalado."
                        }
                        val downloadedVersion = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                            archiveInfo.longVersionCode
                        } else {
                            @Suppress("DEPRECATION")
                            archiveInfo.versionCode.toLong()
                        }
                        val installedVersion = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                            installedInfo.longVersionCode
                        } else {
                            @Suppress("DEPRECATION")
                            installedInfo.versionCode.toLong()
                        }
                        if (downloadedVersion <= installedVersion) {
                            throw IllegalArgumentException("Esta versión no es más reciente que la instalada.")
                        }
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
                            !packageManager.canRequestPackageInstalls()) {
                            result.error("INSTALL_PERMISSION_REQUIRED",
                                "Autoriza a eShokFix para instalar actualizaciones.", null)
                            return@setMethodCallHandler
                        }
                        val uri = FileProvider.getUriForFile(this, "$packageName.fileprovider", apk)
                        if (externalIntentResult != null) {
                            result.error("EXTERNAL_ACTIVITY_BUSY", "Ya hay una actividad externa abierta.", null)
                            return@setMethodCallHandler
                        }
                        val intent = Intent(Intent.ACTION_VIEW).apply {
                            setDataAndType(uri, "application/vnd.android.package-archive")
                            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                        }
                        externalIntentResult = result
                        try {
                            startActivityForResult(intent, REQUEST_INSTALL_APK)
                        } catch (error: Exception) {
                            externalIntentResult = null
                            throw error
                        }
                    } catch (error: Exception) {
                        result.error("APK_INSTALL_FAILED", error.message, null)
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun PackageInfo.signerFingerprints(): Set<String> {
        val certificates = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            signingInfo?.apkContentsSigners
        } else {
            @Suppress("DEPRECATION")
            signatures
        }
        return certificates?.map { signer ->
            MessageDigest.getInstance("SHA-256").digest(signer.toByteArray())
                .joinToString("") { byte -> "%02x".format(byte.toInt() and 0xff) }
        }?.toSet() ?: emptySet()
    }

    private fun loadDeviceKeyStore(): KeyStore {
        return KeyStore.getInstance(ANDROID_KEYSTORE).apply { load(null) }
    }

    private fun ensureDeviceKeyPair() {
        val keyStore = loadDeviceKeyStore()
        if (keyStore.containsAlias(DEVICE_KEY_ALIAS)) return

        val generator = KeyPairGenerator.getInstance(
            KeyProperties.KEY_ALGORITHM_EC,
            ANDROID_KEYSTORE
        )
        val spec = KeyGenParameterSpec.Builder(
            DEVICE_KEY_ALIAS,
            KeyProperties.PURPOSE_SIGN or KeyProperties.PURPOSE_VERIFY
        )
            .setAlgorithmParameterSpec(ECGenParameterSpec("secp256r1"))
            .setDigests(KeyProperties.DIGEST_SHA256)
            .setUserAuthenticationRequired(false)
            .build()
        generator.initialize(spec)
        generator.generateKeyPair()
    }

    private fun getOrCreateDeviceIdentity(): Map<String, String> {
        ensureDeviceKeyPair()
        val keyStore = loadDeviceKeyStore()
        val certificate = keyStore.getCertificate(DEVICE_KEY_ALIAS)
            ?: throw IllegalStateException("Android Keystore no devolvió el certificado del dispositivo.")
        val publicDer = certificate.publicKey.encoded
            ?: throw IllegalStateException("Android Keystore no devolvió la clave pública.")
        val fingerprint = MessageDigest.getInstance("SHA-256").digest(publicDer)
            .joinToString("") { byte -> "%02x".format(byte.toInt() and 0xff) }
        @Suppress("DEPRECATION")
        val packageInfo = packageManager.getPackageInfo(packageName, 0)
        return mapOf(
            "device_public_key" to Base64.encodeToString(publicDer, Base64.NO_WRAP),
            "device_fingerprint" to fingerprint,
            "manufacturer" to Build.MANUFACTURER.orEmpty(),
            "model" to Build.MODEL.orEmpty(),
            "device" to Build.DEVICE.orEmpty(),
            "os_version" to Build.VERSION.RELEASE.orEmpty(),
            "sdk_int" to Build.VERSION.SDK_INT.toString(),
            "app_version" to (packageInfo.versionName ?: "unknown")
        )
    }

    private fun signDeviceDocument(encodedData: String): String {
        ensureDeviceKeyPair()
        val privateKey = loadDeviceKeyStore().getKey(DEVICE_KEY_ALIAS, null) as? PrivateKey
            ?: throw IllegalStateException("No se encontró la clave privada del dispositivo.")
        val data = Base64.decode(encodedData, Base64.NO_WRAP)
        val signer = Signature.getInstance("SHA256withECDSA")
        signer.initSign(privateKey)
        signer.update(data)
        return Base64.encodeToString(signer.sign(), Base64.NO_WRAP)
    }

    @Deprecated("Deprecated by Android, retained for FlutterActivity compatibility")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == REQUEST_INSTALL_PERMISSION ||
            requestCode == REQUEST_INSTALL_APK) {
            val callback = externalIntentResult ?: return
            externalIntentResult = null
            callback.success(true)
            return
        }
        if (requestCode != REQUEST_EXPORT &&
            requestCode != REQUEST_IMPORT &&
            requestCode != REQUEST_EXPORT_EVIDENCE) return
        val callback = backupResult ?: return
        try {
            if (resultCode != Activity.RESULT_OK || data?.data == null) {
                callback.success(null)
                return
            }
            val uri = data.data!!
            if (requestCode == REQUEST_EXPORT || requestCode == REQUEST_EXPORT_EVIDENCE) {
                val sourcePath = backupSourcePath
                    ?: throw IllegalStateException("Se perdió la ruta del archivo que se va a exportar.")
                val source = File(sourcePath)
                if (!source.exists() || !source.isFile) {
                    throw IllegalStateException("El archivo que se va a exportar ya no existe.")
                }
                val output = contentResolver.openOutputStream(uri, "w")
                    ?: throw IllegalStateException("No se pudo abrir el destino seleccionado.")
                output.use { stream ->
                    source.inputStream().use { input -> input.copyTo(stream) }
                }
                callback.success(uri.toString())
            } else {
                val destination = File(cacheDir, "eshokfix-restore-${System.currentTimeMillis()}.db")
                val input = contentResolver.openInputStream(uri)
                    ?: throw IllegalStateException("No se pudo leer el archivo seleccionado.")
                input.use { inputStream ->
                    destination.outputStream().use { output -> inputStream.copyTo(output) }
                }
                callback.success(destination.absolutePath)
            }
        } catch (error: Exception) {
            callback.error("BACKUP_IO", error.message, null)
        } finally {
            clearPending()
        }
    }

    private fun clearPending() {
        backupResult = null
        backupAction = null
        backupSourcePath = null
    }

    companion object {
        private const val INVENTORY_EXPORT_CHANNEL_NAME = "com.eshokfix.mobile/inventory_export"
        private const val SOUND_CHANNEL_NAME = "com.eshokfix.mobile/app_sounds"
        private const val CHANNEL_NAME = "com.eshokfix.mobile/database_backup"
        private const val SESSION_LIFECYCLE_CHANNEL_NAME = "com.eshokfix.mobile/session_lifecycle"
        private const val SESSION_LIFECYCLE_PREFS = "eshokfix.session.lifecycle"
        private const val SESSION_EXIT_MARKER = "logout_on_next_start"
        private const val EXTERNAL_ACTIVITY_ACTIVE = "external_activity_active"
        private const val UPDATE_CHANNEL_NAME = "com.eshokfix.mobile/app_updates"
        private const val DEVICE_IDENTITY_CHANNEL_NAME = "com.eshokfix.mobile/device_identity"
        private const val DEVICE_KEY_ALIAS = "com.eshokfix.mobile.device.identity.v1"
        private const val ANDROID_KEYSTORE = "AndroidKeyStore"
        private const val REQUEST_EXPORT = 7411
        private const val REQUEST_EXPORT_EVIDENCE = 7413
        private const val REQUEST_IMPORT = 7412
        private const val REQUEST_INSTALL_PERMISSION = 7414
        private const val REQUEST_INSTALL_APK = 7415
        private const val ACTION_EXPORT = "EXPORT"
        private const val ACTION_EXPORT_EVIDENCE = "EXPORT_EVIDENCE"
        private const val ACTION_IMPORT = "IMPORT"
    }
}
