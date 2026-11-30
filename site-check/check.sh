#!/usr/bin/env bash
# Looks at the website's two addresses from outside, the way a visitor's phone would:
# what the names point to, where each address sends a visitor, the certificate, and what is served.
# It only reads. It changes nothing, and it never fails the run: it is a report.
set -u
NEW=caocaocarteam.com
OLD=pikapoketcgmy-lgtm.github.io
FOLDER=/caocao.car.team
say(){ echo; echo "=== $*"; }

say "1. what the names point to"
for server in dns1.registrar-servers.com dns2.registrar-servers.com 8.8.8.8 1.1.1.1; do
  echo "-- asked $server"
  echo "   $NEW A:        $(dig +short +time=5 +tries=2 @$server $NEW A | sort | tr '\n' ' ')"
  echo "   $NEW AAAA:     $(dig +short +time=5 +tries=2 @$server $NEW AAAA | sort | tr '\n' ' ')"
  echo "   www.$NEW:      $(dig +short +time=5 +tries=2 @$server www.$NEW A | tr '\n' ' ')"
done
echo "-- mail and proof-of-ownership records (must stay as they are)"
echo "   MX:  $(dig +short @8.8.8.8 $NEW MX | tr '\n' ' ')"
echo "   TXT: $(dig +short @8.8.8.8 $NEW TXT | cut -c1-40 | tr '\n' ' ')"
echo "   CAA: $(dig +short @8.8.8.8 $NEW CAA | tr '\n' ' ')(empty is fine)"

say "2. where each address sends a visitor (one hop at a time)"
hop(){
  # prints: status, and where it sends the visitor next
  curl -s -o /dev/null --connect-timeout 8 --max-time 20 -w "   %{http_code}  $1  ->  %{redirect_url}\n" "$1" 2>&1 || echo "   no answer from $1 ($?)"
}
for u in "http://$NEW/" "https://$NEW/" "http://www.$NEW/" "https://www.$NEW/" \
         "https://$OLD$FOLDER/" "https://$OLD$FOLDER/driver/" "https://$OLD$FOLDER/caocao-driver.apk" \
         "https://$NEW/driver/" "https://$NEW/caocao-driver.apk" "https://$NEW/manifest.webmanifest"; do
  hop "$u"
done

say "3. the certificate for $NEW"
for name in $NEW www.$NEW; do
  echo "-- $name"
  echo | timeout 10 openssl s_client -connect $name:443 -servername $name 2>/dev/null \
    | openssl x509 -noout -subject -issuer -dates -ext subjectAltName 2>/dev/null | sed 's/^/   /' \
    || echo "   no certificate could be read"
  if curl -s -o /dev/null --connect-timeout 8 --max-time 20 "https://$name/"; then echo "   a phone would trust it: yes"; else echo "   a phone would trust it: NO (curl says $?)"; fi
done

say "4. what a visitor ends up with, following every hop"
end(){
  rm -f page.out; : > page.out      # never show what an earlier address gave
  curl -sL -o page.out --connect-timeout 8 --max-time 30 -w "   %{http_code}  $1  ends at  %{url_effective}  (%{num_redirects} hops, %{size_download} bytes)\n" "$1" 2>&1 || echo "   no answer from $1 ($?)"
}
end "https://$OLD$FOLDER/";            echo "      title: $(grep -o '<title>[^<]*' page.out 2>/dev/null | head -1 | cut -c8-)"
end "http://$NEW/";                    echo "      title: $(grep -o '<title>[^<]*' page.out 2>/dev/null | head -1 | cut -c8-)"
end "https://$NEW/";                   echo "      title: $(grep -o '<title>[^<]*' page.out 2>/dev/null | head -1 | cut -c8-)"
echo "      always-https piece in the page: $(grep -c 'only ever used over https' page.out 2>/dev/null)"
end "https://www.$NEW/driver/";        echo "      title: $(grep -o '<title>[^<]*' page.out 2>/dev/null | head -1 | cut -c8-)"
echo "      address printed on the page for drivers: $(grep -o '<p class="addr">[^<]*' page.out 2>/dev/null | cut -c17-)"
apk(){ if [ "$(head -c 2 page.out)" = PK ]; then echo "      app file: $(sha256sum page.out | cut -c1-16), $(stat -c %s page.out) bytes"; else echo "      no app file came back"; fi; }
end "https://$OLD$FOLDER/caocao-driver.apk"; apk
end "https://$NEW/caocao-driver.apk";        apk

say "5. the same files as on the main branch?"
git fetch -q --depth 1 origin main 2>/dev/null && for f in index.html driver/index.html caocao-driver.apk manifest.webmanifest CNAME; do
  want=$(git show FETCH_HEAD:$f 2>/dev/null | sha256sum | cut -c1-16)
  if ! git cat-file -e FETCH_HEAD:$f 2>/dev/null; then echo "   $f: not on the main branch"; continue; fi
  [ "$f" = CNAME ] && { echo "   CNAME on the main branch says: $(git show FETCH_HEAD:CNAME)"; continue; }
  page=${f%index.html}
  for base in "https://$OLD$FOLDER/" "https://$NEW/"; do
    got=$(curl -sL --connect-timeout 8 --max-time 30 "$base$page" | sha256sum | cut -c1-16)
    [ "$got" = "$want" ] && echo "   $base$page  same as main" || echo "   $base$page  DIFFERENT from main (or not reachable)"
  done
done
echo
echo "=== END OF REPORT ($(date -u +%Y-%m-%dT%H:%M:%SZ))"
