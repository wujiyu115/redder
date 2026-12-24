package com.reeder.reeder

import android.content.Intent
import android.content.pm.ShortcutInfo
import android.content.pm.ShortcutManager
import android.graphics.drawable.Icon
import android.media.audiofx.AudioEffect
import android.media.audiofx.DynamicsProcessing
import android.os.Build
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodChannel

private const val ACTION_OPEN_LATER = "com.reeder.reeder.OPEN_LATER"
private const val ACTION_OPEN_CONTINUE_READING = "com.reeder.reeder.OPEN_CONTINUE_READING"
private const val ACTION_OPEN_UNREAD = "com.reeder.reeder.OPEN_UNREAD"

class MainActivity: AudioServiceActivity() {
    private var incomingChannel: MethodChannel? = null
    private var pendingIntent: Intent? = null

    override fun onCreate(state: android.os.Bundle?) {
        pendingIntent = intent
        super.onCreate(state)
    }

    override fun configureFlutterEngine(engine: FlutterEngine) {
        super.configureFlutterEngine(engine)
        incomingChannel = MethodChannel(engine.dartExecutor.binaryMessenger, "reeder/incoming_share")
        incomingChannel?.setMethodCallHandler { call, result ->
            if (call.method == "getInitial") {
                result.success(initialPayload())
                pendingIntent = null
            } else if (call.method == "updateShortcuts") {
                updateShortcuts(call.argument<Int>("unreadCount") ?: 0)
                result.success(null)
            } else {
                result.notImplemented()
            }
        }
        if (Build.VERSION.SDK_INT >= 28 && !engine.plugins.has(ShowEffects::class.java)) {
            engine.plugins.add(ShowEffects())
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        val payload = payload(intent) ?: return
        incomingChannel?.invokeMethod(payload.first, payload.second)
            ?: run { pendingIntent = intent }
    }

    private fun initialPayload(): Map<String, String>? {
        val current = pendingIntent ?: return null
        shortcutKind(current.action)?.let { return mapOf("kind" to it) }
        return payload(current)?.second
    }

    private fun payload(intent: Intent): Pair<String, Map<String, String>>? {
        shortcutKind(intent.action)?.let { return it to mapOf("kind" to it) }
        if (intent.action != Intent.ACTION_SEND) return null
        val text = intent.getStringExtra(Intent.EXTRA_TEXT) ?: return null
        return "share" to mapOf("kind" to "share", "text" to text)
    }

    private fun shortcutKind(action: String?): String? = when (action) {
        ACTION_OPEN_LATER -> "openLater"
        ACTION_OPEN_CONTINUE_READING -> "openContinueReading"
        ACTION_OPEN_UNREAD -> "openUnread"
        else -> null
    }

    private fun updateShortcuts(unreadCount: Int) {
        if (Build.VERSION.SDK_INT < 25) return
        val manager = getSystemService(ShortcutManager::class.java) ?: return
        val icon = Icon.createWithResource(this, R.mipmap.ic_launcher)
        fun shortcut(id: String, label: String, intentAction: String) =
            ShortcutInfo.Builder(this, id)
                .setShortLabel(label)
                .setLongLabel(label)
                .setIcon(icon)
                .setIntent(Intent(intentAction).setClass(this, MainActivity::class.java))
                .build()
        manager.setDynamicShortcuts(listOf(
            shortcut("later", "Later", ACTION_OPEN_LATER),
            shortcut("continueReading", "Continue Reading", ACTION_OPEN_CONTINUE_READING),
            shortcut("unread", "Unread ($unreadCount)", ACTION_OPEN_UNREAD),
        ))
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
