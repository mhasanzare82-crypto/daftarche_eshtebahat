package com.example.exm1

import android.appwidget.AppWidgetManager
import android.content.Context
import android.content.Intent
import android.widget.RemoteViews
import android.widget.RemoteViewsService

class NotebookWidgetRemoteViewsService : RemoteViewsService() {
    override fun onGetViewFactory(intent: Intent): RemoteViewsFactory =
        QuoteRemoteViewsFactory(applicationContext)
}

private class QuoteRemoteViewsFactory(
    private val context: Context
) : RemoteViewsService.RemoteViewsFactory {
    private var chunks: List<String> = emptyList()

    override fun onCreate() = loadText()

    override fun onDataSetChanged() = loadText()

    private fun loadText() {
        val prefs = context.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
        val text = prefs.getString("smart_quote_widget_text", null).orEmpty()
        chunks = splitForRows(text).ifEmpty { listOf("متنی برای نمایش وجود ندارد.") }
    }

    private fun splitForRows(text: String): List<String> {
        if (text.isBlank()) return emptyList()
        val result = mutableListOf<String>()
        val paragraphBuffer = StringBuilder()
        val maxChars = 420

        fun flush() {
            if (paragraphBuffer.isNotEmpty()) {
                result.add(paragraphBuffer.toString().trim())
                paragraphBuffer.clear()
            }
        }

        text.lines().forEach { line ->
            if (line.isBlank()) {
                flush()
                result.add("")
                return@forEach
            }
            var remaining = line.trim()
            while (remaining.length > maxChars) {
                var cut = remaining.lastIndexOf(' ', maxChars)
                if (cut < maxChars / 2) cut = maxChars
                val part = remaining.substring(0, cut).trim()
                if (part.isNotEmpty()) {
                    if (paragraphBuffer.isNotEmpty()) flush()
                    result.add(part)
                }
                remaining = remaining.substring(cut).trim()
            }
            if (paragraphBuffer.isNotEmpty()) paragraphBuffer.append('\n')
            paragraphBuffer.append(remaining)
            if (paragraphBuffer.length >= maxChars) flush()
        }
        flush()
        return result.filter { it.isNotEmpty() }
    }

    override fun getCount(): Int = chunks.size

    override fun getViewAt(position: Int): RemoteViews? {
        if (position !in chunks.indices) return null
        return RemoteViews(context.packageName, R.layout.widget_quote_text_row).apply {
            setTextViewText(R.id.widget_quote_row_text, chunks[position])
        }
    }

    override fun getLoadingView(): RemoteViews? = null
    override fun getViewTypeCount(): Int = 1
    override fun getItemId(position: Int): Long = position.toLong()
    override fun hasStableIds(): Boolean = true
    override fun onDestroy() { chunks = emptyList() }
}
