package io.github.zyang2688.tailsend

import android.widget.LinearLayout
import org.json.JSONObject

/**
 * 本机编的版本可以多挂一些自己用的功能：代码放在仓库根目录的 local/（不进仓库），有这个目录 Gradle 就把它编进来，
 * 里面的 io.github.zyang2688.tailsend.LocalExtra 实现这个接口。公开仓库编出来的版本没有它，什么都不多。
 */
interface Extra {
    /** App 启动时（Application.onCreate 里）。 */
    fun start(app: TailApp) {}
    /** 主界面回到前台。 */
    fun resume(a: MainActivity) {}
    /** 主界面离开前台。 */
    fun pause(a: MainActivity) {}
    /** 主界面收到事件（主线程，界面随后会刷新）。 */
    fun event(a: MainActivity, ev: JSONObject) {}
    /** 设置里多加的行；sig 变了设置块才重建。 */
    fun settingsSig(): String = ""
    fun settings(a: MainActivity, into: LinearLayout) {}
    /** startActivityForResult 的结果，是自己的就返回 true。 */
    fun result(a: MainActivity, requestCode: Int, resultCode: Int): Boolean = false

    companion object {
        fun load(): Extra? = try {
            Class.forName("io.github.zyang2688.tailsend.LocalExtra").getDeclaredConstructor().newInstance() as Extra
        } catch (e: ClassNotFoundException) { null }
    }
}
