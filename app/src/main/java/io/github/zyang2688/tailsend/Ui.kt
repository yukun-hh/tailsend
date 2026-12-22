package io.github.zyang2688.tailsend

import android.content.Context
import android.content.res.ColorStateList
import android.graphics.Typeface
import android.graphics.drawable.Drawable
import android.graphics.drawable.GradientDrawable
import android.graphics.drawable.InsetDrawable
import android.graphics.drawable.StateListDrawable
import android.text.TextUtils
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.widget.LinearLayout
import android.widget.TextView
import kotlin.math.abs

// 界面小工具：全部手写 View，不用 XML 布局和第三方库。样子照 iOS 的分组列表。

fun Context.dp(v: Int) = (v * resources.displayMetrics.density).toInt()
fun Context.dpf(v: Float) = v * resources.displayMetrics.density
fun Context.color(id: Int) = getColor(id)

val MEDIUM: Typeface = Typeface.create("sans-serif-medium", Typeface.NORMAL)
val HEAVY: Typeface = Typeface.create("sans-serif", Typeface.BOLD)

fun Context.rounded(fill: Int, radius: Int = 14, stroke: Int = 0) = GradientDrawable().apply {
    cornerRadius = dpf(radius.toFloat())
    setColor(fill)
    if (stroke != 0) setStroke(maxOf(1, dp(1) / 2), stroke)
}

/** iOS 式的按下高亮：按下变灰，松开慢慢褪掉。 */
fun Context.highlight(fill: Int, radius: Int = 0): Drawable = StateListDrawable().apply {
    addState(intArrayOf(android.R.attr.state_pressed), rounded(color(R.color.press), radius))
    addState(intArrayOf(), rounded(fill, radius))
    setExitFadeDuration(260)
}

/** 颜色加透明度。 */
fun alpha(color: Int, a: Float) = (color and 0x00FFFFFF) or ((a * 255).toInt().coerceIn(0, 255) shl 24)

fun Context.text(value: CharSequence, size: Float = 15f, colorId: Int = R.color.fg, bold: Boolean = false) = TextView(this).apply {
    text = value
    textSize = size
    setTextColor(color(colorId))
    if (bold) typeface = MEDIUM
    includeFontPadding = false
    setLineSpacing(dpf(2f), 1f)
}

fun Context.vertical(padding: Int = 0, block: LinearLayout.() -> Unit = {}) = LinearLayout(this).apply {
    orientation = LinearLayout.VERTICAL
    setPadding(dp(padding), dp(padding), dp(padding), dp(padding))
    block()
}

fun Context.horizontal(block: LinearLayout.() -> Unit = {}) = LinearLayout(this).apply {
    orientation = LinearLayout.HORIZONTAL
    gravity = Gravity.CENTER_VERTICAL
    block()
}

fun matchWrap(top: Int = 0) = LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT).apply { topMargin = top }
fun weight(w: Float = 1f, end: Int = 0) = LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, w).apply { marginEnd = end }

/**
 * 一组：小标题 + 白色圆角块（里面的行之间自动画细线）+ 脚注。
 * divider 是分隔线左边留的空（行前面有图标时要留得更多）。
 */
fun Context.section(header: String? = null, footer: String? = null, divider: Int = 16, block: LinearLayout.() -> Unit): LinearLayout = vertical {
    if (header != null) addView(text(header, 13f, R.color.muted).apply { setPadding(dp(16), 0, dp(16), dp(8)) })
    val group = LinearLayout(context).apply {
        orientation = LinearLayout.VERTICAL
        background = rounded(color(R.color.card), 14)
        clipToOutline = true
        val line = GradientDrawable().apply { setColor(color(R.color.line)); setSize(1, maxOf(1, dp(1) / 2)) }
        dividerDrawable = InsetDrawable(line, dp(divider), 0, 0, 0)
        showDividers = LinearLayout.SHOW_DIVIDER_MIDDLE
        block()
    }
    addView(group, matchWrap())
    if (footer != null) addView(text(footer, 13f, R.color.muted).apply { setPadding(dp(16), dp(8), dp(16), 0) })
}

/** 分组里的一行：左边可选图标，标题和副标题，右边的值、控件或箭头。 */
fun Context.row(
    title: CharSequence,
    sub: CharSequence? = null,
    value: CharSequence? = null,
    titleColor: Int = R.color.fg,
    leading: View? = null,
    leadingSize: Int = 30,
    trailing: View? = null,
    chevron: Boolean = false,
    onClick: (() -> Unit)? = null,
): LinearLayout = horizontal {
    minimumHeight = dp(50)
    setPadding(dp(16), dp(11), dp(14), dp(11))
    if (onClick != null) {
        background = highlight(color(R.color.card))
        setOnClickListener { onClick() }
    }
    if (leading != null) addView(leading, LinearLayout.LayoutParams(dp(leadingSize), dp(leadingSize)).apply { marginEnd = dp(12) })
    addView(vertical {
        addView(text(title, 16f, titleColor).apply { maxLines = 2; ellipsize = TextUtils.TruncateAt.END })
        if (!sub.isNullOrEmpty()) addView(text(sub, 13f, R.color.muted).apply { maxLines = 3; ellipsize = TextUtils.TruncateAt.END; setPadding(0, dp(3), 0, 0) })
    }, weight())
    if (value != null) addView(text(value, 15f, R.color.muted).apply {
        maxLines = 1; ellipsize = TextUtils.TruncateAt.MIDDLE; maxWidth = dp(240); setPadding(dp(8), 0, 0, 0)
    })
    if (trailing != null) addView(trailing, LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT).apply { marginStart = dp(8) })
    if (chevron) addView(text("›", 22f, R.color.chevron).apply { setPadding(dp(8), 0, 0, dp(2)) })
}

/** 胶囊按钮：主要的实心蓝；次要的浅灰底蓝字；destructive 是红字。按下缩一下。 */
fun Context.button(label: String, primary: Boolean = true, destructive: Boolean = false, onClick: () -> Unit) = TextView(this).apply {
    text = label
    textSize = 15f
    typeface = MEDIUM
    gravity = Gravity.CENTER
    includeFontPadding = false
    setTextColor(if (primary) 0xFFFFFFFF.toInt() else color(if (destructive) R.color.bad else R.color.accent))
    background = rounded(if (primary) color(R.color.accent) else color(R.color.fill), 12)
    setPadding(dp(16), dp(12), dp(16), dp(12))
    setOnClickListener { onClick() }
    pressEffect()
}

/** 小标签：彩色字、同色浅底。 */
fun Context.chip(label: String, colorId: Int = R.color.accent) = TextView(this).apply {
    text = label
    textSize = 11f
    typeface = MEDIUM
    includeFontPadding = false
    setTextColor(color(colorId))
    background = rounded(alpha(color(colorId), 0.14f), 6)
    setPadding(dp(7), dp(3), dp(7), dp(3))
}

/** iOS 样子的开关：绿色轨道、白色滑块，切换时滑块弹过去。 */
fun Context.toggle(on: Boolean, set: (Boolean) -> Unit): View = Toggle(this, on, set)

class Toggle(context: Context, private var on: Boolean, private val set: (Boolean) -> Unit) : View(context) {
    private var pos = if (on) 1f else 0f // 滑块位置 0..1
    private var press = 0f // 按住时滑块拉长
    private val paint = android.graphics.Paint(android.graphics.Paint.ANTI_ALIAS_FLAG)
    private val rect = android.graphics.RectF()
    private var anim: android.animation.ValueAnimator? = null
    private val offColor = context.color(R.color.fill_strong)
    private val onColor = context.color(R.color.good)

    init {
        isClickable = true
        setOnClickListener {
            on = !on
            anim?.cancel()
            anim = springValue(pos, if (on) 1f else 0f, Spring.SNAPPY) { pos = it; invalidate() }
            // 等滑块滑完再生效：有的开关一改就重建整块设置，马上调会把这个开关连同动画一起换掉，看着就是“硬切”
            val v = on
            postDelayed({ if (on == v) set(v) }, Spring.SNAPPY.duration - 80)
        }
        setOnTouchListener { _, e ->
            when (e.actionMasked) {
                android.view.MotionEvent.ACTION_DOWN -> springValue(press, 1f, Spring.SNAPPY) { press = it; invalidate() }
                android.view.MotionEvent.ACTION_UP, android.view.MotionEvent.ACTION_CANCEL -> springValue(press, 0f, Spring.SNAPPY) { press = it; invalidate() }
            }
            false
        }
    }

    override fun onMeasure(w: Int, h: Int) = setMeasuredDimension(context.dp(51), context.dp(31))

    override fun onDraw(canvas: android.graphics.Canvas) {
        val w = width.toFloat(); val h = height.toFloat(); val r = h / 2
        val t = pos.coerceIn(0f, 1f)
        paint.setShadowLayer(0f, 0f, 0f, 0)
        paint.color = android.animation.ArgbEvaluator().evaluate(t, offColor, onColor) as Int
        rect.set(0f, 0f, w, h)
        canvas.drawRoundRect(rect, r, r, paint)
        val m = context.dpf(2f)
        val kh = h - m * 2
        val kw = kh + context.dpf(7f) * press
        val x = m + (w - m * 2 - kw) * pos
        rect.set(x, m, x + kw, m + kh)
        paint.color = 0xFFFFFFFF.toInt()
        paint.setShadowLayer(context.dpf(2.5f), 0f, context.dpf(1f), 0x33000000)
        canvas.drawRoundRect(rect, kh / 2, kh / 2, paint)
    }
}

const val OFFLINE_GRAY = 0xFF8E8E93.toInt()

fun viaLabel(via: String) = when (via) {
    "lan" -> "局域网"
    "tailnet" -> "tailnet"
    "manual" -> "手动"
    else -> via
}

/** 一行设备：头像、名字、型号、走哪条路。ball 表示开了悬浮球，seed 定头像颜色。 */
fun Context.deviceRow(dev: Dev, ball: Boolean = false, nick: Nick? = null, hideOffline: Boolean = false, onClick: () -> Unit): View {
    val own = dev.alias.ifEmpty { dev.favHost }
    val name = nick?.title?.ifEmpty { null } ?: own
    val sub = listOfNotNull(dev.model.ifEmpty { null },
        when {
            dev.online -> if (ball) "悬浮球" else null
            ball && hideOffline -> "离线，在线了球会出现"
            ball -> "离线 · 悬浮球"
            else -> "离线"
        }).joinToString(" · ")
    val chips = horizontal {
        for (via in dev.vias.ifEmpty { if (dev.favorite) listOf("manual") else emptyList() }) {
            addView(chip(viaLabel(via), if (via == "tailnet") R.color.accent else R.color.good), LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT).apply { marginStart = dp(5) })
        }
    }
    return row(
        name, sub.ifEmpty { null },
        leading = DeviceAvatar(this, nick?.icon?.ifEmpty { null } ?: guessIcon(dev.type, dev.model, own), dim = !dev.online),
        leadingSize = 40, trailing = chips, chevron = true, onClick = onClick,
    )
}

/** 提示里的文字预览：空白（含换行）合成一个空格，截前 n 个字。 */
fun preview(s: String, n: Int = 30): String {
    val t = s.replace(Regex("\\s+"), " ").trim()
    return if (t.length > n) t.take(n) + "…" else t
}

fun size(bytes: Long): String = when {
    bytes < 1024 -> "$bytes B"
    bytes < 1024 * 1024 -> "%.1f KB".format(bytes / 1024.0)
    bytes < 1024L * 1024 * 1024 -> "%.1f MB".format(bytes / 1024.0 / 1024.0)
    else -> "%.2f GB".format(bytes / 1024.0 / 1024.0 / 1024.0)
}

fun ago(time: Long): String {
    val s = (System.currentTimeMillis() - time) / 1000
    return when {
        s < 60 -> "刚刚"
        s < 3600 -> "${s / 60} 分钟前"
        s < 86400 -> "${s / 3600} 小时前"
        else -> "${s / 86400} 天前"
    }
}

/** 发送进度事件 → 一句话。 */
fun sendLine(ev: org.json.JSONObject): String {
    val who = ev.optString("alias")
    val total = ev.optLong("total")
    return when (ev.optString("state")) {
        "waiting" -> "等 $who 接收…"
        "sending" -> "发给 $who：${size(ev.optLong("sent"))} / ${size(total)}"
        "done" -> if (ev.optBoolean("text")) "已发给 $who" else "已发给 $who（${size(total)}）"
        "canceled" -> "已取消"
        else -> "没发出去：${ev.optString("error")}"
    }
}
