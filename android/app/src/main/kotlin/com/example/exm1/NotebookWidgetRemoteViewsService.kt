package com.example.exm1

import android.content.Context
import android.content.Intent
import android.graphics.BitmapFactory
import android.widget.RemoteViews
import android.widget.RemoteViewsService
import org.json.JSONArray
import org.json.JSONObject
import java.io.File

class NotebookWidgetRemoteViewsService : RemoteViewsService() {
    override fun onGetViewFactory(intent: Intent): RemoteViewsFactory =
        QuoteRemoteViewsFactory(applicationContext)
}

private data class WidgetRow(val type: String, val value: String, val noteId: String)

private class QuoteRemoteViewsFactory(
    private val context: Context
) : RemoteViewsService.RemoteViewsFactory {
    private var rows: List<WidgetRow> = emptyList()

    override fun onCreate() = loadContent()

    override fun onDataSetChanged() = loadContent()

    private fun loadContent() {
        val prefs = context.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
        val selectedNoteId = prefs.getString("smart_quote_widget_note_id", null).orEmpty()
        val rawContent = prefs.getString("smart_quote_widget_content", null)
        rows = if (!rawContent.isNullOrBlank()) {
            parseContent(rawContent, selectedNoteId)
        } else {
            splitText(prefs.getString("smart_quote_widget_text", null).orEmpty(), selectedNoteId)
        }
        if (rows.isEmpty()) rows = listOf(WidgetRow("text", "متنی برای نمایش وجود ندارد.", ""))
    }

    private fun parseContent(raw: String, noteId: String): List<WidgetRow> {
        return try {
            val content = JSONArray(raw)
            val result = mutableListOf<WidgetRow>()
            for (index in 0 until content.length()) {
                val item = content.optJSONObject(index) ?: continue
                when (item.optString("type")) {
                    "text" -> result.addAll(splitText(item.optString("text"), noteId))
                    "image" -> {
                        val path = item.optString("path")
                        if (path.isNotBlank() && File(path).isFile) result.add(WidgetRow("image", path, noteId))
                    }
                }
            }
            result
        } catch (_: Exception) {
            emptyList()
        }
    }

    private fun splitText(text: String, noteId: String): List<WidgetRow> {
        if (text.isBlank()) return emptyList()
        val result = mutableListOf<WidgetRow>()
        val paragraph = StringBuilder()
        val maxChars = 420

        fun flush() {
            val value = paragraph.toString().trim()
            if (value.isNotEmpty()) result.add(WidgetRow("text", value, noteId))
            paragraph.clear()
        }

        text.lines().forEach { line ->
            if (line.isBlank()) {
                flush()
                return@forEach
            }
            var remaining = line.trim()
            while (remaining.length > maxChars) {
                var cut = remaining.lastIndexOf(' ', maxChars)
                if (cut < maxChars / 2) cut = maxChars
                val part = remaining.substring(0, cut).trim()
                if (part.isNotEmpty()) {
                    if (paragraph.isNotEmpty()) flush()
                    result.add(WidgetRow("text", part, noteId))
                }
                remaining = remaining.substring(cut).trim()
            }
            if (paragraph.isNotEmpty()) paragraph.append('\n')
            paragraph.append(remaining)
            if (paragraph.length >= maxChars) flush()
        }
        flush()
        return result
    }

    override fun getCount(): Int = rows.size

    override fun getViewAt(position: Int): RemoteViews? {
        if (position !in rows.indices) return null
        val row = rows[position]
        return RemoteViews(context.packageName, R.layout.widget_quote_text_row).apply {
            setOnClickFillInIntent(
                R.id.widget_quote_row_text,
                android.content.Intent().putExtra(MainActivity.EXTRA_SMART_QUOTE_NOTE_ID, row.noteId)
            )
            setOnClickFillInIntent(
                R.id.widget_quote_row_image,
                android.content.Intent().putExtra(MainActivity.EXTRA_SMART_QUOTE_NOTE_ID, row.noteId)
            )
            if (row.type == "image") {
                setViewVisibility(R.id.widget_quote_row_text, android.view.View.GONE)
                setViewVisibility(R.id.widget_quote_row_image, android.view.View.VISIBLE)
                decodeWidgetImage(row.value)?.let {
                    setImageViewBitmap(R.id.widget_quote_row_image, it)
                } ?: setViewVisibility(R.id.widget_quote_row_image, android.view.View.GONE)
            } else {
                setViewVisibility(R.id.widget_quote_row_image, android.view.View.GONE)
                setViewVisibility(R.id.widget_quote_row_text, android.view.View.VISIBLE)
                setTextViewText(R.id.widget_quote_row_text, row.value)
            }
        }
    }

    private fun decodeWidgetImage(path: String): android.graphics.Bitmap? {
        return try {
            val file = File(path)
            if (!file.isFile) {
                null
            } else {
                val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
                BitmapFactory.decodeFile(file.absolutePath, bounds)
                if (bounds.outWidth <= 0 || bounds.outHeight <= 0) {
                    null
                } else {
                    // Decode enough source detail first, then cap the final bitmap by
                    // pixel count to keep RemoteViews payloads bounded without
                    // forcing every image down to the old 480x360 ceiling.
                    var sampleSize = 1
                    while (bounds.outWidth / sampleSize > 1440 ||
                        bounds.outHeight / sampleSize > 1440
                    ) {
                        sampleSize *= 2
                    }
                    val options = BitmapFactory.Options().apply { inSampleSize = sampleSize }
                    val decoded = BitmapFactory.decodeFile(file.absolutePath, options)
                        ?: return null

                    val maxPixels = 360_000L
                    val decodedPixels = decoded.width.toLong() * decoded.height.toLong()
                    if (decodedPixels <= maxPixels) {
                        decoded
                    } else {
                        val scale = kotlin.math.sqrt(maxPixels.toDouble() / decodedPixels.toDouble())
                        val targetWidth = (decoded.width * scale).toInt().coerceAtLeast(1)
                        val targetHeight = (decoded.height * scale).toInt().coerceAtLeast(1)
                        val scaled = android.graphics.Bitmap.createScaledBitmap(
                            decoded,
                            targetWidth,
                            targetHeight,
                            true
                        )
                        if (scaled !== decoded) decoded.recycle()
                        scaled
                    }
                }
            }
        } catch (_: Exception) {
            null
        }
    }

    override fun getLoadingView(): RemoteViews? = null
    override fun getViewTypeCount(): Int = 1
    override fun getItemId(position: Int): Long = position.toLong()
    override fun hasStableIds(): Boolean = true
    override fun onDestroy() { rows = emptyList() }
}
