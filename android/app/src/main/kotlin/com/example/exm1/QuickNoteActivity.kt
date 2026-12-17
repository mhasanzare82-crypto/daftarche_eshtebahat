package com.example.exm1

import android.app.Activity
import android.app.AlertDialog
import android.os.Bundle
import android.view.Gravity
import android.view.ViewGroup
import android.view.inputmethod.InputMethodManager
import android.content.Context
import android.graphics.Color
import android.text.InputType
import android.widget.Button
import android.widget.EditText
import android.widget.LinearLayout
import android.widget.TextView
import android.widget.Toast
import org.json.JSONArray
import org.json.JSONObject
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.TimeZone

class QuickNoteActivity : Activity() {
    private lateinit var editor: EditText
    private lateinit var titleSelector: Button
    private var selectedTitle: String? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val root = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(dp(20), dp(22), dp(20), dp(18))
            setBackgroundColor(Color.rgb(248, 249, 251))
            layoutDirection = android.view.View.LAYOUT_DIRECTION_RTL
        }
        root.addView(TextView(this).apply {
            text = "یادداشت سریع"
            textSize = 21f
            setTextColor(Color.rgb(35, 43, 52))
            gravity = Gravity.RIGHT
        }, LinearLayout.LayoutParams(-1, -2))

        titleSelector = Button(this).apply {
            text = "انتخاب عنوان قبلی (اختیاری)"
            isAllCaps = false
            setOnClickListener { showPreviousTitlePicker() }
        }
        root.addView(titleSelector, LinearLayout.LayoutParams(-1, dp(48)).apply {
            topMargin = dp(12)
        })

        editor = EditText(this).apply {
            hint = "یادداشتت رو اینجا بنویس..."
            textSize = 17f
            gravity = Gravity.TOP or Gravity.RIGHT
            inputType = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_FLAG_MULTI_LINE or InputType.TYPE_TEXT_FLAG_CAP_SENTENCES
            minLines = 7
            setPadding(dp(14), dp(14), dp(14), dp(14))
            setTextColor(Color.rgb(35, 43, 52))
            setHintTextColor(Color.GRAY)
            setBackgroundColor(Color.WHITE)
        }
        root.addView(editor, LinearLayout.LayoutParams(-1, 0, 1f).apply {
            topMargin = dp(18)
            bottomMargin = dp(16)
        })

        val buttons = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
        }
        buttons.addView(Button(this).apply {
            text = "ذخیره یادداشت"
            isAllCaps = false
            setOnClickListener {
                isEnabled = false
                saveNote { isEnabled = true }
            }
        }, LinearLayout.LayoutParams(0, dp(52), 1f))
        buttons.addView(Button(this).apply {
            text = "انصراف"
            setOnClickListener { finish() }
        }, LinearLayout.LayoutParams(dp(104), dp(52)).apply { marginStart = dp(10) })
        root.addView(buttons)
        setContentView(root)
        editor.requestFocus()
        editor.post {
            (getSystemService(Context.INPUT_METHOD_SERVICE) as InputMethodManager)
                .showSoftInput(editor, InputMethodManager.SHOW_IMPLICIT)
        }
    }

    private fun saveNote(onFinished: () -> Unit) {
        val body = editor.text.toString().trim()
        if (body.isEmpty()) {
            Toast.makeText(this, "اول متن یادداشت رو بنویس", Toast.LENGTH_SHORT).show()
            onFinished()
            return
        }
        try {
            val prefs = getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
            val key = "flutter.notebook_notes"
            val stored = prefs.getString(key, null)
            // Never replace a damaged/unexpected notebook value with an empty
            // array: that would silently erase every existing note.
            val notes = if (stored.isNullOrBlank()) JSONArray() else JSONArray(stored)
            val now = SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss.SSS'Z'", Locale.US).apply {
                timeZone = TimeZone.getTimeZone("UTC")
            }.format(Date())

            // Keep every Quick Note widget entry in one persistent note in the app's notebook.
            val widgetNoteId = "quick_note_widget_entries"
            var widgetNote: JSONObject? = null
            for (index in 0 until notes.length()) {
                val candidate = notes.optJSONObject(index) ?: continue
                if (candidate.optString("id") == widgetNoteId) {
                    widgetNote = candidate
                    break
                }
            }

            val targetTitle = selectedTitle
            if (targetTitle != null) {
                val matchingNotes = (0 until notes.length()).mapNotNull { index ->
                    val candidate = notes.optJSONObject(index) ?: return@mapNotNull null
                    if (candidate.optString("title").trim() == targetTitle.trim()) index else null
                }
                if (matchingNotes.size > 1) {
                    Toast.makeText(this, "چند نوشته با این عنوان وجود دارد؛ برای جلوگیری از تغییر نوشته اشتباه، ذخیره انجام نشد.", Toast.LENGTH_LONG).show()
                    onFinished()
                    return
                }
                if (matchingNotes.isEmpty()) {
                    Toast.makeText(this, "عنوان انتخاب‌شده دیگر در دفترچه وجود ندارد. دوباره عنوان را انتخاب کن.", Toast.LENGTH_LONG).show()
                    onFinished()
                    return
                }
                val target = notes.getJSONObject(matchingNotes.single())
                target.put(
                    "body",
                    appendEntryWithHorizontalRule(
                        target.optString("body"),
                        body,
                        target.optJSONArray("images")
                    )
                )
                target.put("updated", now)
            } else if (widgetNote != null) {
                val previousBody = widgetNote.optString("body")
                widgetNote.put("body", appendEntry(previousBody, body))
                widgetNote.put("updated", now)
            } else {
                val note = JSONObject().apply {
                    put("id", widgetNoteId)
                    put("title", "یادداشت‌های ویجت")
                    put("body", body)
                    put("updated", now)
                    put("images", JSONArray())
                    put("themeColor", -1184275)
                    put("themeTextColor", -14474461)
                    put("themeFontFamily", "sans-serif")
                    put("folderId", JSONObject.NULL)
                    put("audios", JSONArray())
                }
                notes.put(note)
            }

            if (!prefs.edit().putString(key, notes.toString()).commit()) {
                throw IllegalStateException("ذخیره انجام نشد")
            }
            // Persistence is the success criterion. A launcher/widget refresh
            // failure must not be reported as a failed save after commit().
            listOf<() -> Unit>(
                { NotebookWidgetProvider.refreshAll(this) },
                { QuickNoteWidgetProvider.refreshAll(this) }
            ).forEach { refresh ->
                try { refresh() } catch (_: Exception) { /* Saved data remains safe. */ }
            }
            Toast.makeText(this, "یادداشت با موفقیت ذخیره شد", Toast.LENGTH_SHORT).show()
            editor.setText("")
            finish()
        } catch (error: Exception) {
            val detail = error.message?.takeIf { it.isNotBlank() } ?: "خطای ناشناخته"
            Toast.makeText(this, "ذخیره یادداشت انجام نشد: $detail", Toast.LENGTH_LONG).show()
            onFinished()
        }
    }


    private fun showPreviousTitlePicker() {
        val titles = loadPreviousTitles()
        if (titles.isEmpty()) {
            Toast.makeText(this, "هنوز عنوانی برای انتخاب وجود ندارد.", Toast.LENGTH_SHORT).show()
            return
        }
        val options = listOf("بدون انتخاب عنوان") + titles
        val currentIndex = selectedTitle?.let { options.indexOf(it) } ?: 0
        AlertDialog.Builder(this)
            .setTitle("انتخاب عنوان قبلی")
            .setSingleChoiceItems(options.toTypedArray(), currentIndex) { dialog, which ->
                selectedTitle = if (which == 0) null else options[which]
                titleSelector.text = selectedTitle?.let { "عنوان: $it" } ?: "انتخاب عنوان قبلی (اختیاری)"
                dialog.dismiss()
            }
            .setNegativeButton("انصراف", null)
            .show()
    }

    private fun loadPreviousTitles(): List<String> {
        val prefs = getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
        val raw = prefs.getString("flutter.notebook_notes", null) ?: return emptyList()
        return try {
            val notes = JSONArray(raw)
            (0 until notes.length())
                .mapNotNull { notes.optJSONObject(it) }
                .filter { it.optString("id") != "quick_note_widget_entries" }
                .map { it.optString("title").trim() }
                .filter { it.isNotEmpty() }
                .distinct()
                .sortedBy { it.lowercase(Locale.ROOT) }
        } catch (_: Exception) {
            emptyList()
        }
    }

    /**
     * Uses the same Quill horizontal-rule embed and append boundaries as the
     * Flutter editor. Existing rich text and embedded images are retained.
     */
    private fun appendEntryWithHorizontalRule(
        previousBody: String,
        newEntry: String,
        legacyImages: JSONArray?
    ): String {
        val marker = "__quill_note_v1__"
        val legacyMarker = "__rich_note_v1__"
        val operations = JSONArray()

        try {
            when {
                previousBody.startsWith(marker) -> {
                    val existing = JSONArray(previousBody.removePrefix(marker))
                    for (i in 0 until existing.length()) operations.put(existing.get(i))
                }
                previousBody.startsWith(legacyMarker) -> {
                    val blocks = JSONArray(previousBody.removePrefix(legacyMarker))
                    for (i in 0 until blocks.length()) {
                        val block = blocks.optJSONObject(i) ?: continue
                        if (block.optString("type") == "image") {
                            val imagePath = block.optString("path")
                            if (imagePath.isNotBlank()) {
                                operations.put(JSONObject().put("insert", JSONObject().put("image", imagePath)))
                                operations.put(JSONObject().put("insert", "\n"))
                            }
                        } else {
                            val text = block.optString("text")
                            if (text.isNotEmpty()) operations.put(JSONObject().put("insert", "$text\n"))
                        }
                    }
                }
                previousBody.isNotBlank() || (legacyImages?.length() ?: 0) > 0 -> {
                    if (previousBody.isNotBlank()) {
                        operations.put(JSONObject().put("insert", previousBody))
                    }
                    if (legacyImages != null) {
                        for (i in 0 until legacyImages.length()) {
                            val imagePath = legacyImages.optString(i)
                            if (imagePath.isNotBlank()) {
                                operations.put(JSONObject().put("insert", JSONObject().put("image", imagePath)))
                                operations.put(JSONObject().put("insert", "\n"))
                            }
                        }
                    }
                }
            }
        } catch (_: Exception) {
            // Preserve old text if an older serialized body is malformed.
            operations.put(JSONObject().put("insert", previousBody))
        }

        fun removeTerminalNewline() {
            if (operations.length() == 0) return
            val lastIndex = operations.length() - 1
            val last = operations.optJSONObject(lastIndex) ?: return
            val insert = last.opt("insert")
            if (insert is String && insert.endsWith("\n")) {
                val shortened = insert.dropLast(1)
                if (shortened.isEmpty()) operations.remove(lastIndex)
                else last.put("insert", shortened)
            }
        }

        fun endsWithHorizontalRule(): Boolean {
            for (i in operations.length() - 1 downTo 0) {
                val insert = operations.optJSONObject(i)?.opt("insert")
                if (insert is String) {
                    if (insert.replace("\n", "").isEmpty()) continue
                    return false
                }
                if (insert is JSONObject && insert.optBoolean("horizontalRule")) return true
                return false
            }
            return false
        }

        removeTerminalNewline()
        if (operations.length() > 0 && !endsWithHorizontalRule()) {
            operations.put(JSONObject().put("insert", "\n"))
            operations.put(JSONObject().put("insert", JSONObject().put("horizontalRule", true)))
            operations.put(JSONObject().put("insert", "\n"))
        }
        operations.put(JSONObject().put("insert", newEntry))
        if (!endsWithHorizontalRule()) {
            operations.put(JSONObject().put("insert", "\n"))
            operations.put(JSONObject().put("insert", JSONObject().put("horizontalRule", true)))
        }
        operations.put(JSONObject().put("insert", "\n"))
        return marker + operations.toString()
    }

    /**
     * Append a Quick Note without corrupting notes previously edited with
     * Flutter Quill or the legacy rich-text editor.
     */
    private fun appendEntry(previousBody: String, newEntry: String): String {
        val separator = "\n-------------------------------------------------------------------------------\n"
        if (previousBody.isBlank()) return newEntry

        val quillMarker = "__quill_note_v1__"
        val legacyMarker = "__rich_note_v1__"
        return try {
            when {
                previousBody.startsWith(quillMarker) -> {
                    val ops = JSONArray(previousBody.removePrefix(quillMarker))
                    ops.put(JSONObject().put("insert", separator + newEntry + "\n"))
                    quillMarker + ops.toString()
                }
                previousBody.startsWith(legacyMarker) -> {
                    val blocks = JSONArray(previousBody.removePrefix(legacyMarker))
                    blocks.put(JSONObject().put("type", "text").put("text", separator + newEntry))
                    legacyMarker + blocks.toString()
                }
                else -> previousBody + separator + newEntry
            }
        } catch (_: Exception) {
            // Preserve the original content if it is malformed; append rather
            // than silently dropping either the old note or the new entry.
            previousBody + separator + newEntry
        }
    }

    private fun dp(value: Int): Int = (value * resources.displayMetrics.density).toInt()
}
