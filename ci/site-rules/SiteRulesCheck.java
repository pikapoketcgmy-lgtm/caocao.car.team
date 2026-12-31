package io.github.pikapoketcgmy.caocaodriver;

/** Checks SiteRules on an ordinary computer, without Android. Run by ci/site-rules-check.sh. */
public final class SiteRulesCheck {
    private static int checks;

    private static void must(boolean ok, String what) {
        checks++;
        if (!ok) {
            System.out.println("FAIL: " + what);
            System.exit(1);
        }
        System.out.println("ok  " + what);
    }

    public static void main(String[] args) {
        String old = "pikapoketcgmy-lgtm.github.io", own = "caocaocarteam.com";
        must(SiteRules.isSite("https", own) && SiteRules.isSite("HTTPS", own), "own name: the website");
        must(SiteRules.isSite("https", "www." + own) && SiteRules.isSite("https", "CaoCaoCarTeam.com"), "own name with www, or in capitals");
        must(!SiteRules.isSite("http", own), "own name without https is not shown as it is");
        must(SiteRules.needsHttps("http", own) && SiteRules.needsHttps("HTTP", "www." + own), "but is asked for again over https");
        must(!SiteRules.needsHttps("https", own) && !SiteRules.needsHttps("http", "example.com") && !SiteRules.needsHttps("http", null), "nothing else is");
        must(!SiteRules.isSite("https", old) && !SiteRules.needsHttps("http", old), "the old address at GitHub is not the website any more");
        must(!SiteRules.isSite("https", own + ".example.com"), "a longer name that starts the same is refused");
        must(!SiteRules.isSite("https", "my" + own) && !SiteRules.isSite("https", "caocaocarteam.co"), "so are near misses");
        must(!SiteRules.isSite("https", "app." + own) && !SiteRules.needsHttps("http", "app." + own), "and other names under it, which do not exist");
        must(!SiteRules.isSite("https", "example.com") && !SiteRules.isSite("https", null), "and any other website");
        must(!SiteRules.isSite("javascript", own) && !SiteRules.isSite(null, own), "and anything that is not a web address");
        must(SiteRules.isAppFile("/caocao-driver.apk") && SiteRules.isAppFile("/X.APK"), "app files are recognised");
        must(!SiteRules.isAppFile("/driver/") && !SiteRules.isAppFile(null) && !SiteRules.isAppFile("/apk/"), "pages are not app files");
        java.net.URI start = java.net.URI.create(SiteRules.START), privacy = java.net.URI.create(SiteRules.PRIVACY);
        must(SiteRules.isSite(start.getScheme(), start.getHost()) && SiteRules.isSite(privacy.getScheme(), privacy.getHost()), "the app starts on the website: " + SiteRules.START);
        System.out.println("ALL PASSED (" + checks + " checks)");
    }
}
