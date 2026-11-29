#!/usr/bin/env bash
# Checks which web addresses the Android app treats as the website (SiteRules.java). Needs only Java.
set -euo pipefail
out=$(mktemp -d)
javac -d "$out" app/src/main/java/io/github/pikapoketcgmy/caocaodriver/SiteRules.java ci/site-rules/SiteRulesCheck.java
java -cp "$out" io.github.pikapoketcgmy.caocaodriver.SiteRulesCheck
