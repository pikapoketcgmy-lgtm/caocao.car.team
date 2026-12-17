package io.github.pikapoketcgmy.caocaodriver;

import android.Manifest;
import android.app.Activity;
import android.content.ActivityNotFoundException;
import android.content.Intent;
import android.content.pm.ApplicationInfo;
import android.content.pm.PackageManager;
import android.net.Uri;
import android.net.http.SslError;
import android.os.Build;
import android.os.Bundle;
import android.os.SystemClock;
import android.text.TextUtils;
import android.util.Log;
import android.view.ViewGroup;
import android.view.WindowManager;
import android.content.ContentValues;
import android.provider.MediaStore;
import android.webkit.GeolocationPermissions;
import android.webkit.ValueCallback;
import android.webkit.JavascriptInterface;
import android.webkit.RenderProcessGoneDetail;
import android.webkit.SslErrorHandler;
import android.webkit.WebChromeClient;
import android.webkit.WebResourceError;
import android.webkit.WebResourceRequest;
import android.webkit.WebSettings;
import android.webkit.WebView;
import android.webkit.WebViewClient;
import android.widget.FrameLayout;

import org.json.JSONObject;

/**
 * The whole screen is one web view showing the Caocao Car Team website: the same link everyone uses.
 *
 * The page can ask this app for the one thing a web page cannot do by itself: keep sharing the
 * driver's position during a ride while the phone is locked or another app is in front.
 * That work is done by {@link ShareService}.
 */
public class MainActivity extends Activity {
    static final String TAG = "Caocao";
    static final String SITE = SiteRules.START;

    private static final int ASK_LOCATION = 1;
    private static final int ASK_NOTIFY = 2;
    private static final int ASK_MIC = 3;
    private android.webkit.PermissionRequest micRequest;        // the page waiting to hear whether it may use the microphone

    private static volatile MainActivity current;
    /** True while the app is on screen. Then the page makes the alert sounds itself and the watching service stays quiet. */
    static volatile boolean visible;

    private WebView web;
    private boolean pageGone;
    private String geoOrigin;
    private GeolocationPermissions.Callback geoCallback;
    private Intent waitingShare;        // a ride to share as soon as the driver allows location
    private boolean asking;
    private long askedLocationAt;
    private boolean askedNotify;

    @Override
    protected void onCreate(Bundle saved) {
        super.onCreate(saved);
        current = this;

        FrameLayout root = new FrameLayout(this);
        root.setBackgroundColor(getColor(R.color.bg));
        root.setFitsSystemWindows(true);
        web = new WebView(this);
        web.setBackgroundColor(getColor(R.color.bg));
        root.addView(web, new FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT));
        setContentView(root);

        // test builds only: lets the automatic test look inside the page
        if ((getApplicationInfo().flags & ApplicationInfo.FLAG_DEBUGGABLE) != 0) WebView.setWebContentsDebuggingEnabled(true);

        WebSettings settings = web.getSettings();
        settings.setJavaScriptEnabled(true);
        settings.setDomStorageEnabled(true);            // the website keeps the login here
        settings.setGeolocationEnabled(true);
        settings.setMediaPlaybackRequiresUserGesture(false);      // the page may ring for a new request without a tap first
        settings.setSupportMultipleWindows(false);
        settings.setUserAgentString(settings.getUserAgentString() + " CaocaoDriver/1");
        // keep the page alive while the app is in the background, so it can renew the login for the sharing service
        web.setRendererPriorityPolicy(WebView.RENDERER_PRIORITY_IMPORTANT, false);
        web.addJavascriptInterface(new Bridge(), "CaocaoNative");
        web.setWebViewClient(new Pages());
        web.setWebChromeClient(new Prompts());

        if (saved == null || web.restoreState(saved) == null) web.loadUrl(SITE);
    }

    @Override
    protected void onStart() {
        super.onStart();
        visible = true;
        Alerts.clear(this, Alerts.NEW_RIDE);        // the driver is looking: stop ringing
        Alerts.clear(this, Alerts.RIDE_NEWS);
    }

    @Override
    protected void onStop() {
        visible = false;
        super.onStop();
    }

    @Override
    protected void onSaveInstanceState(Bundle out) {
        super.onSaveInstanceState(out);
        if (web != null && !pageGone) web.saveState(out);
    }

    @Override
    protected void onDestroy() {
        if (current == this) current = null;
        if (web != null) {
            ViewGroup parent = (ViewGroup) web.getParent();
            if (parent != null) parent.removeView(web);
            web.destroy();
            web = null;
        }
        super.onDestroy();
    }

    /** The website has its own back buttons; the phone's back key just puts the app aside without closing it. */
    @Override
    public void onBackPressed() {
        moveTaskToBack(true);
    }

    // ---------- Which pages may be shown ----------

    private static boolean isSite(Uri u) {
        return u != null && SiteRules.isSite(u.getScheme(), u.getHost(), u.getPath());
    }

    private static boolean isSiteOrigin(String origin) {
        try {
            Uri u = Uri.parse(origin);
            return SiteRules.isSiteOrigin(u.getScheme(), u.getHost());
        } catch (RuntimeException e) {
            return false;
        }
    }

    private void openOutside(Uri u) {
        String scheme = u.getScheme();
        if (!"https".equals(scheme) && !"http".equals(scheme) && !"tel".equals(scheme) && !"mailto".equals(scheme)) return;
        try {
            startActivity(new Intent(Intent.ACTION_VIEW, u));
        } catch (ActivityNotFoundException e) {
            Log.w(TAG, "nothing on this phone opens " + scheme + " links");
        }
    }

    private void showOffline() {
        if (web == null) return;
        String html = "<!doctype html><html><head><meta charset='utf-8'>"
                + "<meta name='viewport' content='width=device-width,initial-scale=1'>"
                + "<style>body{margin:0;min-height:100vh;display:flex;flex-direction:column;align-items:center;"
                + "justify-content:center;gap:14px;background:#0E0E10;color:#F3EEE2;font-family:sans-serif;"
                + "text-align:center;padding:24px;box-sizing:border-box}h1{font-size:20px;margin:0}"
                + "p{margin:0;color:#A09A8D}a{margin-top:10px;display:inline-block;background:#D4AF5A;color:#17120A;"
                + "font-weight:700;text-decoration:none;padding:14px 26px;border-radius:14px}</style></head><body>"
                + "<h1>" + TextUtils.htmlEncode(getString(R.string.offline_title)) + "</h1>"
                + "<p>" + TextUtils.htmlEncode(getString(R.string.offline_text)) + "</p>"
                + "<a href='" + SITE + "'>" + TextUtils.htmlEncode(getString(R.string.offline_retry)) + "</a>"
                // try again by itself when the connection comes back, and every few seconds while the phone says it is online
                + "<script>var go=function(){location.href='" + SITE + "'};addEventListener('online',go);"
                + "setInterval(function(){if(navigator.onLine)go()},8000)</script>"
                + "</body></html>";
        web.loadDataWithBaseURL(null, html, "text/html", "utf-8", null);
    }

    private final class Pages extends WebViewClient {
        @Override
        public boolean shouldOverrideUrlLoading(WebView view, WebResourceRequest request) {
            if (!request.isForMainFrame()) return false;
            Uri u = request.getUrl();
            if (isSite(u)) return false;
            if (SiteRules.needsHttps(u.getScheme(), u.getHost())) {
                // the website's own name, asked for without https: ask for the same page over https instead
                view.loadUrl(u.buildUpon().scheme("https").build().toString());
                return true;
            }
            openOutside(u);         // any other link (Google's map terms, for example) opens in the phone's browser
            return true;
        }

        @Override
        public void onReceivedError(WebView view, WebResourceRequest request, WebResourceError error) {
            if (!request.isForMainFrame()) return;
            Log.w(TAG, "the website did not open: " + error.getErrorCode() + " " + error.getDescription());
            view.post(new Runnable() {
                @Override
                public void run() {
                    showOffline();
                }
            });
        }

        @Override
        public void onReceivedSslError(WebView view, SslErrorHandler handler, SslError error) {
            // never carry on over a connection that cannot be trusted
            Log.w(TAG, "secure connection refused: " + error);
            handler.cancel();
            // If it was the website itself (its own name can be without a certificate for a short while after a
            // move), say so and keep trying, instead of leaving the driver with an empty screen.
            String url = error.getUrl();
            if (url != null && isSite(Uri.parse(url))) {
                view.post(new Runnable() {
                    @Override
                    public void run() {
                        showOffline();
                    }
                });
            }
        }

        @Override
        public boolean onRenderProcessGone(WebView view, RenderProcessGoneDetail detail) {
            // Android closed the page's process to free memory: start the screen again instead of crashing
            Log.w(TAG, "the page's process is gone; starting the screen again");
            pageGone = true;
            recreate();
            return true;
        }
    }

    // ---------- Location permission ----------

    private boolean hasLocation() {
        return checkSelfPermission(Manifest.permission.ACCESS_FINE_LOCATION) == PackageManager.PERMISSION_GRANTED
                || checkSelfPermission(Manifest.permission.ACCESS_COARSE_LOCATION) == PackageManager.PERMISSION_GRANTED;
    }

    private void askLocation() {
        if (asking) return;             // the question is on screen already
        long now = SystemClock.elapsedRealtime();
        if (askedLocationAt != 0 && now - askedLocationAt < 15000) {      // asked a moment ago: no nagging
            answerLocation(false);
            return;
        }
        asking = true;
        askedLocationAt = now;
        requestPermissions(new String[]{Manifest.permission.ACCESS_FINE_LOCATION, Manifest.permission.ACCESS_COARSE_LOCATION}, ASK_LOCATION);
    }

    @Override
    public void onRequestPermissionsResult(int code, String[] permissions, int[] results) {
        super.onRequestPermissionsResult(code, permissions, results);
        if (code == ASK_LOCATION) {
            asking = false;
            answerLocation(hasLocation());
        } else if (code == ASK_NOTIFY) {
            ShareService.showAgain();       // the notification was put up before the driver allowed notifications
            WatchService.showAgain();
        } else if (code == ASK_MIC) {
            answerMic(checkSelfPermission(Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED);
        }
    }

    /** Tell the page whether it may use the microphone for an in-app call. Main thread. */
    private void answerMic(boolean allowed) {
        android.webkit.PermissionRequest r = micRequest;
        micRequest = null;
        if (r == null) return;
        try {
            if (allowed) r.grant(new String[]{android.webkit.PermissionRequest.RESOURCE_AUDIO_CAPTURE});
            else r.deny();
        } catch (RuntimeException e) {
            Log.w(TAG, "could not answer the page about the microphone: " + e);
        }
    }

    private void answerLocation(boolean allowed) {
        if (geoCallback != null) {
            geoCallback.invoke(geoOrigin, allowed, false);
            geoCallback = null;
        }
        Intent share = waitingShare;
        waitingShare = null;
        if (allowed && share != null) startShare(share);
    }

    /** The page's own use of GPS (for the map on screen) needs this app's say-so. */
    private final class Prompts extends WebChromeClient {
        @Override
        public void onGeolocationPermissionsShowPrompt(String origin, GeolocationPermissions.Callback callback) {
            if (!isSiteOrigin(origin)) {
                callback.invoke(origin, false, false);
                return;
            }
            if (hasLocation()) {
                callback.invoke(origin, true, false);
                return;
            }
            geoOrigin = origin;
            geoCallback = callback;
            askLocation();
        }

        @Override
        public void onGeolocationPermissionsHidePrompt() {
            geoCallback = null;
        }

        /**
         * The page asks for the microphone, for a voice call between driver and passenger inside the app. Only the
         * company's own site may have it, only the microphone (never the camera), and only once the phone's owner
         * has allowed this app to record sound.
         */
        @Override
        public void onPermissionRequest(final android.webkit.PermissionRequest request) {
            runOnUiThread(new Runnable() {
                @Override
                public void run() {
                    boolean audioOnly = false;
                    String[] wants = request.getResources();
                    if (wants != null && wants.length == 1 && android.webkit.PermissionRequest.RESOURCE_AUDIO_CAPTURE.equals(wants[0])) audioOnly = true;
                    if (!audioOnly || request.getOrigin() == null || !isSiteOrigin(request.getOrigin().toString())) {
                        request.deny();
                        return;
                    }
                    if (micRequest != null) answerMic(false);
                    micRequest = request;
                    if (checkSelfPermission(Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED) answerMic(true);
                    else requestPermissions(new String[]{Manifest.permission.RECORD_AUDIO}, ASK_MIC);
                }
            });
        }

        @Override
        public void onPermissionRequestCanceled(android.webkit.PermissionRequest request) {
            if (micRequest == request) micRequest = null;
        }

        /** The page asks for a photo (a driver's IC, licence, car): offer the phone's own photo chooser, and its camera. */
        @Override
        public boolean onShowFileChooser(WebView view, ValueCallback<Uri[]> callback, FileChooserParams params) {
            if (fileCallback != null) fileCallback.onReceiveValue(null);
            fileCallback = callback;
            cameraShot = null;
            Intent pick = new Intent(Intent.ACTION_GET_CONTENT).addCategory(Intent.CATEGORY_OPENABLE).setType("image/*");
            Intent chooser = Intent.createChooser(pick, getString(R.string.photo_title));
            // Taking a new photo: on Android 10 and newer the camera can save into the phone's gallery with no extra permission
            if (Build.VERSION.SDK_INT >= 29) {
                try {
                    ContentValues v = new ContentValues();
                    v.put(MediaStore.Images.Media.DISPLAY_NAME, "caocao-" + System.currentTimeMillis() + ".jpg");
                    v.put(MediaStore.Images.Media.MIME_TYPE, "image/jpeg");
                    cameraShot = getContentResolver().insert(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, v);
                    if (cameraShot != null) {
                        Intent camera = new Intent(MediaStore.ACTION_IMAGE_CAPTURE).putExtra(MediaStore.EXTRA_OUTPUT, cameraShot)
                                .addFlags(Intent.FLAG_GRANT_WRITE_URI_PERMISSION | Intent.FLAG_GRANT_READ_URI_PERMISSION);
                        chooser.putExtra(Intent.EXTRA_INITIAL_INTENTS, new Intent[]{camera});
                    }
                } catch (RuntimeException e) {
                    Log.w(TAG, "no camera choice: " + e);
                    cameraShot = null;
                }
            }
            try {
                startActivityForResult(chooser, PICK_PHOTO);
            } catch (RuntimeException e) {
                Log.w(TAG, "could not open the photo chooser: " + e);
                dropCameraShot();
                fileCallback = null;
                return false;
            }
            return true;
        }
    }

    private static final int PICK_PHOTO = 3;
    private ValueCallback<Uri[]> fileCallback;
    private Uri cameraShot;

    /** Remove the empty gallery entry made for a camera photo that was never taken. */
    private void dropCameraShot() {
        if (cameraShot == null) return;
        try {
            getContentResolver().delete(cameraShot, null, null);
        } catch (RuntimeException e) {
            Log.w(TAG, "could not remove the unused photo entry: " + e);
        }
        cameraShot = null;
    }

    @Override
    protected void onActivityResult(int request, int result, Intent data) {
        super.onActivityResult(request, result, data);
        if (request != PICK_PHOTO) return;
        ValueCallback<Uri[]> callback = fileCallback;
        fileCallback = null;
        Uri[] chosen = null;
        if (result == RESULT_OK) {
            if (data != null && data.getData() != null) {
                chosen = new Uri[]{data.getData()};          // picked from the gallery or files
                dropCameraShot();
            } else if (cameraShot != null) {
                chosen = new Uri[]{cameraShot};              // taken with the camera just now
                cameraShot = null;
            }
        } else {
            dropCameraShot();
        }
        if (callback != null) callback.onReceiveValue(chosen);
    }

    // ---------- What the website can ask of this app ----------

    /** Called from the page as CaocaoNative.something(). These arrive on the page's own thread, so each hops to the main thread. */
    private final class Bridge {
        @JavascriptInterface
        public int version() {
            return 6;
        }

        /**
         * How exact a position this app may ask the phone for: "fine" (GPS), "coarse" (the phone only gives a rough
         * area, a kilometre or so, and seldom: no use for showing a passenger where the driver is) or "none".
         */
        @JavascriptInterface
        public String locationKind() {
            if (checkSelfPermission(Manifest.permission.ACCESS_FINE_LOCATION) == PackageManager.PERMISSION_GRANTED) return "fine";
            if (checkSelfPermission(Manifest.permission.ACCESS_COARSE_LOCATION) == PackageManager.PERMISSION_GRANTED) return "coarse";
            return "none";
        }

        /** Open this app's page in the phone's settings, where the driver can allow precise location. */
        @JavascriptInterface
        public void openAppSettings() {
            runOnUiThread(new Runnable() {
                @Override
                public void run() {
                    try {
                        startActivity(new Intent(android.provider.Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:" + getPackageName())).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK));
                    } catch (RuntimeException e) {
                        Log.w(TAG, "could not open the app's settings: " + e);
                    }
                }
            });
        }

        /** Watch for new ride requests (a waiting driver) or for news of one ride (a passenger) while the app is out of sight. Asked again every few seconds with a fresh login. */
        @JavascriptInterface
        public void startWatch(final String json) {
            runOnUiThread(new Runnable() {
                @Override
                public void run() {
                    onStartWatch(json);
                }
            });
        }

        @JavascriptInterface
        public void stopWatch() {
            runOnUiThread(new Runnable() {
                @Override
                public void run() {
                    WatchService.stop(MainActivity.this);
                }
            });
        }

        @JavascriptInterface
        public String watchStatus() {
            return WatchService.status();
        }

        /** Test builds only: ring as for a new request, so the automatic test can check that it shows. */
        @JavascriptInterface
        public boolean testAlert() {
            if ((getApplicationInfo().flags & ApplicationInfo.FLAG_DEBUGGABLE) == 0) return false;
            Alerts.show(MainActivity.this, true, "Test request", "Test only");
            return true;
        }

        /** False when the phone's settings have notifications switched off for this app. */
        @JavascriptInterface
        public boolean canNotify() {
            return Alerts.allowed(MainActivity.this);
        }

        /** Share the driver's position for this ride, also while the phone is locked. Asked again every few seconds with a fresh login. */
        @JavascriptInterface
        public void startRide(final String json) {
            runOnUiThread(new Runnable() {
                @Override
                public void run() {
                    onStartRide(json);
                }
            });
        }

        @JavascriptInterface
        public void stopRide() {
            runOnUiThread(new Runnable() {
                @Override
                public void run() {
                    waitingShare = null;
                    ShareService.stop(MainActivity.this);
                }
            });
        }

        /** How the sharing is going, as a small piece of JSON for the page to show the driver. */
        @JavascriptInterface
        public String status() {
            return ShareService.status(hasLocation());
        }

        @JavascriptInterface
        public void keepScreenOn(final boolean on) {
            runOnUiThread(new Runnable() {
                @Override
                public void run() {
                    if (on) getWindow().addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
                    else getWindow().clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
                }
            });
        }
    }

    private void onStartRide(String json) {
        try {
            JSONObject o = new JSONObject(json);
            String token = o.optString("token"), key = o.optString("key"), ride = o.optString("ride");
            if (token.isEmpty() || key.isEmpty() || !ride.matches("[0-9a-fA-F-]{36}")) return;
            org.json.JSONArray gone = o.optJSONArray("gone");
            Intent share = new Intent(this, ShareService.class)
                    .putExtra("goneTitle", gone == null ? null : gone.optString(0))
                    .putExtra("goneText", gone == null ? null : gone.optString(1))
                    .putExtra("token", token)
                    .putExtra("key", key)
                    .putExtra("ride", ride)
                    .putExtra("title", o.optString("title", getString(R.string.note_title)))
                    .putExtra("text", o.optString("text", getString(R.string.note_text)));
            if (ShareService.refresh(share)) return;        // already sharing this ride: it only needed the fresh login
            if (!hasLocation()) {
                waitingShare = share;
                askLocation();
                return;
            }
            startShare(share);
        } catch (Exception e) {
            Log.w(TAG, "could not read the ride from the page: " + e);
        }
    }

    private void onStartWatch(String json) {
        try {
            JSONObject o = new JSONObject(json);
            String token = o.optString("token"), key = o.optString("key"), mode = o.optString("mode"), ride = o.optString("ride");
            boolean wait = "wait".equals(mode), one = "ride".equals(mode) && ride.matches("[0-9a-fA-F-]{36}");
            if (token.isEmpty() || key.isEmpty() || !(wait || one)) return;
            JSONObject texts = o.optJSONObject("texts");
            Intent watch = new Intent(this, WatchService.class)
                    .putExtra("token", token)
                    .putExtra("key", key)
                    .putExtra("mode", mode)
                    .putExtra("title", o.optString("title", getString(R.string.note_title)))
                    .putExtra("text", o.optString("text", getString(R.string.watch_text)))
                    .putExtra("texts", texts == null ? "{}" : texts.toString());
            if (one) watch.putExtra("ride", ride).putExtra("status", o.optString("status"));
            if (WatchService.refresh(watch)) return;        // watching this already: it only needed the fresh login
            if (!visible || !hasLocation()) return;         // Android only lets it begin with the app on screen and location allowed; the page asks again
            startShare(watch);
        } catch (Exception e) {
            Log.w(TAG, "could not read what to watch from the page: " + e);
        }
    }

    private void startShare(Intent share) {
        try {
            startForegroundService(share);
        } catch (RuntimeException e) {
            // Android does not let this begin while the app is in the background; the page asks again when it is back
            Log.w(TAG, "the background service could not start now: " + e);
            return;
        }
        if (Build.VERSION.SDK_INT >= 33 && !askedNotify && !asking
                && checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED) {
            askedNotify = true;
            requestPermissions(new String[]{Manifest.permission.POST_NOTIFICATIONS}, ASK_NOTIFY);
        }
    }

    /** The sharing service's login has run out: have the page hand over a fresh one. False when no page is open to ask. */
    static boolean wakePage() {
        final MainActivity a = current;
        if (a == null || a.web == null) return false;
        a.runOnUiThread(new Runnable() {
            @Override
            public void run() {
                if (a.web != null) a.web.evaluateJavascript("window.caocaoNativeWake&&window.caocaoNativeWake()", null);
            }
        });
        return true;
    }
}
