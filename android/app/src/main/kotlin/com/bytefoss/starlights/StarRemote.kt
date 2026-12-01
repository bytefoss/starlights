package com.bytefoss.starlights

import android.content.Context
import android.util.Log
import java.net.HttpURLConnection
import java.net.URL
import org.json.JSONArray
import org.json.JSONObject

/**
 * What the home-screen widget and the quick-settings tile share: the star the app
 * last used, and how to tell it something without the app running.
 */
object StarRemote {
    // the keys the app writes for the widget and tile: widgetHostPref and its neighbours in star.dart
    private const val HOST_KEY = "widget_host"
    private const val STAR_NAME_KEY = "widget_star_name"
    private const val PRESETS_KEY = "widget_presets"

    // where Flutter's shared_preferences keeps what the app writes, each key with a "flutter." prefix
    private fun readSaved(context: Context, key: String): String? =
        context.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE).getString("flutter.$key", null)

    fun readStarName(context: Context): String = readSaved(context, STAR_NAME_KEY) ?: "Star"

    /** The presets the app listed for the widget, as number and name. */
    fun listPresets(context: Context): List<Pair<Int, String>> = try {
        val saved = JSONArray(readSaved(context, PRESETS_KEY) ?: "[]")
        (0 until saved.length()).map { saved.getJSONObject(it).getInt("id") to saved.getJSONObject(it).getString("name") }
    } catch (error: Exception) {
        Log.w("StarLights", "listPresets", error)
        emptyList()
    }

    /**
     * Sends a change to the star's state and answers whether the star is now on, or
     * null when it did not answer. Waits for the star: call it off the main thread.
     */
    fun sendState(context: Context, statePatch: JSONObject): Boolean? {
        val host = readSaved(context, HOST_KEY) ?: return null
        return try {
            val connection = URL("http://$host/json/state").openConnection() as HttpURLConnection
            connection.connectTimeout = 4000
            connection.readTimeout = 5000
            connection.requestMethod = "POST"
            connection.doOutput = true
            connection.setRequestProperty("Content-Type", "application/json")
            // v: answer with the whole state, to learn whether the star is on
            connection.outputStream.use { it.write(statePatch.put("v", true).toString().toByteArray()) }
            JSONObject(connection.inputStream.bufferedReader().use { it.readText() }).getBoolean("on")
        } catch (error: Exception) {
            Log.w("StarLights", "sendState", error)
            null
        }
    }
}
