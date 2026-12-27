package com.reeder.reeder

import android.content.ComponentName
import android.content.Intent
import android.content.pm.PackageManager
import android.content.pm.ShortcutInfo
import android.content.pm.ShortcutManager
import android.graphics.drawable.Icon
import android.os.Build
import android.util.Log
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

internal const val ACTION_OPEN_LATER = "com.reeder.reeder.OPEN_LATER"
internal const val ACTION_OPEN_CONTINUE_READING = "com.reeder.reeder.OPEN_CONTINUE_READING"
internal const val ACTION_OPEN_UNREAD = "com.reeder.reeder.OPEN_UNREAD"
private const val ICON_CHANNEL = "reeder/app_icon"
private val APP_ICON_ALIASES = mapOf(
    "default" to "com.reeder.reeder.MainActivityDefault",
    "sunset" to "com.reeder.reeder.MainActivitySunset",
    "forest" to "com.reeder.reeder.MainActivityForest",
)

class MainActivity: AudioServiceActivity() {
    private var imageOcr: ImageOcrChannel? = null
    private var incomingChannel: MethodChannel? = null
    private var pendingIntent: Intent? = null

    override fun onCreate(state: android.os.Bundle?) {
        pendingIntent = intent
        super.onCreate(state)
    }

    override fun configureFlutterEngine(engine: FlutterEngine) {
        super.configureFlutterEngine(engine)
        imageOcr = ImageOcrChannel(applicationContext, engine.dartExecutor.binaryMessenger)
        MethodChannel(engine.dartExecutor.binaryMessenger, "reeder/timezone").setMethodCallHandler { call, result ->
            if (call.method == "getTimeZone") result.success(java.util.TimeZone.getDefault().id)
            else result.notImplemented()
        }
        MethodChannel(engine.dartExecutor.binaryMessenger, "reeder/article_archive").setMethodCallHandler { call, result ->
            if (call.method != "directory") {
                result.notImplemented()
            } else {
                val directory = noBackupFilesDir.resolve("article_archive")
                if (directory.mkdirs() || directory.isDirectory) {
                    result.success(directory.absolutePath)
                } else {
                    result.error("archive_directory", "Cannot create archive directory", null)
                }
            }
        }
        incomingChannel = MethodChannel(engine.dartExecutor.binaryMessenger, "reeder/incoming_share")
        incomingChannel?.setMethodCallHandler { call, result ->
            if (call.method == "getInitial") {
                result.success(initialPayload())
                pendingIntent = null
            } else if (call.method == "updateShortcuts") {
                updateShortcuts(call.argument<Int>("unreadCount")?.coerceAtLeast(0))
                result.success(null)
            } else {
                result.notImplemented()
            }
        }
        MethodChannel(engine.dartExecutor.binaryMessenger, ICON_CHANNEL).setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "getIcon" -> result.success(currentAppIcon())
                    "setIcon" -> {
                        val icon = call.argument<String>("icon")
                        if (icon != null && setAppIcon(icon)) {
                            result.success(null)
                        } else {
                            result.error("invalid_icon", "Unknown app icon: $icon", null)
                        }
                    }
                    else -> result.notImplemented()
                }
            } catch (e: RuntimeException) {
                result.error("icon_error", e.message, null)
            }
        }
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        imageOcr?.dispose()
        imageOcr = null
        super.cleanUpFlutterEngine(flutterEngine)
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
        if (intent.action == Intent.ACTION_VIEW && intent.scheme == "reed") {
            val url = intent.dataString ?: return null
            return "reedLink" to mapOf("kind" to "reedLink", "url" to url)
        }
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

    private fun currentAppIcon(): String {
        val pm = packageManager
        return APP_ICON_ALIASES.entries.firstOrNull { (_, alias) ->
            pm.getComponentEnabledSetting(ComponentName(this, alias)) ==
                PackageManager.COMPONENT_ENABLED_STATE_ENABLED
        }?.key ?: "default"
    }

    private fun setAppIcon(id: String): Boolean {
        val target = APP_ICON_ALIASES[id] ?: return false
        val manager = getSystemService(ShortcutManager::class.java)
        val label = manager?.dynamicShortcuts?.firstOrNull { it.id == "unread" }?.shortLabel
        val pm = packageManager
        val flags = PackageManager.DONT_KILL_APP
        val enabled = PackageManager.COMPONENT_ENABLED_STATE_ENABLED
        val disabled = PackageManager.COMPONENT_ENABLED_STATE_DISABLED
        if (Build.VERSION.SDK_INT >= 33) {
            pm.setComponentEnabledSettings(APP_ICON_ALIASES.values.map { alias ->
                PackageManager.ComponentEnabledSetting(
                    ComponentName(this, alias), if (alias == target) enabled else disabled, flags
                )
            })
        } else {
            // Before Android 13, enable the new launcher before retiring the old one.
            pm.setComponentEnabledSetting(ComponentName(this, target), enabled, flags)
            for (alias in APP_ICON_ALIASES.values) {
                if (alias != target) pm.setComponentEnabledSetting(ComponentName(this, alias), disabled, flags)
            }
        }
        if (label != null) {
            try {
                publishUnreadShortcut(label)
            } catch (e: RuntimeException) {
                Log.w("MainActivity", "Unable to reattach unread shortcut", e)
            }
        }
        return true
    }

    private fun updateShortcuts(unreadCount: Int?) {
        ReadingWidget.publish(this, unreadCount)
        val label = unreadCount?.let { getString(R.string.shortcut_unread, it) }
            ?: getString(R.string.widget_unread)
        publishUnreadShortcut(label)
    }

    private fun publishUnreadShortcut(label: CharSequence) {
        val manager = getSystemService(ShortcutManager::class.java) ?: return
        val icon = Icon.createWithResource(this, R.mipmap.ic_launcher)
        val launcher = ComponentName(this, APP_ICON_ALIASES.getValue(currentAppIcon()))
        val unread = ShortcutInfo.Builder(this, "unread")
            .setActivity(launcher)
            .setShortLabel(label)
            .setIcon(icon)
            .setIntent(Intent(ACTION_OPEN_UNREAD).setClass(this, MainActivity::class.java))
            .build()
        manager.setDynamicShortcuts(listOf(unread))
    }
}
