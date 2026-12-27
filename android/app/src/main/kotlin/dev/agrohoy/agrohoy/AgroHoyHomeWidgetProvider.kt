package dev.agrohoy.agrohoy

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.widget.RemoteViews

class AgroHoyHomeWidgetProvider : AppWidgetProvider() {
    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray,
    ) {
        for (appWidgetId in appWidgetIds) {
            updateWidget(context, appWidgetManager, appWidgetId)
        }
    }

    companion object {
        private const val PREFS_NAME = "agrohoy_home_widget"
        private const val KEY_CAMPAIGN_NAME = "campaign_name"
        private const val KEY_CASH_TEXT = "cash_text"
        private const val KEY_PENDING_SUMMARY = "pending_summary"
        private const val KEY_UPDATED_LABEL = "updated_label"

        private const val ACTION_SHORTCUT = "dev.agrohoy.agrohoy.SHORTCUT"
        private const val EXTRA_SHORTCUT_ACTION = "shortcut_action"

        private const val REQ_OPEN_APP = 5100
        private const val REQ_SCAN_PURCHASE = 5101
        private const val REQ_QUICK_NOTE = 5102

        fun saveAndRefresh(
            context: Context,
            campaignName: String,
            cashText: String,
            pendingSummary: String,
            updatedLabel: String,
        ) {
            val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            prefs.edit()
                .putString(KEY_CAMPAIGN_NAME, campaignName.trim().take(80))
                .putString(KEY_CASH_TEXT, cashText.trim().take(40))
                .putString(KEY_PENDING_SUMMARY, pendingSummary.trim().take(80))
                .putString(KEY_UPDATED_LABEL, updatedLabel.trim().take(24))
                .apply()
            updateAllWidgets(context)
        }

        fun updateAllWidgets(context: Context) {
            val manager = AppWidgetManager.getInstance(context)
            val component = ComponentName(context, AgroHoyHomeWidgetProvider::class.java)
            val ids = manager.getAppWidgetIds(component)
            if (ids.isEmpty()) return
            for (appWidgetId in ids) {
                updateWidget(context, manager, appWidgetId)
            }
        }

        private fun updateWidget(
            context: Context,
            manager: AppWidgetManager,
            appWidgetId: Int,
        ) {
            val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            val campaignName = prefs.getString(KEY_CAMPAIGN_NAME, null)
                ?.takeIf { it.isNotBlank() }
                ?: context.getString(R.string.widget_default_campaign)
            val cashText = prefs.getString(KEY_CASH_TEXT, null)
                ?.takeIf { it.isNotBlank() }
                ?: context.getString(R.string.widget_default_cash)
            val pendingSummary = prefs.getString(KEY_PENDING_SUMMARY, null)
                ?.takeIf { it.isNotBlank() }
                ?: context.getString(R.string.widget_default_pending)
            val updatedLabel = prefs.getString(KEY_UPDATED_LABEL, "") ?: ""

            val views = RemoteViews(context.packageName, R.layout.agrohoy_home_widget)
            views.setTextViewText(R.id.widget_campaign_name, campaignName)
            views.setTextViewText(R.id.widget_cash_value, cashText)
            views.setTextViewText(R.id.widget_pending_summary, pendingSummary)
            views.setTextViewText(R.id.widget_updated_label, updatedLabel)

            val openIntent = Intent(context, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or
                    Intent.FLAG_ACTIVITY_CLEAR_TOP or
                    Intent.FLAG_ACTIVITY_SINGLE_TOP
            }
            val openPending = PendingIntent.getActivity(
                context,
                REQ_OPEN_APP,
                openIntent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
            views.setOnClickPendingIntent(R.id.widget_root, openPending)

            val scanIntent = Intent(context, MainActivity::class.java).apply {
                action = ACTION_SHORTCUT
                putExtra(EXTRA_SHORTCUT_ACTION, "scan_purchase")
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or
                    Intent.FLAG_ACTIVITY_CLEAR_TOP or
                    Intent.FLAG_ACTIVITY_SINGLE_TOP
            }
            val scanPending = PendingIntent.getActivity(
                context,
                REQ_SCAN_PURCHASE,
                scanIntent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
            views.setOnClickPendingIntent(R.id.widget_btn_scan, scanPending)

            val voiceIntent = Intent(context, MainActivity::class.java).apply {
                action = ACTION_SHORTCUT
                putExtra(EXTRA_SHORTCUT_ACTION, "quick_note")
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or
                    Intent.FLAG_ACTIVITY_CLEAR_TOP or
                    Intent.FLAG_ACTIVITY_SINGLE_TOP
            }
            val voicePending = PendingIntent.getActivity(
                context,
                REQ_QUICK_NOTE,
                voiceIntent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
            views.setOnClickPendingIntent(R.id.widget_btn_voice, voicePending)

            manager.updateAppWidget(appWidgetId, views)
        }
    }
}
