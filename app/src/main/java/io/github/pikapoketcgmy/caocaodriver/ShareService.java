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
import android.os.Build;
import android.os.Bundle;
import android.os.Handler;
import android.os.HandlerThread;
import android.os.IBinder;
import android.os.Looper;
import android.os.PowerManager;
import android.os.SystemClock;
import android.util.Log;

import org.json.JSONException;
import org.json.JSONObject;

import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.HttpURLConnection;
import java.net.URL;
import java.nio.charset.StandardCharsets;
import java.util.Locale;

/**
 * Shares the driver's position with the passenger for one ride.
 *
 * While it runs, Android shows a notification and lets the app keep reading GPS and using the network
 * with the screen off or another app in front. It follows the same rules as the website does when it
 * shares by itself: a moving car is saved at most every 2 seconds, a standing one is confirmed every
 * 5 seconds, and nothing is sent once the GPS has gone silent.
 */
public class ShareService extends Service {
    private static final String TAG = MainActivity.TAG;
    /** Positions only ever go to the company's own database. */
    private static final String DATABASE = "https://wxdvzqgewrtotnxkjwkx.supabase.co";
    private static final String CHANNEL = "share";
    private static final int NOTE = 1;
    private static final long LONGEST = 6 * 60 * 60 * 1000L;        // no ride lasts longer: stop by then whatever happens
    private static final long GIVE_UP = 20 * 60 * 1000L;            // nothing saved for this long: stop

    private static volatile ShareService running;

    private volatile String token, key, ride;
    private String title, text;
    private HandlerThread thread;
    private Handler worker;
    private final Handler main = new Handler(Looper.getMainLooper());
    private LocationManager places;
    private PowerManager.WakeLock awake;
    private final LocationListener listener = new Listener();
    private volatile boolean listening;

    // The newest usable position and how the saving is going. Times come from SystemClock.elapsedRealtime().
    private volatile long startedAt, fixAt, okAt, failingSince;
    private volatile double lat, lng;
    private volatile float accuracy = -1f;
    // Only touched on the worker thread.
    private long sentAt, checkedAt, askedLoginAt, loggedAt;
    private double sentLat, sentLng;
    private boolean sentOnce;

    @Override
    public IBinder onBind(Intent intent) {
        return null;
    }

    @Override
    public void onCreate() {
        super.onCreate();
        thread = new HandlerThread("caocao-share");
        thread.start();
        worker = new Handler(thread.getLooper());
        places = (LocationManager) getSystemService(Context.LOCATION_SERVICE);
        PowerManager power = (PowerManager) getSystemService(Context.POWER_SERVICE);
        awake = power.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "caocao:share");
        awake.setReferenceCounted(false);
        NotificationChannel channel = new NotificationChannel(CHANNEL, getString(R.string.share_channel), NotificationManager.IMPORTANCE_LOW);
        channel.setShowBadge(false);
        getSystemService(NotificationManager.class).createNotificationChannel(channel);
    }

    @Override
    public int onStartCommand(Intent intent, int flags, int startId) {
        String newRide = intent == null ? null : intent.getStringExtra("ride");
        String newToken = intent == null ? null : intent.getStringExtra("token");
        String newKey = intent == null ? null : intent.getStringExtra("key");
        title = textOr(intent, "title", getString(R.string.note_title));
        text = textOr(intent, "text", getString(R.string.note_text));
        // Android insists on the notification straight away, whatever happens next
        boolean shown = goForeground();
        if (!shown || newRide == null || newToken == null || newKey == null) {
            stopSelf();
            return START_NOT_STICKY;
        }
        boolean fresh = !newRide.equals(ride);
        token = newToken;
        key = newKey;
        ride = newRide;
        if (fresh || !listening) begin();
        running = this;
        return START_REDELIVER_INTENT;
    }

    private static String textOr(Intent intent, String name, String fallback) {
        String s = intent == null ? null : intent.getStringExtra(name);
        return s == null || s.isEmpty() ? fallback : s;
    }

    private boolean goForeground() {
        try {
            Notification note = note();
            if (Build.VERSION.SDK_INT >= 29) startForeground(NOTE, note, ServiceInfo.FOREGROUND_SERVICE_TYPE_LOCATION);
            else startForeground(NOTE, note);
            return true;
        } catch (RuntimeException e) {
            Log.w(TAG, "sharing was not allowed to start: " + e);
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

    private void begin() {
        long now = SystemClock.elapsedRealtime();
        startedAt = now;
        fixAt = 0;
        okAt = 0;
        failingSince = 0;
        accuracy = -1f;
        worker.removeCallbacks(beat);
        worker.post(new Runnable() {
            @Override
            public void run() {
                sentOnce = false;
                sentAt = 0;
                askedLoginAt = 0;
                loggedAt = 0;
                checkedAt = SystemClock.elapsedRealtime();
            }
        });
        if (!awake.isHeld()) awake.acquire(LONGEST);
        listen();
        worker.postDelayed(beat, 2500);
        Log.i(TAG, "sharing started for ride " + (ride.length() > 8 ? ride.substring(0, 8) : ride) + (listening ? "" : " (no location permission yet)"));
    }

    // ---------- Positions ----------

    private void listen() {
        stopListening();
        boolean fine = checkSelfPermission(Manifest.permission.ACCESS_FINE_LOCATION) == PackageManager.PERMISSION_GRANTED;
        boolean coarse = checkSelfPermission(Manifest.permission.ACCESS_COARSE_LOCATION) == PackageManager.PERMISSION_GRANTED;
        if (!fine && !coarse) return;
        Looper looper = thread.getLooper();
        // Ask every source the phone has; onFix keeps whichever position is best at the moment.
        for (String provider : new String[]{LocationManager.GPS_PROVIDER, LocationManager.NETWORK_PROVIDER, "fused"}) {
            try {
                if (LocationManager.GPS_PROVIDER.equals(provider) && !fine) continue;
                if (!places.getAllProviders().contains(provider)) continue;
                places.requestLocationUpdates(provider, 1000L, 0f, listener, looper);
                listening = true;
            } catch (RuntimeException e) {
                Log.w(TAG, "no positions from " + provider + ": " + e);
            }
        }
    }

    private void stopListening() {
        if (!listening) return;
        try {
            places.removeUpdates(listener);
        } catch (RuntimeException e) {
            Log.w(TAG, "could not stop positions: " + e);
        }
        listening = false;
    }

    private final class Listener implements LocationListener {
        @Override
        public void onLocationChanged(Location location) {
            if (location != null) onFix(location);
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
    }

    /** Worker thread. */
    private void onFix(Location l) {
        long now = SystemClock.elapsedRealtime();
        float a = l.hasAccuracy() ? l.getAccuracy() : 5000f;
        // while good positions keep coming, ignore rougher ones from the other sources
        if (fixAt != 0 && now - fixAt < 6000 && a > accuracy * 1.3f + 5f) return;
        lat = l.getLatitude();
        lng = l.getLongitude();
        accuracy = a;
        fixAt = now;
        send();
    }

    // ---------- Saving ----------

    private final Runnable beat = new Runnable() {
        @Override
        public void run() {
            long now = SystemClock.elapsedRealtime();
            if (now - startedAt > LONGEST || (failingSince != 0 && now - failingSince > GIVE_UP)) {
                finish("gave up");
                return;
            }
            send();
            if (now - checkedAt > 60000) {
                checkedAt = now;
                if (!rideStillOn()) {
                    finish("the ride is over");
                    return;
                }
            }
            worker.postDelayed(this, 2500);
        }
    };

    /** Worker thread. Saves the newest position if it is time to. */
    private void send() {
        String r = ride;
        if (r == null || token == null || key == null || fixAt == 0) return;
        long now = SystemClock.elapsedRealtime(), since = now - sentAt;
        boolean moved = !sentOnce || metres(lat, lng, sentLat, sentLng) > 5f;
        if (sentOnce && since < 2000) return;
        if (!moved && (since < 5000 || now - fixAt > 15000)) return;
        sentOnce = true;
        sentAt = now;
        sentLat = lat;
        sentLng = lng;
        String body = String.format(Locale.US, "{\"p_ride_id\":\"%s\",\"p_lat\":%.7f,\"p_lng\":%.7f}", r, sentLat, sentLng);
        int code = call("POST", "/rest/v1/rpc/update_ride_location", body, null);
        long done = SystemClock.elapsedRealtime();
        if (code >= 200 && code < 300) {
            okAt = done;
            failingSince = 0;
            if (loggedAt == 0 || done - loggedAt > 30000) {
                loggedAt = done;
                Log.i(TAG, "position saved, accurate to " + Math.round(accuracy) + " m");
            }
        } else {
            if (failingSince == 0) failingSince = done;
            if (code == 401 || code == 403) askForLogin(done);
            Log.w(TAG, "position not saved (" + code + ")");
        }
    }

    private static float metres(double lat1, double lng1, double lat2, double lng2) {
        float[] out = new float[1];
        Location.distanceBetween(lat1, lng1, lat2, lng2, out);
        return out[0];
    }

    /** Worker thread. False once the ride is finished or cancelled; true while it is on, and also when that cannot be found out. */
    private boolean rideStillOn() {
        StringBuilder answer = new StringBuilder();
        int code = call("GET", "/rest/v1/rides?select=status&id=eq." + ride, null, answer);
        if (code == 401 || code == 403) {
            askForLogin(SystemClock.elapsedRealtime());
            return true;
        }
        if (code != 200) return true;
        String s = answer.toString();
        return s.contains("\"accepted\"") || s.contains("\"arrived\"") || s.contains("\"in_trip\"");
    }

    private void askForLogin(long now) {
        if (askedLoginAt != 0 && now - askedLoginAt < 10000) return;
        askedLoginAt = now;
        MainActivity.wakePage();
    }

    /** One request to the database. Returns the HTTP status, or 0 when the network failed. */
    private int call(String method, String path, String body, StringBuilder answer) {
        HttpURLConnection c = null;
        try {
            c = (HttpURLConnection) new URL(DATABASE + path).openConnection();
            c.setConnectTimeout(8000);
            c.setReadTimeout(8000);
            c.setRequestMethod(method);
            c.setRequestProperty("apikey", key);
            c.setRequestProperty("Authorization", "Bearer " + token);
            c.setRequestProperty("Accept", "application/json");
            if (body != null) {
                byte[] bytes = body.getBytes(StandardCharsets.UTF_8);
                c.setDoOutput(true);
                c.setRequestProperty("Content-Type", "application/json");
                c.setFixedLengthStreamingMode(bytes.length);
                try (OutputStream os = c.getOutputStream()) {
                    os.write(bytes);
                }
            }
            int code = c.getResponseCode();
            InputStream in = code >= 400 ? c.getErrorStream() : c.getInputStream();
            if (in != null) {
                try (InputStream stream = in) {
                    byte[] buf = new byte[2048];
                    int n, total = 0;
                    while (total < 16384 && (n = stream.read(buf)) > 0) {
                        if (answer != null) answer.append(new String(buf, 0, n, StandardCharsets.UTF_8));
                        total += n;
                    }
                }
            }
            return code;
        } catch (IOException | RuntimeException e) {
            return 0;
        } finally {
            if (c != null) c.disconnect();
        }
    }

    private void finish(final String why) {
        main.post(new Runnable() {
            @Override
            public void run() {
                Log.i(TAG, "sharing stopped: " + why);
                stopSelf();
            }
        });
    }

    @Override
    public void onDestroy() {
        if (running == this) running = null;
        stopListening();
        worker.removeCallbacksAndMessages(null);
        thread.quitSafely();
        if (awake.isHeld()) awake.release();
        stopForeground(STOP_FOREGROUND_REMOVE);
        Log.i(TAG, "sharing ended");
        super.onDestroy();
    }

    // ---------- For MainActivity ----------

    /** If this ride is being shared already, take the fresh login and say so. */
    static boolean refresh(Intent share) {
        ShareService s = running;
        String r = share.getStringExtra("ride");
        if (s == null || r == null || !r.equals(s.ride) || !s.listening) return false;
        s.token = share.getStringExtra("token");
        s.key = share.getStringExtra("key");
        return true;
    }

    /** Put the notification up again, for when the driver has only just allowed notifications. Main thread. */
    static void showAgain() {
        ShareService s = running;
        if (s == null) return;
        try {
            s.getSystemService(NotificationManager.class).notify(NOTE, s.note());
        } catch (RuntimeException e) {
            Log.w(TAG, "could not show the notification: " + e);
        }
    }

    static void stop(Context from) {
        from.stopService(new Intent(from, ShareService.class));
    }

    /** What the page shows the driver: whether sharing is running, how fresh and accurate the GPS is, whether saving works. */
    static String status(boolean allowed) {
        ShareService s = running;
        long now = SystemClock.elapsedRealtime();
        try {
            JSONObject o = new JSONObject();
            o.put("running", s != null);
            o.put("perm", allowed);
            if (s != null) {
                o.put("ride", s.ride);
                o.put("runFor", now - s.startedAt);
                o.put("fixAge", s.fixAt == 0 ? -1 : now - s.fixAt);
                o.put("acc", (double) s.accuracy);
                o.put("okAge", s.okAt == 0 ? -1 : now - s.okAt);
                o.put("failFor", s.failingSince == 0 ? 0 : now - s.failingSince);
                o.put("lat", s.lat);
                o.put("lng", s.lng);
            }
            return o.toString();
        } catch (JSONException e) {
            return "{\"running\":false}";
        }
    }
}
