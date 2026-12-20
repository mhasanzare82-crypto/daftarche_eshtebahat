package com.example.exm1

import android.app.Activity
import android.content.Context
import android.graphics.Color
import android.os.Bundle
import android.text.Editable
import android.text.TextWatcher
import android.view.Gravity
import android.view.View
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
            singleLine = true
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
            val unfiled = matching.filter { it.optString("folderId").isBlank() || it.optString("folderId") == "null" }
            if (unfiled.isNotEmpty()) {
                addFolderHeader("__unfiled__", "بدون پوشه", unfiled.size)
                if ("__unfiled__" in expandedFolders || query.isNotBlank()) {
                    unfiled.forEach { addNoteRow(it, true) }
                }
            }
        } else {
            matching.filter {
                it.optString("folderId").isBlank() || it.optString("folderId") == "null"
            }.forEach { addNoteRow(it, false) }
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