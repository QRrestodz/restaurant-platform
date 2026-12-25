package dz.smilefood.table;

import android.annotation.SuppressLint;
import android.app.Activity;
import android.app.AlertDialog;
import android.content.ActivityNotFoundException;
import android.content.Context;
import android.content.DialogInterface;
import android.content.Intent;
import android.content.SharedPreferences;
import android.content.pm.PackageInfo;
import android.graphics.Color;
import android.net.Uri;
import android.os.Build;
import android.os.Bundle;
import android.text.InputType;
import android.view.Gravity;
import android.view.View;
import android.view.ViewGroup;
import android.view.WindowManager;
import android.view.inputmethod.InputMethodManager;
import android.webkit.JavascriptInterface;
import android.webkit.WebChromeClient;
import android.webkit.WebResourceRequest;
import android.webkit.WebSettings;
import android.webkit.WebView;
import android.webkit.WebViewClient;
import android.widget.EditText;
import android.widget.FrameLayout;
import android.widget.ProgressBar;
import android.widget.Toast;

/**
 * Smile Food - table (dine-in) app for restaurant tablets.
 *
 * No login: the tablet is bound to one table number and opens the table menu page
 * (table.html?table=N) directly. The table number can be set:
 *   - on first launch (dialog),
 *   - from the page itself (the "Table N" button at the top; the app remembers it),
 *   - by ADB / MDM provisioning:  adb shell am start -n <package>/.MainActivity --es table 5
 * The screen stays on and the system bars are hidden while the menu is open.
 */
public class MainActivity extends Activity {

    private static final String START_URL = "https://qrrestodz.github.io/smile-food-/table.html";
    private static final String HOME_HOST = "qrrestodz.github.io";
    private static final String HOME_PREFIX = "https://qrrestodz.github.io/smile-food-/";
    private static final String APP_NAME = "Smile Food Table";

    private static final String PREFS = "restaurant_table";
    private static final String KEY_TABLE = "bound_table";

    // Injected after every page load: links leaving the site (tel, mailto, whatsapp, ...) open in their app.
    private static final String HOOK_JS =
        "(function(){if(window.__tableAppHook)return;window.__tableAppHook=true;" +
        "document.addEventListener('click',function(ev){" +
        "var a=ev.target&&ev.target.closest?ev.target.closest('a[href]'):null;if(!a)return;" +
        "var href=a.href||a.getAttribute('href')||'';if(!href)return;" +
        "if(/^https?:\\/\\//i.test(href)){if(href.indexOf('" + HOME_PREFIX + "')===0)return;}" +
        "else if(!/^(tel|mailto|sms|whatsapp):/i.test(href))return;" +
        "ev.preventDefault();try{AndroidApp.openExternal(href);}catch(e){}" +
        "},true);})();";

    private WebView web;
    private ProgressBar bar;
    private AlertDialog tableDialog;
    private boolean uiAlive;
    private long lastBackMs;
    private boolean pageLoadedOnce;

    @SuppressLint({"SetJavaScriptEnabled", "AddJavascriptInterface"})
    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        uiAlive = true;

        getWindow().addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);

        FrameLayout root = new FrameLayout(this);

        web = new WebView(this);
        web.setBackgroundColor(Color.parseColor("#f7f1e6"));
        root.addView(web, new FrameLayout.LayoutParams(
            ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT));

        bar = new ProgressBar(this, null, android.R.attr.progressBarStyleHorizontal);
        bar.setMax(100);
        int barH = Math.max(6, Math.round(3 * getResources().getDisplayMetrics().density));
        FrameLayout.LayoutParams blp = new FrameLayout.LayoutParams(
            ViewGroup.LayoutParams.MATCH_PARENT, barH);
        blp.gravity = Gravity.TOP;
        bar.setLayoutParams(blp);
        root.addView(bar);

        setContentView(root);

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.LOLLIPOP) {
            getWindow().setStatusBarColor(Color.parseColor("#92101f"));
        }
        applyFullscreen();

        WebSettings s = web.getSettings();
        s.setJavaScriptEnabled(true);
        s.setDomStorageEnabled(true);           // cart + recent orders (localStorage)
        s.setDatabaseEnabled(true);
        s.setJavaScriptCanOpenWindowsAutomatically(false);
        s.setSupportMultipleWindows(false);
        s.setUserAgentString(s.getUserAgentString() + " SmileFoodTableApp" + appVersionName());
        s.setCacheMode(WebSettings.LOAD_DEFAULT);
        s.setLoadWithOverviewMode(true);
        s.setUseWideViewPort(true);

        web.addJavascriptInterface(new Bridge(), "AndroidApp");
        web.setWebChromeClient(new WebChromeClient() {
            @Override
            public void onProgressChanged(WebView view, int newProgress) {
                bar.setVisibility(newProgress >= 100 ? View.GONE : View.VISIBLE);
                bar.setProgress(newProgress);
            }
        });

        web.setWebViewClient(new WebViewClient() {
            @Override
            public boolean shouldOverrideUrlLoading(WebView view, WebResourceRequest request) {
                Uri u = request.getUrl();
                String host = u.getHost();
                String scheme = u.getScheme();
                if (host != null && host.equalsIgnoreCase(HOME_HOST)
                        && ("https".equalsIgnoreCase(scheme) || "http".equalsIgnoreCase(scheme))) {
                    return false;
                }
                openExternalUrl(u);
                return true;
            }

            @Override
            public void onPageFinished(WebView view, String url) {
                bar.setVisibility(View.GONE);
                pageLoadedOnce = true;
                if (url != null && url.startsWith(HOME_PREFIX)) {
                    view.evaluateJavascript(HOOK_JS, null);
                }
            }

            @Override
            public void onReceivedError(WebView view, WebResourceRequest request, android.webkit.WebResourceError error) {
                if (request.isForMainFrame()) showOfflinePage();
            }
        });

        if (savedInstanceState != null) {
            web.restoreState(savedInstanceState);
        } else if (applyIntentTable(getIntent())) {
            // bound from an intent extra (ADB / MDM provisioning)
        } else {
            String bound = getPrefs().getString(KEY_TABLE, "");
            if (validTable(bound)) loadTable(bound);
            else showTableDialog();
        }
    }

    @Override
    protected void onNewIntent(Intent intent) {
        super.onNewIntent(intent);
        setIntent(intent);
        if (applyIntentTable(intent)) {
            // reloaded by helper
        }
    }

    @Override
    public void onWindowFocusChanged(boolean hasFocus) {
        super.onWindowFocusChanged(hasFocus);
        if (hasFocus) applyFullscreen();
    }

    @Override
    protected void onResume() {
        super.onResume();
        if (web != null) web.onResume();
    }

    @Override
    protected void onPause() {
        if (web != null) web.onPause();
        super.onPause();
    }

    @Override
    protected void onSaveInstanceState(Bundle outState) {
        super.onSaveInstanceState(outState);
        if (web != null) web.saveState(outState);
    }

    @Override
    protected void onDestroy() {
        uiAlive = false;
        if (tableDialog != null) {
            try { tableDialog.dismiss(); } catch (Exception ignore) {}
            tableDialog = null;
        }
        if (web != null) {
            try {
                ViewGroup parent = (ViewGroup) web.getParent();
                if (parent != null) parent.removeView(web);
                web.destroy();
            } catch (Exception ignore) {}
            web = null;
        }
        super.onDestroy();
    }

    @Override
    public void onBackPressed() {
        if (web != null && web.canGoBack()) {
            web.goBack();
            return;
        }
        long now = System.currentTimeMillis();
        if (now - lastBackMs < 2000L) {
            super.onBackPressed();
        } else {
            lastBackMs = now;
            Toast.makeText(this, "Press back again to close", Toast.LENGTH_SHORT).show();
        }
    }

    private void applyFullscreen() {
        try {
            getWindow().getDecorView().setSystemUiVisibility(
                View.SYSTEM_UI_FLAG_IMMERSIVE_STICKY
                    | View.SYSTEM_UI_FLAG_FULLSCREEN
                    | View.SYSTEM_UI_FLAG_HIDE_NAVIGATION
                    | View.SYSTEM_UI_FLAG_LAYOUT_STABLE
                    | View.SYSTEM_UI_FLAG_LAYOUT_HIDE_NAVIGATION
                    | View.SYSTEM_UI_FLAG_LAYOUT_FULLSCREEN);
        } catch (Exception ignore) {
        }
    }

    private SharedPreferences getPrefs() {
        return getSharedPreferences(PREFS, Context.MODE_PRIVATE);
    }

    private static boolean validTable(String v) {
        return v != null && v.matches("^[0-9A-Za-z _#-]{1,12}$");
    }

    /** Binds the table from an intent extra ("table") when present. Returns true if it loaded a page. */
    private boolean applyIntentTable(Intent intent) {
        if (intent == null) return false;
        String v = intent.getStringExtra("table");
        if (v == null) return false;
        v = v.trim();
        if (!validTable(v)) {
            Toast.makeText(this, "Invalid table number", Toast.LENGTH_SHORT).show();
            return false;
        }
        getPrefs().edit().putString(KEY_TABLE, v).apply();
        loadTable(v);
        return true;
    }

    private String tableUrl(String table) {
        return START_URL + "?table=" + Uri.encode(table);
    }

    private void loadTable(String table) {
        if (web == null) return;
        web.loadUrl(tableUrl(table));
    }

    private void showTableDialog() {
        if (tableDialog != null && tableDialog.isShowing()) return;
        final EditText input = new EditText(this);
        input.setInputType(InputType.TYPE_CLASS_TEXT);
        input.setSingleLine(true);
        input.setHint("Table number (e.g. 5 or A3)");
        input.setText(getPrefs().getString(KEY_TABLE, ""));
        input.setSelection(input.getText().length());
        int pad = Math.round(20 * getResources().getDisplayMetrics().density);
        FrameLayout box = new FrameLayout(this);
        box.setPadding(pad, pad / 2, pad, 0);
        box.addView(input, new FrameLayout.LayoutParams(
            ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT));

        AlertDialog.Builder b = new AlertDialog.Builder(this)
            .setTitle(APP_NAME)
            .setMessage("Which table is this tablet for?\nEnter the table number. You can change it later with the Table button at the top of the menu.")
            .setView(box)
            .setCancelable(false)
            .setPositiveButton("Start", null)
            .setNegativeButton("Choose in app", new DialogInterface.OnClickListener() {
                @Override public void onClick(DialogInterface d, int w) {
                    if (web != null && web.getUrl() == null) web.loadUrl(START_URL);
                }
            });
        tableDialog = b.create();
        tableDialog.setOnShowListener(new DialogInterface.OnShowListener() {
            @Override public void onShow(DialogInterface d) {
                tableDialog.getButton(AlertDialog.BUTTON_POSITIVE).setOnClickListener(new View.OnClickListener() {
                    @Override public void onClick(View v) {
                        String val = String.valueOf(input.getText()).trim();
                        if (!validTable(val)) {
                            input.setError("1 to 12 letters or digits (e.g. 5 or A3)");
                            input.requestFocus();
                            return;
                        }
                        getPrefs().edit().putString(KEY_TABLE, val).apply();
                        hideKeyboard(input);
                        tableDialog.dismiss();
                        loadTable(val);
                    }
                });
                input.requestFocus();
                showKeyboard(input);
            }
        });
        tableDialog.show();
    }

    private void showKeyboard(EditText input) {
        try {
            InputMethodManager im = (InputMethodManager) getSystemService(Context.INPUT_METHOD_SERVICE);
            if (im != null) im.showSoftInput(input, InputMethodManager.SHOW_IMPLICIT);
        } catch (Exception ignore) {
        }
    }

    private void hideKeyboard(EditText input) {
        try {
            InputMethodManager im = (InputMethodManager) getSystemService(Context.INPUT_METHOD_SERVICE);
            if (im != null) im.hideSoftInputFromWindow(input.getWindowToken(), 0);
        } catch (Exception ignore) {
        }
    }

    private String appVersionName() {
        try {
            PackageInfo pi = getPackageManager().getPackageInfo(getPackageName(), 0);
            return pi.versionName == null ? "1" : pi.versionName;
        } catch (Exception e) {
            return "1";
        }
    }

    /* ---------------- bridge exposed to the page as window.AndroidApp ---------------- */

    private class Bridge {
        @JavascriptInterface
        public void openExternal(final String url) {
            if (url == null) return;
            runOnUiThread(new Runnable() {
                @Override public void run() { openExternalUrl(Uri.parse(url)); }
            });
        }

        /** Called by table.html when the table number is changed from the page. */
        @JavascriptInterface
        public void setTable(final String table) {
            final String v = table == null ? "" : table.trim();
            if (!validTable(v)) return;
            getPrefs().edit().putString(KEY_TABLE, v).apply();
        }
    }

    private void openExternalUrl(Uri uri) {
        try {
            Intent i = new Intent(Intent.ACTION_VIEW, uri);
            i.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
            startActivity(i);
        } catch (ActivityNotFoundException e) {
            Toast.makeText(this, "No app can open this link", Toast.LENGTH_SHORT).show();
        } catch (Exception e) {
            // ignore any other intent error
        }
    }

    private void showOfflinePage() {
        if (web == null) return;
        String html =
            "<!doctype html><html><head><meta charset='utf-8'>" +
            "<meta name='viewport' content='width=device-width,initial-scale=1'>" +
            "<style>html,body{margin:0;height:100%;background:#f7f1e6;color:#2a1a17;font-family:system-ui,-apple-system,'Segoe UI',sans-serif}" +
            "body{display:flex;align-items:center;justify-content:center;text-align:center}" +
            "div{padding:28px;max-width:340px}h1{font-size:21px;margin:0 0 10px;color:#92101f}" +
            "p{color:#7a6860;font-size:15px;line-height:1.55;margin:0 0 22px}" +
            "button{background:#92101f;color:#ffd23f;border:0;border-radius:12px;padding:13px 34px;font-size:16px;font-weight:600;font-family:inherit}" +
            "</style></head><body><div>" +
            "<h1>No internet connection</h1>" +
            "<p>Could not reach the Smile Food menu.<br>Check the connection and try again.</p>" +
            "<button onclick=\"location.href='" + START_URL + "'\">Try again</button>" +
            "</div></body></html>";
        web.loadDataWithBaseURL(null, html, "text/html", "utf-8", null);
    }
}
