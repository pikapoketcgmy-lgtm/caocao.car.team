package io.github.pikapoketcgmy.caocaodriver;

import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.HttpURLConnection;
import java.net.URL;
import java.nio.charset.StandardCharsets;

/** Requests to the company's own database, and nowhere else. */
final class Db {
    private static volatile String database = "https://wxdvzqgewrtotnxkjwkx.supabase.co";

    private Db() {
    }

    /** Test builds only, on an emulator only: ask the test machine (10.0.2.2) instead. The version people install refuses plain http anyway. */
    static void testWith(String address) {
        if (address != null && address.matches("http://10\\.0\\.2\\.2:[0-9]{2,5}")) database = address;
    }

    /** One request. Returns the HTTP status, or 0 when the network failed. */
    static int call(String key, String token, String method, String path, String body, StringBuilder answer) {
        HttpURLConnection c = null;
        try {
            c = (HttpURLConnection) new URL(database + path).openConnection();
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
                    java.io.ByteArrayOutputStream all = new java.io.ByteArrayOutputStream();
                    while (total < 16384 && (n = stream.read(buf)) > 0) {
                        all.write(buf, 0, n);
                        total += n;
                    }
                    if (answer != null) answer.append(new String(all.toByteArray(), StandardCharsets.UTF_8));
                }
            }
            return code;
        } catch (IOException | RuntimeException e) {
            return 0;
        } finally {
            if (c != null) c.disconnect();
        }
    }
}
