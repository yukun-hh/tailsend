package io.github.zyang2688.tailsend

import android.animation.TimeInterpolator
import android.animation.ValueAnimator
import android.annotation.SuppressLint
import android.view.MotionEvent
import android.view.View
import android.view.animation.PathInterpolator
import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.exp
import kotlin.math.ln
import kotlin.math.sin
import kotlin.math.sqrt

// 动效：照 iOS 的阻尼弹簧（damping 阻尼比、response 周期秒）算插值，不用第三方库。

class Spring(private val damping: Float = 0.82f, private val response: Float = 0.38f) : TimeInterpolator {
    private val omega = 2 * PI / response
    /** 衰减到千分之一的时间，就是动画时长。 */
    val duration: Long = (ln(1000.0) / (damping.coerceAtMost(1f) * omega) * 1000).toLong().coerceIn(160, 1400)

    override fun getInterpolation(input: Float): Float {
        val t = input * duration / 1000.0
        val v = if (damping < 1f) {
            val wd = omega * sqrt(1.0 - damping * damping)
            1 - exp(-damping * omega * t) * (cos(wd * t) + damping * omega / wd * sin(wd * t))
        } else 1 - exp(-omega * t) * (1 + omega * t)
        return if (input >= 1f) 1f else v.toFloat()
    }

    companion object {
        /** 常用的几种手感。 */
        val SMOOTH = Spring(0.86f, 0.36f) // 面板展开、位置移动
        val BOUNCY = Spring(0.58f, 0.42f) // 球出现、角标弹出
        val SNAPPY = Spring(0.72f, 0.30f) // 按下回弹
        val CRITICAL = Spring(1f, 0.30f)  // 高度变化，不回弹
        val EASE_OUT = PathInterpolator(0.2f, 0f, 0f, 1f)
        val EASE_IN = PathInterpolator(0.4f, 0f, 1f, 1f)
    }
}

/** 从 from 弹到 to，每帧回调当前值。 */
fun springValue(from: Float, to: Float, spring: Spring = Spring.SMOOTH, update: (Float) -> Unit): ValueAnimator =
    ValueAnimator.ofFloat(from, to).apply {
        interpolator = spring
        duration = spring.duration
        addUpdateListener { update(it.animatedValue as Float) }
        start()
    }

fun View.springScale(to: Float, spring: Spring = Spring.SNAPPY) {
    animate().scaleX(to).scaleY(to).setInterpolator(spring).setDuration(spring.duration).start()
}

/** 按下缩一点、松开弹回来（不吃掉触摸事件，点击和长按照常）。 */
@SuppressLint("ClickableViewAccessibility")
fun View.pressEffect(scale: Float = 0.96f, dim: Float = 0.82f) {
    setOnTouchListener { v, e ->
        when (e.actionMasked) {
            MotionEvent.ACTION_DOWN -> v.animate().scaleX(scale).scaleY(scale).alpha(dim).setDuration(90).setInterpolator(Spring.EASE_OUT).start()
            MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                v.animate().scaleX(1f).scaleY(1f).alpha(1f).setInterpolator(Spring.SNAPPY).setDuration(Spring.SNAPPY.duration).start()
            }
        }
        false
    }
}

/** 进场：淡入加一点上移，delay 用来错开一组。 */
fun View.enter(delay: Long = 0, dy: Float = 14f) {
    alpha = 0f
    translationY = dy * resources.displayMetrics.density
    animate().alpha(1f).translationY(0f).setStartDelay(delay).setDuration(Spring.SMOOTH.duration).setInterpolator(Spring.SMOOTH).start()
}
