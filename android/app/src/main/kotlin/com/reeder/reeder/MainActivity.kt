package com.reeder.reeder

import android.media.audiofx.AudioEffect
import android.media.audiofx.DynamicsProcessing
import android.os.Build
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodChannel

class MainActivity: AudioServiceActivity() {
    override fun configureFlutterEngine(engine: FlutterEngine) {
        super.configureFlutterEngine(engine)
        if (Build.VERSION.SDK_INT >= 28 && !engine.plugins.has(ShowEffects::class.java)) {
            engine.plugins.add(ShowEffects())
        }
    }
}

// The audio engine can keep playing after the activity is destroyed.
private class ShowEffects : FlutterPlugin {
    private lateinit var channel: MethodChannel
    private var effect: DynamicsProcessing? = null

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel = MethodChannel(binding.binaryMessenger, "reeder/show_effects")
        channel.setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "supported" -> result.success(AudioEffect.queryEffects()?.any {
                        it.type == AudioEffect.EFFECT_TYPE_DYNAMICS_PROCESSING
                    } == true)
                    "apply" -> {
                        val session = call.argument<Int>("session") ?: 0
                        val voice = call.argument<Boolean>("voice") == true
                        val level = call.argument<Boolean>("level") == true
                        release()
                        if (session > 0 && (voice || level)) {
                            val config = DynamicsProcessing.Config.Builder(
                                DynamicsProcessing.VARIANT_FAVOR_FREQUENCY_RESOLUTION, 2,
                                voice, if (voice) 3 else 0, level, if (level) 1 else 0,
                                false, 0, level
                            ).build()
                            if (voice) {
                                // Leave speech frequencies intact and attenuate bass and treble.
                                config.setPreEqBandAllChannelsTo(0, DynamicsProcessing.EqBand(true, 250f, -4f))
                                config.setPreEqBandAllChannelsTo(1, DynamicsProcessing.EqBand(true, 4500f, 0f))
                                config.setPreEqBandAllChannelsTo(2, DynamicsProcessing.EqBand(true, 20000f, -2f))
                            }
                            if (level) {
                                config.setMbcBandAllChannelsTo(0, DynamicsProcessing.MbcBand(
                                    true, 20000f, 10f, 200f, 2f, -16f, 6f, -90f, 1f, 0f, 4f))
                            }
                            effect = DynamicsProcessing(0, session, config)
                            check(effect?.setEnabled(true) == AudioEffect.SUCCESS)
                        }
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            } catch (e: RuntimeException) {
                release()
                result.error("unsupported", e.message, null)
            }
        }
    }

    private fun release() {
        effect?.release()
        effect = null
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel.setMethodCallHandler(null)
        release()
    }
}
