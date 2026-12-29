package com.example.exm1

import android.app.Activity
import android.graphics.BitmapFactory
import android.graphics.Color
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.os.Bundle
import android.view.Gravity
import android.view.View
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.TextView
import org.json.JSONArray
import java.io.File

class WidgetTopicContentActivity : Activity() {
    private val prefs by lazy {
        getSharedPreferences("FlutterSharedPreferences", MODE_PRIVATE)
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        window.setBackgroundDrawableResource(android.R.color.transparent)
        window.addFlags(android.view.WindowManager.LayoutParams.FLAG_DIM_BEHIND)
        window.attributes = window.attributes.apply { dimAmount = 0.48f }

        val title = prefs.getString("smart_quote_widget_title", "موضوع") ?: "موضوع"
        val rawContent = prefs.getString("smart_quote_widget_content", "[]") ?: "[]"
        val content = try { JSONArray(rawContent) } catch (_: Exception) { JSONArray() }

        val root = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            layoutDirection = View.LAYOUT_DIRECTION_RTL
            setPadding(dp(16), dp(12), dp(16), dp(12))
            background = GradientDrawable().apply {
                setColor(Color.rgb(250, 250, 252))
                cornerRadius = dp(18).toFloat()
                setStroke(dp(1), Color.rgb(220, 225, 232))
            }
        }

        val header = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            layoutDirection = View.LAYOUT_DIRECTION_RTL
        }
        val heading = TextView(this).apply {
            text = title
            textSize = 18f
            typeface = Typeface.DEFAULT_BOLD
            setTextColor(Color.rgb(35, 42, 52))
            gravity = Gravity.CENTER_VERTICAL or Gravity.RIGHT
            maxLines = 2
        }
        header.addView(heading, LinearLayout.LayoutParams(0, dp(48), 1f))
        val close = TextView(this).apply {
            text = "×"
            textSize = 28f
            gravity = Gravity.CENTER
            setTextColor(Color.rgb(85, 94, 105))
            setOnClickListener { finish() }
        }
        header.addView(close, LinearLayout.LayoutParams(dp(42), dp(48)))
        root.addView(header)

        val divider = View(this).apply { setBackgroundColor(Color.rgb(225, 229, 235)) }
        root.addView(divider, LinearLayout.LayoutParams(
            LinearLayout.LayoutParams.MATCH_PARENT, dp(1)
        ).apply {
            topMargin = dp(4)
            bottomMargin = dp(8)
        })

        val scroll = ScrollView(this).apply { clipToPadding = false }
        val body = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            layoutDirection = View.LAYOUT_DIRECTION_RTL
            setPadding(dp(2), dp(2), dp(2), dp(10))
        }

        var renderedItems = 0
        for (index in 0 until content.length()) {
            val item = content.optJSONObject(index) ?: continue
            when (item.optString("type")) {
                "text" -> {
                    val value = item.optString("text")
                    if (value.isNotBlank()) {
                        val paragraph = TextView(this).apply {
                            text = value
                            textSize = 15f
                            setTextColor(Color.rgb(43, 49, 58))
                            gravity = Gravity.RIGHT
                            textDirection = View.TEXT_DIRECTION_RTL
                            setLineSpacing(dp(3).toFloat(), 1f)
                            setPadding(dp(4), dp(5), dp(4), dp(7))
                        }
                        body.addView(paragraph, LinearLayout.LayoutParams(
                            LinearLayout.LayoutParams.MATCH_PARENT,
                            LinearLayout.LayoutParams.WRAP_CONTENT
                        ))
                        renderedItems++
                    }
                }
                "image" -> {
                    val path = item.optString("path")
                    val bitmap = decodeImage(path)
                    if (bitmap != null) {
                        val image = ImageView(this).apply {
                            setImageBitmap(bitmap)
                            scaleType = ImageView.ScaleType.FIT_CENTER
                            adjustViewBounds = true
                            contentDescription = "تصویر نوشته"
                        }
                        body.addView(image, LinearLayout.LayoutParams(
                            LinearLayout.LayoutParams.MATCH_PARENT,
                            LinearLayout.LayoutParams.WRAP_CONTENT
                        ).apply {
                            topMargin = dp(6)
                            bottomMargin = dp(10)
                        })
                        renderedItems++
                    } else if (path.isNotBlank()) {
                        val unavailable = TextView(this).apply {
                            text = "تصویر در دسترس نیست."
                            textSize = 12f
                            setTextColor(Color.GRAY)
                            gravity = Gravity.RIGHT
                        }
                        body.addView(unavailable)
                    }
                }
            }
        }

        if (renderedItems == 0) {
            val empty = TextView(this).apply {
                text = "محتوایی برای نمایش وجود ندارد."
                textSize = 14f
                setTextColor(Color.GRAY)
                gravity = Gravity.CENTER
                setPadding(0, dp(24), 0, dp(24))
            }
            body.addView(empty)
        }

        scroll.addView(body)
        root.addView(scroll, LinearLayout.LayoutParams(
            LinearLayout.LayoutParams.MATCH_PARENT, 0, 1f
        ))
        setContentView(root)
    }

    override fun onAttachedToWindow() {
        super.onAttachedToWindow()
        window.setLayout(
            (resources.displayMetrics.widthPixels * 0.90f).toInt(),
            (resources.displayMetrics.heightPixels * 0.78f).toInt()
        )
        window.setGravity(Gravity.CENTER)
    }

    private fun decodeImage(path: String): android.graphics.Bitmap? {
        if (path.isBlank()) return null
        return try {
            val file = File(path.removePrefix("file://"))
            if (!file.isFile) return null
            val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
            BitmapFactory.decodeFile(file.absolutePath, bounds)
            if (bounds.outWidth <= 0 || bounds.outHeight <= 0) return null
            var sample = 1
            while (bounds.outWidth / sample > 1600 || bounds.outHeight / sample > 1600) {
                sample *= 2
            }
            BitmapFactory.decodeFile(
                file.absolutePath,
                BitmapFactory.Options().apply { inSampleSize = sample }
            )
        } catch (_: Exception) {
            null
        }
    }

    private fun dp(value: Int): Int =
        (value * resources.displayMetrics.density).toInt()
}
