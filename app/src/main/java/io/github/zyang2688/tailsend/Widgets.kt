package io.github.zyang2688.tailsend

import android.animation.ValueAnimator
import android.app.Activity
import android.app.Dialog
import android.content.Context
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.RectF
import android.graphics.drawable.ColorDrawable
import android.text.InputType
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.view.WindowInsets
import android.view.WindowManager
import android.view.animation.LinearInterpolator
import android.view.inputmethod.InputMethodManager
import android.widget.EditText
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.ScrollView
import org.json.JSONObject
import kotlin.math.min

/** 圆角进度条：数值变化时平滑过去；indeterminate 时来回滑一小段（等对方接收）。 */
class Bar(context: Context) : View(context) {
    private val paint = Paint(Paint.ANTI_ALIAS_FLAG)
    private val rect = RectF()
    private var shown = 0f
    private var anim: ValueAnimator? = null
    private var sweep: ValueAnimator? = null
    private var phase = 0f
    var color = context.color(R.color.accent)
        set(v) { field = v; invalidate() }

    fun set(value: Float, animate: Boolean = true) {
        stopSweep()
        val to = value.coerceIn(0f, 1f)
        if (!animate) { anim?.cancel(); shown = to; invalidate(); return }
        if (anim?.isRunning == true && (anim?.animatedValue as? Float)?.let { kotlin.math.abs(it - to) < 0.001f } == true) return
        anim?.cancel()
        anim = ValueAnimator.ofFloat(shown, to).apply {
            duration = 420
            interpolator = Spring.EASE_OUT
            addUpdateListener { shown = it.animatedValue as Float; invalidate() }
            start()
        }
    }

    fun waiting() {
        if (sweep != null) return
        anim?.cancel()
        sweep = ValueAnimator.ofFloat(0f, 1f).apply {
            duration = 1300
            repeatCount = ValueAnimator.INFINITE
            interpolator = LinearInterpolator()
            addUpdateListener { phase = it.animatedValue as Float; invalidate() }
            start()
        }
    }

    private fun stopSweep() { sweep?.cancel(); sweep = null }

    override fun onDetachedFromWindow() { super.onDetachedFromWindow(); anim?.cancel(); stopSweep() }

    override fun onDraw(canvas: Canvas) {
        val h = height.toFloat()
        val r = h / 2
        rect.set(0f, 0f, width.toFloat(), h)
        paint.color = context.color(R.color.fill_strong)
        canvas.drawRoundRect(rect, r, r, paint)
        paint.color = color
        if (sweep != null) {
            // 一小段从左到右滑过去，两头渐隐
            val seg = width * 0.3f
            val x = -seg + (width + seg) * phase
            rect.set(maxOf(0f, x), 0f, min(width.toFloat(), x + seg), h)
            if (rect.width() > 0) canvas.drawRoundRect(rect, r, r, paint)
        } else if (shown > 0f) {
            rect.set(0f, 0f, maxOf(h, width * shown), h)
            canvas.drawRoundRect(rect, r, r, paint)
        }
    }
}

/** 宽高有上限的 FrameLayout（平板上内容别撑满整屏；面板太高就滚动）。 */
class Capped(context: Context, var maxW: Int = Int.MAX_VALUE, var maxH: Int = Int.MAX_VALUE) : FrameLayout(context) {
    override fun onMeasure(widthSpec: Int, heightSpec: Int) {
        fun cap(spec: Int, max: Int): Int {
            if (max == Int.MAX_VALUE) return spec
            val size = MeasureSpec.getSize(spec)
            return when (MeasureSpec.getMode(spec)) {
                MeasureSpec.UNSPECIFIED -> MeasureSpec.makeMeasureSpec(max, MeasureSpec.AT_MOST)
                else -> MeasureSpec.makeMeasureSpec(min(size, max), MeasureSpec.getMode(spec))
            }
        }
        super.onMeasure(cap(widthSpec, maxW), cap(heightSpec, maxH))
    }
}

/** 操作表和提示框里的一个按钮。 */
class Action(val label: String, val destructive: Boolean = false, val bold: Boolean = false, val run: () -> Unit = {})

/**
 * 自己画的弹窗：底部弹出的操作表（iOS action sheet）或居中的提示框（iOS alert）。
 * 全屏透明窗口 + 自己的遮罩，进出场都用弹簧动画。
 */
private class Popup(private val act: Activity, private val sheet: Boolean) : Dialog(act, android.R.style.Theme_Translucent_NoTitleBar) {
    private val scrim = View(act).apply { setBackgroundColor(0x66000000); alpha = 0f }
    private val root = FrameLayout(act)
    lateinit var content: View
    var tapOut = true
    private var leaving = false

    init {
        window?.apply {
            setBackgroundDrawable(ColorDrawable(Color.TRANSPARENT))
            setWindowAnimations(0)
            clearFlags(WindowManager.LayoutParams.FLAG_DIM_BEHIND)
            addFlags(WindowManager.LayoutParams.FLAG_LAYOUT_NO_LIMITS or WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN)
            setDecorFitsSystemWindows(false)
            statusBarColor = Color.TRANSPARENT
            navigationBarColor = Color.TRANSPARENT
            attributes = attributes.apply { layoutInDisplayCutoutMode = WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_ALWAYS }
            setSoftInputMode(WindowManager.LayoutParams.SOFT_INPUT_ADJUST_NOTHING)
        }
        root.addView(scrim, FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT))
        scrim.setOnClickListener { if (tapOut) leave() }
        // 自己处理系统栏和键盘让出来的空间
        root.setOnApplyWindowInsetsListener { v, insets ->
            val bars = insets.getInsets(WindowInsets.Type.systemBars())
            val ime = insets.getInsets(WindowInsets.Type.ime())
            v.setPadding(bars.left, bars.top, bars.right, maxOf(bars.bottom, ime.bottom))
            insets
        }
        setContentView(root, ViewGroup.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT))
        window?.setLayout(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT)
    }

    fun open(view: View) {
        content = view
        val w = if (sheet) min(act.resources.displayMetrics.widthPixels - act.dp(16), act.dp(440)) else act.dp(300)
        root.addView(view, FrameLayout.LayoutParams(w, ViewGroup.LayoutParams.WRAP_CONTENT, if (sheet) Gravity.BOTTOM or Gravity.CENTER_HORIZONTAL else Gravity.CENTER).apply {
            bottomMargin = if (sheet) act.dp(10) else 0
        })
        show()
        scrim.animate().alpha(1f).setDuration(260).setInterpolator(Spring.EASE_OUT).start()
        if (sheet) {
            view.translationY = act.resources.displayMetrics.heightPixels / 2f
            view.post {
                view.translationY = view.height + act.dpf(40f)
                view.animate().translationY(0f).setInterpolator(Spring.SMOOTH).setDuration(Spring.SMOOTH.duration).start()
            }
        } else {
            view.alpha = 0f; view.scaleX = 1.12f; view.scaleY = 1.12f
            view.animate().alpha(1f).scaleX(1f).scaleY(1f).setInterpolator(Spring.CRITICAL).setDuration(Spring.CRITICAL.duration).start()
        }
    }

    /** 带动画退场，然后再真的关掉。 */
    fun leave(then: (() -> Unit)? = null) {
        if (leaving) return
        leaving = true
        currentFocus?.let { act.getSystemService(InputMethodManager::class.java).hideSoftInputFromWindow(it.windowToken, 0) }
        scrim.animate().alpha(0f).setDuration(200).start()
        val a = if (sheet) content.animate().translationY(content.height + act.dpf(40f)).setDuration(220).setInterpolator(Spring.EASE_IN)
        else content.animate().alpha(0f).scaleX(0.96f).scaleY(0.96f).setDuration(160).setInterpolator(Spring.EASE_IN)
        a.withEndAction { runCatching { super.dismiss() } }.start()
        then?.invoke()
    }

    override fun dismiss() = leave()

    @Deprecated("跟着 Dialog")
    override fun onBackPressed() = leave()
}

/** iOS 样式的操作表：标题、说明、一组按钮，下面单独一个“取消”。 */
fun Activity.actionSheet(title: String?, message: String? = null, actions: List<Action>, cancel: String = "取消") {
    if (isFinishing) return
    val popup = Popup(this, true)
    val box = vertical {
        val group = vertical {
            background = rounded(color(R.color.sheet), 14)
            clipToOutline = true
            if (title != null || message != null) addView(vertical {
                setPadding(dp(16), dp(14), dp(16), dp(14))
                gravity = Gravity.CENTER_HORIZONTAL
                if (title != null) addView(text(title, 13f, R.color.muted, true).apply { gravity = Gravity.CENTER })
                if (message != null) addView(text(message, 13f, R.color.muted).apply { gravity = Gravity.CENTER; setPadding(0, dp(4), 0, 0) })
            }, matchWrap())
            val scroll = ScrollView(context).apply { isVerticalScrollBarEnabled = false; overScrollMode = View.OVER_SCROLL_NEVER }
            val list = vertical()
            for ((i, a) in actions.withIndex()) {
                if (i > 0 || title != null || message != null) list.addView(hairline())
                list.addView(sheetRow(a.label, if (a.destructive) R.color.bad else R.color.accent, a.bold) { popup.leave(a.run) }, matchWrap())
            }
            scroll.addView(list)
            addView(Capped(context, maxH = (resources.displayMetrics.heightPixels * 0.6f).toInt()).apply { addView(scroll) }, matchWrap())
        }
        addView(group, matchWrap())
        addView(sheetRow(cancel, R.color.accent, true) { popup.leave() }.apply { background = highlight(color(R.color.card), 14) }, matchWrap(dp(8)))
    }
    popup.open(box)
}

/**
 * iOS 样式的提示框。input 不为空时带一个输入框，按钮回调里用 input.text 取值。
 * 两个按钮横排，多于两个竖排。
 */
fun Activity.alert(title: String, message: String? = null, input: View? = null, actions: List<Action>) {
    if (isFinishing) return
    val popup = Popup(this, false).apply { tapOut = false }
    val box = vertical {
        background = rounded(color(R.color.sheet), 16)
        clipToOutline = true
        addView(vertical {
            setPadding(dp(18), dp(20), dp(18), dp(18))
            gravity = Gravity.CENTER_HORIZONTAL
            addView(text(title, 17f, R.color.fg, true).apply { gravity = Gravity.CENTER })
            if (message != null) addView(Capped(context, maxH = dp(260)).apply {
                addView(ScrollView(context).apply { addView(text(message, 13f, R.color.fg).apply { gravity = Gravity.CENTER }) })
            }, matchWrap(dp(6)))
            if (input != null) {
                if (input is EditText) styleField(input)
                addView(input, matchWrap(dp(14)))
            }
        }, matchWrap())
        addView(hairline(0))
        val horizontalRow = actions.size == 2
        val row = if (horizontalRow) horizontal() else vertical()
        for ((i, a) in actions.withIndex()) {
            if (i > 0) row.addView(if (horizontalRow) View(context).apply { setBackgroundColor(color(R.color.line)) } else hairline(0),
                if (horizontalRow) LinearLayout.LayoutParams(maxOf(1, dp(1) / 2), ViewGroup.LayoutParams.MATCH_PARENT) else matchWrap())
            val b = sheetRow(a.label, if (a.destructive) R.color.bad else R.color.accent, a.bold, 17f, 46) { popup.leave(a.run) }
            row.addView(b, if (horizontalRow) weight() else matchWrap())
        }
        addView(row, matchWrap())
    }
    popup.open(box)
    val first = input as? EditText ?: (input as? ViewGroup)?.let { g -> (0 until g.childCount).map { g.getChildAt(it) }.firstOrNull { it is EditText } as? EditText }
    if (first != null) first.postDelayed({
        first.requestFocus()
        first.setSelection(first.text.length)
        getSystemService(InputMethodManager::class.java).showSoftInput(first, 0)
    }, 120)
}

/** 快捷的输入框提示。 */
fun Activity.prompt(title: String, hint: String, value: String, password: Boolean = false, multiline: Boolean = false, done: (String) -> Unit) {
    val input = EditText(this).apply {
        setText(value)
        this.hint = hint
        if (password) inputType = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_PASSWORD
        if (multiline) { inputType = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_FLAG_MULTI_LINE; minLines = 3; gravity = Gravity.TOP }
    }
    alert(title, null, input, listOf(Action("取消"), Action("好", bold = true) { done(input.text.toString().trim()) }))
}

/** 提示框里的输入框样子。 */
fun Context.styleField(e: EditText) = e.apply {
    textSize = 15f
    background = rounded(color(R.color.card), 8, color(R.color.line))
    setPadding(dp(10), dp(9), dp(10), dp(9))
    setTextColor(color(R.color.fg))
    setHintTextColor(color(R.color.muted))
}

private fun Context.hairline(start: Int = 0) = View(this).apply {
    setBackgroundColor(color(R.color.line))
    layoutParams = LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, maxOf(1, dp(1) / 2)).apply { marginStart = dp(start) }
}

private fun Context.sheetRow(label: String, colorId: Int, bold: Boolean, size: Float = 18f, height: Int = 54, onClick: () -> Unit) = text(label, size, colorId).apply {
    gravity = Gravity.CENTER
    if (bold) typeface = HEAVY
    minHeight = dp(height)
    setPadding(dp(12), dp(8), dp(12), dp(8))
    background = highlight(Color.TRANSPARENT)
    setOnClickListener { onClick() }
}

/** 一条传输：progress < 0 表示在等对方接收（进度条来回滑）。 */
class Transfer(val id: String, val title: String, val sub: String, val progress: Float, val colorId: Int, val cancel: (() -> Unit)?)

/** 收和发的进度列表：同一条只更新文字和进度（平滑走），新来的淡入、结束的收起。 */
class Transfers(context: Context, private val inset: Int = 0) : LinearLayout(context) {
    private class Row(val view: View, val title: android.widget.TextView, val sub: android.widget.TextView, val bar: Bar, val cancel: View)
    private val rows = LinkedHashMap<String, Row>()

    init {
        orientation = VERTICAL
        layoutTransition = springTransition()
    }

    fun update(items: List<Transfer>) {
        val ids = items.map { it.id }.toSet()
        rows.keys.filter { it !in ids }.forEach { removeView(rows.remove(it)!!.view) }
        for (t in items) {
            val r = rows.getOrPut(t.id) { build().also { addView(it.view, matchWrap()) } }
            r.title.text = t.title
            r.sub.text = t.sub
            r.title.setTextColor(context.color(t.colorId))
            r.bar.color = context.color(if (t.colorId == R.color.fg) R.color.accent else t.colorId)
            if (t.progress < 0) r.bar.waiting() else r.bar.set(t.progress)
            r.cancel.visibility = if (t.cancel != null) View.VISIBLE else View.INVISIBLE
            r.cancel.setOnClickListener { t.cancel?.invoke() }
        }
    }

    private fun build(): Row {
        val c = context
        val title = c.text("", 15f, R.color.fg, true).apply { maxLines = 1; ellipsize = android.text.TextUtils.TruncateAt.END }
        val sub = c.text("", 12f, R.color.muted).apply { maxLines = 1; ellipsize = android.text.TextUtils.TruncateAt.MIDDLE }
        val bar = Bar(c)
        val cancel = closeButton(c)
        val view = c.horizontal {
            setPadding(c.dp(inset), c.dp(10), c.dp(inset), c.dp(10))
            addView(c.vertical {
                addView(title)
                addView(bar, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, c.dp(5)).apply { topMargin = c.dp(8); bottomMargin = c.dp(6) })
                addView(sub)
            }, weight())
            addView(cancel, LinearLayout.LayoutParams(c.dp(36), c.dp(36)).apply { marginStart = c.dp(8) })
        }
        return Row(view, title, sub, bar, cancel)
    }
}

/** 灰色圆底的小 ×（取消、关闭）。 */
fun closeButton(c: Context, size: Int = 26): View = FrameLayout(c).apply {
    addView(android.widget.ImageView(c).apply {
        setImageResource(R.drawable.ic_x)
        setColorFilter(c.color(R.color.muted))
        setPadding(c.dp(5), c.dp(5), c.dp(5), c.dp(5))
        background = android.graphics.drawable.GradientDrawable().apply { shape = android.graphics.drawable.GradientDrawable.OVAL; setColor(c.color(R.color.fill_strong)) }
    }, FrameLayout.LayoutParams(c.dp(size), c.dp(size), Gravity.CENTER))
    pressEffect(0.85f)
}

/** 增删和尺寸变化都用弹簧过渡的 LayoutTransition。 */
fun springTransition() = android.animation.LayoutTransition().apply {
    enableTransitionType(android.animation.LayoutTransition.CHANGING)
    setDuration(Spring.SMOOTH.duration)
    setInterpolator(android.animation.LayoutTransition.CHANGING, Spring.SMOOTH)
    setInterpolator(android.animation.LayoutTransition.CHANGE_APPEARING, Spring.SMOOTH)
    setInterpolator(android.animation.LayoutTransition.CHANGE_DISAPPEARING, Spring.SMOOTH)
    setDuration(android.animation.LayoutTransition.APPEARING, 260)
    setDuration(android.animation.LayoutTransition.DISAPPEARING, 180)
    setStartDelay(android.animation.LayoutTransition.APPEARING, 80)
    setStartDelay(android.animation.LayoutTransition.CHANGE_DISAPPEARING, 60)
}

/** 当前的收发进度 → Transfer 列表。recv/send 用来筛选（设备面板只看这台的）。 */
fun TailApp.transfers(recv: (JSONObject) -> Boolean = { true }, send: (JSONObject) -> Boolean = { true }): List<Transfer> {
    val out = mutableListOf<Transfer>()
    receiving?.takeIf(recv)?.let { ev ->
        val name = ev.optString("name").ifEmpty { ev.optString("from") }
        val total = ev.optLong("total")
        out += Transfer("recv", "正在接收 $name", "${size(ev.optLong("got"))} / ${size(total)}",
            if (total > 0) ev.optLong("got").toFloat() / total else 0f, R.color.fg) { Thread { engine.cancelReceive() }.start() }
    }
    for (ev in sends.values.filter(send)) {
        val id = ev.optString("id")
        val who = ev.optString("alias")
        val total = ev.optLong("total")
        val cancel = { Thread { engine.cancelSend(id) }.start(); Unit }
        out += when (ev.optString("state")) {
            "waiting" -> Transfer(id, "等 $who 接收", if (ev.optBoolean("text")) "文字" else size(total), -1f, R.color.fg, cancel)
            "sending" -> Transfer(id, "发给 $who", "${size(ev.optLong("sent"))} / ${size(total)}", if (total > 0) ev.optLong("sent").toFloat() / total else 0f, R.color.fg, cancel)
            "done" -> Transfer(id, "已发给 $who", if (ev.optBoolean("text")) "文字" else size(total), 1f, R.color.good, null)
            "canceled" -> Transfer(id, "已取消", who, 0f, R.color.muted, null)
            else -> Transfer(id, "没发给 $who", ev.optString("error"), 0f, R.color.bad, null)
        }
    }
    return out
}
