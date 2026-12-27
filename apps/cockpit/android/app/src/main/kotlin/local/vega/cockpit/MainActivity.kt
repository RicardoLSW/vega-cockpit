package local.vega.cockpit

import android.content.Intent
import android.content.pm.PackageManager
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import io.flutter.plugin.common.EventChannel
import android.os.Build
import androidx.core.content.FileProvider
import java.io.File
import android.os.VibrationEffect
import android.os.Vibrator
import android.speech.tts.TextToSpeech
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var speech: TextToSpeech? = null
    private var pending: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        EventChannel(flutterEngine.dartExecutor.binaryMessenger, "vega/update-network")
            .setStreamHandler(updateNetwork)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "vega/update")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "directory" -> result.success(updateDir.apply { mkdirs() }.path)
                    "installed" -> {
                        val version = updates.getString("expected", null)
                        updates.edit().remove("expected").apply()
                        result.success(version)
                    }
                    "install" -> install(call.argument("path"), call.argument("version"), result)
                    else -> result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "vega/local-alerts")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "speak" -> speak(call.arguments as? String, result)
                    "vibrate" -> result.success(vibrate(call.arguments as Int))
                    else -> result.notImplemented()
                }
            }
    }

    // Active only during a startup check. Never send network identifiers to Dart.
    private val updateNetwork = object : EventChannel.StreamHandler {
        private var callback: ConnectivityManager.NetworkCallback? = null
        private val manager get() = getSystemService(ConnectivityManager::class.java)

        override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
            onCancel(null)
            val cm = manager ?: return events.success(false)
            val observer = object : ConnectivityManager.NetworkCallback() {
                fun update() = runOnUiThread {
                    if (callback !== this) return@runOnUiThread
                    val allowed = runCatching {
                        val caps = cm.getNetworkCapabilities(cm.activeNetwork)
                        caps != null && !cm.isActiveNetworkMetered &&
                            caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_METERED) &&
                            caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED)
                    }.getOrDefault(false)
                    events.success(allowed)
                }
                override fun onAvailable(network: Network) = update()
                override fun onCapabilitiesChanged(network: Network, caps: NetworkCapabilities) = update()
                override fun onLost(network: Network) = update()
            }
            callback = observer
            try {
                cm.registerDefaultNetworkCallback(observer)
                observer.update()
            } catch (_: RuntimeException) {
                onCancel(null)
                events.success(false)
            }
        }

        override fun onCancel(arguments: Any?) {
            val previous = callback ?: return
            callback = null
            runCatching { manager?.unregisterNetworkCallback(previous) }
        }
    }

    private val updateDir get() = File(cacheDir, "vega-apk")
    private val updates get() = getSharedPreferences("vega-update", MODE_PRIVATE)
    private var installer: MethodChannel.Result? = null

    @Suppress("DEPRECATION")
    private fun install(path: String?, version: String?, result: MethodChannel.Result) {
        if (installer != null || path == null || version == null) {
            return result.error("invalid", null, null)
        }
        val file = File(path).canonicalFile
        if (file.name != "update.apk" || file.parentFile?.parentFile != updateDir.canonicalFile) {
            return result.error("untrusted", null, null)
        }
        installer = result
        // Reading the APK and verifying its signing certificate can be expensive.
        Thread {
            val trusted = runCatching {
                val flags = PackageManager.GET_SIGNATURES
                val local = packageManager.getPackageInfo(packageName, flags)
                val apk = packageManager.getPackageArchiveInfo(file.path, flags) ?: return@runCatching false
                apk.packageName == packageName && apk.versionName == version &&
                    apk.versionCode > local.versionCode && local.signatures?.size == 1 &&
                    local.signatures.contentEquals(apk.signatures)
            }.getOrDefault(false)
            runOnUiThread {
                if (installer !== result) return@runOnUiThread
                if (!trusted || isFinishing || isDestroyed) {
                    installer = null
                    return@runOnUiThread result.error("untrusted", null, null)
                }
                try {
                    val uri = FileProvider.getUriForFile(this, "$packageName.updates", file)
                    val intent = Intent(Intent.ACTION_INSTALL_PACKAGE, uri)
                        .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                        .putExtra(Intent.EXTRA_RETURN_RESULT, true)
                    updates.edit().putString("expected", version).apply()
                    startActivityForResult(intent, 595)
                } catch (_: Exception) {
                    updates.edit().remove("expected").apply()
                    installer = null
                    result.error("installer", null, null)
                }
            }
        }.start()
    }

    @Deprecated("Package installer result")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode != 595) return super.onActivityResult(requestCode, resultCode, data)
        if (resultCode != RESULT_OK) updates.edit().remove("expected").apply()
        installer?.success(resultCode == RESULT_OK)
        installer = null
    }

    private fun speak(text: String?, result: MethodChannel.Result) {
        if (text == null || pending != null) releaseVoice()
        if (text == null) {
            result.success(true)
            return
        }
        speech?.let {
            result.success(play(it, text))
            return
        }
        pending = result
        speech = TextToSpeech(this) { status ->
            window.decorView.post {
                if (pending !== result) return@post
                pending = null
                val tts = speech
                val voice = if (status == TextToSpeech.SUCCESS) {
                    tts?.voices?.firstOrNull { it.locale.language == "zh" &&
                        !it.isNetworkConnectionRequired && "notInstalled" !in it.features }
                } else null
                val ok = tts != null && voice != null && tts.setVoice(voice) == TextToSpeech.SUCCESS && play(tts, text)
                if (!ok) releaseVoice()
                result.success(ok)
            }
        }
    }

    private fun play(tts: TextToSpeech, text: String): Boolean =
        tts.speak(text, TextToSpeech.QUEUE_FLUSH, null, "alert") == TextToSpeech.SUCCESS

    private fun releaseVoice() {
        pending?.success(false)
        pending = null
        speech?.stop()
        speech?.shutdown()
        speech = null
    }

    @Suppress("DEPRECATION")
    private fun vibrate(ms: Int): Boolean {
        val motor = getSystemService(VIBRATOR_SERVICE) as? Vibrator ?: return false
        if (!motor.hasVibrator()) return false
        when {
            ms <= 0 -> motor.cancel()
            Build.VERSION.SDK_INT >= 26 -> motor.vibrate(VibrationEffect.createOneShot(ms.toLong(), VibrationEffect.DEFAULT_AMPLITUDE))
            else -> motor.vibrate(ms.toLong())
        }
        return true
    }

    override fun onDestroy() {
        updateNetwork.onCancel(null)
        releaseVoice()
        super.onDestroy()
    }
}
