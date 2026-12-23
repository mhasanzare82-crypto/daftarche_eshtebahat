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
        val match = Regex(
            """^(\\d{4}-\\d{2}-\\d{2}T\\d{2}:\\d{2}:\\d{2})(?:\\.(\\d+))?(Z|[+-]\\d{2}:\\d{2})?$"""
        ).matchEntire(value) ?: return 0L

        val datePart = match.groupValues[1]
        val fraction = match.groupValues[2]
        val zone = match.groupValues[3]
        val parser = when {
            zone == "Z" -> java.text.SimpleDateFormat(
                "yyyy-MM-dd'T'HH:mm:ss",
                java.util.Locale.US
            ).apply { timeZone = java.util.TimeZone.getTimeZone("UTC") }
            zone.isNotEmpty() -> java.text.SimpleDateFormat(
                "yyyy-MM-dd'T'HH:mm:ssXXX",
                java.util.Locale.US
            )
            else -> java.text.SimpleDateFormat(
                "yyyy-MM-dd'T'HH:mm:ss",
                java.util.Locale.US
            )
        }.apply { isLenient = false }

        return try {
            val base = parser.parse(if (zone.isNotEmpty() && zone != "Z") {
                datePart + zone
            } else {
                datePart
            })?.time ?: return 0L
            val milliseconds = fraction.padEnd(3, '0').take(3).toLongOrNull() ?: 0L
            base + milliseconds
        } catch (_: Exception) {
            0L
        }
    }

    private fun isQuickNoteCreatedByWidget(id: String): Boolean =
        id == "quick_note_widget_entries" || id.startsWith("quick_note_title_")
}
