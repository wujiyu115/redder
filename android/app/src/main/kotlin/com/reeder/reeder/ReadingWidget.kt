package com.reeder.reeder

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.widget.RemoteViews

class ReadingWidget : AppWidgetProvider() {
    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) {
        val count = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).getInt(UNREAD, -1)
        render(context, manager, ids, count.takeIf { it >= 0 })
    }

    companion object {
        private const val PREFS = "reading_widget"
        private const val UNREAD = "unreadCount"

        fun publish(context: Context, count: Int?) {
            // The launcher may add or restore a widget while Flutter isn't running.
            val editor = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit()
            if (count == null) editor.remove(UNREAD) else editor.putInt(UNREAD, count)
            editor.apply()
            val manager = AppWidgetManager.getInstance(context)
            val ids = manager.getAppWidgetIds(ComponentName(context, ReadingWidget::class.java))
            if (ids.isNotEmpty()) render(context, manager, ids, count)
        }

        private fun render(context: Context, manager: AppWidgetManager, ids: IntArray, count: Int?) {
            val views = RemoteViews(context.packageName, R.layout.reading_widget)
            views.setTextViewText(R.id.widget_count, count?.toString() ?: "—")
            fun bind(view: Int, action: String) {
                val intent = Intent(context, MainActivity::class.java).setAction(action)
                    .addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP)
                views.setOnClickPendingIntent(view, PendingIntent.getActivity(
                    context, view, intent, PendingIntent.FLAG_IMMUTABLE
                ))
            }
            bind(R.id.widget_unread, ACTION_OPEN_UNREAD)
            bind(R.id.widget_continue, ACTION_OPEN_CONTINUE_READING)
            bind(R.id.widget_later, ACTION_OPEN_LATER)
            manager.updateAppWidget(ids, views)
        }
    }
}
