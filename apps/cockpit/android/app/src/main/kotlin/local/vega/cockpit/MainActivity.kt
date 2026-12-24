package local.vega.cockpit

import android.os.Build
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
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "vega/local-alerts")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "speak" -> speak(call.arguments as? String, result)
                    "vibrate" -> result.success(vibrate(call.arguments as Int))
                    else -> result.notImplemented()
                }
            }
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
        releaseVoice()
        super.onDestroy()
    }
}
