package xyz.nosig.celechron

import android.annotation.SuppressLint
import android.app.Activity
import android.content.Intent
import android.content.pm.ApplicationInfo
import android.graphics.Bitmap
import android.graphics.Color
import android.net.Uri
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.util.Log
import android.view.Gravity
import android.view.ViewGroup
import android.webkit.CookieManager
import android.webkit.WebResourceRequest
import android.webkit.WebSettings
import android.webkit.WebView
import android.webkit.WebViewClient
import android.widget.Button
import android.widget.LinearLayout
import android.widget.TextView
import androidx.core.view.ViewCompat
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.WindowInsetsControllerCompat
import org.json.JSONObject

class ZhsWebLoginActivity : Activity() {
    companion object {
        const val EXTRA_USERNAME = "username"
        const val EXTRA_PASSWORD = "password"
        const val EXTRA_COOKIES = "cookies"
        private const val TAG = "ZhsWebLogin"
        private const val LOGIN_URL =
            "https://passport.zhihuishu.com/login?service=https://onlineservice-api.zhihuishu.com/login/gologin"
        private val COOKIE_DOMAINS = listOf(
            "https://login.zhihuishu.com",
            "https://passport.zhihuishu.com",
            "https://onlineservice-api.zhihuishu.com",
            "https://studyservice-api.zhihuishu.com",
            "https://www.zhihuishu.com",
            "https://studyh5.zhihuishu.com",
            "https://onlineweb.zhihuishu.com",
            "https://hikeservice.zhihuishu.com",
            "https://studyresources.zhihuishu.com",
            "https://hike.zhihuishu.com",
            "https://hike-teaching.zhihuishu.com",
        )
        private val AUTO_FINISH_HOSTS = setOf(
            "onlineservice-api.zhihuishu.com",
            "onlineweb.zhihuishu.com",
            "www.zhihuishu.com",
            "studyh5.zhihuishu.com",
            "studyservice-api.zhihuishu.com",
        )
    }

    private lateinit var webView: WebView
    private var username: String = ""
    private var password: String = ""
    private var injected = false
    private var injectTries = 0
    private var finished = false
    private var autoFinishScheduled = false
    private val mainHandler = Handler(Looper.getMainLooper())

    @SuppressLint("SetJavaScriptEnabled")
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        WindowCompat.setDecorFitsSystemWindows(window, false)
        WindowInsetsControllerCompat(window, window.decorView).apply {
            isAppearanceLightStatusBars = true
            isAppearanceLightNavigationBars = true
        }
        username = intent.getStringExtra(EXTRA_USERNAME)?.trim() ?: ""
        password = intent.getStringExtra(EXTRA_PASSWORD) ?: ""

        val root = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setBackgroundColor(Color.WHITE)
        }
        val bar = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setPadding(32, 16, 24, 16)
            setBackgroundColor(Color.parseColor("#F2F2F7"))
        }
        val title = TextView(this).apply {
            text = "智慧树网页登录"
            textSize = 16f
            setTextColor(Color.parseColor("#1C1C1E"))
        }
        bar.addView(title, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
        val doneBtn = Button(this).apply {
            text = "完成登录"
            setOnClickListener { finishWithCookies() }
        }
        bar.addView(doneBtn)
        root.addView(
            bar,
            LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.WRAP_CONTENT
            )
        )

        webView = WebView(this)
        if (applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE != 0) {
            WebView.setWebContentsDebuggingEnabled(true)
        }
        val settings = webView.settings
        settings.javaScriptEnabled = true
        settings.domStorageEnabled = true
        settings.setSupportZoom(true)
        settings.builtInZoomControls = true
        settings.displayZoomControls = false
        settings.useWideViewPort = true
        settings.loadWithOverviewMode = true
        try {
            settings.mixedContentMode = WebSettings.MIXED_CONTENT_COMPATIBILITY_MODE
        } catch (_: Throwable) {
        }
        CookieManager.getInstance().apply {
            setAcceptCookie(true)
            setAcceptThirdPartyCookies(webView, true)
        }
        webView.webViewClient = object : WebViewClient() {
            override fun onPageStarted(view: WebView?, url: String?, favicon: Bitmap?) {
                super.onPageStarted(view, url, favicon)
                if (url != null) handleMainFrameUrl(url)
            }

            override fun onPageFinished(view: WebView?, url: String?) {
                super.onPageFinished(view, url)
                if (url != null && isPassport(url)) injectCredentials()
            }

            override fun shouldOverrideUrlLoading(
                view: WebView?,
                request: WebResourceRequest?
            ): Boolean {
                val url = request?.url?.toString() ?: return false
                return handleMainFrameUrl(url)
            }

            @Deprecated("Deprecated in Java")
            override fun shouldOverrideUrlLoading(view: WebView?, url: String?): Boolean {
                if (url == null) return false
                return handleMainFrameUrl(url)
            }
        }
        root.addView(
            webView,
            LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, 0, 1f)
        )
        setContentView(root)
        ViewCompat.setOnApplyWindowInsetsListener(root) { v, insets ->
            val bars = insets.getInsets(WindowInsetsCompat.Type.systemBars())
            v.setPadding(0, bars.top, 0, bars.bottom)
            insets
        }
        webView.loadUrl(LOGIN_URL)
    }

    private fun isPassport(url: String): Boolean {
        val host = Uri.parse(url).host?.lowercase() ?: return false
        return host == "passport.zhihuishu.com" || host == "login.zhihuishu.com"
    }

    private fun handleMainFrameUrl(url: String): Boolean {
        if (finished) return true
        val host = Uri.parse(url).host?.lowercase() ?: return false
        if (!host.endsWith("zhihuishu.com")) return false
        if (host == "passport.zhihuishu.com" || host == "login.zhihuishu.com") return false
        if (host == "appcomm-user.zhihuishu.com") return false
        if (url.contains("/login/gologin") || AUTO_FINISH_HOSTS.contains(host)) {
            if (!autoFinishScheduled) {
                autoFinishScheduled = true
                mainHandler.postDelayed({ finishWithCookies() }, 800)
            }
        }
        return false
    }

    private fun injectCredentials() {
        if (injected || username.isEmpty() || password.isEmpty()) return
        if (!Regex("^1\\d{10}$").matches(username)) return
        if (injectTries >= 10) return
        injectTries++
        val js = """
            (function () {
              try {
                function setVal(el, v) {
                  if (!el || el.value) return false;
                  var desc = Object.getOwnPropertyDescriptor(Object.getPrototypeOf(el), 'value');
                  if (desc && desc.set) desc.set.call(el, v); else el.value = v;
                  el.dispatchEvent(new Event('input', {bubbles: true}));
                  el.dispatchEvent(new Event('change', {bubbles: true}));
                  return true;
                }
                var u = document.querySelector('input[name="username"]') || document.getElementById('lUsername');
                var p = document.querySelector('input[name="password"]') || document.getElementById('lPassword');
                var changed = false;
                changed = setVal(u, ${JSONObject.quote(username)}) || changed;
                changed = setVal(p, ${JSONObject.quote(password)}) || changed;
                var cb = document.querySelector('.privacy-checkbox input[type="checkbox"]');
                if (cb && !cb.checked) { cb.click(); }
                return changed || !!(u && p);
              } catch (e) {
                return false;
              }
            })();
        """.trimIndent()
        webView.evaluateJavascript(js) { result ->
            if (result == "true") {
                injected = true
                Log.i(TAG, "credentials filled")
            } else if (!injected && injectTries < 10) {
                mainHandler.postDelayed({
                    if (!injected && !finished) injectCredentials()
                }, 1200)
            }
        }
    }

    private fun collectCookies(): HashMap<String, String> {
        val manager = CookieManager.getInstance()
        val result = HashMap<String, String>()
        for (domain in COOKIE_DOMAINS) {
            val raw = manager.getCookie(domain) ?: continue
            for (part in raw.split(';')) {
                val item = part.trim()
                val idx = item.indexOf('=')
                if (idx <= 0) continue
                val name = item.substring(0, idx).trim()
                val value = item.substring(idx + 1).trim()
                if (name.isNotEmpty() && !result.containsKey(name)) {
                    result[name] = value
                }
            }
        }
        return result
    }

    private fun finishWithCookies() {
        if (finished) return
        finished = true
        val cookies = collectCookies()
        CookieManager.getInstance().flush()
        Log.i(TAG, "collected ${cookies.size} cookies: ${cookies.keys}")
        val data = Intent().putExtra(EXTRA_COOKIES, cookies)
        setResult(Activity.RESULT_OK, data)
        finish()
    }

    @Deprecated("Deprecated in Java")
    override fun onBackPressed() {
        if (::webView.isInitialized && webView.canGoBack()) {
            webView.goBack()
        } else {
            finished = true
            setResult(Activity.RESULT_CANCELED)
            finish()
        }
    }

    override fun onDestroy() {
        mainHandler.removeCallbacksAndMessages(null)
        if (::webView.isInitialized) {
            webView.destroy()
        }
        super.onDestroy()
    }
}
