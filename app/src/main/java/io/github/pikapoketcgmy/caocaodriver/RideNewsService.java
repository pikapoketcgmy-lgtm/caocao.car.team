package io.github.pikapoketcgmy.caocaodriver;

import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.app.Service;
import android.content.Context;
import android.content.Intent;
import android.content.pm.ServiceInfo;
import android.os.Build;
import android.os.Handler;
import android.os.HandlerThread;
import android.os.IBinder;
import android.os.Looper;
import android.os.PowerManager;
import android.os.SystemClock;
import android.util.Log;

import org.json.JSONArray;
import org.json.JSONException;
import org.json.JSONObject;

/**
 * For a passenger who has booked a ride: follows that one ride while the app is out of sight (phone locked, another
 * app in front) and tells the passenger at once when the driver accepts, arrives, cancels, writes or calls.
 *
 * It starts when the passenger books, shows a notification while it runs, and ends once the trip is under way or the
 * ride is over. It uses no location. While the app is on screen the page tells the news itself and this stays quiet.
 */
public class RideNewsService extends Service {
    private static final String TAG = MainActivity.TAG;
    private static final String CHANNEL = "ridewatch";
    private static final int NOTE = 3;
    private static final long EVERY = 5000L;
    private static final long LONGEST = 3 * 60 * 60 * 1000L;        // nobody waits longer for a car
    private static final long LONGEST_UNPAID = 30 * 60 * 1000L;     // a ride that is never paid for is not followed for ever
    private static final long GIVE_UP = 20 * 60 * 1000L;            // the database unreachable for this long: stop

    private static volatile RideNewsService running;
    private static volatile boolean wanted;         // false when the page called it off before Android had it started

    private volatile String token, key, ride;
    private volatile JSONObject texts;
    private String title, text;
    private HandlerThread thread;
    private Handler worker;
    private final Handler main = new Handler(Looper.getMainLooper());
    private PowerManager.WakeLock awake;
    private volatile long startedAt, okAt;
    private volatile int alerts;
    // Only touched on the worker thread.
    private String lastStatus;
    private long failingSince, askedLoginAt;
    private boolean toldLogin;
    private RideTalk talk;

    @Override
    public IBinder onBind(Intent intent) {
        return null;
    }

    @Override
    public void onCreate() {
        super.onCreate();
        thread = new HandlerThread("caocao-news");
        thread.start();
        worker = new Handler(thread.getLooper());
        PowerManager power = (PowerManager) getSystemService(Context.POWER_SERVICE);
        awake = power.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "caocao:news");
        awake.setReferenceCounted(false);
        NotificationChannel channel = new NotificationChannel(CHANNEL, getString(R.string.news_watch_channel), NotificationManager.IMPORTANCE_LOW);
        channel.setShowBadge(false);
        getSystemService(NotificationManager.class).createNotificationChannel(channel);
        Alerts.channels(this);
    }

    @Override
    public int onStartCommand(Intent intent, int flags, int startId) {
        final String newRide = intent == null ? null : intent.getStringExtra("ride");
        final String status = intent == null ? null : intent.getStringExtra("status");
        String newToken = intent == null ? null : intent.getStringExtra("token");
        String newKey = intent == null ? null : intent.getStringExtra("key");
        title = textOr(intent, "title", getString(R.string.note_title));
        text = textOr(intent, "text", getString(R.string.watch_text));
        // Android insists on the notification straight away, whatever happens next
        boolean shown = goForeground();
        if (!shown || newToken == null || newKey == null || newRide == null || !wanted) {
            stopSelf();
            return START_NOT_STICKY;
        }
        token = newToken;
        key = newKey;
        texts = parse(intent.getStringExtra("texts"));
        ride = newRide;
        startedAt = SystemClock.elapsedRealtime();
        okAt = 0;
        worker.removeCallbacksAndMessages(null);
        worker.post(new Runnable() {
            @Override
            public void run() {
                lastStatus = status;
                failingSince = 0;
                askedLoginAt = 0;
                toldLogin = false;
                talk = new RideTalk(RideNewsService.this, newRide, false);
            }
        });
        worker.postDelayed(beat, 1000);
        if (!awake.isHeld()) awake.acquire(LONGEST);
        running = this;
        Log.i(TAG, "following ride " + (newRide.length() > 8 ? newRide.substring(0, 8) : newRide));
        return START_NOT_STICKY;
    }

    private static String textOr(Intent intent, String name, String fallback) {
        String s = intent == null ? null : intent.getStringExtra(name);
        return s == null || s.isEmpty() ? fallback : s;
    }

    private static JSONObject parse(String json) {
        try {
            return json == null ? new JSONObject() : new JSONObject(json);
        } catch (JSONException e) {
            return new JSONObject();
        }
    }

    private boolean goForeground() {
        try {
            if (Build.VERSION.SDK_INT >= 34) startForeground(NOTE, note(), ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE);
            else startForeground(NOTE, note());
            return true;
        } catch (RuntimeException e) {
            Log.w(TAG, "following the ride was not allowed to start: " + e);
            return false;
        }
    }

    private Notification note() {
        Intent open = new Intent(this, MainActivity.class).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP);
        PendingIntent tap = PendingIntent.getActivity(this, 0, open, PendingIntent.FLAG_UPDATE_CURRENT | PendingIntent.FLAG_IMMUTABLE);
        Notification.Builder b = new Notification.Builder(this, CHANNEL)
                .setSmallIcon(R.drawable.ic_stat)
                .setContentTitle(title)
                .setContentText(text)
                .setColor(getColor(R.color.gold))
                .setOngoing(true)
                .setOnlyAlertOnce(true)
                .setShowWhen(false)
                .setContentIntent(tap);
        if (Build.VERSION.SDK_INT >= 31) b.setForegroundServiceBehavior(Notification.FOREGROUND_SERVICE_IMMEDIATE);
        return b.build();
    }

    private final Runnable beat = new Runnable() {
        @Override
        public void run() {
            long now = SystemClock.elapsedRealtime();
            long most = "unpaid".equals(lastStatus) ? LONGEST_UNPAID : LONGEST;
            if (now - startedAt > most || (failingSince != 0 && now - failingSince > GIVE_UP)) {
                finish("gave up");
                return;
            }
            if (!followRide()) return;
            if (talk != null && ("accepted".equals(lastStatus) || "arrived".equals(lastStatus))) alerts += talk.look(key, token);
            worker.postDelayed(this, EVERY);
        }
    };

    /** The words the page gave for this kind of news: a title and a line under it. Null when it gave none. */
    private String[] words(String kind) {
        JSONArray a = texts == null ? null : texts.optJSONArray(kind);
        if (a == null || a.optString(0).isEmpty()) return null;
        return new String[]{a.optString(0), a.optString(1)};
    }

    /** Say how the ride has moved on. False once there is no more news to wait for. Worker thread. */
    private boolean followRide() {
        StringBuilder answer = new StringBuilder();
        int code = Db.call(key, token, "GET", "/rest/v1/rides?select=status&id=eq." + ride, null, answer);
        long now = SystemClock.elapsedRealtime();
        if (code != 200) {
            if (failingSince == 0) failingSince = now;
            if ((code == 401 || code == 403) && (askedLoginAt == 0 || now - askedLoginAt > 10000)) {
                askedLoginAt = now;
                // with the page closed nobody can hand over a fresh login: ask the passenger to open the app, once
                if (!MainActivity.wakePage() && !toldLogin) {
                    toldLogin = true;
                    Alerts.show(this, false, getString(R.string.login_title), getString(R.string.login_text_ride));
                }
            }
            return true;
        }
        okAt = now;
        failingSince = 0;
        String status;
        try {
            JSONArray rows = new JSONArray(answer.toString());
            status = rows.length() == 0 ? "" : rows.getJSONObject(0).optString("status");
        } catch (JSONException e) {
            return true;
        }
        if (!status.equals(lastStatus)) {
            lastStatus = status;
            String[] w = words(status);
            if (w != null && !MainActivity.visible) {
                alerts++;
                Alerts.show(this, false, w[0], w[1]);
            }
        }
        boolean on = status.equals("unpaid") || status.equals("requested") || status.equals("accepted") || status.equals("arrived");
        if (!on) finish("no more news to wait for");
        return on;
    }

    private void finish(final String why) {
        main.post(new Runnable() {
            @Override
            public void run() {
                Log.i(TAG, "following stopped: " + why);
                stopSelf();
            }
        });
    }

    @Override
    public void onDestroy() {
        if (running == this) running = null;
        worker.removeCallbacksAndMessages(null);
        thread.quitSafely();
        if (awake.isHeld()) awake.release();
        Alerts.clear(this, Alerts.CALL);
        stopForeground(STOP_FOREGROUND_REMOVE);
        Log.i(TAG, "following ended");
        super.onDestroy();
    }

    // ---------- For MainActivity ----------

    static boolean isRunning() {
        return running != null;
    }

    /** If this ride is being followed already, take the fresh login and say so. */
    static boolean refresh(Intent watch) {
        RideNewsService s = running;
        String r = watch.getStringExtra("ride");
        if (s == null || r == null || !r.equals(s.ride)) return false;
        s.token = watch.getStringExtra("token");
        s.key = watch.getStringExtra("key");
        s.texts = parse(watch.getStringExtra("texts"));
        return true;
    }

    /** Put the notification up again, for when notifications have only just been allowed. Main thread. */
    static void showAgain() {
        RideNewsService s = running;
        if (s == null) return;
        try {
            s.getSystemService(NotificationManager.class).notify(NOTE, s.note());
        } catch (RuntimeException e) {
            Log.w(TAG, "could not show the notification: " + e);
        }
    }

    static void start() {
        wanted = true;
    }

    /** Stopping a service that Android has not finished starting makes the app crash, so then it is only told that it is not wanted. */
    static void stop(Context from) {
        wanted = false;
        if (running != null) from.stopService(new Intent(from, RideNewsService.class));
    }

    /** For the page and the tests, like {@link WatchService#status()}. */
    static String status() {
        RideNewsService s = running;
        long now = SystemClock.elapsedRealtime();
        try {
            JSONObject o = new JSONObject();
            o.put("running", s != null);
            if (s != null) {
                o.put("mode", "ride");
                o.put("okAge", s.okAt == 0 ? -1 : now - s.okAt);
                o.put("alerts", s.alerts);
                o.put("positions", false);
            }
            return o.toString();
        } catch (JSONException e) {
            return "{\"running\":false}";
        }
    }
}
