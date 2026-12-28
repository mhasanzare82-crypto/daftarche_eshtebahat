package com.example.exm1

import android.app.Activity
import android.content.Context
import android.graphics.Color
import android.graphics.drawable.GradientDrawable
import android.os.Bundle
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

class WidgetTopicPickerActivity : Activity() {
    private val prefs by lazy {
        getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
    }
    private var folderMode = true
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
            text = "نمایش پوشه‌ای"
            textSize = 14f
            setTextColor(Color.DKGRAY)
        }
        modeSwitch = Switch(this).apply {
            text = "نمایش موضوعی"
            textSize = 13f
            isChecked = false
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
            folderNames.forEach { (folderId, folderName) ->
                val children = matching.filter { it.optString("folderId") == folderId }
                if (children.isEmpty()) return@forEach
                addFolderHeader(folderId, folderName, children.size)
                if (folderId in expandedFolders || query.isNotBlank()) {
                    children.forEach { addNoteRow(it, true) }
                }
            }
            val unfiled = matching.filter {
                val folderId = it.optString("folderId")
                folderId.isBlank() || folderId == "null" || !folderNames.containsKey(folderId)
            }
            if (unfiled.isNotEmpty()) {
                addFolderHeader("__unfiled__", "بدون پوشه", unfiled.size)
                if ("__unfiled__" in expandedFolders || query.isNotBlank()) {
                    unfiled.forEach { addNoteRow(it, true) }
                }
            }
        } else {
            addAdaptiveTopicGrid(matching)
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

    private fun addAdaptiveTopicGrid(matching: List<JSONObject>) {
        // Group duplicate titles into one selectable topic and rank topics by
        // their actual occurrence count, preserving notebook order for ties.
        val grouped = linkedMapOf<String, MutableList<JSONObject>>()
        matching.forEach { note ->
            val title = note.optString("title").trim().ifBlank { "بدون موضوع" }
            val key = normalizeTopicTitle(title)
            grouped.getOrPut(key) { mutableListOf() }.add(note)
        }

        val rankedTopics = grouped.values.sortedByDescending { it.size }
        if (rankedTopics.isEmpty()) return

        val grid = FlowLayout(this).apply {
            layoutDirection = View.LAYOUT_DIRECTION_RTL
            setPadding(dp(4), dp(5), dp(4), dp(5))
        }
        rankedTopics.forEach { topicNotes ->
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
                    if (NotebookWidgetProvider.showSpecificTopic(
                            this@WidgetTopicPickerActivity,
                            selectedNote.optString("id")
                        )
                    ) {
                        finish()
                    }
                }
            }
            grid.addView(chip, ViewGroup.MarginLayoutParams(
                ViewGroup.LayoutParams.WRAP_CONTENT,
                ViewGroup.LayoutParams.WRAP_CONTENT
            ).apply {
                setMargins(dp(3), dp(2), dp(3), dp(2))
            })
        }
        listContainer.addView(grid, matchWrap())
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
                if (NotebookWidgetProvider.showSpecificTopic(this@WidgetTopicPickerActivity, id)) {
                    finish()
                }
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
private class FlowLayout(context: Context) : ViewGroup(context) {
    private val rows = mutableListOf<MutableList<View>>()
    private val rowHeights = mutableListOf<Int>()
    var alignRowsToRight: Boolean = true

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
        var y = paddingTop
        rows.forEachIndexed { rowIndex, row ->
            val rowHeight = rowHeights[rowIndex]
            var x = if (alignRowsToRight) width - paddingRight else paddingLeft
            row.forEach { child ->
                val lp = child.layoutParams as MarginLayoutParams
                if (alignRowsToRight) {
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
