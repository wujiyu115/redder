package com.reeder.reeder

import android.content.ClipData
import android.content.ClipDescription
import android.content.ClipboardManager
import android.content.Context
import android.graphics.BitmapFactory
import android.os.Handler
import android.os.Looper
import android.os.PersistableBundle
import android.speech.tts.TextToSpeech
import android.speech.tts.UtteranceProgressListener
import com.google.android.gms.tasks.Tasks
import com.google.mlkit.vision.common.InputImage
import com.google.mlkit.vision.text.TextRecognition
import com.google.mlkit.vision.text.chinese.ChineseTextRecognizerOptions
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import kotlin.concurrent.thread

internal class ImageOcrChannel(private val context: Context, messenger: BinaryMessenger) {
    private val channel = MethodChannel(messenger, "reeder/image_ocr")
    private val main = Handler(Looper.getMainLooper())
    private var speech: TextToSpeech? = null
    private var pending: MethodChannel.Result? = null

    init {
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "recognize" -> recognize(call.arguments as ByteArray, result)
                "copy" -> {
                    val clip = ClipData.newPlainText("", call.arguments as String)
                    clip.description.extras = PersistableBundle().apply {
                        putBoolean(ClipDescription.EXTRA_IS_SENSITIVE, true)
                    }
                    requireNotNull(context.getSystemService(ClipboardManager::class.java)).setPrimaryClip(clip)
                    result.success(null)
                }
                "speak" -> speak(call.argument<String>("text")!!, call.argument<String>("language")!!, result)
                "stop" -> {
                    finishSpeech()
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun recognize(crop: ByteArray, result: MethodChannel.Result) {
        thread {
            try {
                val bitmap = requireNotNull(BitmapFactory.decodeByteArray(crop, 0, crop.size))
                val text = TextRecognition.getClient(ChineseTextRecognizerOptions.Builder().build()).use {
                    Tasks.await(it.process(InputImage.fromBitmap(bitmap, 0))).text
                }
                main.post { result.success(text) }
            } catch (_: Exception) {
                main.post { result.error("ocr_failed", null, null) }
            }
        }
    }

    private fun speak(text: String, language: String, result: MethodChannel.Result) {
        finishSpeech()
        pending = result
        speech = TextToSpeech(context) { status ->
            main.post {
                if (pending !== result) return@post
                val engine = speech ?: return@post finishSpeech(false)
                try {
                    check(status == TextToSpeech.SUCCESS)
                    val voice = engine.voices.orEmpty().filter {
                        it.locale.language == language.substringBefore('-') &&
                            !it.isNetworkConnectionRequired &&
                            TextToSpeech.Engine.KEY_FEATURE_NOT_INSTALLED !in it.features.orEmpty()
                    }.maxByOrNull { it.locale.country == language.substringAfter('-') }
                        ?: return@post finishSpeech(false)
                    check(engine.setVoice(voice) == TextToSpeech.SUCCESS && engine.voice == voice)
                    engine.setOnUtteranceProgressListener(object : UtteranceProgressListener() {
                        override fun onStart(id: String) {}
                        override fun onDone(id: String) {
                            main.post { if (pending === result && id == "last") finishSpeech() }
                        }
                        override fun onStop(id: String, interrupted: Boolean) {
                            main.post { if (pending === result) finishSpeech() }
                        }
                        @Suppress("OVERRIDE_DEPRECATION") // Required abstract callback on Android.
                        override fun onError(id: String) {
                            main.post { if (pending === result) finishSpeech(false) }
                        }
                    })
                    var start = 0
                    while (start < text.length) {
                        var end = minOf(text.length, start + TextToSpeech.getMaxSpeechInputLength())
                        if (end < text.length && text[end - 1].isHighSurrogate()) end--
                        val id = if (end == text.length) "last" else start.toString()
                        check(engine.speak(text.substring(start, end), TextToSpeech.QUEUE_ADD, null, id) == TextToSpeech.SUCCESS)
                        start = end
                    }
                } catch (_: Exception) {
                    finishSpeech(false)
                }
            }
        }
    }

    private fun finishSpeech(success: Boolean = true) {
        val result = pending
        pending = null
        speech?.stop()
        speech?.shutdown()
        speech = null
        if (success) result?.success(null) else result?.error("offline_voice_unavailable", null, null)
    }

    fun dispose() {
        channel.setMethodCallHandler(null)
        finishSpeech()
    }
}
