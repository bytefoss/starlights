package com.bytefoss.starlights

import android.appwidget.AppWidgetManager
import android.content.Intent
import io.flutter.embedding.android.FlutterActivity

class MainActivity : FlutterActivity() {
    // leaving the app: the widget catches up with what was changed in it
    override fun onPause() {
        super.onPause()
        sendBroadcast(Intent(this, StarWidget::class.java).setAction(AppWidgetManager.ACTION_APPWIDGET_UPDATE))
    }
}
