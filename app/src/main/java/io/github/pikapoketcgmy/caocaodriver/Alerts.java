package io.github.pikapoketcgmy.caocaodriver;

import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.content.Context;
import android.content.Intent;
import android.media.AudioAttributes;
import android.media.RingtoneManager;
import android.util.Log;

/**
 * The notifications that make a noise: a new ride request for a waiting driver (rings like a phone call until it is
 * looked at, taken by someone else, or half a minute has passed), and news about a ride (one short sound).
 */
final class Alerts {
    private static final String RING = "requests";
    private static final String NEWS = "updates";
    static final int NEW_RIDE = 10;
    static final int RIDE_NEWS = 11;
    static final int CALL = 12;
    private static final long RING_FOR = 30 * 1000L;

    private Alerts() {
    }

    static void channels(Context c) {
        NotificationManager m = c.getSystemService(NotificationManager.class);
        NotificationChannel ring = new NotificationChannel(RING, c.getString(R.string.ring_channel), NotificationManager.IMPORTANCE_HIGH);
        ring.setSound(RingtoneManager.getDefaultUri(RingtoneManager.TYPE_RINGTONE),
                new AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_NOTIFICATION_RINGTONE).setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION).build());
        ring.enableVibration(true);
        ring.setVibrationPattern(new long[]{0, 400, 200, 400, 200, 800});
        ring.setLockscreenVisibility(Notification.VISIBILITY_PUBLIC);
        m.createNotificationChannel(ring);
        NotificationChannel news = new NotificationChannel(NEWS, c.getString(R.string.news_channel), NotificationManager.IMPORTANCE_HIGH);
        news.enableVibration(true);
        news.setLockscreenVisibility(Notification.VISIBILITY_PUBLIC);
        m.createNotificationChannel(news);
    }

    /** False when the phone's settings have notifications switched off for this app. */
    static boolean allowed(Context c) {
        try {
            return c.getSystemService(NotificationManager.class).areNotificationsEnabled();
        } catch (RuntimeException e) {
            return true;
        }
    }

    static void show(Context c, boolean ring, String title, String text) {
        show(c, ring, ring ? NEW_RIDE : RIDE_NEWS, title, text);
    }

    /** Rings like a phone call until it is looked at, cleared, or half a minute has passed. */
    static void ring(Context c, int id, String title, String text) {
        show(c, true, id, title, text);
    }

    private static void show(Context c, boolean ring, int id, String title, String text) {
        try {
            channels(c);
            Intent open = new Intent(c, MainActivity.class).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP | Intent.FLAG_ACTIVITY_NEW_TASK);
            PendingIntent tap = PendingIntent.getActivity(c, 0, open, PendingIntent.FLAG_UPDATE_CURRENT | PendingIntent.FLAG_IMMUTABLE);
            Notification.Builder b = new Notification.Builder(c, ring ? RING : NEWS)
                    .setSmallIcon(R.drawable.ic_stat)
                    .setContentTitle(title)
                    .setContentText(text)
                    .setColor(c.getColor(R.color.gold))
                    .setAutoCancel(true)
                    .setShowWhen(true)
                    .setVisibility(Notification.VISIBILITY_PUBLIC)
                    .setCategory(ring ? Notification.CATEGORY_CALL : Notification.CATEGORY_STATUS)
                    .setContentIntent(tap);
            if (ring) b.setTimeoutAfter(RING_FOR);
            Notification n = b.build();
            if (ring) n.flags |= Notification.FLAG_INSISTENT;      // keep ringing, not just once
            // a ring that is already showing is taken down first, so a new offer starts the ringing afresh
            if (ring) c.getSystemService(NotificationManager.class).cancel(id);
            c.getSystemService(NotificationManager.class).notify(id, n);
            Log.i(MainActivity.TAG, "alert shown: " + (id == CALL ? "call" : ring ? "new request" : "ride news"));
        } catch (RuntimeException e) {
            Log.w(MainActivity.TAG, "could not show the alert: " + e);
        }
    }

    static void clear(Context c, int id) {
        try {
            c.getSystemService(NotificationManager.class).cancel(id);
        } catch (RuntimeException e) {
            Log.w(MainActivity.TAG, "could not clear the alert: " + e);
        }
    }
}
