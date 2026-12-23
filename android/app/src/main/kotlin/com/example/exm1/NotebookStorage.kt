package com.example.exm1

import android.content.Context
import org.json.JSONArray
import org.json.JSONObject

/**
 * The single native write boundary for notebook_notes.
 *
 * QuickNoteActivity and Flutter's MethodChannel writer use the same process
 * lock, so each read/merge/commit is serialized.
 */
object NotebookStorage {
    const val NOTES_KEY = "flutter.notebook_notes"
    val lock = Any()

    fun saveFlutterSnapshot(context: Context, incomingJson: String) {
        synchronized(lock) {
            val prefs = context.getSharedPreferences(
                "FlutterSharedPreferences",
                Context.MODE_PRIVATE
            )
            val incoming = JSONArray(incomingJson)
            val storedRaw = prefs.getString(NOTES_KEY, null)
            val stored = if (storedRaw.isNullOrBlank()) JSONArray() else JSONArray(storedRaw)

            val merged = JSONArray()
            val incomingIndexes = mutableMapOf<String, Int>()
            for (index in 0 until incoming.length()) {
                val note = incoming.optJSONObject(index) ?: continue
                val id = note.optString("id")
                if (id.isNotBlank()) incomingIndexes[id] = index
                merged.put(note)
            }

            for (index in 0 until stored.length()) {
                val current = stored.optJSONObject(index) ?: continue
                val id = current.optString("id")
                if (id.isBlank()) continue

                val incomingIndex = incomingIndexes[id]
                if (incomingIndex != null) {
                    val proposed = merged.optJSONObject(incomingIndex) ?: continue
                    if (timestamp(current) > timestamp(proposed)) {
                        merged.put(incomingIndex, current)
                    }
                } else if (isQuickNoteCreatedByWidget(id)) {
                    // Preserve widget-created entries if Flutter's in-memory
                    // snapshot predates the native save.
                    merged.put(current)
                }
            }

            if (!prefs.edit().putString(NOTES_KEY, merged.toString()).commit()) {
                throw IllegalStateException("Unable to persist notebook notes")
            }
        }
    }

    private fun timestamp(note: JSONObject): Long {
        val value = note.optString("updated")
        val patterns = listOf(
            "yyyy-MM-dd'T'HH:mm:ss.SSSSSSX",
            "yyyy-MM-dd'T'HH:mm:ss.SSSX",
            "yyyy-MM-dd'T'HH:mm:ssX",
            "yyyy-MM-dd'T'HH:mm:ss.SSSSSS",
            "yyyy-MM-dd'T'HH:mm:ss.SSS",
            "yyyy-MM-dd'T'HH:mm:ss'Z'",
            "yyyy-MM-dd'T'HH:mm:ss.SSS'Z'"
        )
        for (pattern in patterns) {
            try {
                val parser = java.text.SimpleDateFormat(pattern, java.util.Locale.US).apply {
                    if (pattern.endsWith("'Z'")) {
                        timeZone = java.util.TimeZone.getTimeZone("UTC")
                    }
                    isLenient = false
                }
                val parsed = parser.parse(value)
                if (parsed != null) return parsed.time
            } catch (_: Exception) {
                // Try the next ISO-8601 precision variant.
            }
        }
        return 0L
    }

    private fun isQuickNoteCreatedByWidget(id: String): Boolean =
        id == "quick_note_widget_entries" || id.startsWith("quick_note_title_")
}
