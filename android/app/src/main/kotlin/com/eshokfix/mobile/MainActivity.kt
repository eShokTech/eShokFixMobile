package com.eshokfix.mobile

import android.os.Build
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.security.KeyPairGenerator
import java.security.KeyStore
import java.security.MessageDigest
import java.security.PrivateKey
import java.security.Signature
import java.security.spec.ECGenParameterSpec

class MainActivity : FlutterActivity() {
    companion object {
        private const val CHANNEL = "com.eshokfix.mobile/device_identity"
        private const val KEY_ALIAS = "com.eshokfix.mobile.device.identity.v1"
        private const val ANDROID_KEYSTORE = "AndroidKeyStore"
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            CHANNEL,
        ).setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "getOrCreateIdentity" -> result.success(getOrCreateIdentity())
                    "sign" -> {
                        val encoded = call.argument<String>("data")
                            ?: throw IllegalArgumentException("Falta el documento a firmar.")
                        result.success(sign(encoded))
                    }
                    else -> result.notImplemented()
                }
            } catch (error: Exception) {
                result.error(
                    "DEVICE_IDENTITY_FAILED",
                    error.message ?: "No se pudo acceder a la identidad segura del dispositivo.",
                    null,
                )
            }
        }
    }

    private fun loadKeyStore(): KeyStore {
        return KeyStore.getInstance(ANDROID_KEYSTORE).apply { load(null) }
    }

    private fun ensureDeviceKeyPair() {
        val keyStore = loadKeyStore()
        if (keyStore.containsAlias(KEY_ALIAS)) return

        val generator = KeyPairGenerator.getInstance(
            KeyProperties.KEY_ALGORITHM_EC,
            ANDROID_KEYSTORE,
        )
        val spec = KeyGenParameterSpec.Builder(
            KEY_ALIAS,
            KeyProperties.PURPOSE_SIGN or KeyProperties.PURPOSE_VERIFY,
        )
            .setAlgorithmParameterSpec(ECGenParameterSpec("secp256r1"))
            .setDigests(KeyProperties.DIGEST_SHA256)
            .setUserAuthenticationRequired(false)
            .build()
        generator.initialize(spec)
        generator.generateKeyPair()
    }

    private fun getOrCreateIdentity(): Map<String, String> {
        ensureDeviceKeyPair()
        val keyStore = loadKeyStore()
        val certificate = keyStore.getCertificate(KEY_ALIAS)
            ?: throw IllegalStateException("Android Keystore no devolvió el certificado del dispositivo.")
        val publicDer = certificate.publicKey.encoded
            ?: throw IllegalStateException("Android Keystore no devolvió la clave pública.")
        val digest = MessageDigest.getInstance("SHA-256").digest(publicDer)
        val fingerprint = digest.joinToString("") { byte ->
            "%02x".format(byte.toInt() and 0xff)
        }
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
            "app_version" to (packageInfo.versionName ?: "unknown"),
        )
    }

    private fun sign(encodedData: String): String {
        ensureDeviceKeyPair()
        val keyStore = loadKeyStore()
        val privateKey = keyStore.getKey(KEY_ALIAS, null) as? PrivateKey
            ?: throw IllegalStateException("No se encontró la clave privada del dispositivo.")
        val data = Base64.decode(encodedData, Base64.NO_WRAP)
        val signer = Signature.getInstance("SHA256withECDSA")
        signer.initSign(privateKey)
        signer.update(data)
        return Base64.encodeToString(signer.sign(), Base64.NO_WRAP)
    }
}
