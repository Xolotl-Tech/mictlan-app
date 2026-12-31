package tech.xolotl.mictlan

import android.os.Build
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyPermanentlyInvalidatedException
import android.security.keystore.KeyProperties
import android.util.Base64
import androidx.biometric.BiometricManager
import androidx.biometric.BiometricManager.Authenticators.BIOMETRIC_STRONG
import androidx.biometric.BiometricPrompt
import androidx.core.content.ContextCompat
import androidx.fragment.app.FragmentActivity
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.security.KeyPairGenerator
import java.security.KeyStore
import java.security.PrivateKey
import java.security.Signature
import java.security.spec.ECGenParameterSpec

/** Llave para la terminal: no sale del chip y cada firma exige huella o rostro. */
class PhoneKey(private val activity: FragmentActivity) : MethodChannel.MethodCallHandler {
    private val alias = "mictlan_terminal"
    private val store = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        try {
            when (call.method) {
                "read" -> result.success(publicKey())
                "create" -> if (ready(result)) result.success(create())
                "sign" -> if (ready(result)) {
                    sign(call.argument("message")!!, call.argument("reason")!!, result)
                }
                else -> result.notImplemented()
            }
        } catch (e: KeyPermanentlyInvalidatedException) {
            store.deleteEntry(alias)
            result.error("gone", null, null)
        } catch (e: Exception) {
            result.error("failed", null, null)
        }
    }

    private fun ready(result: MethodChannel.Result): Boolean {
        val ok = BiometricManager.from(activity).canAuthenticate(BIOMETRIC_STRONG) ==
            BiometricManager.BIOMETRIC_SUCCESS
        if (!ok) result.error("none", null, null)
        return ok
    }

    private fun publicKey(): String? =
        store.getCertificate(alias)?.let { Base64.encodeToString(it.publicKey.encoded, Base64.NO_WRAP) }

    private fun create(): String {
        val spec = KeyGenParameterSpec.Builder(alias, KeyProperties.PURPOSE_SIGN)
            .setAlgorithmParameterSpec(ECGenParameterSpec("secp256r1"))
            .setDigests(KeyProperties.DIGEST_SHA256)
            .setUserAuthenticationRequired(true)
            .setInvalidatedByBiometricEnrollment(true)
        // Antes de Android 11, sin decir nada, ya es huella o rostro en cada firma.
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            spec.setUserAuthenticationParameters(0, KeyProperties.AUTH_BIOMETRIC_STRONG)
        }
        KeyPairGenerator.getInstance(KeyProperties.KEY_ALGORITHM_EC, "AndroidKeyStore").run {
            initialize(spec.build())
            generateKeyPair()
        }
        return publicKey()!!
    }

    private fun sign(message: ByteArray, reason: String, result: MethodChannel.Result) {
        val key = store.getKey(alias, null) as PrivateKey?
            ?: return result.error("gone", null, null)
        val signature = Signature.getInstance("SHA256withECDSA").apply { initSign(key) }
        val prompt = BiometricPrompt(
            activity, ContextCompat.getMainExecutor(activity),
            object : BiometricPrompt.AuthenticationCallback() {
                override fun onAuthenticationSucceeded(auth: BiometricPrompt.AuthenticationResult) {
                    try {
                        val s = auth.cryptoObject!!.signature!!
                        s.update(message)
                        result.success(s.sign())
                    } catch (e: Exception) {
                        result.error("failed", null, null)
                    }
                }

                override fun onAuthenticationError(code: Int, text: CharSequence) = result.error(
                    when (code) {
                        BiometricPrompt.ERROR_LOCKOUT, BiometricPrompt.ERROR_LOCKOUT_PERMANENT -> "locked"
                        BiometricPrompt.ERROR_NO_BIOMETRICS, BiometricPrompt.ERROR_HW_NOT_PRESENT -> "none"
                        else -> "canceled"
                    }, null, null,
                )
            },
        )
        prompt.authenticate(
            BiometricPrompt.PromptInfo.Builder()
                .setTitle("Mictlan")
                .setSubtitle(reason)
                .setNegativeButtonText("Cancelar")
                .setAllowedAuthenticators(BIOMETRIC_STRONG)
                .build(),
            BiometricPrompt.CryptoObject(signature),
        )
    }
}
