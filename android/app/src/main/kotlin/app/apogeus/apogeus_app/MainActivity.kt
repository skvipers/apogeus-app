package app.apogeus.apogeus_app

import android.app.Activity
import android.Manifest
import android.content.pm.PackageManager
import android.media.AudioFormat
import android.media.AudioRecord
import android.media.MediaRecorder
import android.app.KeyguardManager
import android.content.Context
import android.content.Intent
import android.hardware.biometrics.BiometricManager
import android.hardware.biometrics.BiometricPrompt
import android.net.Uri
import android.os.Build
import android.os.CancellationSignal
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import androidx.credentials.CredentialManager
import androidx.credentials.CredentialManagerCallback
import androidx.credentials.GetCredentialRequest
import androidx.credentials.GetCredentialResponse
import androidx.credentials.GetPublicKeyCredentialOption
import androidx.credentials.PublicKeyCredential
import androidx.credentials.exceptions.GetCredentialException
import androidx.credentials.exceptions.GetCredentialCancellationException
import androidx.credentials.exceptions.NoCredentialException
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.net.URI
import java.security.KeyPairGenerator
import java.security.KeyStore
import java.security.MessageDigest
import java.security.PrivateKey
import java.security.Signature
import java.security.spec.ECGenParameterSpec
import java.util.Locale

class MainActivity : FlutterActivity() {
    companion object {
        private const val AUTH_CHANNEL = "apogeus/auth"
        private const val REQ_CONFIRM_CREDENTIAL = 4412
    }

    private fun resolveLocuGardKeyAlias(origin: String?): String {
        val raw = origin?.trim() ?: throw IllegalArgumentException("Missing LocuGard origin")
        if (raw.isEmpty()) throw IllegalArgumentException("Missing LocuGard origin")
        val uri = URI(raw)
        val host = uri.host?.lowercase(Locale.US)
        val path = uri.rawPath.orEmpty()
        if (uri.scheme != "https" || host.isNullOrEmpty() ||
            uri.rawUserInfo != null || uri.rawQuery != null || uri.rawFragment != null ||
            (path.isNotEmpty() && path != "/")
        ) {
            throw IllegalArgumentException("Invalid LocuGard HTTPS origin")
        }
        val port = if (uri.port != -1) uri.port else 443
        val canonical = if (port == 443) "https://$host" else "https://$host:$port"
        if (port == 8443 && !host.contains(':')) {
            return "Apogeus-LocuGard-$host"
        }
        val digest = MessageDigest.getInstance("SHA-256")
            .digest(canonical.toByteArray(Charsets.UTF_8))
            .joinToString("") { "%02x".format(it) }
        return "Apogeus-LocuGard_v2_$digest"
    }

    private var pendingCredentialResult: MethodChannel.Result? = null
    private var passkeyRequest: CancellationSignal? = null
    private var micPermission: MethodChannel.Result? = null
    private var recorder: AudioRecord? = null

    private fun releaseMic() {
        val mic = recorder ?: return
        recorder = null
        try {
            if (mic.recordingState == AudioRecord.RECORDSTATE_RECORDING) mic.stop()
        } finally {
            mic.release()
        }
    }

    override fun onStop() {
        releaseMic()
        super.onStop()
    }

    override fun onDestroy() {
        passkeyRequest?.cancel()
        super.onDestroy()
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == 4413) {
            micPermission?.success(grantResults.firstOrNull() == PackageManager.PERMISSION_GRANTED)
            micPermission = null
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "apogeus/audio")
            .setMethodCallHandler { call, result ->
                try {
                    when (call.method) {
                        "permission" -> {
                            if (checkSelfPermission(Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED) {
                                result.success(true)
                            } else if (micPermission == null) {
                                micPermission = result
                                requestPermissions(arrayOf(Manifest.permission.RECORD_AUDIO), 4413)
                            } else {
                                result.success(false)
                            }
                        }
                        "start" -> {
                            releaseMic()
                            val mono = AudioFormat.CHANNEL_IN_MONO
                            val pcm = AudioFormat.ENCODING_PCM_16BIT
                            val min = AudioRecord.getMinBufferSize(16000, mono, pcm)
                            check(min > 0)
                            val mic = AudioRecord(MediaRecorder.AudioSource.VOICE_RECOGNITION,
                                16000, mono, pcm, maxOf(16384, min))
                            recorder = mic
                            check(mic.state == AudioRecord.STATE_INITIALIZED)
                            mic.startRecording()
                            check(mic.recordingState == AudioRecord.RECORDSTATE_RECORDING)
                            result.success(true)
                        }
                        "readPcm" -> {
                            val mic = checkNotNull(recorder)
                            val bytes = ByteArray(8192)
                            val count = mic.read(bytes, 0, bytes.size, AudioRecord.READ_NON_BLOCKING)
                            check(count >= 0)
                            result.success(bytes.copyOf(count))
                        }
                        "cancel" -> {
                            releaseMic()
                            result.success(true)
                        }
                        else -> result.notImplemented()
                    }
                } catch (e: Exception) {
                    releaseMic()
                    result.error("mic_unavailable", e.message, null)
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, AUTH_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getDeviceName" -> {
                        val mfg = Build.MANUFACTURER?.trim().orEmpty()
                        val model = Build.MODEL?.trim().orEmpty()
                        val label = listOf(mfg, model)
                            .filter { it.isNotEmpty() }
                            .joinToString(" ")
                            .ifEmpty { "Android" }
                        result.success("Apogeus Android ($label)")
                    }
                    "ensureKey" -> {
                        val origin = call.argument<String>("origin")
                        try {
                            val alias = resolveLocuGardKeyAlias(origin)
                            result.success(ensureKeyAndExportPem(alias))
                        } catch (e: IllegalArgumentException) {
                            result.error("invalid_args", e.message ?: "Invalid origin", null)
                        } catch (e: Exception) {
                            result.error("keystore_error", e.message ?: e.toString(), null)
                        }
                    }
                    "sign" -> {
                        val payload = call.argument<ByteArray>("payload")
                        val origin = call.argument<String>("origin")
                        if (payload == null) {
                            result.error("invalid_args", "Missing payload", null)
                            return@setMethodCallHandler
                        }
                        try {
                            val alias = resolveLocuGardKeyAlias(origin)
                            result.success(signPayload(alias, payload))
                        } catch (e: IllegalArgumentException) {
                            result.error("invalid_args", e.message ?: "Invalid origin", null)
                        } catch (e: Exception) {
                            result.error("sign_error", e.message ?: e.toString(), null)
                        }
                    }
                    "verifyUser" -> {
                        val message = call.argument<String>("message") ?: "Вход в Apogeus"
                        verifyUser(message, result)
                    }
                    "getPasskeyAssertion" -> getPasskeyAssertion(call.argument<String>("options"), result)
                    "openUrl" -> {
                        val url = call.argument<String>("url")
                        if (url.isNullOrBlank()) {
                            result.error("invalid_args", "Missing url", null)
                            return@setMethodCallHandler
                        }
                        try {
                            val intent = Intent(Intent.ACTION_VIEW, Uri.parse(url)).apply {
                                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            }
                            startActivity(intent)
                            result.success(true)
                        } catch (e: Exception) {
                            result.error("open_url_failed", e.message ?: e.toString(), null)
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun getPasskeyAssertion(options: String?, result: MethodChannel.Result) {
        if (options.isNullOrBlank() || passkeyRequest != null || Build.VERSION.SDK_INT < 28) {
            result.error("passkey_unavailable", "Passkey request unavailable", null)
            return
        }
        val signal = CancellationSignal()
        passkeyRequest = signal
        try {
            val request = GetCredentialRequest(listOf(GetPublicKeyCredentialOption(options)))
            CredentialManager.create(this).getCredentialAsync(this, request, signal, mainExecutor,
                object : CredentialManagerCallback<GetCredentialResponse, GetCredentialException> {
                    override fun onResult(response: GetCredentialResponse) {
                        passkeyRequest = null
                        val credential = response.credential as? PublicKeyCredential
                        if (credential == null) result.error("passkey_unavailable", "Expected a passkey", null)
                        else result.success(credential.authenticationResponseJson)
                    }

                    override fun onError(e: GetCredentialException) {
                        passkeyRequest = null
                        val code = when (e) {
                            is GetCredentialCancellationException -> "passkey_cancelled"
                            is NoCredentialException -> "passkey_missing"
                            else -> "passkey_unavailable"
                        }
                        result.error(code, null, null)
                    }
                })
        } catch (_: Exception) {
            passkeyRequest = null
            result.error("passkey_unavailable", null, null)
        }
    }

    private fun ensureKeyAndExportPem(keyAlias: String): String {
        val ks = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        val pubBytes: ByteArray = if (ks.containsAlias(keyAlias)) {
            val cert = ks.getCertificate(keyAlias)
                ?: throw IllegalStateException("KeyStore certificate missing")
            cert.publicKey.encoded
        } else {
            val kpg = KeyPairGenerator.getInstance(
                KeyProperties.KEY_ALGORITHM_EC,
                "AndroidKeyStore"
            )
            val spec = KeyGenParameterSpec.Builder(
                keyAlias,
                KeyProperties.PURPOSE_SIGN
            )
                .setAlgorithmParameterSpec(ECGenParameterSpec("secp256r1"))
                .setDigests(KeyProperties.DIGEST_SHA256)
                .build()
            kpg.initialize(spec)
            kpg.generateKeyPair().public.encoded
        }
        val b64 = Base64.encodeToString(pubBytes, Base64.NO_WRAP)
        return "-----BEGIN PUBLIC KEY-----\n$b64\n-----END PUBLIC KEY-----"
    }

    private fun signPayload(keyAlias: String, payload: ByteArray): String {
        val ks = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        if (!ks.containsAlias(keyAlias)) {
            throw IllegalStateException("Ключ устройства не найден — привяжите устройство заново")
        }
        val privateKey = ks.getKey(keyAlias, null) as? PrivateKey
            ?: throw IllegalStateException("Приватный ключ недоступен")
        val sig = Signature.getInstance("SHA256withECDSA")
        sig.initSign(privateKey)
        sig.update(payload)
        val der = sig.sign()
        return Base64.encodeToString(der, Base64.NO_WRAP)
    }

    private fun verifyUser(message: String, result: MethodChannel.Result) {
        val km = getSystemService(Context.KEYGUARD_SERVICE) as KeyguardManager
        if (!km.isDeviceSecure) {
            result.error(
                "no_lock_screen",
                "Настройте PIN, графический ключ или биометрию на устройстве",
                null
            )
            return
        }
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                val prompt = BiometricPrompt.Builder(this)
                    .setTitle("Apogeus")
                    .setSubtitle(message)
                    .setAllowedAuthenticators(
                        BiometricManager.Authenticators.BIOMETRIC_WEAK or
                            BiometricManager.Authenticators.DEVICE_CREDENTIAL
                    )
                    .build()
                prompt.authenticate(
                    CancellationSignal(),
                    mainExecutor,
                    object : BiometricPrompt.AuthenticationCallback() {
                        override fun onAuthenticationSucceeded(res: BiometricPrompt.AuthenticationResult?) {
                            result.success(true)
                        }

                        override fun onAuthenticationError(errorCode: Int, errString: CharSequence?) {
                            result.success(false)
                        }
                    }
                )
                return
            }
            if (Build.VERSION.SDK_INT == Build.VERSION_CODES.Q) {
                @Suppress("DEPRECATION")
                val prompt = BiometricPrompt.Builder(this)
                    .setTitle("Apogeus")
                    .setSubtitle(message)
                    .setDeviceCredentialAllowed(true)
                    .build()
                prompt.authenticate(
                    CancellationSignal(),
                    mainExecutor,
                    object : BiometricPrompt.AuthenticationCallback() {
                        override fun onAuthenticationSucceeded(res: BiometricPrompt.AuthenticationResult?) {
                            result.success(true)
                        }

                        override fun onAuthenticationError(errorCode: Int, errString: CharSequence?) {
                            result.success(false)
                        }
                    }
                )
                return
            }
        } catch (_: Exception) {
            // Fall back to KeyguardManager credential confirmation below.
        }
        try {
            @Suppress("DEPRECATION")
            val intent = km.createConfirmDeviceCredentialIntent("Apogeus", message)
            if (intent == null) {
                result.success(false)
                return
            }
            pendingCredentialResult = result
            @Suppress("DEPRECATION")
            startActivityForResult(intent, REQ_CONFIRM_CREDENTIAL)
        } catch (e: Exception) {
            result.error("verify_failed", e.message ?: e.toString(), null)
        }
    }

    @Suppress("DEPRECATION")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode == REQ_CONFIRM_CREDENTIAL) {
            val cb = pendingCredentialResult
            pendingCredentialResult = null
            cb?.success(resultCode == Activity.RESULT_OK)
            return
        }
        super.onActivityResult(requestCode, resultCode, data)
    }
}
