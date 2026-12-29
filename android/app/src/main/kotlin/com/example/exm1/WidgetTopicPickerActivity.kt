package com.example.exm1

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.graphics.Color
import android.graphics.drawable.GradientDrawable
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.text.Editable
import android.text.TextWatcher
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.widget.Button
import android.widget.EditText
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.Switch
import android.widget.TextView
import org.json.JSONArray
import org.json.JSONObject
import java.text.Collator
import java.util.Locale

class WidgetTopicPickerActivity : Activity() {
    private val tapHandler = Handler(Looper.getMainLooper())
    private var pendingTopicId: String? = null
    private var pendingTap: Runnable? = null
    private var lastTapAt = 0L
    private val doubleTapWindowMs = 350L

    private fun handleTopicTap(noteId: String) {
        val now = android.os.SystemClock.elapsedRealtime()
        val isSecondTap = pendingTopicId == noteId &&
            now - lastTapAt <= doubleTapWindowMs
        if (isSecondTap) {
            pendingTap?.let(tapHandler::removeCallbacks)
            pendingTap = null
            pendingTopicId = null
            if (NotebookWidgetProvider.showSpecificTopic(this, noteId)) {
                // Keep this picker Activity alive underneath the content Activity.
                // Finishing it here would remove the topic list from the background.
                startActivity(Intent(this, WidgetTopicContentActivity::class.java))
            }
            return
        }

        pendingTap?.let(tapHandler::removeCallbacks)
        pendingTopicId = noteId
        lastTapAt = now
        val action = Runnable {
            if (pendingTopicId == noteId &&
                NotebookWidgetProvider.showSpecificTopic(this, noteId)
            ) finish()
            pendingTopicId = null
            pendingTap = null
        }
        pendingTap = action
        tapHandler.postDelayed(action, doubleTapWindowMs)
    }
    private val prefs by lazy {
        getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
    }
    private var folderMode = false
    private var query = ""
    private val expandedFolders = mutableSetOf<String>()
    private lateinit var listContainer: LinearLayout
    private lateinit var modeSwitch: Switch
    private lateinit var searchField: EditText
    private var notes = JSONArray()
    private var folders = JSONArray()

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        notes = parseArray(prefs.getString("flutter.notebook_notes", "[]"))
        folders = parseArray(prefs.getString("flutter.notebook_folders", "[]"))
        buildScreen()
        renderList()
    }

    private fun buildScreen() {
        val root = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(dp(16), dp(14), dp(16), dp(10))
            layoutDirection = View.LAYOUT_DIRECTION_RTL
            setBackgroundColor(Color.rgb(248, 249, 251))
        }
        val heading = TextView(this).apply {
            text = "انتخاب موضوع"
            textSize = 19f
            setTextColor(Color.rgb(32, 38, 46))
            gravity = Gravity.RIGHT or Gravity.CENTER_VERTICAL
            setPadding(0, 0, 0, dp(10))
        }
        root.addView(heading, matchWrap())

        val searchRow = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
        }
        val searchIcon = TextView(this).apply {
            text = "⌕"
            textSize = 27f
            setTextColor(Color.DKGRAY)
            gravity = Gravity.CENTER
        }
        searchRow.addView(searchIcon, LinearLayout.LayoutParams(dp(42), LinearLayout.LayoutParams.MATCH_PARENT))
        searchField = EditText(this).apply {
            hint = "جست‌وجوی موضوع"
            textSize = 14f
            isSingleLine = true
            setPadding(dp(10), 0, dp(10), 0)
            setBackgroundColor(Color.WHITE)
            addTextChangedListener(object : TextWatcher {
                override fun beforeTextChanged(s: CharSequence?, start: Int, count: Int, after: Int) = Unit
                override fun onTextChanged(s: CharSequence?, start: Int, before: Int, count: Int) {
                    query = s?.toString()?.trim().orEmpty()
                    renderList()
                }
                override fun afterTextChanged(s: Editable?) = Unit
            })
        }
        searchRow.addView(searchField, LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.MATCH_PARENT, 1f))
        root.addView(searchRow, Linear(48))
        
        val modeRow = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setPadding(0, dp(8), 0, dp(8))
        }
        val modeLabel = TextView(this).apply {
            text = "نمایش موضوعی"
            textSize = 14f
            setTextColor(Color.DKGRAY)
        }
        modeSwitch = Switch(this).apply {
            text = "نمایش موضوعی"
            textSize = 13f
            isChecked = true
            setOnCheckedChangeListener { _, checked ->
                folderMode = !checked
                modeLabel.text = if (folderMode) "نمایش پوشه‌ای" else "نمایش موضوعی"
                renderList()
            }
        }
        modeRow.addView(modeLabel, LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.MATCH_PARENT, 1f))
        modeRow.addView(modeSwitch, matchWrap())
        root.addView(modeRow, matchWrap())

        val scroll = ScrollView(this)
        listContainer = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
        }
        scroll.addView(listContainer)
        root.addView(scroll, Linear(1))
        val close = Button(this).apply {
            text = "بستن"
            setOnClickListener { finish() }
        }
        root.addView(close, matchWrap())
        setContentView(root)
    }

    private fun renderList() {
        if (!::listContainer.isInitialized) return
        listContainer.removeAllViews()
        val allNotes = (0 until notes.length()).mapNotNull { notes.optJSONObject(it) }
        val folderNames = linkedMapOf<String, String>()
        for (i in 0 until folders.length()) {
            val folder = folders.optJSONObject(i) ?: continue
            val id = folder.optString("id")
            if (id.isNotBlank()) folderNames[id] = folder.optString("name", "پوشه")
        }
        val matching = allNotes.filter { note ->
            val title = note.optString("title").trim().ifBlank { "بدون موضوع" }
            val folderName = folderNames[note.optString("folderId")].orEmpty()
            query.isBlank() || title.contains(query, true) || folderName.contains(query, true)
        }

        if (folderMode) {
            // Folder cards use the same adaptive flow engine as topic chips.
            val folderGrid = AdaptiveTopicFlowLayout(this).apply {
                layoutDirection = View.LAYOUT_DIRECTION_RTL
                setPadding(dp(2), dp(5), dp(2), dp(5))
            }
            folderNames.forEach { (folderId, folderName) ->
                val children = matching.filter { it.optString("folderId") == folderId }
                if (children.isEmpty()) return@forEach
                folderGrid.addView(createFolderCard(folderId, folderName, children))
            }
            val unfiled = matching.filter {
                val folderId = it.optString("folderId")
                folderId.isBlank() || folderId == "null" || !folderNames.containsKey(folderId)
            }
            if (unfiled.isNotEmpty()) {
                folderGrid.addView(createFolderCard("__unfiled__", "بدون پوشه", unfiled))
            }
            if (folderGrid.childCount > 0) listContainer.addView(folderGrid, matchWrap())
        } else {
            listContainer.addView(addAdaptiveTopicGrid(matching), matchWrap())
        }
        if (listContainer.childCount == 0) {
            val empty = TextView(this).apply {
                text = if (query.isBlank()) "موضوعی برای نمایش وجود ندارد." else "موضوعی با این عبارت پیدا نشد."
                textSize = 14f
                setTextColor(Color.GRAY)
                gravity = Gravity.CENTER
                setPadding(0, dp(24), 0, dp(24))
            }
            listContainer.addView(empty, matchWrap())
        }
    }

    private fun addAdaptiveTopicGrid(matching: List<JSONObject>): AdaptiveTopicFlowLayout {
        // Group duplicate titles into one selectable topic and rank topics by
        // their actual occurrence count, preserving notebook order for ties.
        val grouped = linkedMapOf<String, MutableList<JSONObject>>()
        matching.forEach { note ->
            val title = note.optString("title").trim().ifBlank { "بدون موضوع" }
            val key = normalizeTopicTitle(title)
            grouped.getOrPut(key) { mutableListOf() }.add(note)
        }

        val persianCollator = Collator.getInstance(Locale("fa"))
        val alphabetical = compareBy<MutableList<JSONObject>, String>(persianCollator) {
            it.firstOrNull()?.optString("title").orEmpty().ifBlank { "بدون موضوع" }
        }
        val popularTopics = grouped.values
            .sortedWith(compareByDescending<MutableList<JSONObject>> { it.size }.then(alphabetical))
            .take(5)
        val popularKeys = popularTopics.map {
            normalizeTopicTitle(it.firstOrNull()?.optString("title").orEmpty().ifBlank { "بدون موضوع" })
        }.toSet()
        val remainingTopics = grouped.values
            .filterNot {
                normalizeTopicTitle(it.firstOrNull()?.optString("title").orEmpty().ifBlank { "بدون موضوع" }) in popularKeys
            }
            .sortedWith(alphabetical)
        if (popularTopics.isEmpty() && remainingTopics.isEmpty()) return AdaptiveTopicFlowLayout(this)

        val grid = AdaptiveTopicFlowLayout(this).apply {
            layoutDirection = View.LAYOUT_DIRECTION_RTL
            setPadding(dp(4), dp(5), dp(4), dp(5))
        }
        fun addTopicChip(topicNotes: MutableList<JSONObject>) {
            val selectedNote = topicNotes.firstOrNull {
                it.optString("body").isNotBlank()
            } ?: topicNotes.first()
            val title = selectedNote.optString("title").trim().ifBlank { "بدون موضوع" }
            val count = topicNotes.size
            val chip = TextView(this).apply {
                text = if (count > 1) "$title  ($count)" else title
                textSize = 13f
                gravity = Gravity.RIGHT or Gravity.CENTER_VERTICAL
                textDirection = View.TEXT_DIRECTION_RTL
                textAlignment = View.TEXT_ALIGNMENT_VIEW_START
                layoutDirection = View.LAYOUT_DIRECTION_RTL
                maxLines = 2
                ellipsize = android.text.TextUtils.TruncateAt.END
                setTextColor(Color.rgb(40, 48, 58))
                setPadding(dp(9), dp(2), dp(9), dp(2))
                minHeight = dp(30)
                maxWidth = resources.displayMetrics.widthPixels - dp(64)
                background = GradientDrawable().apply {
                    setColor(Color.WHITE)
                    setCornerRadius(dp(7).toFloat())
                    setStroke(dp(1), Color.rgb(220, 225, 231))
                }
                setOnClickListener {
                    handleTopicTap(selectedNote.optString("id"))
                }
            }
            grid.addView(chip, ViewGroup.MarginLayoutParams(
                ViewGroup.LayoutParams.WRAP_CONTENT,
                ViewGroup.LayoutParams.WRAP_CONTENT
            ).apply { setMargins(dp(3), dp(2), dp(3), dp(2)) })
        }
        fun addLetterHeader(letter: String) {
            val header = TextView(this).apply {
                text = letter
                textSize = 14f
                typeface = android.graphics.Typeface.DEFAULT_BOLD
                gravity = Gravity.RIGHT or Gravity.CENTER_VERTICAL
                textDirection = View.TEXT_DIRECTION_RTL
                setTextColor(Color.rgb(55, 75, 96))
                setPadding(dp(8), dp(5), dp(8), dp(3))
                layoutDirection = View.LAYOUT_DIRECTION_RTL
            }
            grid.addView(header, ViewGroup.MarginLayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT
            ).apply { setMargins(dp(2), dp(7), dp(2), dp(1)) })
        }

        popularTopics.forEach(::addTopicChip)
        val letterGroups = remainingTopics.groupBy { topic ->
            topic.firstOrNull()?.optString("title").orEmpty().trim()
                .firstOrNull()?.toString() ?: "#"
        }.toSortedMap(persianCollator)
        letterGroups.forEach { (letter, topics) ->
            addLetterHeader(letter)
            topics.forEach(::addTopicChip)
        }
        return grid
    }

    private fun createFolderCard(id: String, name: String, children: List<JSONObject>): LinearLayout {
        val expanded = id in expandedFolders || query.isNotBlank()
        val card = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            layoutDirection = View.LAYOUT_DIRECTION_RTL
            setPadding(dp(5), dp(5), dp(5), dp(5))
            background = GradientDrawable().apply {
                setColor(Color.WHITE)
                setCornerRadius(dp(9).toFloat())
                setStroke(dp(1), Color.rgb(215, 222, 230))
            }
            layoutParams = ViewGroup.MarginLayoutParams(
                (resources.displayMetrics.widthPixels - dp(56)) / 2,
                ViewGroup.LayoutParams.WRAP_CONTENT
            )
        }
        val header = TextView(this).apply {
            text = (if (expanded) "▾  " else "▸  ") + name + "  (" + children.size + ")"
            textSize = 14f
            typeface = android.graphics.Typeface.DEFAULT_BOLD
            setTextColor(Color.rgb(40, 54, 68))
            gravity = Gravity.RIGHT or Gravity.CENTER_VERTICAL
            textDirection = View.TEXT_DIRECTION_RTL
            layoutDirection = View.LAYOUT_DIRECTION_RTL
            maxLines = 3
            setPadding(dp(5), dp(9), dp(5), dp(9))
            setOnClickListener {
                if (!expandedFolders.add(id)) expandedFolders.remove(id)
                renderList()
            }
        }
        card.addView(header, matchWrap())
        if (expanded) card.addView(addAdaptiveTopicGrid(children), matchWrap())
        return card
    }

    private fun normalizeTopicTitle(value: String): String =
        value.trim()
            .lowercase(java.util.Locale.ROOT)
            .replace('ي', 'ی')
            .replace('ك', 'ک')
            .replace("\u0640", "")
            .replace("\u200c", "")
            .replace(Regex("[\\u064B-\\u065F\\u0670]"), "")
            .replace(Regex("\\s+"), " ")

    private fun addFolderHeader(id: String, name: String, count: Int) {
        val header = TextView(this).apply {
            text = (if (id in expandedFolders || query.isNotBlank()) "▾  " else "▸  ") + name + "  ($count)"
            textSize = 15f
            setTextColor(Color.rgb(40, 54, 68))
            setPadding(dp(12), dp(13), dp(12), dp(13))
            setBackgroundColor(Color.rgb(229, 234, 240))
            setOnClickListener {
                if (!expandedFolders.add(id)) expandedFolders.remove(id)
                renderList()
            }
        }
        listContainer.addView(header, Linear(48))
    }

    private fun addNoteRow(note: JSONObject, indented: Boolean) {
        val id = note.optString("id")
        val title = note.optString("title").trim().ifBlank { "بدون موضوع" }
        val row = TextView(this).apply {
            text = "  •  $title"
            textSize = 14f
            setTextColor(Color.rgb(45, 50, 58))
            gravity = Gravity.CENTER_VERTICAL or Gravity.RIGHT
            setPadding(if (indented) dp(28) else dp(12), dp(10), dp(12), dp(10))
            setBackgroundColor(Color.WHITE)
            setOnClickListener {
                handleTopicTap(id)
            }
        }
        listContainer.addView(row, Linear(48))
        val divider = View(this).apply { setBackgroundColor(Color.rgb(235, 237, 240)) }
        listContainer.addView(divider, LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, dp(1)))
    }

    private fun parseArray(raw: String?): JSONArray =
        try { JSONArray(raw ?: "[]") } catch (_: Exception) { JSONArray() }

    private fun dp(value: Int): Int = (value * resources.displayMetrics.density).toInt()
    private fun matchWrap() = LinearLayout.LayoutParams(
        LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT
    )
    private fun Linear(height: Int) = if (height == 1) {
        LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, 0, 1f)
    } else {
        LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, dp(height))
    }
}
private class AdaptiveTopicFlowLayout(context: Context) : ViewGroup(context) {
    private val rows = mutableListOf<MutableList<View>>()
    private val rowHeights = mutableListOf<Int>()

    override fun generateDefaultLayoutParams(): ViewGroup.LayoutParams =
        MarginLayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT)

    override fun generateLayoutParams(attrs: android.util.AttributeSet): ViewGroup.LayoutParams =
        MarginLayoutParams(context, attrs)

    override fun generateLayoutParams(params: ViewGroup.LayoutParams): ViewGroup.LayoutParams =
        MarginLayoutParams(params)

    override fun checkLayoutParams(params: ViewGroup.LayoutParams): Boolean =
        params is MarginLayoutParams

    override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
        rows.clear()
        rowHeights.clear()
        val measuredWidth = MeasureSpec.getSize(widthMeasureSpec)
        val availableWidth = (measuredWidth - paddingLeft - paddingRight).coerceAtLeast(0)
        var row = mutableListOf<View>()
        var rowWidth = 0
        var rowHeight = 0
        var totalHeight = paddingTop + paddingBottom

        for (index in 0 until childCount) {
            val child = getChildAt(index)
            if (child.visibility == View.GONE) continue
            val params = child.layoutParams as MarginLayoutParams
            val childWidthSpec = getChildMeasureSpec(
                widthMeasureSpec,
                paddingLeft + paddingRight + params.leftMargin + params.rightMargin,
                params.width
            )
            val childHeightSpec = getChildMeasureSpec(
                heightMeasureSpec,
                paddingTop + paddingBottom + params.topMargin + params.bottomMargin,
                params.height
            )
            child.measure(childWidthSpec, childHeightSpec)
            val childWidth = child.measuredWidth + params.leftMargin + params.rightMargin
            val childHeight = child.measuredHeight + params.topMargin + params.bottomMargin

            if (row.isNotEmpty() && rowWidth + childWidth > availableWidth) {
                rows.add(row)
                rowHeights.add(rowHeight)
                totalHeight += rowHeight
                row = mutableListOf()
                rowWidth = 0
                rowHeight = 0
            }
            row.add(child)
            rowWidth += childWidth
            rowHeight = maxOf(rowHeight, childHeight)
        }

        if (row.isNotEmpty()) {
            rows.add(row)
            rowHeights.add(rowHeight)
            totalHeight += rowHeight
        }
        if (rows.size > 1) totalHeight += (rows.size - 1) * dp(2)
        setMeasuredDimension(
            resolveSize(measuredWidth, widthMeasureSpec),
            resolveSize(totalHeight, heightMeasureSpec)
        )
    }

    override fun onLayout(changed: Boolean, left: Int, top: Int, right: Int, bottom: Int) {
        var y = paddingTop
        rows.forEachIndexed { index, row ->
            var x = width - paddingRight
            row.forEach { child ->
                val params = child.layoutParams as MarginLayoutParams
                x -= params.rightMargin + child.measuredWidth
                child.layout(
                    x,
                    y + params.topMargin,
                    x + child.measuredWidth,
                    y + params.topMargin + child.measuredHeight
                )
                x -= params.leftMargin
            }
            y += rowHeights[index] + dp(2)
        }
    }

    private fun dp(value: Int): Int =
        (value * resources.displayMetrics.density).toInt()
}
