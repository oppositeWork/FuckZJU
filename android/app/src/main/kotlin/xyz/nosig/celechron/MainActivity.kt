package xyz.nosig.celechron

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.PowerManager
import android.provider.Settings
import androidx.core.content.ContextCompat
import androidx.glance.appwidget.updateAll
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch

class MainActivity: FlutterActivity() {
    companion object {
        private const val REQ_ZHS_WEB_LOGIN = 41021
    }

    private var pendingZhsWebLogin: MethodChannel.Result? = null
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        window.statusBarColor = 0
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "top.celechron.celechron/ecardWidget").setMethodCallHandler {
                call, result ->
            CoroutineScope(Dispatchers.Main).launch {
                ECardWidget().updateAll(this@MainActivity)
            }
        }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "cn.fuckzju.app/native").setMethodCallHandler { call, result ->
            when (call.method) {
                "startForeground" -> {
                    val title = call.argument<String>("title") ?: "FuckZJU 任务运行中"
                    val text = call.argument<String>("text") ?: ""
                    val intent = Intent(this, KeepAliveService::class.java).apply {
                        action = KeepAliveService.ACTION_START
                        putExtra(KeepAliveService.EXTRA_TITLE, title)
                        putExtra(KeepAliveService.EXTRA_TEXT, text)
                    }
                    ContextCompat.startForegroundService(this, intent)
                    result.success(true)
                }
                "updateForeground" -> {
                    val title = call.argument<String>("title") ?: "FuckZJU 任务运行中"
                    val text = call.argument<String>("text") ?: ""
                    val intent = Intent(this, KeepAliveService::class.java).apply {
                        action = KeepAliveService.ACTION_UPDATE
                        putExtra(KeepAliveService.EXTRA_TITLE, title)
                        putExtra(KeepAliveService.EXTRA_TEXT, text)
                    }
                    try {
                        startService(intent)
                    } catch (_: Exception) {
                    }
                    result.success(true)
                }
                "stopForeground" -> {
                    stopService(Intent(this, KeepAliveService::class.java))
                    result.success(true)
                }
                "requestIgnoreBatteryOptimization" -> {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                        val pm = getSystemService(Context.POWER_SERVICE) as PowerManager
                        if (!pm.isIgnoringBatteryOptimizations(packageName)) {
                            try {
                                val intent = Intent(
                                    Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS,
                                    Uri.parse("package:$packageName")
                                )
                                startActivity(intent)
                            } catch (_: Exception) {
                                try {
                                    startActivity(Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS))
                                } catch (_: Exception) {
                                }
                            }
                        }
                    }
                    result.success(true)
                }
                "isIgnoringBatteryOptimization" -> {
                    val ok = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                        val pm = getSystemService(Context.POWER_SERVICE) as PowerManager
                        pm.isIgnoringBatteryOptimizations(packageName)
                    } else {
                        true
                    }
                    result.success(ok)
                }
                "zhsWebLogin" -> {
                    if (pendingZhsWebLogin != null) {
                        result.error("BUSY", "网页登录窗口已打开", null)
                    } else {
                        pendingZhsWebLogin = result
                        val intent = Intent(this, ZhsWebLoginActivity::class.java).apply {
                            putExtra(
                                ZhsWebLoginActivity.EXTRA_USERNAME,
                                call.argument<String>("username") ?: ""
                            )
                            putExtra(
                                ZhsWebLoginActivity.EXTRA_PASSWORD,
                                call.argument<String>("password") ?: ""
                            )
                        }
                        try {
                            @Suppress("DEPRECATION")
                            startActivityForResult(intent, REQ_ZHS_WEB_LOGIN)
                        } catch (e: Exception) {
                            pendingZhsWebLogin = null
                            result.error("LAUNCH_FAILED", e.message ?: "无法打开网页登录", null)
                        }
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != REQ_ZHS_WEB_LOGIN) return
        val pending = pendingZhsWebLogin ?: return
        pendingZhsWebLogin = null
        if (resultCode == Activity.RESULT_OK && data != null) {
            @Suppress("UNCHECKED_CAST")
            val cookies = data.getSerializableExtra(ZhsWebLoginActivity.EXTRA_COOKIES)
                as? HashMap<String, String>
            pending.success(cookies ?: HashMap<String, String>())
        } else {
            pending.success(null)
        }
    }
}
