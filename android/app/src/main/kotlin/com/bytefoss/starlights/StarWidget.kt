package com.bytefoss.starlights

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.graphics.Color
import android.os.Bundle
import android.view.View
import android.widget.RemoteViews
import kotlin.concurrent.thread
import org.json.JSONObject

/**
 * The home-screen widget: the star's on/off button and its first presets. It can be
 * resized: wider shows more presets beside the name, taller adds rows of them.
 */
class StarWidget : AppWidgetProvider() {
    override fun onReceive(context: Context, intent: Intent) {
        super.onReceive(context, intent)
        // a tap on the widget carries the change to send; a plain update only asks the star how it is
        val statePatch = when (intent.action) {
            ACTION_SEND_STATE -> JSONObject(intent.getStringExtra(EXTRA_STATE_PATCH) ?: return)
            AppWidgetManager.ACTION_APPWIDGET_UPDATE -> JSONObject()
            else -> return
        }
        val isTap = intent.action == ACTION_SEND_STATE
        val pendingResult = goAsync() // keeps the app alive while the star answers
        thread {
            drawWidgets(context, StarRemote.sendState(context, statePatch), isTap)
            pendingResult.finish()
        }
    }

    // resized: lay the same content out again for the new size, without asking the star
    override fun onAppWidgetOptionsChanged(context: Context, widgetManager: AppWidgetManager, widgetId: Int, newOptions: Bundle) {
        drawWidgets(context, null, isTap = false)
    }

    private fun drawWidgets(context: Context, answeredOn: Boolean?, isTap: Boolean) {
        // The star is small and sometimes busy, above all just as the app is left. A check
        // that gets no answer keeps what the widget last knew; only a tap that fails says so.
        val remembered = context.getSharedPreferences("star_widget", Context.MODE_PRIVATE)
        if (answeredOn != null) remembered.edit().putBoolean("is_on", answeredOn).apply()
        val isOn = answeredOn ?: remembered.getBoolean("is_on", true)
        val hasFailedTap = answeredOn == null && isTap
        val widgetManager = AppWidgetManager.getInstance(context)
        val widgetIds = widgetManager.getAppWidgetIds(ComponentName(context, StarWidget::class.java))
        if (widgetIds.isEmpty()) return
        val starName = StarRemote.readStarName(context)
        val presets = StarRemote.listPresets(context)
        // every widget is drawn for its own size
        for (widgetId in widgetIds) {
            val size = widgetManager.getAppWidgetOptions(widgetId)
            val width = size.getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_WIDTH, 250)
            val height = size.getInt(AppWidgetManager.OPTION_APPWIDGET_MAX_HEIGHT, 40)
            // how many presets fit: beside the name in the top row, and in each row below it (all in dp)
            val topRowCount = ((width - 130) / 75).coerceIn(0, 3)
            val lowerRowCount = ((height - 64) / 48).coerceIn(0, 2)
            val perLowerRow = (width / 85).coerceIn(1, 3)
            val shownSlots = PRESET_VIEWS.take(topRowCount) +
                PRESET_VIEWS.subList(3, 6).take(if (lowerRowCount > 0) perLowerRow else 0) +
                PRESET_VIEWS.subList(6, 9).take(if (lowerRowCount > 1) perLowerRow else 0)

            val views = RemoteViews(context.packageName, R.layout.star_widget)
            views.setTextViewText(R.id.widget_star_name, if (hasFailedTap) "$starName\nno answer" else starName)
            views.setInt(R.id.widget_power, "setBackgroundResource", if (isOn) R.drawable.widget_power_on else R.drawable.widget_power_off)
            views.setInt(R.id.widget_power, "setColorFilter", if (isOn) Color.BLACK else Color.LTGRAY)
            views.setOnClickPendingIntent(R.id.widget_power, makeSendIntent(context, 0, JSONObject().put("on", "t"))) // "t" toggles
            views.setOnClickPendingIntent(
                R.id.widget_star_name,
                PendingIntent.getActivity(context, 0, Intent(context, MainActivity::class.java), PendingIntent.FLAG_IMMUTABLE),
            )
            PRESET_VIEWS.forEach { views.setViewVisibility(it, View.GONE) }
            shownSlots.zip(presets).forEachIndexed { slot, (viewId, preset) ->
                views.setViewVisibility(viewId, View.VISIBLE)
                views.setTextViewText(viewId, preset.second)
                views.setOnClickPendingIntent(viewId, makeSendIntent(context, slot + 1, JSONObject().put("ps", preset.first)))
            }
            // a lower row shows when it has at least one preset to offer
            val topRowPresets = minOf(topRowCount, presets.size)
            views.setViewVisibility(R.id.widget_row_1, if (lowerRowCount > 0 && presets.size > topRowPresets) View.VISIBLE else View.GONE)
            views.setViewVisibility(R.id.widget_row_2, if (lowerRowCount > 1 && presets.size > topRowPresets + perLowerRow) View.VISIBLE else View.GONE)
            widgetManager.updateAppWidget(widgetId, views)
        }
    }

    // each button needs its own request code, or Android hands every button the same intent
    private fun makeSendIntent(context: Context, requestCode: Int, statePatch: JSONObject): PendingIntent =
        PendingIntent.getBroadcast(
            context,
            requestCode,
            Intent(context, StarWidget::class.java).setAction(ACTION_SEND_STATE).putExtra(EXTRA_STATE_PATCH, statePatch.toString()),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )

    companion object {
        // top row first, then the two lower rows
        private val PRESET_VIEWS = listOf(
            R.id.widget_preset_1, R.id.widget_preset_2, R.id.widget_preset_3,
            R.id.widget_preset_4, R.id.widget_preset_5, R.id.widget_preset_6,
            R.id.widget_preset_7, R.id.widget_preset_8, R.id.widget_preset_9,
        )
        const val ACTION_SEND_STATE = "com.bytefoss.starlights.SEND_STATE"
        const val EXTRA_STATE_PATCH = "state_patch"
    }
}
