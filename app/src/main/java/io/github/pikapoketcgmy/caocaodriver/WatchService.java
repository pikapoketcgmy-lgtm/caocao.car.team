package io.github.pikapoketcgmy.caocaodriver;

import android.Manifest;
import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.app.Service;
import android.content.Context;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.content.pm.ServiceInfo;
import android.location.Location;
import android.location.LocationListener;
import android.location.LocationManager;
import android.os.Bundle;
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

import java.util.HashSet;
import java.util.Set;

/**
 * Keeps watch while the app is out of sight (phone locked, another app in front) and makes a noise when something
 * happens:
 *   "wait": a driver is online with no ride. Rings when a new ride request appears.
 *   "ride": a passenger has a ride going. Says when the driver accepts, arrives or cancels.
 * It asks the company's database every few seconds, with the login the page hands over. While the app is on screen
 * the page makes the sounds itself and this stays quiet.
 *
 * A waiting driver also reports where they are with every question, so a request can go to the nearest driver and the
 * company can see its online drivers. For that the phone's positioning is kept running while the driver is online,
 * also with the app closed or the screen off; it stops the moment the driver goes offline (this service ends).
 */
public class WatchService extends Service {
    private static final String TAG = MainActivity.TAG;
    private static final String CHANNEL = "watch";
    private static final int NOTE = 2;
    private static final long EVERY = 5000L;
    private static final long LONGEST = 12 * 60 * 60 * 1000L;       // nobody waits longer in one go: stop by then
    private static final long GIVE_UP = 20 * 60 * 1000L;            // the database unreachable for this long: stop

    private static volatile WatchService running;

    private volatile String token, key, mode, ride;
    private volatile JSONObject texts;
    private String title, text;
    private HandlerThread thread;
    private Handler worker;
    private final Handler main = new Handler(Looper.getMainLooper());
    private PowerManager.WakeLock awake;
    private volatile long startedAt, okAt;
    private volatile int alerts;
    // Only touched on the worker thread.
    private Set<String> seen = new HashSet<>(), rang = new HashSet<>();
    private String lastStatus;
    private long failingSince, askedLoginAt;
    private boolean oldDatabase;
    // Positions while a driver waits. "latest" is written on the worker thread by the listener and read there too.
    private static final long FIX_EVERY = 15000L;                   // ask for a position this often
    private static final long FIX_GOOD_FOR = 2 * 60 * 1000L;        // a position older than this is no longer sent as fresh
    private LocationManager places;
    private volatile Location latest;
    private volatile boolean hearing;
    private final LocationListener fixes = new LocationListener() {
        @Override
        public void onLocationChanged(Location l) {
            if (l == null) return;
            Location had = latest;
            // keep the newer one, unless it is much rougher than a still-recent one
            if (had == null || l.getTime() - had.getTime() > 20000L || !l.hasAccuracy() || !had.hasAccuracy() || l.getAccuracy() <= had.getAccuracy() * 2f) latest = l;
        }

        @Override
        public void onStatusChanged(String provider, int status, Bundle extras) {
        }

        @Override
        public void onProviderEnabled(String provider) {
        }

        @Override
        public void onProviderDisabled(String provider) {
        }
    };

    /** Start (or stop) the phone's positioning for a waiting driver. Worker thread. */
    private void hear(boolean on) {
        if (hearing) {
            try {
                places.removeUpdates(fixes);
            } catch (RuntimeException e) {
                Log.w(TAG, "could not stop positions: " + e);
            }
            hearing = false;
        }
        if (!on) return;
        boolean fine = checkSelfPermission(Manifest.permission.ACCESS_FINE_LOCATION) == PackageManager.PERMISSION_GRANTED;
        boolean coarse = checkSelfPermission(Manifest.permission.ACCESS_COARSE_LOCATION) == PackageManager.PERMISSION_GRANTED;
        if (!fine && !coarse) return;
        if (places == null) places = (LocationManager) getSystemService(Context.LOCATION_SERVICE);
        for (String provider : new String[]{LocationManager.GPS_PROVIDER, LocationManager.NETWORK_PROVIDER, "fused"}) {
            try {
                if (LocationManager.GPS_PROVIDER.equals(provider) && !fine) continue;
                if (!places.getAllProviders().contains(provider)) continue;
                places.requestLocationUpdates(provider, FIX_EVERY, 0f, fixes, thread.getLooper());
                hearing = true;
            } catch (RuntimeException e) {
                Log.w(TAG, "no positions from " + provider + ": " + e);
            }
        }
        Log.i(TAG, "positions while waiting: " + (hearing ? "on" : "not available"));
    }

    @Override
    public IBinder onBind(Intent intent) {
        return null;
    }

    @Override
    public void onCreate() {
        super.onCreate();
        thread = new HandlerThread("caocao-watch");
        thread.start();
        worker = new Handler(thread.getLooper());
        PowerManager power = (PowerManager) getSystemService(Context.POWER_SERVICE);
        awake = power.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "caocao:watch");
        awake.setReferenceCounted(false);
        NotificationChannel channel = new NotificationChannel(CHANNEL, getString(R.string.watch_channel), NotificationManager.IMPORTANCE_LOW);
        channel.setShowBadge(false);
        getSystemService(NotificationManager.class).createNotificationChannel(channel);
        Alerts.channels(this);
    }

    @Override
    public int onStartCommand(Intent intent, int flags, int startId) {
        final String newMode = intent == null ? null : intent.getStringExtra("mode");
        final String newRide = intent == null ? null : intent.getStringExtra("ride");
        final String status = intent == null ? null : intent.getStringExtra("status");
        String newToken = intent == null ? null : intent.getStringExtra("token");
        String newKey = intent == null ? null : intent.getStringExtra("key");
        title = textOr(intent, "title", getString(R.string.note_title));
        text = textOr(intent, "text", getString(R.string.watch_text));
        // Android insists on the notification straight away, whatever happens next
        boolean shown = goForeground();
        boolean wait = "wait".equals(newMode), one = "ride".equals(newMode) && newRide != null;
        if (!shown || newToken == null || newKey == null || !(wait || one)) {
            stopSelf();
            return START_NOT_STICKY;
        }
        token = newToken;
        key = newKey;
        texts = parse(intent.getStringExtra("texts"));
        mode = newMode;
        ride = wait ? null : newRide;
        startedAt = SystemClock.elapsedRealtime();
        okAt = 0;
        worker.removeCallbacksAndMessages(null);
        worker.post(new Runnable() {
            @Override
            public void run() {
                seen = new HashSet<>();
                rang = new HashSet<>();
                lastStatus = status;
                failingSince = 0;
                askedLoginAt = 0;
                hear(wait);            // a waiting driver's position is kept fresh; a passenger following a ride needs none
            }
        });
        worker.postDelayed(beat, 1000);
        if (!awake.isHeld()) awake.acquire(LONGEST);
        running = this;
        Log.i(TAG, "watching started: " + (wait ? "new requests" : "ride " + (newRide.length() > 8 ? newRide.substring(0, 8) : newRide)));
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
            Notification note = note();
            if (Build.VERSION.SDK_INT >= 29) startForeground(NOTE, note, ServiceInfo.FOREGROUND_SERVICE_TYPE_LOCATION);
            else startForeground(NOTE, note);
            return true;
        } catch (RuntimeException e) {
            Log.w(TAG, "watching was not allowed to start: " + e);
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

    // ---------- Asking the database ----------

    private final Runnable beat = new Runnable() {
        @Override
        public void run() {
            long now = SystemClock.elapsedRealtime();
            if (now - startedAt > LONGEST || (failingSince != 0 && now - failingSince > GIVE_UP)) {
                // the driver must know that requests no longer reach this phone, or they wait for nothing
                if (ride == null) Alerts.show(WatchService.this, false, getString(R.string.stopped_title), getString(R.string.stopped_text));
                finish("gave up");
                return;
            }
            boolean go = ride == null ? lookForRequests() : followRide();
            if (!go) return;
            worker.postDelayed(this, EVERY);
        }
    };

    /** The words the page gave for this kind of news: a title and a line under it. Null when it gave none. */
    private String[] words(String kind) {
        JSONArray a = texts == null ? null : texts.optJSONArray(kind);
        if (a == null || a.optString(0).isEmpty()) return null;
        return new String[]{a.optString(0), a.optString(1)};
    }

    /** Has the database answered? Keeps count of how long it has not, and asks the page for a fresh login when that ran out. */
    private boolean toldLogin;

    private boolean answered(int code) {
        long now = SystemClock.elapsedRealtime();
        if (code == 200) {
            okAt = now;
            failingSince = 0;
            return true;
        }
        if (failingSince == 0) failingSince = now;
        if ((code == 401 || code == 403) && (askedLoginAt == 0 || now - askedLoginAt > 10000)) {
            askedLoginAt = now;
            // with the app closed there is no page to hand over a fresh login: ask the driver to open it, once
            if (!MainActivity.wakePage() && !toldLogin) {
                toldLogin = true;
                Alerts.show(this, false, getString(R.string.login_title), getString(R.string.login_text));
            }
        }
        return false;
    }

    /**
     * Where the phone is: the position its own positioning gave a moment ago, or failing that the last place it knew
     * of, if that is recent. Lets the database offer a request to the nearest driver and show the company its drivers.
     */
    private String whereAmI() {
        Location now = latest;
        if (now != null && System.currentTimeMillis() - now.getTime() < FIX_GOOD_FOR) {
            return "{\"p_lat\":" + now.getLatitude() + ",\"p_lng\":" + now.getLongitude() + "}";
        }
        try {
            LocationManager lm = (LocationManager) getSystemService(Context.LOCATION_SERVICE);
            Location best = null;
            for (String provider : lm.getProviders(true)) {
                Location l = lm.getLastKnownLocation(provider);
                if (l != null && (best == null || l.getTime() > best.getTime())) best = l;
            }
            if (best != null && System.currentTimeMillis() - best.getTime() < 5 * 60 * 1000L) {
                return "{\"p_lat\":" + best.getLatitude() + ",\"p_lng\":" + best.getLongitude() + "}";
            }
        } catch (RuntimeException e) {
            // no permission or no provider: report in without a position
        }
        return "{}";
    }

    /**
     * A driver is waiting. Requests are offered to one driver at a time: report in ("I am here"), and ring when the
     * answer holds an offer that was not there a moment ago. An older database has no such call: read the open list.
     */
    private boolean lookForRequests() {
        StringBuilder answer = new StringBuilder();
        int code = 0;
        boolean polled = !oldDatabase;
        if (polled) {
            code = Db.call(key, token, "POST", "/rest/v1/rpc/driver_poll", whereAmI(), answer);
            if (code == 404) {
                oldDatabase = true;
                polled = false;
            }
        }
        if (!polled) {
            answer = new StringBuilder();
            code = Db.call(key, token, "GET", "/rest/v1/rides?select=id&status=eq.requested&order=created_at.asc&limit=20", null, answer);
        }
        if (!answered(code)) return true;
        Set<String> now = new HashSet<>();
        boolean fresh = false;
        try {
            JSONArray rows = polled ? new JSONObject(answer.toString()).optJSONArray("offers") : new JSONArray(answer.toString());
            if (rows == null) rows = new JSONArray();
            for (int i = 0; i < rows.length(); i++) {
                String id = rows.getJSONObject(i).optString("id");
                if (id.isEmpty()) continue;
                // a request that comes straight back to this driver is a new offer with a new time limit: it rings again
                String offer = id + "|" + rows.getJSONObject(i).optString("offer_expires");
                now.add(offer);
                if (!seen.contains(offer)) fresh = true;
            }
        } catch (JSONException e) {
            return true;
        }
        seen = now;
        if (fresh && !MainActivity.visible) {
            String[] w = words("new");
            if (w != null) {
                rang = new HashSet<>(now);
                alerts++;
                Alerts.show(this, true, w[0], w[1]);
            }
        } else if (!rang.isEmpty()) {
            // stop ringing once every request it rang for has been taken or cancelled
            boolean still = false;
            for (String id : rang) if (now.contains(id)) still = true;
            if (!still) {
                rang = new HashSet<>();
                Alerts.clear(this, Alerts.NEW_RIDE);
            }
        }
        return true;
    }

    /** A passenger's ride: say when it moves on. False once it is over. */
    private boolean followRide() {
        StringBuilder answer = new StringBuilder();
        int code = Db.call(key, token, "GET", "/rest/v1/rides?select=status&id=eq." + ride, null, answer);
        if (!answered(code)) return true;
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
        boolean on = status.equals("requested") || status.equals("accepted") || status.equals("arrived") || status.equals("in_trip");
        if (!on) finish("the ride is over");
        return on;
    }

    private void finish(final String why) {
        main.post(new Runnable() {
            @Override
            public void run() {
                Log.i(TAG, "watching stopped: " + why);
                stopSelf();
            }
        });
    }

    @Override
    public void onDestroy() {
        if (running == this) running = null;
        worker.removeCallbacksAndMessages(null);
        if (hearing) {
            try {
                places.removeUpdates(fixes);
            } catch (RuntimeException e) {
                Log.w(TAG, "could not stop positions: " + e);
            }
            hearing = false;
        }
        thread.quitSafely();
        if (awake.isHeld()) awake.release();
        Alerts.clear(this, Alerts.NEW_RIDE);
        stopForeground(STOP_FOREGROUND_REMOVE);
        Log.i(TAG, "watching ended");
        super.onDestroy();
    }

    // ---------- For MainActivity ----------

    /** If this is being watched already, take the fresh login and say so. */
    static boolean refresh(Intent watch) {
        WatchService s = running;
        if (s == null) return false;
        String m = watch.getStringExtra("mode"), r = watch.getStringExtra("ride");
        if (m == null || !m.equals(s.mode)) return false;
        if ("ride".equals(m) && (r == null || !r.equals(s.ride))) return false;
        s.token = watch.getStringExtra("token");
        s.key = watch.getStringExtra("key");
        s.texts = parse(watch.getStringExtra("texts"));
        return true;
    }

    /** Put the notification up again, for when notifications have only just been allowed. Main thread. */
    static void showAgain() {
        WatchService s = running;
        if (s == null) return;
        try {
            s.getSystemService(NotificationManager.class).notify(NOTE, s.note());
        } catch (RuntimeException e) {
            Log.w(TAG, "could not show the notification: " + e);
        }
    }

    static void stop(Context from) {
        from.stopService(new Intent(from, WatchService.class));
    }

    /** For the page and the tests: whether watching runs, what for, when the database last answered, and how many alerts it has made. */
    static String status() {
        WatchService s = running;
        long now = SystemClock.elapsedRealtime();
        try {
            JSONObject o = new JSONObject();
            o.put("running", s != null);
            if (s != null) {
                o.put("mode", s.mode);
                o.put("okAge", s.okAt == 0 ? -1 : now - s.okAt);
                o.put("alerts", s.alerts);
                o.put("positions", s.hearing);
            }
            return o.toString();
        } catch (JSONException e) {
            return "{\"running\":false}";
        }
    }
}
