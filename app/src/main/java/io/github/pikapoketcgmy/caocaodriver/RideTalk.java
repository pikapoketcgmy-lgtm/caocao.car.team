package io.github.pikapoketcgmy.caocaodriver;

import android.content.Context;
import android.util.Base64;

import org.json.JSONArray;
import org.json.JSONException;
import org.json.JSONObject;

import java.nio.charset.StandardCharsets;

/**
 * Chat messages and in-app calls from the other person on a ride, while the app is out of sight: one short sound for
 * a message, ringing for a call. With the app on screen the page does this itself. Used on a service's worker thread.
 */
final class RideTalk {
    private static final String RIDE = "[0-9a-fA-F-]{36}";

    private final Context context;
    private final String ride;
    private final boolean driver;
    private long lastMessage = -1, lastSignal;      // -1: not looked yet, so what is already there is old news
    private boolean ringing;

    RideTalk(Context context, String ride, boolean driver) {
        this.context = context;
        this.ride = ride;
        this.driver = driver;
    }

    /** Look once. Gives back how many alerts were shown. */
    int look(String key, String token) {
        if (ride == null || !ride.matches(RIDE)) return 0;
        return messages(key, token) + calls(key, token);
    }

    private int messages(String key, String token) {
        StringBuilder answer = new StringBuilder();
        if (Db.call(key, token, "GET", "/rest/v1/messages?select=id,sender_id&ride_id=eq." + ride + "&order=id.desc&limit=1", null, answer) != 200) return 0;
        try {
            JSONArray rows = new JSONArray(answer.toString());
            long id = rows.length() == 0 ? 0 : rows.getJSONObject(0).optLong("id");
            boolean fresh = lastMessage >= 0 && id > lastMessage;
            lastMessage = Math.max(id, 0);
            if (!fresh || MainActivity.visible || rows.getJSONObject(0).optString("sender_id").equals(me(token))) return 0;
            Alerts.show(context, false, context.getString(driver ? R.string.chat_from_passenger : R.string.chat_from_driver), context.getString(R.string.chat_open));
            return 1;
        } catch (JSONException e) {
            return 0;
        }
    }

    private int calls(String key, String token) {
        StringBuilder answer = new StringBuilder();
        if (Db.call(key, token, "POST", "/rest/v1/rpc/call_poll", "{\"p_ride_id\":\"" + ride + "\",\"p_after\":" + lastSignal + "}", answer) != 200) return 0;
        boolean offer = false, over = false;
        try {
            JSONArray rows = new JSONArray(answer.toString());
            for (int i = 0; i < rows.length(); i++) {
                JSONObject m = rows.getJSONObject(i);
                lastSignal = Math.max(lastSignal, m.optLong("id"));
                String kind = m.optString("kind");
                if ("offer".equals(kind) && m.optDouble("age", 99) < 35) {
                    offer = true;
                    over = false;
                } else if ("end".equals(kind) || "decline".equals(kind)) {
                    over = true;
                    offer = false;
                }
            }
        } catch (JSONException e) {
            return 0;
        }
        if (over && ringing) {
            ringing = false;
            Alerts.clear(context, Alerts.CALL);
        }
        if (!offer || MainActivity.visible) return 0;
        ringing = true;
        Alerts.ring(context, Alerts.CALL, context.getString(driver ? R.string.call_from_passenger : R.string.call_from_driver), context.getString(R.string.call_open));
        return 1;
    }

    /** Whose login this is: the "sub" inside it. */
    private static String me(String token) {
        try {
            String[] parts = token.split("\\.");
            return new JSONObject(new String(Base64.decode(parts[1], Base64.URL_SAFE | Base64.NO_WRAP | Base64.NO_PADDING), StandardCharsets.UTF_8)).optString("sub");
        } catch (JSONException | RuntimeException e) {
            return "";
        }
    }
}
