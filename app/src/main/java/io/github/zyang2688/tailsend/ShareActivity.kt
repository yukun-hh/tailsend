package io.github.zyang2688.tailsend

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.os.Bundle
import android.text.TextUtils
import android.view.Gravity
import android.view.ViewGroup
import android.widget.LinearLayout
import android.widget.ScrollView
import org.json.JSONArray

/**
 * 别的应用“分享”过来：先把文件打开（分享给的读取权限只在这个 Activity 活着时有效），
 * 再弹一个选设备的小窗，点一下就发。
 */
class ShareActivity : Activity() {
    private lateinit var app: TailApp
    private var files: JSONArray? = null
    private var text: String? = null
    private var sent = false
    private var shown = false

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        app = TailApp.of(this)
        val uris = mutableListOf<Uri>()
        when (intent.action) {
            Intent.ACTION_SEND -> uriExtra(Intent.EXTRA_STREAM)?.let { uris += it }
            Intent.ACTION_SEND_MULTIPLE -> uris += listExtra(Intent.EXTRA_STREAM)
        }
        intent.clipData?.let { c -> for (i in 0 until c.itemCount) c.getItemAt(i).uri?.let { if (it !in uris) uris += it } }
        if (uris.isNotEmpty()) files = app.openAll(uris)
        else text = intent.getStringExtra(Intent.EXTRA_TEXT)?.trim()?.ifEmpty { null }
        if ((files?.length() ?: 0) == 0 && text == null) {
            app.toast("没有可发送的内容")
            finish()
            return
        }
        Thread { app.engine.refresh() }.start()
        render()
        app.main.postDelayed({ if (!isFinishing) render() }, 2500) // 刚刷新，设备可能多出来
    }

    @Suppress("DEPRECATION")
    private fun uriExtra(name: String): Uri? =
        if (android.os.Build.VERSION.SDK_INT >= 33) intent.getParcelableExtra(name, Uri::class.java) else intent.getParcelableExtra(name)

    @Suppress("DEPRECATION")
    private fun listExtra(name: String): List<Uri> =
        (if (android.os.Build.VERSION.SDK_INT >= 33) intent.getParcelableArrayListExtra(name, Uri::class.java) else intent.getParcelableArrayListExtra(name)) ?: emptyList()

    private fun render() {
        val f = files
        val what = when {
            f != null && f.length() == 1 -> f.getJSONObject(0).optString("name")
            f != null -> "${f.length()} 个文件"
            else -> "一段文字"
        }
        val box = vertical {
            background = rounded(color(R.color.bg), 22)
            clipToOutline = true
            setPadding(dp(16), dp(20), dp(16), dp(16))
            addView(text("发送 $what", 17f, R.color.fg, true).apply { maxLines = 2; gravity = Gravity.CENTER; ellipsize = TextUtils.TruncateAt.MIDDLE }, matchWrap())
            addView(text("选一台设备", 13f, R.color.muted).apply { gravity = Gravity.CENTER; setPadding(0, dp(4), 0, dp(14)) }, matchWrap())
            val devs = app.devices()
            addView(section(footer = if (devs.isEmpty()) "还没找到设备，稍等或在 App 里手动添加" else null, divider = 68) {
                for (d in devs) addView(deviceRow(d, app.ballOf(d) != null, app.nickOf(d)) {
                    if (f != null) app.sendFiles(d.key, f) else text?.let { app.sendText(d.key, it) }
                    sent = true
                    app.toast("正在发给 ${d.alias}")
                    finish()
                })
            }, matchWrap())
            addView(button("取消", primary = false) { finish() }, matchWrap(dp(14)))
        }
        val firstTime = !shown
        shown = true
        setContentView(ScrollView(this).apply { isVerticalScrollBarEnabled = false; addView(box) }, ViewGroup.LayoutParams(dp(400), ViewGroup.LayoutParams.WRAP_CONTENT))
        if (firstTime) {
            box.alpha = 0f; box.scaleX = 1.1f; box.scaleY = 1.1f
            box.animate().alpha(1f).scaleX(1f).scaleY(1f).setInterpolator(Spring.CRITICAL).setDuration(Spring.CRITICAL.duration).start()
        }
    }

    override fun onDestroy() {
        if (!sent) files?.let { app.closeFds(it) }
        super.onDestroy()
    }
}
