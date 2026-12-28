package com.example.exm1

import android.app.Activity
import android.app.AlertDialog
import android.os.Bundle
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.view.inputmethod.InputMethodManager
import android.content.Context
import android.graphics.Color
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.Path
import android.graphics.drawable.GradientDrawable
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
    private lateinit var titleInput: EditText
    private lateinit var titleSuggestions: FlowLayout
    private lateinit var titleScroll: android.widget.ScrollView
    private lateinit var createTitleButton: TextView
    private lateinit var titleExpandButton: View
    private var titleSuggestionsExpanded = false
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

        val titleRow = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            layoutDirection = View.LAYOUT_DIRECTION_LTR
            setPadding(dp(6), dp(3), dp(6), dp(3))
            background = GradientDrawable().apply {
                setColor(Color.WHITE)
                setCornerRadius(dp(10).toFloat())
                setStroke(dp(1), Color.rgb(220, 225, 231))
            }
        }
        titleInput = EditText(this).apply {
            hint = "انتخاب یا ایجاد عنوان (اختیاری)"
            textSize = 15f
            isSingleLine = true
            inputType = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_FLAG_CAP_SENTENCES
            setPadding(dp(10), dp(8), dp(10), dp(8))
            setTextColor(Color.rgb(35, 43, 52))
            setHintTextColor(Color.GRAY)
            setBackgroundColor(Color.TRANSPARENT)
            textDirection = View.TEXT_DIRECTION_RTL
            gravity = Gravity.RIGHT or Gravity.CENTER_VERTICAL
        }
        createTitleButton = TextView(this).apply {
            text = "+"
            textSize = 17f
            gravity = Gravity.CENTER
            setTextColor(Color.WHITE)
            visibility = View.GONE
            background = GradientDrawable().apply {
                shape = GradientDrawable.OVAL
                setColor(Color.rgb(48, 119, 184))
            }
            elevation = dp(1).toFloat()
            contentDescription = "ایجاد موضوع جدید"
            setOnClickListener { createAndSelectTypedTitle() }
        }
        titleExpandButton = object : View(this) {
            private val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
                color = Color.rgb(92, 105, 120)
                style = Paint.Style.STROKE
                strokeWidth = dp(2).toFloat()
                strokeCap = Paint.Cap.ROUND
                strokeJoin = Paint.Join.ROUND
            }
            override fun onDraw(canvas: Canvas) {
                super.onDraw(canvas)
                val centerX = width / 2f
                val centerY = height / 2f
                val half = dp(5).toFloat()
                val path = Path().apply {
                    if (titleSuggestionsExpanded) {
                        moveTo(centerX - half, centerY + half / 2)
                        lineTo(centerX, centerY - half / 2)
                        lineTo(centerX + half, centerY + half / 2)
                    } else {
                        moveTo(centerX - half, centerY - half / 2)
                        lineTo(centerX, centerY + half / 2)
                        lineTo(centerX + half, centerY - half / 2)
                    }
                }
                canvas.drawPath(path, paint)
            }
        }.apply {
            contentDescription = "نمایش موضوعات"
            isClickable = true
            isFocusable = true
            setOnClickListener {
                titleSuggestionsExpanded = !titleSuggestionsExpanded
                contentDescription = if (titleSuggestionsExpanded) "بستن فهرست موضوعات" else "نمایش موضوعات"
                titleScroll.visibility = if (titleSuggestionsExpanded) View.VISIBLE else View.GONE
                invalidate()
                renderTitleSuggestions(titleInput.text.toString())
            }
        }
        titleRow.addView(titleExpandButton, LinearLayout.LayoutParams(dp(32), dp(38)))
        titleRow.addView(createTitleButton, LinearLayout.LayoutParams(dp(27), dp(27)).apply {
            marginStart = dp(2)
            marginEnd = dp(2)
        })
        titleRow.addView(titleInput, LinearLayout.LayoutParams(0, dp(46), 1f))
        root.addView(titleRow, LinearLayout.LayoutParams(-1, dp(54)).apply {
            topMargin = dp(12)
        })

        titleScroll = android.widget.ScrollView(this).apply {
            isFillViewport = false
            visibility = View.GONE
            background = GradientDrawable().apply {
                setColor(Color.WHITE)
                setCornerRadius(dp(8).toFloat())
                setStroke(dp(1), Color.rgb(230, 233, 237))
            }
        }
        titleSuggestions = FlowLayout(this).apply {
            layoutDirection = View.LAYOUT_DIRECTION_RTL
            setPadding(dp(5), dp(5), dp(5), dp(5))
            setBackgroundColor(Color.WHITE)
        }
        titleScroll.addView(titleSuggestions)
        root.addView(titleScroll, LinearLayout.LayoutParams(-1, dp(370)).apply {
            topMargin = dp(5)
        })
        titleInput.addTextChangedListener(object : android.text.TextWatcher {
            override fun beforeTextChanged(s: CharSequence?, start: Int, count: Int, after: Int) = Unit
            override fun onTextChanged(s: CharSequence?, start: Int, before: Int, count: Int) {
                val query = s?.toString().orEmpty()
                val exact = loadPreviousTitles().firstOrNull {
                    normalizeTitleSearch(it) == normalizeTitleSearch(query)
                }
                selectedTitle = exact
                createTitleButton.visibility = if (query.isNotBlank() && exact == null) View.VISIBLE else View.GONE
                if (query.isNotBlank()) {
                    titleSuggestionsExpanded = true
                    titleExpandButton.contentDescription = "بستن فهرست موضوعات"
                    titleExpandButton.invalidate()
                    titleScroll.visibility = View.VISIBLE
                }
                renderTitleSuggestions(query)
            }
            override fun afterTextChanged(s: android.text.Editable?) = Unit
        })
        renderTitleSuggestions("")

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
            synchronized(NotebookStorage.lock) {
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
            val duplicateWriting = (0 until notes.length()).any { index ->
                val candidate = notes.optJSONObject(index) ?: return@any false
                containsDuplicateEntry(candidate.optString("body"), body)
            }
            if (duplicateWriting) {
                Toast.makeText(this, "این نوشته قبلاً ثبت شده است؛ متن تکراری ذخیره نمی‌شود.", Toast.LENGTH_LONG).show()
                onFinished()
                return
            }

            if (targetTitle == null && widgetNote == null) {
                val reservedTitleExists = (0 until notes.length()).any { index ->
                    val candidate = notes.optJSONObject(index) ?: return@any false
                    candidate.optString("id") != widgetNoteId &&
                        normalizeDuplicateText(candidate.optString("title")) ==
                        normalizeDuplicateText("یادداشت‌های ویجت")
                }
                if (reservedTitleExists) {
                    Toast.makeText(this, "عنوان «یادداشت‌های ویجت» از قبل وجود دارد؛ ذخیره انجام نشد.", Toast.LENGTH_LONG).show()
                    onFinished()
                    return
                }
            }

            if (targetTitle != null) {
                val matchingNotes = (0 until notes.length()).mapNotNull { index ->
                    val candidate = notes.optJSONObject(index) ?: return@mapNotNull null
                    if (normalizeDuplicateText(candidate.optString("title")) ==
                        normalizeDuplicateText(targetTitle)) index else null
                }
                if (matchingNotes.size > 1) {
                    Toast.makeText(this, "چند نوشته با این عنوان وجود دارد؛ برای جلوگیری از تغییر نوشته اشتباه، ذخیره انجام نشد.", Toast.LENGTH_LONG).show()
                    onFinished()
                    return
                }
                if (matchingNotes.size == 1) {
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
                } else {
                    // A newly-created quick-note title may not have a note yet.
                    // Create its first note only when content is actually saved.
                    notes.put(JSONObject().apply {
                        put("id", "quick_note_title_${java.util.UUID.randomUUID()}")
                        put("title", targetTitle)
                        put("body", body)
                        put("updated", now)
                        put("images", JSONArray())
                        put("themeColor", -1184275)
                        put("themeTextColor", -14474461)
                        put("themeFontFamily", "sans-serif")
                        put("folderId", JSONObject.NULL)
                        put("audios", JSONArray())
                    })
                }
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
            }
        } catch (error: Exception) {
            val detail = error.message?.takeIf { it.isNotBlank() } ?: "خطای ناشناخته"
            Toast.makeText(this, "ذخیره یادداشت انجام نشد: $detail", Toast.LENGTH_LONG).show()
            onFinished()
        }
    }


    private fun renderTitleSuggestions(rawQuery: String) {
        if (!::titleSuggestions.isInitialized) return
        titleSuggestions.removeAllViews()
        if (!titleSuggestionsExpanded) return

        val query = normalizeTitleSearch(rawQuery)
        val titles = loadPreviousTitles()
        val matches = titles.filter { query.isBlank() || normalizeTitleSearch(it).contains(query) }

        if (matches.isEmpty()) {
            val message = if (query.isNotBlank()) {
                "موضوعی با این عبارت وجود ندارد؛ برای ایجاد آن + را بزن."
            } else {
                "موضوعات قبلی اینجا نمایش داده می‌شوند."
            }
            titleSuggestions.addView(TextView(this).apply {
                text = message
                textSize = 13f
                gravity = Gravity.CENTER
                setTextColor(Color.GRAY)
                setPadding(dp(10), dp(12), dp(10), dp(12))
            }, ViewGroup.MarginLayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.WRAP_CONTENT
            ).apply {
                setMargins(dp(3), dp(3), dp(3), dp(3))
            })
            return
        }

        fun addTitleChip(title: String) {
            val isSelected = normalizeTitleSearch(title) ==
                normalizeTitleSearch(selectedTitle.orEmpty())
            val cell = TextView(this).apply {
                text = (if (isSelected) "✓  " else "") + title
                textSize = 13f
                gravity = Gravity.RIGHT or Gravity.CENTER_VERTICAL
                textDirection = View.TEXT_DIRECTION_RTL
                textAlignment = View.TEXT_ALIGNMENT_VIEW_START
                layoutDirection = View.LAYOUT_DIRECTION_RTL
                maxLines = 2
                ellipsize = android.text.TextUtils.TruncateAt.END
                setTextColor(Color.rgb(40, 48, 58))
                setPadding(dp(8), dp(2), dp(8), dp(2))
                minHeight = dp(30)
                maxWidth = resources.displayMetrics.widthPixels - dp(70)
                background = GradientDrawable().apply {
                    setColor(if (isSelected) Color.rgb(232, 240, 248) else Color.WHITE)
                    setCornerRadius(dp(7).toFloat())
                    setStroke(
                        dp(1),
                        if (isSelected) Color.rgb(125, 165, 202) else Color.rgb(230, 233, 237)
                    )
                }
                setOnClickListener {
                    selectedTitle = title
                    titleInput.setText(title)
                    titleInput.setSelection(titleInput.text.length)
                    titleSuggestionsExpanded = false
                    titleScroll.visibility = View.GONE
                    titleExpandButton.contentDescription = "نمایش موضوعات"
                    titleExpandButton.invalidate()
                    renderTitleSuggestions(title)
                    Toast.makeText(this@QuickNoteActivity, "عنوان انتخاب شد.", Toast.LENGTH_SHORT).show()
                }
            }
            titleSuggestions.addView(cell, ViewGroup.MarginLayoutParams(
                ViewGroup.LayoutParams.WRAP_CONTENT,
                ViewGroup.LayoutParams.WRAP_CONTENT
            ).apply {
                setMargins(dp(3), dp(2), dp(3), dp(2))
            })
        }

        fun addLetterHeader(letter: String) {
            val header = TextView(this).apply {
                text = letter
                textSize = 14f
                typeface = android.graphics.Typeface.DEFAULT_BOLD
                gravity = Gravity.RIGHT or Gravity.CENTER_VERTICAL
                textDirection = View.TEXT_DIRECTION_RTL
                layoutDirection = View.LAYOUT_DIRECTION_RTL
                setTextColor(Color.rgb(55, 75, 96))
                setPadding(dp(8), dp(6), dp(8), dp(4))
            }
            titleSuggestions.addView(header, ViewGroup.MarginLayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT
            ).apply { setMargins(dp(2), dp(7), dp(2), dp(1)) })
        }

        val popularTitles = titles.take(5)
        val popularKeys = popularTitles.map { normalizeTitleSearch(it) }.toSet()
        popularTitles.filter { title ->
            query.isBlank() || normalizeTitleSearch(title).contains(query)
        }.forEach(::addTitleChip)

        val remainingTitles = titles.drop(5).filter { title ->
            query.isBlank() || normalizeTitleSearch(title).contains(query)
        }
        val persianCollator = java.text.Collator.getInstance(Locale("fa"))
        val letterGroups = remainingTitles.groupBy { title ->
            title.trim().firstOrNull()?.toString() ?: "#"
        }.toSortedMap(persianCollator)
        letterGroups.forEach { (letter, groupedTitles) ->
            addLetterHeader(letter)
            groupedTitles.forEach(::addTitleChip)
        }
    }

    private fun createAndSelectTypedTitle() {
        val newTitle = titleInput.text.toString().trim()
        if (newTitle.isEmpty()) {
            titleInput.error = "عنوان را وارد کن"
            return
        }
        val duplicateTitle = loadPreviousTitles().firstOrNull {
            normalizeTitleSearch(it) == normalizeTitleSearch(newTitle)
        }
        if (duplicateTitle != null) {
            selectedTitle = duplicateTitle
            titleInput.setText(duplicateTitle)
            titleInput.setSelection(titleInput.text.length)
            titleSuggestionsExpanded = false
            titleScroll.visibility = View.GONE
            titleExpandButton.contentDescription = "نمایش موضوعات"
            titleExpandButton.invalidate()
            titleExpandButton.contentDescription = "نمایش موضوعات"
            renderTitleSuggestions(duplicateTitle)
            return
        }
        try {
            synchronized(NotebookStorage.lock) {
                val prefs = getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
                val key = "flutter.quick_note_custom_titles"
                val stored = prefs.getString(key, null)
                val customTitles = if (stored.isNullOrBlank()) JSONArray() else JSONArray(stored)
                customTitles.put(newTitle)
                if (!prefs.edit().putString(key, customTitles.toString()).commit()) {
                    throw IllegalStateException("ذخیره عنوان انجام نشد")
                }
                selectedTitle = newTitle
                titleInput.setText(newTitle)
                titleInput.setSelection(titleInput.text.length)
                titleSuggestionsExpanded = false
                titleScroll.visibility = View.GONE
                titleExpandButton.invalidate()
                titleExpandButton.contentDescription = "نمایش موضوعات"
                renderTitleSuggestions(newTitle)
                Toast.makeText(this, "عنوان جدید ثبت و انتخاب شد.", Toast.LENGTH_SHORT).show()
            }
        } catch (error: Exception) {
            Toast.makeText(
                this,
                "ثبت عنوان انجام نشد: ${error.message ?: "خطای ناشناخته"}",
                Toast.LENGTH_LONG
            ).show()
        }
    }

    private fun normalizeTitleSearch(value: String): String =
        value.trim()
            .lowercase(Locale.ROOT)
            .replace('ي', 'ی')
            .replace('ك', 'ک')
            .replace("\u0640", "")
            .replace("\u200c", "")
            .replace(Regex("[\\u064B-\\u065F\\u0670]"), "")

    private fun normalizeDuplicateText(value: String): String =
        value.trim()
            .lowercase(Locale.ROOT)
            .replace('ي', 'ی')
            .replace('ك', 'ک')
            .replace("\u0640", "")
            .replace("\u200c", "")
            .replace(Regex("[\\u064B-\\u065F\\u0670]"), "")
            .replace(Regex("\\s+"), " ")

    private fun extractPlainText(body: String): String {
        val quillMarker = "__quill_note_v1__"
        val legacyMarker = "__rich_note_v1__"
        return try {
            when {
                body.startsWith(quillMarker) -> {
                    val operations = JSONArray(body.removePrefix(quillMarker))
                    buildString {
                        for (index in 0 until operations.length()) {
                            val insert = operations.optJSONObject(index)?.opt("insert")
                            when (insert) {
                                is String -> append(insert)
                                is JSONObject -> {
                                    if (insert.optBoolean("horizontalRule")) {
                                        append("\n__QUICK_NOTE_ENTRY_SEPARATOR__\n")
                                    } else {
                                        append('\n')
                                    }
                                }
                            }
                        }
                    }
                }
                body.startsWith(legacyMarker) -> {
                    val blocks = JSONArray(body.removePrefix(legacyMarker))
                    buildString {
                        for (index in 0 until blocks.length()) {
                            val block = blocks.optJSONObject(index) ?: continue
                            when (block.optString("type")) {
                                "text" -> append(block.optString("text"))
                                "horizontalRule", "divider", "separator" ->
                                    append("\n__QUICK_NOTE_ENTRY_SEPARATOR__\n")
                                "image" -> append('\n')
                            }
                        }
                    }
                }
                else -> body
            }
        } catch (_: Exception) {
            body
        }
    }

    private fun containsDuplicateEntry(existingBody: String, candidateText: String): Boolean {
        val candidateKey = normalizeDuplicateText(candidateText)
        if (candidateKey.isEmpty()) return false
        val existingText = extractPlainText(existingBody)
        if (normalizeDuplicateText(existingText) == candidateKey) return true
        val sections = existingText.split(
            Regex("(?m)^[ \\t]*-{5,}[ \\t]*$|__QUICK_NOTE_ENTRY_SEPARATOR__")
        )
        return sections.any { normalizeDuplicateText(it) == candidateKey }
    }

    private fun loadPreviousTitles(): List<String> {
        val prefs = getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
        val noteTitles = try {
            val raw = prefs.getString("flutter.notebook_notes", null)
            if (raw.isNullOrBlank()) emptyList() else {
                val notes = JSONArray(raw)
                (0 until notes.length())
                    .mapNotNull { notes.optJSONObject(it) }
                    .filter { it.optString("id") != "quick_note_widget_entries" }
                    .map { it.optString("title").trim() }
                    .filter { it.isNotEmpty() }
            }
        } catch (_: Exception) {
            emptyList()
        }
        val customTitles = try {
            val raw = prefs.getString("flutter.quick_note_custom_titles", null)
            if (raw.isNullOrBlank()) emptyList() else {
                val titles = JSONArray(raw)
                (0 until titles.length()).mapNotNull { titles.optString(it).trim().takeIf(String::isNotEmpty) }
            }
        } catch (_: Exception) {
            emptyList()
        }
        // Rank topics by how often they have actually been used in saved notes.
        // Custom topics remain available even before their first use.
        val usageCounts = noteTitles
            .groupingBy { normalizeTitleSearch(it) }
            .eachCount()
        val combined = (noteTitles + customTitles)
            .distinctBy { normalizeTitleSearch(it) }
        val persianCollator = java.text.Collator.getInstance(Locale("fa"))
        val alphabetical = compareBy<String, String>(persianCollator) { it }
        val popularTopics = combined
            .sortedWith(
                compareByDescending<String> {
                    usageCounts[normalizeTitleSearch(it)] ?: 0
                }.then(alphabetical)
            )
            .take(5)
        val popularKeys = popularTopics.map { normalizeTitleSearch(it) }.toSet()
        val remainingTopics = combined
            .filterNot { normalizeTitleSearch(it) in popularKeys }
            .sortedWith(alphabetical)
        return popularTopics + remainingTopics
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

    /**
     * A compact, content-sized wrapping layout for topic chips.
     * Each child keeps its measured text width and moves to the next row
     * only when the remaining horizontal space is insufficient.
     */
    private class FlowLayout(context: Context) : ViewGroup(context) {
        private val rows = mutableListOf<MutableList<View>>()
        private val rowHeights = mutableListOf<Int>()

        // Topic chips must be anchored to the right edge regardless of the
        // ScrollView's inherited/resolved layout direction.
        var alignRowsToRight: Boolean = true

        override fun generateDefaultLayoutParams(): ViewGroup.LayoutParams =
            MarginLayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT)

        override fun generateLayoutParams(attrs: android.util.AttributeSet): ViewGroup.LayoutParams =
            MarginLayoutParams(context, attrs)

        override fun generateLayoutParams(p: ViewGroup.LayoutParams): ViewGroup.LayoutParams =
            if (p is MarginLayoutParams) MarginLayoutParams(p) else MarginLayoutParams(p)

        override fun checkLayoutParams(p: ViewGroup.LayoutParams): Boolean =
            p is MarginLayoutParams

        override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
            rows.clear()
            rowHeights.clear()
            val widthMode = MeasureSpec.getMode(widthMeasureSpec)
            val measuredWidth = MeasureSpec.getSize(widthMeasureSpec)
            val availableWidth = (measuredWidth - paddingLeft - paddingRight).coerceAtLeast(0)
            var currentRow = mutableListOf<View>()
            var currentWidth = 0
            var currentHeight = 0
            var totalHeight = paddingTop + paddingBottom

            for (index in 0 until childCount) {
                val child = getChildAt(index)
                if (child.visibility == View.GONE) continue
                val lp = child.layoutParams as MarginLayoutParams
                val childWidthSpec = getChildMeasureSpec(
                    widthMeasureSpec,
                    paddingLeft + paddingRight + lp.leftMargin + lp.rightMargin,
                    lp.width
                )
                val childHeightSpec = getChildMeasureSpec(
                    heightMeasureSpec,
                    paddingTop + paddingBottom + lp.topMargin + lp.bottomMargin,
                    lp.height
                )
                child.measure(childWidthSpec, childHeightSpec)
                val childWidth = child.measuredWidth + lp.leftMargin + lp.rightMargin
                val childHeight = child.measuredHeight + lp.topMargin + lp.bottomMargin

                if (currentRow.isNotEmpty() && currentWidth + childWidth > availableWidth) {
                    rows.add(currentRow)
                    rowHeights.add(currentHeight)
                    totalHeight += currentHeight
                    currentRow = mutableListOf()
                    currentWidth = 0
                    currentHeight = 0
                }
                currentRow.add(child)
                currentWidth += childWidth
                currentHeight = maxOf(currentHeight, childHeight)
            }

            if (currentRow.isNotEmpty()) {
                rows.add(currentRow)
                rowHeights.add(currentHeight)
                totalHeight += currentHeight
            }
            if (rows.size > 1) totalHeight += (rows.size - 1) * dp(2)
            val desiredWidth = if (widthMode == MeasureSpec.UNSPECIFIED) {
                rows.maxOfOrNull { row ->
                    row.sumOf { child ->
                        val lp = child.layoutParams as MarginLayoutParams
                        child.measuredWidth + lp.leftMargin + lp.rightMargin
                    }
                } ?: 0
            } else measuredWidth
            setMeasuredDimension(
                resolveSize(desiredWidth + paddingLeft + paddingRight, widthMeasureSpec),
                resolveSize(totalHeight, heightMeasureSpec)
            )
        }

        override fun onLayout(changed: Boolean, left: Int, top: Int, right: Int, bottom: Int) {
            val rtl = alignRowsToRight
            var y = paddingTop
            rows.forEachIndexed { rowIndex, row ->
                val rowHeight = rowHeights[rowIndex]
                var x = if (rtl) width - paddingRight else paddingLeft
                row.forEach { child ->
                    val lp = child.layoutParams as MarginLayoutParams
                    if (rtl) {
                        x -= lp.rightMargin + child.measuredWidth
                        child.layout(x, y + lp.topMargin, x + child.measuredWidth, y + lp.topMargin + child.measuredHeight)
                        x -= lp.leftMargin
                    } else {
                        x += lp.leftMargin
                        child.layout(x, y + lp.topMargin, x + child.measuredWidth, y + lp.topMargin + child.measuredHeight)
                        x += child.measuredWidth + lp.rightMargin
                    }
                }
                y += rowHeight + dp(2)
            }
        }

        private fun dp(value: Int): Int =
            (value * resources.displayMetrics.density).toInt()
    }

    private fun dp(value: Int): Int = (value * resources.displayMetrics.density).toInt()
}
