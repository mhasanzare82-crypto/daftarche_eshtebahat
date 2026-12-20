package com.example.exm1

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.view.View
import android.widget.RemoteViews
import org.json.JSONArray
import org.json.JSONObject
import kotlin.random.Random

class NotebookWidgetProvider : AppWidgetProvider() {
    override fun onReceive(context: Context, intent: Intent) {
        super.onReceive(context, intent)
        if (intent.action == ACTION_RANDOMIZE) {
            context.getSharedPreferences(PREFS_FILE, Context.MODE_PRIVATE).edit().remove(PINNED_TOPIC_ID).apply()
            chooseRandomQuote(context)
            refreshAll(context)
        }
    }

    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) {
        ids.forEach { id -> updateOne(context, manager, id) }
    }

    companion object {
        private const val PREFS_FILE = "FlutterSharedPreferences"
        private const val NOTES_KEY = "flutter.notebook_notes"
        private const val SELECTED_NOTE_IDS_KEY = "flutter.notebook_widget_selected_note_ids"
        private const val SELECTED_FOLDER_IDS_KEY = "flutter.notebook_widget_selected_folder_ids"
        private const val SELECTION_CONFIGURED_KEY = "flutter.notebook_widget_selection_configured"
        private const val SELECTION_ID = "smart_quote_widget_note_id"
        private const val SELECTION_TITLE = "smart_quote_widget_title"
        private const val SELECTION_TEXT = "smart_quote_widget_text"
        private const val PINNED_TOPIC_ID = "smart_quote_widget_pinned_topic_id"
        private const val ACTION_RANDOMIZE = "com.mhasanzare82.daftarcheeshtebahat.SMART_QUOTE_RANDOMIZE"
        private const val QUILL_MARKER = "__quill_note_v1__"
        private const val LEGACY_MARKER = "__rich_note_v1__"

        private data class QuoteCandidate(val noteId: String, val title: String, val text: String)

        fun refreshAll(context: Context) {
            val manager = AppWidgetManager.getInstance(context)
            val component = ComponentName(context, NotebookWidgetProvider::class.java)
            val ids = manager.getAppWidgetIds(component)
            ids.forEach { updateOne(context, manager, it) }
        }

        private fun updateOne(context: Context, manager: AppWidgetManager, widgetId: Int) {
            val prefs = context.getSharedPreferences(PREFS_FILE, Context.MODE_PRIVATE)
            val notes = parseArray(prefs.getString(NOTES_KEY, "[]"))
            val pinnedTopicId = prefs.getString(PINNED_TOPIC_ID, null)
            if (pinnedTopicId != null) {
                val pinnedNote = (0 until notes.length())
                    .asSequence()
                    .mapNotNull { notes.optJSONObject(it) }
                    .firstOrNull { it.optString("id") == pinnedTopicId }
                val pinnedHasContent = pinnedNote != null &&
                    extractSegments(pinnedNote.optString("body")).isNotEmpty()

                when {
                    !pinnedHasContent -> {
                        prefs.edit().remove(PINNED_TOPIC_ID).apply()
                        chooseRandomQuote(context)
                    }
                    prefs.getString(SELECTION_ID, null) != pinnedTopicId -> {
                        showSpecificTopic(context, pinnedTopicId, refreshWidgets = false)
                    }
                }
            } else {
                val selectedId = prefs.getString(SELECTION_ID, null)
                val eligibleIds = eligibleNotes(prefs, notes).map { it.optString("id") }.toSet()
                val selectedStillEligible = selectedId != null && eligibleIds.contains(selectedId)
                if (!selectedStillEligible) chooseRandomQuote(context)
            }

            val current = context.getSharedPreferences(PREFS_FILE, Context.MODE_PRIVATE)
            val title = current.getString(SELECTION_TITLE, null) ?: "باکس هوشمند"
            val text = current.getString(SELECTION_TEXT, null) ?: "برای انتخاب نوشته، دکمه رندوم را لمس کن."

            val views = RemoteViews(context.packageName, R.layout.notebook_widget)
            views.setTextViewText(R.id.widget_quote_title, title)
            views.setTextViewText(R.id.widget_quote_text, text)
            views.setOnClickPendingIntent(
                R.id.widget_topic_button,
                PendingIntent.getActivity(
                    context,
                    71003,
                    Intent(context, WidgetTopicPickerActivity::class.java),
                    PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
                )
            )
            views.setOnClickPendingIntent(
                R.id.widget_random_button,
                PendingIntent.getBroadcast(
                    context,
                    71001,
                    Intent(context, NotebookWidgetProvider::class.java).setAction(ACTION_RANDOMIZE),
                    PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
                )
            )
            val launchIntent = context.packageManager.getLaunchIntentForPackage(context.packageName)
                ?: Intent(context, MainActivity::class.java)
            launchIntent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP)
            views.setOnClickPendingIntent(
                R.id.widget_quote_content,
                PendingIntent.getActivity(
                    context, 71002, launchIntent,
                    PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
                )
            )
            manager.updateAppWidget(widgetId, views)
        }

        fun chooseRandomQuote(context: Context) {
            val prefs = context.getSharedPreferences(PREFS_FILE, Context.MODE_PRIVATE)
            val allNotes = parseArray(prefs.getString(NOTES_KEY, "[]"))
            val notes = eligibleNotes(prefs, allNotes)
            val grouped = linkedMapOf<String, MutableList<QuoteCandidate>>()
            for (note in notes) {
                val id = note.optString("id")
                if (id.isBlank()) continue
                val title = note.optString("title").trim().ifBlank { "بدون موضوع" }
                val segments = extractSegments(note.optString("body"))
                if (segments.isEmpty()) continue
                val group = grouped.getOrPut(title) { mutableListOf() }
                segments.forEach { group.add(QuoteCandidate(id, title, it)) }
            }
            if (grouped.isEmpty()) {
                prefs.edit().remove(SELECTION_ID).putString(SELECTION_TITLE, "باکس هوشمند")
                    .putString(SELECTION_TEXT, "هنوز نوشته‌ای برای نمایش وجود ندارد.").apply()
                return
            }
            val chosenTitle = grouped.keys.elementAt(Random.nextInt(grouped.size))
            val chosen = grouped.getValue(chosenTitle).random()
            prefs.edit()
                .putString(SELECTION_ID, chosen.noteId)
                .putString(SELECTION_TITLE, chosen.title)
                .putString(SELECTION_TEXT, chosen.text)
                .apply()
        }

        fun showSpecificTopic(
            context: Context,
            noteId: String,
            refreshWidgets: Boolean = true
        ): Boolean {
            val prefs = context.getSharedPreferences(PREFS_FILE, Context.MODE_PRIVATE)
            val allNotes = parseArray(prefs.getString(NOTES_KEY, "[]"))
            val note = (0 until allNotes.length()).mapNotNull { allNotes.optJSONObject(it) }
                .firstOrNull { it.optString("id") == noteId } ?: return false
            val title = note.optString("title").trim().ifBlank { "بدون موضوع" }
            val segments = extractSegments(note.optString("body"))
            if (segments.isEmpty()) return false
            prefs.edit()
                .putString(PINNED_TOPIC_ID, noteId)
                .putString(SELECTION_ID, noteId)
                .putString(SELECTION_TITLE, title)
                .putString(SELECTION_TEXT, segments.random())
                .apply()
            if (refreshWidgets) refreshAll(context)
            return true
        }

        private fun eligibleNotes(prefs: android.content.SharedPreferences, allNotes: JSONArray): List<JSONObject> {
            // Before the user configures the widget, preserve the previous
            // all-notes behavior for existing installations.
            if (!prefs.getBoolean(SELECTION_CONFIGURED_KEY, false)) {
                return (0 until allNotes.length()).mapNotNull { allNotes.optJSONObject(it) }
            }

            val selectedNoteIds = parseArray(
                prefs.getString(SELECTED_NOTE_IDS_KEY, "[]")
            ).let { array -> (0 until array.length()).mapNotNull { array.optString(it).takeIf { value -> value.isNotBlank() } }.toSet() }
            val selectedFolderIds = parseArray(
                prefs.getString(SELECTED_FOLDER_IDS_KEY, "[]")
            ).let { array -> (0 until array.length()).mapNotNull { array.optString(it).takeIf(String::isNotBlank) }.toSet() }

            if (selectedNoteIds.isEmpty() && selectedFolderIds.isEmpty()) return emptyList()

            // A linked map deduplicates notes selected directly and through a folder.
            val eligible = linkedMapOf<String, JSONObject>()
            for (index in 0 until allNotes.length()) {
                val note = allNotes.optJSONObject(index) ?: continue
                val id = note.optString("id")
                if (id.isBlank()) continue
                val folderId = note.optString("folderId").takeIf { it.isNotBlank() && it != "null" }
                if (selectedNoteIds.contains(id) || (folderId != null && selectedFolderIds.contains(folderId))) {
                    eligible[id] = note
                }
            }
            return eligible.values.toList()
        }

        private fun extractSegments(body: String): List<String> {
            val content = StringBuilder()
            try {
                when {
                    body.startsWith(QUILL_MARKER) -> {
                        val operations = JSONArray(body.removePrefix(QUILL_MARKER))
                        for (i in 0 until operations.length()) {
                            val insert = operations.optJSONObject(i)?.opt("insert")
                            when (insert) {
                                is String -> content.append(insert)
                                is JSONObject -> if (insert.optBoolean("horizontalRule")) {
                                    content.append("\n__SMART_QUOTE_SEPARATOR__\n")
                                } else content.append('\n')
                            }
                        }
                    }
                    body.startsWith(LEGACY_MARKER) -> {
                        val blocks = JSONArray(body.removePrefix(LEGACY_MARKER))
                        for (i in 0 until blocks.length()) {
                            val block = blocks.optJSONObject(i) ?: continue
                            when (block.optString("type")) {
                                "text" -> content.append(block.optString("text"))
                                "horizontalRule", "divider", "separator" -> content.append("\n__SMART_QUOTE_SEPARATOR__\n")
                                else -> content.append('\n')
                            }
                        }
                    }
                    else -> content.append(body)
                }
            } catch (_: Exception) {
                content.clear().append(body.removePrefix(QUILL_MARKER).removePrefix(LEGACY_MARKER))
            }

            val raw = content.toString()
            val separator = Regex("(?m)^[ \\t]*-{5,}[ \\t]*\\r?$|__SMART_QUOTE_SEPARATOR__")
            val matches = separator.findAll(raw).toList()
            if (matches.isEmpty()) {
                val firstLine = raw.lineSequence().firstOrNull()?.trim().orEmpty()
                return if (firstLine.isEmpty()) emptyList() else listOf(firstLine)
            }
            val result = mutableListOf<String>()
            matches.forEachIndexed { index, match ->
                val start = match.range.last + 1
                val end = matches.getOrNull(index + 1)?.range?.first ?: raw.length
                val segment = raw.substring(start, end).trim()
                if (segment.isNotEmpty()) result.add(segment)
            }
            return result
        }

        private fun parseArray(raw: String?): JSONArray =
            try { JSONArray(raw ?: "[]") } catch (_: Exception) { JSONArray() }
    }
}

// Selection is intentionally stable; only the explicit random button changes it.
