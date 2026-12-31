package io.github.pikapoketcgmy.caocaodriver;

/**
 * Which web addresses belong to the Caocao Car Team website: the company's own name, caocaocarteam.com, and no other.
 * Nothing in here needs Android, so ci/site-rules-check.sh can check it on any computer.
 */
final class SiteRules {
    /** Where the app starts. */
    static final String START = "https://caocaocarteam.com/";
    static final String PRIVACY = "https://caocaocarteam.com/privacy/";

    private static final String HOST = "caocaocarteam.com";
    private static final String WWW_HOST = "www.caocaocarteam.com";

    private SiteRules() {
    }

    private static boolean ownName(String host) {
        return HOST.equalsIgnoreCase(host) || WWW_HOST.equalsIgnoreCase(host);
    }

    /** True for a page of the website. Only over https. */
    static boolean isSite(String scheme, String host) {
        return "https".equalsIgnoreCase(scheme) && host != null && ownName(host);
    }

    /** True for the company's own name asked for without https; the app then asks for the same page over https instead. */
    static boolean needsHttps(String scheme, String host) {
        return "http".equalsIgnoreCase(scheme) && host != null && ownName(host);
    }

    /** True for an app file. An app from Google Play may only be updated by Google Play, so it never fetches one. */
    static boolean isAppFile(String path) {
        return path != null && path.toLowerCase(java.util.Locale.ROOT).endsWith(".apk");
    }
}
