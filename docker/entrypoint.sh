#!/usr/bin/env bash
# Konteyner başlangıcı: Kiwix kütüphanesini hazırlar, kiwix-serve ve nginx'i root olmayan "has" kullanıcısıyla başlatır.
# Container start: prepares the Kiwix library, starts kiwix-serve and nginx as the non-root "has" user.
set -euo pipefail

# Dizin düzeni Pi/IIAB kurulumuyla aynı: içerik /library/zims, web /library/www/html.
# Aynı betikler (install-homepage.sh, download-content.sh, ...) iki kurulumda da değişmeden çalışır.
# Same layout as the Pi/IIAB install: content in /library/zims, web root /library/www/html.
# The same scripts (install-homepage.sh, download-content.sh, ...) run unchanged on both.
LIB=/library/zims/library.xml
mkdir -p /library/zims/content /library/www/html/home
# Ana sayfa her açılışta imajdaki sürümle güncellenir (Pi'de install-homepage.sh'yi elle çalıştırmakla aynı).
# The homepage is refreshed from the image on every start (same as running install-homepage.sh on the Pi).
/opt/has/scripts/install-homepage.sh >/dev/null
# Kütüphane yoksa var olan ZIM'lerden oluştur (ilk açılış ya da elle kopyalanmış ZIM'ler).
# Build the library from existing ZIMs if it is missing (first start or ZIMs copied by hand).
[ -s "$LIB" ] || kiwix-library

# --monitorLibrary: download-content.sh kütüphaneyi yenileyince kiwix-serve yeniden başlatmadan görür.
# --monitorLibrary: kiwix-serve picks up the library rebuilt by download-content.sh without a restart.
su-exec has kiwix-serve --library --monitorLibrary --address=127.0.0.1 --port=8081 \
  --urlRootLocation=/kiwix "$LIB" &
su-exec has nginx -e stderr -g 'daemon off;' &
# Yönetim paneli root çalışır, çünkü indirme betiği root ister; yalnız 127.0.0.1'de, nginx arkasında dinler.
# The admin panel runs as root because the download script requires it; it only listens on 127.0.0.1 behind nginx.
HAS_REPO=/opt/has has-admin &

# Biri durursa konteyner de durur, Docker yeniden başlatır (restart: unless-stopped).
# If either process stops, the container stops and Docker restarts it (restart: unless-stopped).
set +e
wait -n
status=$?
mapfile -t pids < <(jobs -p)
kill "${pids[@]}" 2>/dev/null
exit "$status"
