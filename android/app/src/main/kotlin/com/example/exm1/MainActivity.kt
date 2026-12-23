package com.example.exm1

import android.os.Bundle
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import org.json.JSONArray

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "com.mhasanzare82.daftarcheeshtebahat/widget"
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "refreshWidget" -> {
                    NotebookWidgetProvider.refreshAll(applicationContext)
                    QuickNoteWidgetProvider.refreshAll(applicationContext)
                    result.success(null)
                }
                "saveNotebookNotes" -> {
                    val notesJson = call.argument<String>("notes")
                    if (notesJson == null) {
                        result.error("INVALID_ARGUMENT", "Missing notes JSON", null)
                    } else {
                        try {
                            // Validate the payload before entering the storage boundary.
                            JSONArray(notesJson)
                            NotebookStorage.saveFlutterSnapshot(applicationContext, notesJson)
                            // A refresh failure must not turn a committed save into a
                            // reported persistence failure.
                            try { NotebookWidgetProvider.refreshAll(applicationContext) } catch (_: Exception) {}
                            try { QuickNoteWidgetProvider.refreshAll(applicationContext) } catch (_: Exception) {}
                            result.success(null)
                        } catch (error: Exception) {
                            result.error(
                                "NOTE_SAVE_FAILED",
                                error.message ?: "Unable to save notebook notes",
                                null
                            )
                        }
                    }
                }
                else -> result.notImplemented()
            }
        }
    }
}
