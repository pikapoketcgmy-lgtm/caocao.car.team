package io.github.pikapoketcgmy.caocaodriver;

/**
 * Which web addresses belong to the Caocao Car Team website.
 *
 * The website is moving from its first address at GitHub to the company's own name, caocaocarteam.com.
 * GitHub forwards the old address to the new one, so this app keeps opening the old one and accepts both.
 * Nothing in here needs Android, so ci/site-rules-check.sh can check it on any computer.
 */
final class SiteRules {
    /** Where the app starts: the company's own name. (Version 1.0 knew only the old address, which is still accepted.) */
    static final String START = "https://caocaocarteam.com/";

    private static final String OLD_HOST = "pikapoketcgmy-lgtm.github.io";
    private static final String OLD_FOLDER = "/caocao.car.team";
    private static final String HOST = "caocaocarteam.com";
    private static final String WWW_HOST = "www.caocaocarteam.com";

    private SiteRules() {
    }

    private static boolean ownName(String host) {
        return HOST.equalsIgnoreCase(host) || WWW_HOST.equalsIgnoreCase(host);
    }

    /** True for a page of the website, at the company's own name or at the old address. Only over https. */
    static boolean isSite(String scheme, String host, String path) {
        if (!"https".equalsIgnoreCase(scheme) || host == null) return false;
        if (ownName(host)) return true;
        return OLD_HOST.equalsIgnoreCase(host) && path != null
                && (path.equals(OLD_FOLDER) || path.startsWith(OLD_FOLDER + "/"));
    }

    /**
     * True for the company's own name asked for without https. GitHub forwards that way until the owner has
     * switched on "Enforce HTTPS"; the app then asks for the same page over https instead.
     */
    static boolean needsHttps(String scheme, String host) {
        return "http".equalsIgnoreCase(scheme) && host != null && ownName(host);
    }

    /** True if a page from here may be given the phone's location: the website itself, over https. */
    static boolean isSiteOrigin(String scheme, String host) {
        return "https".equalsIgnoreCase(scheme) && host != null && (ownName(host) || OLD_HOST.equalsIgnoreCase(host));
    }
}
