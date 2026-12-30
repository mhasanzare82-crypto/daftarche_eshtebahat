package com.example.exm1

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.widget.RemoteViews
import org.json.JSONArray
import org.json.JSONObject
import kotlin.random.Random

class NotebookWidgetProvider : AppWidgetProvider() {
    override fun onReceive(context: Context, intent: Intent) {
        super.onReceive(context, intent)
        if (intent.action == ACTION_RANDOMIZE) {
            val prefs = context.getSharedPreferences(PREFS_FILE, Context.MODE_PRIVATE)
            prefs.edit().remove(PINNED_TOPIC_ID).apply()
            chooseRandomQuote(context)
            refreshSelection(context)
            return
        }
    }

    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) {
        val prefs = context.getSharedPreferences(PREFS_FILE, Context.MODE_PRIVATE)
        if (cachedGroups(prefs) == null) rebuildCandidateCache(context)
        reconcileSelectionAfterSourceChange(context)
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
        private const val SELECTION_CONTENT = "smart_quote_widget_content"
        private const val PINNED_TOPIC_ID = "smart_quote_widget_pinned_topic_id"
        private const val CANDIDATE_CACHE_KEY = "smart_quote_widget_candidate_cache_v1"
        private const val ACTION_RANDOMIZE = "com.mhasanzare82.daftarcheeshtebahat.SMART_QUOTE_RANDOMIZE"
        private const val QUILL_MARKER = "__quill_note_v1__"
        private const val LEGACY_MARKER = "__rich_note_v1__"

        fun refreshAll(context: Context) {
            rebuildCandidateCache(context)
            reconcileSelectionAfterSourceChange(context)

            val manager = AppWidgetManager.getInstance(context)
            val component = ComponentName(context, NotebookWidgetProvider::class.java)
            manager.getAppWidgetIds(component).forEach { updateOne(context, manager, it) }
        }

        private fun refreshSelection(context: Context) {
            val manager = AppWidgetManager.getInstance(context)
            val component = ComponentName(context, NotebookWidgetProvider::class.java)
            manager.getAppWidgetIds(component).forEach { widgetId ->
                val prefs = context.getSharedPreferences(PREFS_FILE, Context.MODE_PRIVATE)
                val title = prefs.getString(SELECTION_TITLE, null) ?: "باکس هوشمند"
                val partialViews = RemoteViews(context.packageName, R.layout.notebook_widget).apply {
                    setTextViewText(R.id.widget_quote_title, title)
                }
                manager.partiallyUpdateAppWidget(widgetId, partialViews)
                manager.notifyAppWidgetViewDataChanged(widgetId, R.id.widget_quote_list)
            }
        }

        private fun updateOne(context: Context, manager: AppWidgetManager, widgetId: Int) {
            val prefs = context.getSharedPreferences(PREFS_FILE, Context.MODE_PRIVATE)
            val title = prefs.getString(SELECTION_TITLE, null) ?: "باکس هوشمند"
            val views = RemoteViews(context.packageName, R.layout.notebook_widget)
            views.setTextViewText(R.id.widget_quote_title, title)
            val adapterIntent = Intent(context, NotebookWidgetRemoteViewsService::class.java).apply {
                putExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, widgetId)
                data = android.net.Uri.parse(toUri(Intent.URI_INTENT_SCHEME))
            }
            views.setRemoteAdapter(R.id.widget_quote_list, adapterIntent)
            views.setPendingIntentTemplate(
                R.id.widget_quote_list,
                PendingIntent.getActivity(
                    context,
                    71004,
                    Intent(context, MainActivity::class.java).apply {
                        flags = Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP
                    },
                    PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_MUTABLE
                )
            )
            views.setEmptyView(R.id.widget_quote_list, R.id.widget_quote_empty)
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
            manager.updateAppWidget(widgetId, views)
            manager.notifyAppWidgetViewDataChanged(widgetId, R.id.widget_quote_list)
        }

        private fun rebuildCandidateCache(context: Context) {
            val prefs = context.getSharedPreferences(PREFS_FILE, Context.MODE_PRIVATE)
            val notes = parseArray(prefs.getString(NOTES_KEY, "[]"))
            val grouped = linkedMapOf<String, MutableList<JSONObject>>()

            for (note in eligibleNotes(prefs, notes)) {
                val id = note.optString("id")
                if (id.isBlank()) continue
                val title = note.optString("title").trim().ifBlank { "بدون موضوع" }
                val segments = extractSegments(note.optString("body"))
                if (segments.isEmpty()) continue

                val items = grouped.getOrPut(title) { mutableListOf() }
                segments.forEach { content ->
                    items.add(
                        JSONObject()
                            .put("noteId", id)
                            .put("title", title)
                            .put("content", content)
                            .put("text", plainText(content))
                    )
                }
            }

            val cache = JSONArray()
            grouped.forEach { (title, items) ->
                val itemArray = JSONArray()
                items.forEach { itemArray.put(it) }
                cache.put(JSONObject().put("title", title).put("items", itemArray))
            }
            prefs.edit().putString(CANDIDATE_CACHE_KEY, cache.toString()).apply()
        }

        private fun cachedGroups(prefs: android.content.SharedPreferences): JSONArray? {
            val raw = prefs.getString(CANDIDATE_CACHE_KEY, null) ?: return null
            return try {
                JSONArray(raw)
            } catch (_: Exception) {
                null
            }
        }

        private fun reconcileSelectionAfterSourceChange(context: Context) {
            val prefs = context.getSharedPreferences(PREFS_FILE, Context.MODE_PRIVATE)
            val pinnedId = prefs.getString(PINNED_TOPIC_ID, null)
            if (!pinnedId.isNullOrBlank()) {
                if (!showSpecificTopic(context, pinnedId, refreshWidgets = false)) {
                    prefs.edit().remove(PINNED_TOPIC_ID).apply()
                    chooseRandomQuote(context)
                }
                return
            }

            val groups = cachedGroups(prefs) ?: JSONArray()
            val selectedId = prefs.getString(SELECTION_ID, null)
            val selectedTitle = prefs.getString(SELECTION_TITLE, null)
            val selectedContent = prefs.getString(SELECTION_CONTENT, null)
            var selectionStillExists = false

            for (groupIndex in 0 until groups.length()) {
                val group = groups.optJSONObject(groupIndex) ?: continue
                if (group.optString("title") != selectedTitle) continue
                val items = group.optJSONArray("items") ?: continue
                for (itemIndex in 0 until items.length()) {
                    val item = items.optJSONObject(itemIndex) ?: continue
                    if (item.optString("noteId") == selectedId &&
                        item.optJSONArray("content")?.toString() == selectedContent
                    ) {
                        selectionStillExists = true
                        break
                    }
                }
                if (selectionStillExists) break
            }
            if (!selectionStillExists) chooseRandomQuote(context)
        }

        fun chooseRandomQuote(context: Context) {
            val prefs = context.getSharedPreferences(PREFS_FILE, Context.MODE_PRIVATE)
            var groups = cachedGroups(prefs)
            if (groups == null) {
                rebuildCandidateCache(context)
                groups = cachedGroups(prefs)
            }

            if (groups == null || groups.length() == 0) {
                prefs.edit().remove(SELECTION_ID)
                    .putString(SELECTION_TITLE, "باکس هوشمند")
                    .putString(SELECTION_TEXT, "هنوز نوشته‌ای برای نمایش وجود ندارد.")
                    .putString(SELECTION_CONTENT, "[]")
                    .apply()
                return
            }

            val validGroups = (0 until groups.length())
                .mapNotNull { groups.optJSONObject(it) }
                .filter { (it.optJSONArray("items")?.length() ?: 0) > 0 }
            if (validGroups.isEmpty()) {
                prefs.edit().remove(SELECTION_ID)
                    .putString(SELECTION_TITLE, "باکس هوشمند")
                    .putString(SELECTION_TEXT, "هنوز نوشته‌ای برای نمایش وجود ندارد.")
                    .putString(SELECTION_CONTENT, "[]")
                    .apply()
                return
            }

            // Preserve the original selection policy: choose a title group first,
            // then choose one eligible segment within that title.
            val chosenGroup = validGroups[Random.nextInt(validGroups.size)]
            val items = chosenGroup.optJSONArray("items") ?: JSONArray()
            val chosen = items.optJSONObject(Random.nextInt(items.length())) ?: return
            val content = chosen.optJSONArray("content") ?: JSONArray()

            prefs.edit()
                .putString(SELECTION_ID, chosen.optString("noteId"))
                .putString(SELECTION_TITLE, chosen.optString("title"))
                .putString(SELECTION_TEXT, chosen.optString("text"))
                .putString(SELECTION_CONTENT, content.toString())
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
            // Topic selection displays the complete note. Divider markers and
            // horizontal rules are omitted, but content on both sides is retained.
            val fullContent = extractFullContent(note.optString("body"))
            if (fullContent.length() == 0) return false
            prefs.edit()
                .putString(PINNED_TOPIC_ID, noteId)
                .putString(SELECTION_ID, noteId)
                .putString(SELECTION_TITLE, title)
                .putString(SELECTION_TEXT, plainText(fullContent))
                .putString(SELECTION_CONTENT, fullContent.toString())
                .apply()
            if (refreshWidgets) refreshAll(context)
            return true
        }

        private fun eligibleNotes(prefs: android.content.SharedPreferences, allNotes: JSONArray): List<JSONObject> {
            if (!prefs.getBoolean(SELECTION_CONFIGURED_KEY, false)) {
                return (0 until allNotes.length()).mapNotNull { allNotes.optJSONObject(it) }
            }
            val selectedNoteIds = parseArray(prefs.getString(SELECTED_NOTE_IDS_KEY, "[]"))
                .let { array -> (0 until array.length()).mapNotNull { array.optString(it).takeIf(String::isNotBlank) }.toSet() }
            val selectedFolderIds = parseArray(prefs.getString(SELECTED_FOLDER_IDS_KEY, "[]"))
                .let { array -> (0 until array.length()).mapNotNull { array.optString(it).takeIf(String::isNotBlank) }.toSet() }
            if (selectedNoteIds.isEmpty() && selectedFolderIds.isEmpty()) return emptyList()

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

        // Full-note mode keeps every text/image item in document order.
        // Text dividers and Quill/legacy horizontal rules are intentionally
        // ignored as separators rather than treated as content boundaries.
        private fun extractFullContent(body: String): JSONArray {
            val tokens = mutableListOf<JSONObject>()
            try {
                when {
                    body.startsWith(QUILL_MARKER) -> {
                        val operations = JSONArray(body.removePrefix(QUILL_MARKER))
                        for (i in 0 until operations.length()) {
                            val insert = operations.optJSONObject(i)?.opt("insert")
                            when (insert) {
                                is String -> appendTextTokens(insert, tokens)
                                is JSONObject -> when {
                                    insert.optBoolean("horizontalRule") ->
                                        tokens.add(JSONObject().put("type", "separator"))
                                    insert.has("image") ->
                                        tokens.add(JSONObject().put("type", "image").put("path", insert.optString("image")))
                                }
                            }
                        }
                    }
                    body.startsWith(LEGACY_MARKER) -> {
                        val blocks = JSONArray(body.removePrefix(LEGACY_MARKER))
                        for (i in 0 until blocks.length()) {
                            val block = blocks.optJSONObject(i) ?: continue
                            when (block.optString("type")) {
                                "text" -> appendTextTokens(block.optString("text"), tokens)
                                "image" -> tokens.add(JSONObject().put("type", "image").put("path", block.optString("path")))
                                "horizontalRule", "divider", "separator" ->
                                    tokens.add(JSONObject().put("type", "separator"))
                            }
                        }
                    }
                    else -> appendTextTokens(body, tokens)
                }
            } catch (_: Exception) {
                tokens.clear()
                appendTextTokens(body.removePrefix(QUILL_MARKER).removePrefix(LEGACY_MARKER), tokens)
            }

            val content = JSONArray()
            for (token in tokens) {
                when (token.optString("type")) {
                    "text" -> {
                        val value = token.optString("text")
                        if (value.isNotEmpty()) {
                            content.put(JSONObject().put("type", "text").put("text", value))
                        }
                    }
                    "image" -> {
                        if (token.optString("path").isNotBlank()) content.put(token)
                    }
                    // Deliberately omit divider and horizontal-rule tokens only.
                }
            }
            return content
        }

        // Each segment is a JSON array of ordered text/image items. Dividers
        // split segments but are not rendered; image embeds remain in sequence.
        private fun extractSegments(body: String): List<JSONArray> {
            val tokens = mutableListOf<JSONObject>()
            try {
                when {
                    body.startsWith(QUILL_MARKER) -> {
                        val operations = JSONArray(body.removePrefix(QUILL_MARKER))
                        for (i in 0 until operations.length()) {
                            val insert = operations.optJSONObject(i)?.opt("insert")
                            when (insert) {
                                is String -> appendTextTokens(insert, tokens)
                                is JSONObject -> when {
                                    insert.optBoolean("horizontalRule") -> tokens.add(JSONObject().put("type", "separator"))
                                    insert.has("image") -> tokens.add(JSONObject().put("type", "image").put("path", insert.optString("image")))
                                }
                            }
                        }
                    }
                    body.startsWith(LEGACY_MARKER) -> {
                        val blocks = JSONArray(body.removePrefix(LEGACY_MARKER))
                        for (i in 0 until blocks.length()) {
                            val block = blocks.optJSONObject(i) ?: continue
                            when (block.optString("type")) {
                                "text" -> appendTextTokens(block.optString("text"), tokens)
                                "image" -> tokens.add(JSONObject().put("type", "image").put("path", block.optString("path")))
                                "horizontalRule", "divider", "separator" -> tokens.add(JSONObject().put("type", "separator"))
                            }
                        }
                    }
                    else -> appendTextTokens(body, tokens)
                }
            } catch (_: Exception) {
                tokens.clear()
                appendTextTokens(body.removePrefix(QUILL_MARKER).removePrefix(LEGACY_MARKER), tokens)
            }

            val result = mutableListOf<JSONArray>()
            var current = mutableListOf<JSONObject>()
            var foundSeparator = false
            fun finishSegment() {
                val normalized = current.mapNotNull { item ->
                    when (item.optString("type")) {
                        "text" -> {
                            val value = item.optString("text")
                            value.trim().takeIf { it.isNotEmpty() }?.let { JSONObject().put("type", "text").put("text", it) }
                        }
                        "image" -> item.takeIf { item.optString("path").isNotBlank() }
                        else -> null
                    }
                }
                if (normalized.isNotEmpty()) {
                    val array = JSONArray()
                    normalized.forEach { array.put(it) }
                    result.add(array)
                }
                current = mutableListOf()
            }

            for (token in tokens) {
                if (token.optString("type") == "separator") {
                    if (foundSeparator) finishSegment() else current.clear()
                    foundSeparator = true
                } else {
                    current.add(token)
                }
            }
            if (foundSeparator) {
                finishSegment()
                return result
            }

            // Preserve the historical first-line preview when there is no divider.
            val preview = JSONArray()
            for (token in tokens) {
                if (token.optString("type") == "separator") break
                if (token.optString("type") == "image") {
                    preview.put(token)
                    continue
                }
                val text = token.optString("text")
                val firstLine = text.substringBefore('\n').trim()
                if (firstLine.isNotEmpty()) preview.put(JSONObject().put("type", "text").put("text", firstLine))
                if (text.contains('\n')) break
            }
            return if (preview.length() > 0) listOf(preview) else emptyList()
        }

        private fun appendTextTokens(text: String, target: MutableList<JSONObject>) {
            if (text.isEmpty()) return
            // Quill may split adjacent text into several Delta operations when
            // formatting changes. Rejoin adjacent text before detecting dividers.
            val combined = if (target.lastOrNull()?.optString("type") == "text") {
                target.removeAt(target.lastIndex).optString("text") + text
            } else {
                text
            }
            val divider = Regex("(?m)^[ \\t]*-{5,}[ \\t]*\\r?$")
            var cursor = 0
            for (match in divider.findAll(combined)) {
                val before = combined.substring(cursor, match.range.first)
                if (before.isNotEmpty()) target.add(JSONObject().put("type", "text").put("text", before))
                target.add(JSONObject().put("type", "separator"))
                cursor = match.range.last + 1
            }
            val after = combined.substring(cursor)
            if (after.isNotEmpty()) target.add(JSONObject().put("type", "text").put("text", after))
        }

        private fun plainText(content: JSONArray): String {
            val result = StringBuilder()
            for (i in 0 until content.length()) {
                val item = content.optJSONObject(i) ?: continue
                if (item.optString("type") == "text") result.append(item.optString("text"))
            }
            return result.toString().trim()
        }

        private fun parseArray(raw: String?): JSONArray =
            try { JSONArray(raw ?: "[]") } catch (_: Exception) { JSONArray() }
    }
}

// Selection is intentionally stable; only the explicit random button changes it.
