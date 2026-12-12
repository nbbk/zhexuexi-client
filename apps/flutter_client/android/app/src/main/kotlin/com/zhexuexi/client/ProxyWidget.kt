package com.zhexuexi.client

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.BroadcastReceiver
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.ServiceConnection
import android.net.VpnService
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.util.Log
import android.widget.RemoteViews
import com.clashsing.flutter_sing_box.cs.PluginManager
import com.clashsing.flutter_sing_box.utils.ProfileManager
import com.clashsing.flutter_sing_box.utils.SettingsManager
import io.nekohasekai.sfa.aidl.IService
import io.nekohasekai.sfa.bg.BoxService
import io.nekohasekai.sfa.constant.Action
import io.nekohasekai.sfa.constant.ServiceMode
import io.nekohasekai.sfa.constant.Status

/**
 * 安卓桌面小组件状态仓（0.1.75）。
 *
 * Dart 侧把核心状态、当前节点名与“能否原生直启”同步到这里；核心
 * 服务进程在状态变化时发显式包内广播，由 [ProxyWidgetStatusReceiver]
 * 写回这里。app 进程不在时，小组件靠这份 SharedPreferences 显示，
 * 点按前再绑定核心服务查一次真实状态，避免假运行。
 */
object ProxyWidgetStore {
    const val PREFS = "home_widget"
    const val KEY_STATUS = "status_code"
    const val KEY_STATUS_TEXT = "status_text"
    const val KEY_NODE_NAME = "node_name"
    const val KEY_CAN_START = "can_start"
    const val KEY_PENDING_TOGGLE = "pending_toggle"
    const val KEY_UPDATED_AT = "updated_at"

    fun prefs(context: Context) =
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    fun status(context: Context): String =
        prefs(context).getString(KEY_STATUS, "stopped") ?: "stopped"

    fun nodeName(context: Context): String =
        prefs(context).getString(KEY_NODE_NAME, "未选择节点") ?: "未选择节点"

    fun canStart(context: Context): Boolean =
        prefs(context).getBoolean(KEY_CAN_START, false)

    fun updateFromDart(context: Context, args: Map<*, *>?) {
        val editor = prefs(context).edit()
        (args?.get("status") as? String)?.let { editor.putString(KEY_STATUS, it) }
        (args?.get("statusText") as? String)?.let {
            editor.putString(KEY_STATUS_TEXT, it)
        }
        (args?.get("nodeName") as? String)?.let {
            editor.putString(KEY_NODE_NAME, it.ifBlank { "未选择节点" })
        }
        (args?.get("canStart") as? Boolean)?.let {
            editor.putBoolean(KEY_CAN_START, it)
        }
        editor.putLong(KEY_UPDATED_AT, System.currentTimeMillis()).apply()
        ProxyWidgetRenderer.renderAll(context)
    }

    fun updateStatus(context: Context, status: String) {
        prefs(context).edit()
            .putString(KEY_STATUS, status)
            .putString(KEY_STATUS_TEXT, statusText(status))
            .putLong(KEY_UPDATED_AT, System.currentTimeMillis())
            .apply()
        ProxyWidgetRenderer.renderAll(context)
    }

    fun statusText(status: String): String = when (status) {
        "started" -> "运行中"
        "starting" -> "正在连接"
        "stopping" -> "正在断开"
        "error" -> "连接失败"
        else -> "未连接"
    }

    fun setPendingToggle(context: Context, pending: Boolean) {
        prefs(context).edit().putBoolean(KEY_PENDING_TOGGLE, pending).apply()
    }

    fun consumePendingToggle(context: Context): Boolean {
        val prefs = prefs(context)
        val pending = prefs.getBoolean(KEY_PENDING_TOGGLE, false)
        if (pending) prefs.edit().putBoolean(KEY_PENDING_TOGGLE, false).apply()
        return pending
    }
}

object ProxyWidgetRenderer {
    fun renderAll(context: Context) {
        val manager = AppWidgetManager.getInstance(context)
        val ids = manager.getAppWidgetIds(
            ComponentName(context, ProxyWidgetProvider::class.java),
        )
        for (id in ids) render(context, manager, id)
    }

    fun render(context: Context, manager: AppWidgetManager, widgetId: Int) {
        val status = ProxyWidgetStore.status(context)
        val running = status == "started"
        val views = RemoteViews(context.packageName, R.layout.widget_proxy)
        views.setImageViewResource(
            R.id.widget_logo,
            if (running) R.drawable.widget_logo_gold
            else R.drawable.widget_logo_gray,
        )
        views.setTextViewText(R.id.widget_node_name, ProxyWidgetStore.nodeName(context))
        views.setTextViewText(
            R.id.widget_status,
            ProxyWidgetStore.prefs(context).getString(
                ProxyWidgetStore.KEY_STATUS_TEXT,
                ProxyWidgetStore.statusText(status),
            ),
        )
        val toggleIntent = Intent(context, ProxyWidgetProvider::class.java)
            .setAction(ProxyWidgetProvider.ACTION_TOGGLE)
        val pendingIntent = PendingIntent.getBroadcast(
            context,
            widgetId,
            toggleIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        views.setOnClickPendingIntent(R.id.widget_root, pendingIntent)
        manager.updateAppWidget(widgetId, views)
    }
}

/**
 * 桌面小组件本体：约 4×2、可横竖缩放；墨蓝底固定，不跟随 app
 * 二十套主题。开＝金 logo，关＝灰 logo，与 0.1.74 大开关一致。
 */
class ProxyWidgetProvider : AppWidgetProvider() {
    companion object {
        const val ACTION_TOGGLE = "com.zhexuexi.client.WIDGET_TOGGLE"
        private const val TAG = "ProxyWidget"
    }

    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray,
    ) {
        for (id in appWidgetIds) {
            ProxyWidgetRenderer.render(context, appWidgetManager, id)
        }
        // 桌面刷新/重启后用真实核心状态纠正可能陈旧的显示。
        ProxyWidgetController.queryRealStatus(context) { }
    }

    override fun onReceive(context: Context, intent: Intent) {
        super.onReceive(context, intent)
        if (intent.action == ACTION_TOGGLE) {
            ProxyWidgetController.toggle(context)
        }
    }
}

/** 核心服务进程的状态广播接收器（显式包内广播，不导出）。 */
class ProxyWidgetStatusReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val status = intent.getStringExtra(EXTRA_STATUS) ?: return
        ProxyWidgetStore.updateStatus(context, status)
    }

    companion object {
        const val ACTION_STATUS = "com.zhexuexi.client.WIDGET_STATUS"
        const val EXTRA_STATUS = "status"
    }
}

object ProxyWidgetController {
    private const val TAG = "ProxyWidget"

    fun toggle(context: Context) {
        val appContext = context.applicationContext
        queryRealStatus(appContext) { realStatus ->
            when (realStatus) {
                "started" -> stop(appContext)
                "starting", "stopping" -> {
                    // 正在切换时忽略重复点按，只把真实状态刷回小组件。
                    ProxyWidgetStore.updateStatus(appContext, realStatus)
                }
                else -> startOrOpenApp(appContext)
            }
        }
    }

    private fun stop(context: Context) {
        ProxyWidgetStore.updateStatus(context, "stopping")
        try {
            PluginManager.init(context)
            BoxService.stop()
        } catch (t: Throwable) {
            Log.e(TAG, "小组件停止核心失败", t)
            context.sendBroadcast(
                Intent(Action.SERVICE_CLOSE).setPackage(context.packageName),
            )
        }
        // 停止是异步的：稍后复查真实状态，服务已死则纠正为未连接。
        Handler(Looper.getMainLooper()).postDelayed({
            queryRealStatus(context) { }
        }, 1500)
    }

    private fun startOrOpenApp(context: Context) {
        if (!ProxyWidgetStore.canStart(context)) {
            openAppForToggle(context)
            return
        }
        try {
            PluginManager.init(context)
            val config = ProfileManager.getUsingConfig()
            val profile = ProfileManager.getSelectedProfile()
            val needsVpnPermission =
                SettingsManager.serviceMode == ServiceMode.VPN &&
                    VpnService.prepare(context) != null
            if (profile == null || !config.exists() || config.length() == 0L ||
                needsVpnPermission
            ) {
                openAppForToggle(context)
                return
            }
            ProxyWidgetStore.updateStatus(context, "starting")
            // 已授权时后台直启：与插件无 Activity 分支同一条路，
            // BoxService.start() 经 startForegroundService 拉起 :remote
            // 前台服务。系统若拒绝后台启动，下面 catch 回落打开 app。
            BoxService.start()
            Handler(Looper.getMainLooper()).postDelayed({
                queryRealStatus(context) { }
            }, 2500)
        } catch (t: Throwable) {
            Log.e(TAG, "小组件直启失败，回落打开 app", t)
            ProxyWidgetStore.updateStatus(context, "stopped")
            openAppForToggle(context)
        }
    }

    fun openAppForToggle(context: Context) {
        ProxyWidgetStore.setPendingToggle(context, true)
        val intent = Intent(context, MainActivity::class.java)
            .putExtra(MainActivity.EXTRA_WIDGET_TOGGLE, true)
            .addFlags(
                Intent.FLAG_ACTIVITY_NEW_TASK or
                    Intent.FLAG_ACTIVITY_SINGLE_TOP or
                    Intent.FLAG_ACTIVITY_CLEAR_TOP,
            )
        try {
            context.startActivity(intent)
        } catch (t: Throwable) {
            Log.e(TAG, "小组件打开 app 失败", t)
        }
    }

    /**
     * 绑定核心服务查真实状态。绑定会创建服务实例（与插件 UI 进程
     * connect 同款），查完立即解绑；服务进程已死时新实例状态为
     * Stopped，正好纠正“假运行”。超时/异常时保留已存状态并回调它，
     * 不因一次查询失败误判。
     */
    fun queryRealStatus(context: Context, callback: (String) -> Unit) {
        val appContext = context.applicationContext
        val handler = Handler(Looper.getMainLooper())
        var finished = false
        lateinit var connection: ServiceConnection
        fun finish(status: String, updateStore: Boolean) {
            if (finished) return
            finished = true
            try {
                appContext.unbindService(connection)
            } catch (_: Throwable) {
            }
            if (updateStore) ProxyWidgetStore.updateStatus(appContext, status)
            callback(status)
        }
        connection = object : ServiceConnection {
            override fun onServiceConnected(name: ComponentName?, binder: IBinder?) {
                val status = try {
                    val ordinal = IService.Stub.asInterface(binder).status
                    when (Status.values().getOrNull(ordinal)) {
                        Status.Started -> "started"
                        Status.Starting -> "starting"
                        Status.Stopping -> "stopping"
                        else -> "stopped"
                    }
                } catch (t: Throwable) {
                    Log.e(TAG, "查询核心状态失败", t)
                    ProxyWidgetStore.status(appContext)
                }
                finish(status, updateStore = true)
            }

            override fun onServiceDisconnected(name: ComponentName?) {
                finish("stopped", updateStore = true)
            }
        }
        try {
            PluginManager.init(appContext)
            val intent = Intent(appContext, SettingsManager.serviceClass())
                .setAction(Action.SERVICE)
            val bound = appContext.bindService(
                intent,
                connection,
                Context.BIND_AUTO_CREATE,
            )
            if (!bound) {
                finish("stopped", updateStore = true)
                return
            }
            handler.postDelayed({
                finish(ProxyWidgetStore.status(appContext), updateStore = false)
            }, 3000)
        } catch (t: Throwable) {
            Log.e(TAG, "绑定核心服务失败", t)
            finish(ProxyWidgetStore.status(appContext), updateStore = false)
        }
    }
}
