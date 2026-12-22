package com.example.exm1

import android.Manifest
import android.app.Activity
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.media.MediaRecorder
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.view.Gravity
import android.view.View
import android.view.inputmethod.InputMethodManager
import android.widget.Button
import android.widget.EditText
import android.widget.LinearLayout
import android.widget.TextView
import android.widget.Toast
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.TimeZone
import java.util.UUID

class WidgetNoteEditorActivity : Activity() {
    private lateinit var titleView: TextView
    private lateinit var editor: EditText
    private lateinit var toolbar: LinearLayout
    private var noteId: String? = null
    private var noteSnapshot: JSONObject? = null
    private val imagePaths = mutableListOf<String>()
    private val audioPaths = mutableListOf<String>()
    private val undoStack = mutableListOf<String>()
    private val redoStack = mutableListOf<String>()
    private var suppressHistory = false
    private var recorder: MediaRecorder? = null
    private var recordingFile: File? = null
    private var isRecording = false
    private val requestAudioPermission = 8101
    private val requestImage = 8102

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        noteId = intent.getStringExtra(NotebookWidgetProvider.EXTRA_NOTE_ID)
        if (noteId.isNullOrBlank()) {
            Toast.makeText(this, "شناسه نوشته پیدا نشد.", Toast.LENGTH_LONG).show()
            finish()
            return
        }
        val note = findNote(noteId!!)
        if (note == null) {
            Toast.makeText(this, "این نوشته دیگر در دفترچه وجود ندارد.", Toast.LENGTH_LONG).show()
            finish()
            return
        }
        noteSnapshot = JSONObject(note.toString())
        titleView = TextView(this).apply {
            text = note.optString("title").ifBlank { "بدون عنوان" }
            textSize = 20f
            setTextColor(0xFF242B34.toInt())
            gravity = Gravity.RIGHT
        }
        editor = EditText(this).apply {
            hint = "متن نوشته را ویرایش کن..."
            textSize = 17f
            gravity = Gravity.TOP or Gravity.RIGHT
            minLines = 8
            setPadding(dp(14), dp(14), dp(14), dp(14))
            setTextColor(0xFF242B34.toInt())
            setBackgroundColor(0xFFFFFFFF.toInt())
            inputType = android.text.InputType.TYPE_CLASS_TEXT or
                android.text.InputType.TYPE_TEXT_FLAG_MULTI_LINE or
                android.text.InputType.TYPE_TEXT_FLAG_CAP_SENTENCES
        }
        imagePaths.addAll(extractImagePaths(note))
        audioPaths.addAll(readStringArray(note.optJSONArray("audios")))
        val initialText = extractEditableText(note.optString("body"))
        editor.setText(initialText)
        undoStack.add(initialText)

        val root = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            layoutDirection = View.LAYOUT_DIRECTION_RTL
            setPadding(dp(16), dp(18), dp(16), dp(14))
            setBackgroundColor(0xFFF5F6F8.toInt())
        }
        root.addView(titleView, LinearLayout.LayoutParams(-1, -2))
        root.addView(TextView(this).apply {
            text = "ویرایش محتوای همین نوشته"
            textSize = 12f
            setTextColor(0xFF707782.toInt())
            gravity = Gravity.RIGHT
        }, LinearLayout.LayoutParams(-1, -2).apply { topMargin = dp(4) })
        root.addView(editor, LinearLayout.LayoutParams(-1, 0, 1f).apply {
            topMargin = dp(14)
            bottomMargin = dp(10)
        })
        toolbar = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER
        }
        root.addView(toolbar, LinearLayout.LayoutParams(-1, dp(54)))
        buildToolbar()
        setContentView(root)
        editor.addTextChangedListener(object : android.text.TextWatcher {
            override fun beforeTextChanged(s: CharSequence?, start: Int, count: Int, after: Int) = Unit
            override fun onTextChanged(s: CharSequence?, start: Int, before: Int, count: Int) {
                if (suppressHistory) return
                val value = s?.toString().orEmpty()
                if (undoStack.lastOrNull() != value) {
                    undoStack.add(value)
                    if (undoStack.size > 100) undoStack.removeAt(0)
                    redoStack.clear()
                }
            }
            override fun afterTextChanged(s: android.text.Editable?) = Unit
        })
    }

    private fun buildToolbar() {
        val actions = listOf(
            Triple("↶", "آندو", ::undo),
            Triple("↷", "ریدو", ::redo),
            Triple("―", "خط افقی", ::insertHorizontalRule),
            Triple("＋ عکس", "افزودن عکس", ::pickImage),
            Triple(if (isRecording) "■ ویس" else "♫ ویس", "افزودن ویس", ::toggleRecording),
            Triple("ذخیره", "ذخیره", ::saveNote)
        )
        toolbar.removeAllViews()
        actions.forEach { (label, description, action) ->
            toolbar.addView(Button(this).apply {
                text = label
                contentDescription = description
                textSize = if (label.length > 3) 11f else 19f
                isAllCaps = false
                minWidth = 0
                setPadding(dp(2), 0, dp(2), 0)
                setOnClickListener { action() }
            }, LinearLayout.LayoutParams(0, -1, 1f).apply {
                marginStart = dp(2)
                marginEnd = dp(2)
            })
        }
    }

    private fun undo() {
        if (undoStack.size <= 1) return
        val current = undoStack.removeAt(undoStack.lastIndex)
        redoStack.add(current)
        replaceText(undoStack.last())
    }

    private fun redo() {
        if (redoStack.isEmpty()) return
        val value = redoStack.removeAt(redoStack.lastIndex)
        undoStack.add(value)
        replaceText(value)
    }

    private fun replaceText(value: String) {
        suppressHistory = true
        editor.setText(value)
        editor.setSelection(editor.text.length)
        suppressHistory = false
    }

    private fun insertHorizontalRule() {
        val start = editor.selectionStart.coerceAtLeast(0)
        val end = editor.selectionEnd.coerceAtLeast(start)
        editor.text.replace(start, end, "\n--------------------\n")
    }

    private fun pickImage() {
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = "image/*"
        }
        startActivityForResult(intent, requestImage)
    }

    @Deprecated("Deprecated in Android API; retained for broad device compatibility.")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == requestImage && resultCode == RESULT_OK) {
            val uri = data?.data ?: return
            try {
                val file = copyUriToNotebook(uri, "image", "jpg")
                imagePaths.add(file.absolutePath)
                Toast.makeText(this, "تصویر به نوشته اضافه شد.", Toast.LENGTH_SHORT).show()
            } catch (error: Exception) {
                Toast.makeText(this, "افزودن تصویر ناموفق بود: ${error.message}", Toast.LENGTH_LONG).show()
            }
        }
    }

    private fun toggleRecording() {
        if (isRecording) {
            try {
                recorder?.stop()
                recordingFile?.takeIf { it.exists() && it.length() > 0 }?.let { audioPaths.add(it.absolutePath) }
                Toast.makeText(this, "ویس به نوشته اضافه شد.", Toast.LENGTH_SHORT).show()
            } catch (_: Exception) {
                recordingFile?.delete()
                Toast.makeText(this, "ضبط صدا کامل نشد.", Toast.LENGTH_SHORT).show()
            } finally {
                releaseRecorder()
                isRecording = false
                buildToolbar()
            }
            return
        }
        if (ContextCompat.checkSelfPermission(this, Manifest.permission.RECORD_AUDIO) != PackageManager.PERMISSION_GRANTED) {
            ActivityCompat.requestPermissions(this, arrayOf(Manifest.permission.RECORD_AUDIO), requestAudioPermission)
            return
        }
        startRecording()
    }

    private fun startRecording() {
        try {
            val file = File(notebookMediaDirectory(), "voice_${System.currentTimeMillis()}.m4a")
            val newRecorder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) MediaRecorder(this) else MediaRecorder()
            newRecorder.setAudioSource(MediaRecorder.AudioSource.MIC)
            newRecorder.setOutputFormat(MediaRecorder.OutputFormat.MPEG_4)
            newRecorder.setAudioEncoder(MediaRecorder.AudioEncoder.AAC)
            newRecorder.setOutputFile(file.absolutePath)
            newRecorder.prepare()
            newRecorder.start()
            recorder = newRecorder
            recordingFile = file
            isRecording = true
            buildToolbar()
            Toast.makeText(this, "ضبط ویس شروع شد؛ برای پایان دوباره لمس کن.", Toast.LENGTH_LONG).show()
        } catch (error: Exception) {
            releaseRecorder()
            isRecording = false
            Toast.makeText(this, "شروع ضبط صدا ناموفق بود: ${error.message}", Toast.LENGTH_LONG).show()
        }
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == requestAudioPermission && grantResults.firstOrNull() == PackageManager.PERMISSION_GRANTED) {
            startRecording()
        } else if (requestCode == requestAudioPermission) {
            Toast.makeText(this, "برای افزودن ویس، اجازه میکروفون لازم است.", Toast.LENGTH_SHORT).show()
        }
    }

    private fun saveNote() {
        if (isRecording) {
            Toast.makeText(this, "ابتدا ضبط ویس را متوقف کن.", Toast.LENGTH_SHORT).show()
            return
        }
        val id = noteId ?: return
        try {
            val prefs = getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
            val key = "flutter.notebook_notes"
            val raw = prefs.getString(key, null) ?: throw IllegalStateException("اطلاعات دفترچه پیدا نشد.")
            val notes = JSONArray(raw)
            var target: JSONObject? = null
            for (i in 0 until notes.length()) {
                val candidate = notes.optJSONObject(i) ?: continue
                if (candidate.optString("id") == id) {
                    target = candidate
                    break
                }
            }
            val note = target ?: throw IllegalStateException("نوشته دیگر وجود ندارد.")
            val text = editor.text.toString()
            val operations = JSONArray()
            val images = imagePaths.distinct()
            if (text.isNotEmpty()) {
                val textEndsWithNewline = text.endsWith("\\n")
                operations.put(JSONObject().put("insert", if (images.isNotEmpty() && !textEndsWithNewline) "$text\\n" else text))
            }
            // Preserve existing image embeds and append newly selected images without
            // discarding the note's original attachment paths. Quill requires a final newline.
            images.forEach { imagePath ->
                operations.put(JSONObject().put("insert", JSONObject().put("image", imagePath)))
                operations.put(JSONObject().put("insert", "\\n"))
            }
            if (operations.length() == 0) {
                operations.put(JSONObject().put("insert", "\\n"))
            } else if (images.isEmpty() && !text.endsWith("\\n")) {
                operations.put(JSONObject().put("insert", "\\n"))
            }
            note.put("body", "__quill_note_v1__" + operations.toString())
            note.put("images", JSONArray(imagePaths.distinct()))
            note.put("audios", JSONArray(audioPaths.distinct()))
            val updated = SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss.SSS'Z'", Locale.US).apply {
                timeZone = TimeZone.getTimeZone("UTC")
            }.format(Date())
            note.put("updated", updated)
            if (!prefs.edit().putString(key, notes.toString()).commit()) {
                throw IllegalStateException("ثبت تغییرات در حافظه انجام نشد.")
            }
            NotebookWidgetProvider.refreshEditedNote(this, id)
            Toast.makeText(this, "تغییرات ذخیره شد.", Toast.LENGTH_SHORT).show()
            finish()
        } catch (error: Exception) {
            Toast.makeText(this, "ذخیره ناموفق بود: ${error.message ?: "خطای ناشناخته"}", Toast.LENGTH_LONG).show()
        }
    }

    private fun findNote(id: String): JSONObject? {
        return try {
            val raw = getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
                .getString("flutter.notebook_notes", null) ?: return null
            val notes = JSONArray(raw)
            (0 until notes.length()).mapNotNull { notes.optJSONObject(it) }
                .firstOrNull { it.optString("id") == id }
        } catch (_: Exception) { null }
    }

    private fun extractEditableText(body: String): String {
        val marker = "__quill_note_v1__"
        val legacy = "__rich_note_v1__"
        return try {
            when {
                body.startsWith(marker) -> {
                    val ops = JSONArray(body.removePrefix(marker))
                    buildString {
                        for (i in 0 until ops.length()) {
                            val insert = ops.optJSONObject(i)?.opt("insert")
                            when (insert) {
                                is String -> append(insert)
                                is JSONObject -> if (insert.optBoolean("horizontalRule")) append("\n--------------------\n")
                            }
                        }
                    }
                }
                body.startsWith(legacy) -> {
                    val blocks = JSONArray(body.removePrefix(legacy))
                    buildString {
                        for (i in 0 until blocks.length()) {
                            val block = blocks.optJSONObject(i) ?: continue
                            when (block.optString("type")) {
                                "text" -> append(block.optString("text"))
                                "horizontalRule", "divider", "separator" -> append("\n--------------------\n")
                            }
                        }
                    }
                }
                else -> body
            }
        } catch (_: Exception) { body }
    }

    private fun extractImagePaths(note: JSONObject): List<String> {
        val result = linkedSetOf<String>()
        val legacy = note.optJSONArray("images")
        if (legacy != null) for (i in 0 until legacy.length()) legacy.optString(i).takeIf { it.isNotBlank() }?.let(result::add)
        val body = note.optString("body")
        try {
            when {
                body.startsWith("__quill_note_v1__") -> {
                    val ops = JSONArray(body.removePrefix("__quill_note_v1__"))
                    for (i in 0 until ops.length()) {
                        val image = ops.optJSONObject(i)?.optJSONObject("insert")?.optString("image")
                        image?.takeIf { it.isNotBlank() }?.let(result::add)
                    }
                }
                body.startsWith("__rich_note_v1__") -> {
                    val blocks = JSONArray(body.removePrefix("__rich_note_v1__"))
                    for (i in 0 until blocks.length()) {
                        val block = blocks.optJSONObject(i) ?: continue
                        if (block.optString("type") == "image") block.optString("path").takeIf { it.isNotBlank() }?.let(result::add)
                    }
                }
            }
        } catch (_: Exception) { }
        return result.toList()
    }

    private fun readStringArray(array: JSONArray?): List<String> {
        if (array == null) return emptyList()
        return (0 until array.length()).mapNotNull { array.optString(it).takeIf(String::isNotBlank) }
    }

    private fun copyUriToNotebook(uri: Uri, prefix: String, extension: String): File {
        val dir = notebookMediaDirectory()
        val file = File(dir, "${prefix}_${UUID.randomUUID()}.${extension}")
        contentResolver.openInputStream(uri).use { input ->
            requireNotNull(input) { "فایل انتخاب‌شده قابل خواندن نیست." }
            file.outputStream().use { output -> input.copyTo(output) }
        }
        return file
    }

    private fun notebookMediaDirectory(): File {
        val dir = File(filesDir, "app_flutter/widget_media")
        if (!dir.exists() && !dir.mkdirs()) throw IllegalStateException("ساخت پوشه فایل‌های ویجت ممکن نشد.")
        return dir
    }

    private fun releaseRecorder() {
        try { recorder?.reset() } catch (_: Exception) { }
        try { recorder?.release() } catch (_: Exception) { }
        recorder = null
    }

    override fun onDestroy() {
        if (isRecording) {
            try { recorder?.stop() } catch (_: Exception) { recordingFile?.delete() }
        }
        releaseRecorder()
        super.onDestroy()
    }

    private fun dp(value: Int): Int = (value * resources.displayMetrics.density).toInt()
}
