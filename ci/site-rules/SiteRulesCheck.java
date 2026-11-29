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

        // the old address at GitHub: only the website's own folder
        must(SiteRules.isSite("https", old, "/caocao.car.team/"), "old address: the website");
        must(SiteRules.isSite("https", old, "/caocao.car.team"), "old address without the last slash");
        must(SiteRules.isSite("https", old, "/caocao.car.team/driver/"), "old address: the page for drivers");
        must(SiteRules.isSite("HTTPS", "PikaPokeTCGmy-lgtm.GitHub.io", "/caocao.car.team/"), "capital letters in the name make no difference");
        must(!SiteRules.isSite("https", old, "/caocao.car.team2/"), "a folder that only starts the same is not the website");
        must(!SiteRules.isSite("https", old, "/another-site/"), "someone else's folder at GitHub is not the website");
        must(!SiteRules.isSite("https", old, "/") && !SiteRules.isSite("https", old, null), "nor is GitHub's front page");
        must(!SiteRules.isSite("http", old, "/caocao.car.team/"), "the old address without https is refused");

        // the company's own name: every page
        must(SiteRules.isSite("https", own, "/"), "own name: the website");
        must(SiteRules.isSite("https", own, "/driver/") && SiteRules.isSite("https", own, null) && SiteRules.isSite("https", own, ""), "own name: every page");
        must(SiteRules.isSite("https", "www." + own, "/") && SiteRules.isSite("https", "CaoCaoCarTeam.com", "/"), "own name with www, or in capitals");
        must(!SiteRules.isSite("http", own, "/"), "own name without https is not shown as it is");
        must(SiteRules.needsHttps("http", own) && SiteRules.needsHttps("HTTP", "www." + own), "but is asked for again over https");
        must(!SiteRules.needsHttps("https", own) && !SiteRules.needsHttps("http", old) && !SiteRules.needsHttps("http", "example.com") && !SiteRules.needsHttps("http", null), "nothing else is");

        // names that only look like it
        must(!SiteRules.isSite("https", own + ".example.com", "/"), "a longer name that starts the same is refused");
        must(!SiteRules.isSite("https", "my" + own, "/") && !SiteRules.isSite("https", "caocaocarteam.co", "/"), "so are near misses");
        must(!SiteRules.isSite("https", "app." + own, "/") && !SiteRules.needsHttps("http", "app." + own), "and other names under it, which do not exist");
        must(!SiteRules.isSite("https", "example.com", "/caocao.car.team/") && !SiteRules.isSite("https", null, "/"), "and any other website");
        must(!SiteRules.isSite("javascript", own, "/") && !SiteRules.isSite(null, own, "/"), "and anything that is not a web address");

        // who may be given the phone's location
        must(SiteRules.isSiteOrigin("https", own) && SiteRules.isSiteOrigin("https", "www." + own) && SiteRules.isSiteOrigin("https", old), "location: the website at either address");
        must(!SiteRules.isSiteOrigin("http", own) && !SiteRules.isSiteOrigin("https", "example.com") && !SiteRules.isSiteOrigin("https", null) && !SiteRules.isSiteOrigin(null, own), "location: nobody else");

        // where the app starts
        java.net.URI start = java.net.URI.create(SiteRules.START);
        must(SiteRules.isSite(start.getScheme(), start.getHost(), start.getPath()), "the app starts on the website: " + SiteRules.START);

        System.out.println("ALL PASSED (" + checks + " checks)");
    }
}
