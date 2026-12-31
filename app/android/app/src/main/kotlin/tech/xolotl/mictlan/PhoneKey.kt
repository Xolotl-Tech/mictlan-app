package tech.xolotl.mictlan

import android.os.Build
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyPermanentlyInvalidatedException
import android.security.keystore.KeyProperties
import android.util.Base64
import androidx.biometric.BiometricManager
import androidx.biometric.BiometricManager.Authenticators.BIOMETRIC_STRONG
import androidx.biometric.BiometricManager.Authenticators.DEVICE_CREDENTIAL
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

/**
 * Llave para la terminal: no sale del chip y cada firma exige huella o rostro.
 *
 * Quien no los tiene, o los tiene averiados, puede elegir otra que también se
 * conforma con el código del teléfono. Solo existe una de las dos.
 */
class PhoneKey(private val activity: FragmentActivity) : MethodChannel.MethodCallHandler {
    private val strict = "mictlan_terminal"
    private val withPasscode = "mictlan_terminal_passcode"
    private val store = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }

    private val alias get() = if (store.containsAlias(withPasscode)) withPasscode else strict

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        try {
            when (call.method) {
                "read" -> result.success(publicKey())
                "options" -> result.success(
                    mapOf("biometrics" to can(BIOMETRIC_STRONG), "passcode" to canPasscode()),
                )
                "create" -> {
                    val passcode = call.argument<Boolean>("passcode") ?: false
                    if (ready(passcode, result)) result.success(create(passcode))
                }
                "sign" -> if (ready(alias == withPasscode, result)) sign(call, result)
                else -> result.notImplemented()
            }
        } catch (e: KeyPermanentlyInvalidatedException) {
            store.deleteEntry(alias)
            result.error("gone", null, null)
        } catch (e: Exception) {
            result.error("failed", null, null)
        }
    }

    private fun can(authenticators: Int) = BiometricManager.from(activity)
        .canAuthenticate(authenticators) == BiometricManager.BIOMETRIC_SUCCESS

    // Antes de Android 11 el código no puede autorizar una sola firma.
    private fun canPasscode() =
        Build.VERSION.SDK_INT >= Build.VERSION_CODES.R && can(DEVICE_CREDENTIAL)

    private fun ready(passcode: Boolean, result: MethodChannel.Result): Boolean {
        val ok = if (passcode) canPasscode() else can(BIOMETRIC_STRONG)
        if (!ok) result.error(if (passcode) "nopasscode" else "none", null, null)
        return ok
    }

    private fun publicKey(): String? =
        store.getCertificate(alias)?.let { Base64.encodeToString(it.publicKey.encoded, Base64.NO_WRAP) }

    private fun create(passcode: Boolean): String {
        store.deleteEntry(strict)
        store.deleteEntry(withPasscode)
        val name = if (passcode) withPasscode else strict
        val spec = KeyGenParameterSpec.Builder(name, KeyProperties.PURPOSE_SIGN)
            .setAlgorithmParameterSpec(ECGenParameterSpec("secp256r1"))
            .setDigests(KeyProperties.DIGEST_SHA256)
            .setUserAuthenticationRequired(true)
            .setInvalidatedByBiometricEnrollment(!passcode)
        // Antes de Android 11, sin decir nada, ya es huella o rostro en cada firma.
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            spec.setUserAuthenticationParameters(
                0,
                if (passcode) KeyProperties.AUTH_BIOMETRIC_STRONG or KeyProperties.AUTH_DEVICE_CREDENTIAL
                else KeyProperties.AUTH_BIOMETRIC_STRONG,
            )
        }
        KeyPairGenerator.getInstance(KeyProperties.KEY_ALGORITHM_EC, "AndroidKeyStore").run {
            initialize(spec.build())
            generateKeyPair()
        }
        return publicKey()!!
    }

    private fun sign(call: MethodCall, result: MethodChannel.Result) {
        val message = call.argument<ByteArray>("message")!!
        val passcode = alias == withPasscode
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
        val info = BiometricPrompt.PromptInfo.Builder()
            .setTitle("Mictlan")
            .setSubtitle(call.argument<String>("reason")!!)
        // Con el código, Android pone su propio botón y no admite otro.
        if (passcode) {
            info.setAllowedAuthenticators(BIOMETRIC_STRONG or DEVICE_CREDENTIAL)
        } else {
            info.setAllowedAuthenticators(BIOMETRIC_STRONG)
                .setNegativeButtonText(call.argument<String>("cancel")!!)
        }
        prompt.authenticate(info.build(), BiometricPrompt.CryptoObject(signature))
    }
}
