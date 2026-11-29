#!/usr/bin/env bash
# İmaj testi: konteyneri compose.yaml'daki güvenlik ayarlarıyla açar; ana sayfa, Kiwix, yönetim paneli,
# kalıcılık ve güvenlik ayarlarını dener. CI'da ve yerelde aynı betik.
# Image test: starts the container with the same hardening as compose.yaml and checks the homepage, Kiwix,
# the admin panel, persistence and the security settings. The same script runs in CI and locally.
#
# Kullanım / usage:
#   docker/test.sh IMAGE [--platform linux/arm64] [--download]
#     --platform   imajın mimarisi (QEMU ile) / image platform (via QEMU)
#     --download   panelden gerçek bir ZIM indirir (~15 MB, internet ister) / downloads a real ZIM via the panel (~15 MB, needs internet)
#
# Ortam / environment: HAS_TEST_PORT (18090), HAS_TEST_TIMEOUT (240 sn / s, QEMU için uzun / long for QEMU),
#                      HAS_TEST_LOGS (konteyner kayıtlarının kopyası / copy of the container log)
set -uo pipefail
# Windows Git Bash: docker komutlarında konteyner içi yolları çevirme (curl'ün yerel yolları çevrilmeye devam eder).
# Windows Git Bash: do not rewrite container paths for docker (curl's local paths are still converted).
docker() { MSYS_NO_PATHCONV=1 command docker "$@"; }

IMAGE=${1:?kullanım / usage: docker/test.sh IMAGE [--platform P] [--download]}
shift
PLATFORM="" DOWNLOAD=0
while [ $# -gt 0 ]; do
  case "$1" in
    --platform) PLATFORM=$2; shift 2 ;;
    --download) DOWNLOAD=1; shift ;;
    *) echo "bilinmeyen seçenek / unknown option: $1" >&2; exit 2 ;;
  esac
done

PORT=${HAS_TEST_PORT:-18090}
TIMEOUT=${HAS_TEST_TIMEOUT:-240}
NAME=has-test-$$
VOL=has-test-$$
BASE=http://127.0.0.1:$PORT
API=$BASE/admin/api
WORK=$(mktemp -d)
JAR=$WORK/cookies
ADMIN=ci-admin
PASS=ci-password-0001
PASS2=ci-password-0002
ZIM=nhs.uk_en_medicines # content.conf'taki en küçük kayıtlardan / one of the smallest entries in content.conf

passed=0 failed=0
ok() { echo "ok   - $*"; passed=$((passed + 1)); }
bad() { echo "FAIL - $*"; failed=$((failed + 1)); }
check() { local d=$1; shift; if "$@" >/dev/null 2>&1; then ok "$d"; else bad "$d"; fi; }

cleanup() {
  docker logs "$NAME" >"$WORK/container.log" 2>&1 || true
  if [ "$failed" -gt 0 ]; then
    echo "--- konteyner kayıtları / container logs"; tail -n 80 "$WORK/container.log"
  fi
  if [ -n "${HAS_TEST_LOGS:-}" ]; then cp "$WORK/container.log" "$HAS_TEST_LOGS"; fi
  docker rm -f "$NAME" >/dev/null 2>&1
  docker volume rm "$VOL" >/dev/null 2>&1
  rm -rf "$WORK"
}
trap cleanup EXIT

# req YÖNTEM YOL [JSON] [curl seçenekleri] → STATUS, BODY / req METHOD PATH [JSON] [curl options] → STATUS, BODY
# NOJAR=1 req ...: çerezsiz, başka bir tarayıcı gibi / without cookies, like another browser
# CT=text/plain req ...: gövde türü / body content type
req() {
  local m=$1 p=$2 d=${3-} out
  local jar=(-b "$JAR" -c "$JAR")
  shift $(($# < 3 ? $# : 3))
  if [ "${NOJAR:-0}" = 1 ]; then jar=(); fi
  if [ -n "$d" ]; then
    out=$(curl -s -m 120 -X "$m" "${jar[@]}" -H "Content-Type: ${CT:-application/json}" --data "$d" "$@" -w '\n%{http_code}' "$API$p")
  else
    out=$(curl -s -m 120 -X "$m" "${jar[@]}" "$@" -w '\n%{http_code}' "$API$p")
  fi
  STATUS=${out##*$'\n'} BODY=${out%$'\n'*}
}
# expect AÇIKLAMA DURUM [METİN] / expect DESCRIPTION STATUS [TEXT]
expect() {
  if [ "$STATUS" = "$2" ] && { [ -z "${3-}" ] || [[ $BODY == *"$3"* ]]; }; then ok "$1"
  else bad "$1 (beklenen / expected $2 ${3-}; gelen / got $STATUS $BODY)"; fi
}
code() { curl -s -m 30 -o /dev/null -w '%{http_code}' "$@"; }
location() { curl -s -m 30 -o /dev/null -w '%header{location}' "$1"; }

wait_healthy() {
  local s
  for _ in $(seq 1 "$TIMEOUT"); do
    s=$(docker inspect -f '{{.State.Health.Status}}' "$NAME" 2>/dev/null)
    [ "$s" = healthy ] && return 0
    [ "$(docker inspect -f '{{.State.Running}}' "$NAME" 2>/dev/null)" = true ] || return 1
    sleep 1
  done
  return 1
}
# wait_job AD: iş bitene kadar bekler, çıkış kodu JOB_EXIT'te / waits for the job, exit code in JOB_EXIT
wait_job() {
  JOB_EXIT=""
  for _ in $(seq 1 900); do
    req GET /job
    [ "$STATUS" = 200 ] || return 1
    if [[ $BODY == *'"running":false'* ]]; then
      if [[ $BODY == *"\"name\":\"$1\""* ]]; then
        JOB_EXIT=$(sed -n 's/.*"exitCode":\(-\{0,1\}[0-9]*\).*/\1/p' <<<"$BODY")
      fi
      return 0
    fi
    sleep 2
  done
  return 1
}

# Sağlık kontrolü yalnız nginx'e bakar; panel QEMU'da birkaç saniye sonra açılabilir, kurulum kodunu bekle.
# Kayıt önce değişkene alınır (| grep -q + pipefail SIGPIPE'a takılabilir).
# The healthcheck only covers nginx; under QEMU the panel can start a few seconds later, so wait for the code.
# The log is captured first (| grep -q with pipefail can hit SIGPIPE).
setup_code_logged() {
  local logs
  for _ in $(seq 1 "$TIMEOUT"); do
    logs=$(docker logs "$NAME" 2>&1)
    [[ $logs == *'first-run setup code: '* ]] && return 0
    sleep 1
  done
  return 1
}
nosniff() { local h; h=$(curl -sI "$BASE/home/"); grep -qi '^x-content-type-options: nosniff' <<<"$h"; }
cookie_flags() { local c; c=$(grep -i '^set-cookie:' "$WORK/h"); [[ ${c,,} == *httponly* && ${c,,} == *samesite=strict* ]]; }

echo "# imaj / image: $IMAGE ${PLATFORM:+($PLATFORM)}"
docker volume create "$VOL" >/dev/null
run_args=(-d --name "$NAME" -p "127.0.0.1:$PORT:8080" -v "$VOL:/library"
  --read-only --tmpfs /tmp --cap-drop ALL --cap-add SETUID --cap-add SETGID --cap-add DAC_OVERRIDE
  --security-opt no-new-privileges:true --health-interval 3s --health-start-period 3s)
if [ -n "$PLATFORM" ]; then run_args+=(--platform "$PLATFORM"); fi
# Docker 29.4.2'nin varsayılan seccomp profili socketcall'u kapatıyor (moby/profiles#21, 29.4.3'te geri alındı);
# 32 bit x86'da Go ve kiwix-serve ağ çağrılarını onunla yapar. Güvenliği gevşetmek yerine nedeni söyleyip dur.
# Docker 29.4.2's default seccomp profile blocks socketcall (moby/profiles#21, reverted in 29.4.3); on 32-bit x86
# Go and kiwix-serve make their network calls through it. Say why and stop instead of weakening the hardening.
if [ "$PLATFORM" = linux/386 ] && [ "$(docker version -f '{{.Server.Version}}' 2>/dev/null)" = 29.4.2 ]; then
  bad "Docker 29.4.2 linux/386 çalıştıramaz, 29.4.3+ gerekir / cannot run linux/386, needs 29.4.3+ (moby/profiles#21)"
  exit 1
fi
if ! docker run "${run_args[@]}" "$IMAGE" >/dev/null; then
  bad "konteyner açılmadı / container did not start"; exit 1
fi

# ---------------------------------------------------------------- açılış / start-up
if wait_healthy; then ok "sağlık kontrolü / healthcheck: healthy"; else bad "sağlık kontrolü / healthcheck"; exit 1; fi
ok "mimari / architecture: $(docker exec "$NAME" uname -m)"
check "ilk kurulum kodu kayıtta / setup code in the log" setup_code_logged

# ---------------------------------------------------------------- ana sayfa ve Kiwix / homepage and Kiwix
for p in /home/ /home/acil.html /home/oku.html /home/services.json "/kiwix/?has=1" "/kiwix/catalog/v2/entries?count=-1" /admin/; do
  c=$(code "$BASE$p")
  if [ "$c" = 200 ]; then ok "GET $p"; else bad "GET $p → $c"; fi
done
check "/ → /home/" test "$(location "$BASE/")" = /home/
# Yönlendirme göreli olmalı: dışarıdaki port içerdekinden farklı olabilir (11-28 hatası).
# Redirects must be relative: the outside port can differ from the inside one (11-28 bug).
check "/home → /home/ (göreli / relative)" test "$(location "$BASE/home")" = /home/
check "/kiwix/ → HAS okuyucusu / reader" test "$(location "$BASE/kiwix/")" = "/home/oku.html#library"
s=$(curl -s "$BASE/home/services.json")
check "services.json: kiwix kurulu / installed" grep -q '"kiwix":{"installed":true' <<<"$s"
check "services.json: has-admin kurulu / installed" grep -q '"has-admin":{"installed":true' <<<"$s"
check "services.json: maps kurulu değil / not installed" grep -q '"maps":{"installed":false' <<<"$s"
check "nosniff başlığı / header" nosniff

# ---------------------------------------------------------------- ilk kurulum / first-run setup
req GET /session; expect "oturum: kurulum bekleniyor / session: setup pending" 200 '"setup":true'
req GET /status; expect "girişsiz durum reddedilir / status needs login" 401 login_required
CODE=$(docker logs "$NAME" 2>&1 | sed -n 's/.*first-run setup code: //p' | tail -1 | tr -d '\r')
check "setup-code komutu kayıttakiyle aynı / CLI matches the log" test "$(docker exec "$NAME" has-admin setup-code | tr -d '\r')" = "$CODE"
req POST /setup "{\"code\":\"yanlis\",\"user\":\"$ADMIN\",\"password\":\"$PASS\"}"; expect "yanlış kurulum kodu / wrong setup code" 403 wrong_setup_code
req POST /setup "{\"code\":\"$CODE\",\"user\":\"$ADMIN\",\"password\":\"kisa\"}"; expect "kısa şifre / short password" 400 short_password
req POST /setup "{\"code\":\"$CODE\",\"user\":\"$ADMIN\",\"password\":\"$PASS\"}" -D "$WORK/h"; expect "ilk kullanıcı / first user" 200 "\"user\":\"$ADMIN\""
check "çerez HttpOnly + SameSite=Strict / cookie flags" cookie_flags
req POST /setup "{\"code\":\"$CODE\",\"user\":\"x2\",\"password\":\"$PASS\"}"; expect "ikinci kurulum reddedilir / setup only once" 409 setup_done
req GET /session; expect "oturum açık / logged in" 200 "\"user\":\"$ADMIN\""
req GET /status; expect "durum / status" 200 '"content":['
check "users.json izni 600 / mode 600" test "$(docker exec "$NAME" stat -c %a /library/has-admin/users.json)" = 600

# ---------------------------------------------------------------- CSRF ve girdi / CSRF and input
CT=text/plain req POST /login "{\"user\":\"$ADMIN\",\"password\":\"$PASS\"}"; expect "JSON olmayan istek / non-JSON body" 415 json_required
req POST /login "{\"user\":\"$ADMIN\",\"password\":\"$PASS\"}" -H 'Sec-Fetch-Site: cross-site' -H 'Origin: http://evil.example'; expect "başka siteden istek / cross-site request" 403 cross_origin
# Tarayıcı kutuya başka ad/portla gelir (box.lan, yönlendirilmiş port): kabul edilmeli (11-28 hatası).
# The browser reaches the box by another name/port (box.lan, forwarded port): must be accepted (11-28 bug).
req POST /login "{\"user\":\"$ADMIN\",\"password\":\"$PASS\"}" -H 'Sec-Fetch-Site: same-origin' -H 'Origin: http://box.lan:8888'; expect "aynı site, başka ad/port / same-origin via another name and port" 200 "\"user\":\"$ADMIN\""
NOJAR=1 req POST /login "{\"user\":\"$ADMIN\",\"password\":\"yanlis-sifre-00\"}"; expect "yanlış şifre / wrong password" 401 wrong_login
req POST /download '{"prefixes":[]}'; expect "boş seçim / empty selection" 400 choose_content
req POST /download '{"prefixes":["../../etc/passwd"]}'; expect "listede olmayan içerik / not in content.conf" 400 not_in_list
req POST /delete "{\"file\":\"../users.json\",\"password\":\"$PASS\"}"; expect "geçersiz dosya adı / invalid file name" 400 invalid_file
req POST /delete '{"file":"yok.zim","password":"yanlis-sifre-00"}'; expect "silmede yanlış şifre / wrong password on delete" 403 wrong_password
req POST /delete "{\"file\":\"yok.zim\",\"password\":\"$PASS\"}"; expect "olmayan dosya / missing file" 404 file_not_found

# ---------------------------------------------------------------- indirme / download
if [ "$DOWNLOAD" = 1 ]; then
  req POST /download "{\"prefixes\":[\"$ZIM\"]}"; expect "indirme başladı / download started" 202 started
  wait_job download; check "indirme bitti / download finished (exit $JOB_EXIT)" test "$JOB_EXIT" = 0
  req GET /status; expect "ZIM ve .sha256 diskte / ZIM and .sha256 on disk" 200 '"sha256":true'
  F=$(grep -o "\"name\":\"${ZIM}_[^\"]*\.zim\"" <<<"$BODY" | head -1 | cut -d'"' -f4)
  found=0
  for _ in $(seq 1 30); do
    catalog=$(curl -s "$BASE/kiwix/catalog/v2/entries?count=-1")
    if [[ $catalog == *"$ZIM"* ]]; then found=1; break; fi
    sleep 1
  done
  check "Kiwix kataloğunda / in the Kiwix catalog: $F" test "$found" = 1
  req POST /verify '{}'; expect "doğrulama başladı / verify started" 202 started
  wait_job verify; check "doğrulama / verify (exit $JOB_EXIT)" test "$JOB_EXIT" = 0
  req POST /delete "{\"file\":\"$F\",\"password\":\"$PASS\"}"; expect "şifreyle silme / delete with password" 200 removed
  wait_job library
  req GET /status
  if [ -n "$F" ] && [[ $BODY != *"$F"* ]]; then ok "silinen dosya listede yok / deleted file gone"; else bad "silinen dosya / deleted file: '$F'"; fi
fi

# ---------------------------------------------------------------- yeniden başlatma / restart
docker restart "$NAME" >/dev/null
if wait_healthy; then ok "yeniden başlatma / restart: healthy"; else bad "yeniden başlatma / restart"; exit 1; fi
req GET /session; expect "oturum yeniden başlatmada kalır / session survives restart" 200 "\"user\":\"$ADMIN\""
NOJAR=1 req GET /session; expect "kullanıcı kalıcı / user persists" 200 '"setup":false'

# ---------------------------------------------------------------- komut satırından şifre / CLI password reset
# Çıktı önce değişkene alınır: doğrudan `| grep -q` ile pipefail, grep erken çıkınca docker exec'i SIGPIPE ile
# düşürüp yanlış hata verebiliyor (yavaş QEMU'da, arm/v6'da görüldü).
# The output is captured first: piping into `grep -q` with pipefail can kill docker exec with SIGPIPE when grep
# exits early, a false failure (seen under slow QEMU on arm/v6).
reset_out=$(printf '%s\n' "$PASS2" | docker exec -i "$NAME" has-admin reset-password "$ADMIN" --stdin 2>&1)
reset_rc=$?
if [ "$reset_rc" = 0 ] && [[ $reset_out == *'password changed'* ]]; then ok "reset-password --stdin"
else bad "reset-password --stdin (çıkış / exit $reset_rc: $reset_out)"; fi
req GET /session; expect "şifre değişince eski oturum kapanır / old session ends" 200 '"user":""'
NOJAR=1 req POST /login "{\"user\":\"$ADMIN\",\"password\":\"$PASS\"}"; expect "eski şifre geçmez / old password rejected" 401 wrong_login
req POST /login "{\"user\":\"$ADMIN\",\"password\":\"$PASS2\"}"; expect "yeni şifreyle giriş / login with new password" 200 "\"user\":\"$ADMIN\""
req POST /logout '{}'; expect "çıkış / logout" 200 '"ok":true'
req GET /status; expect "çıkıştan sonra durum kapalı / status closed after logout" 401 login_required

# ---------------------------------------------------------------- güvenlik / security
ps_out=$(docker exec "$NAME" ps -o user,args)
listen=$(docker exec "$NAME" netstat -ltn 2>/dev/null | awk 'NR>2 {print $4}')
# Süzme awk ile tek adımda: | grep -q zincirleri pipefail altında SIGPIPE'a takılabilir.
# QEMU altında ps ikinci sütunu {nginx} gösterir; desen bu yüzden başa sabitlenmez.
# Filtering in one awk step: | grep -q chains can hit SIGPIPE under pipefail.
# Under QEMU ps shows {nginx} in the second column, so the pattern is not anchored.
kiwix_not_root() { awk '$2 ~ /kiwix-serve/ {n++; if ($1 == "root") r++} END {exit !(n > 0 && r == 0)}' <<<"$ps_out"; }
nginx_not_root() { awk '$2 ~ /nginx/ {n++; if ($1 == "root") r++} END {exit !(n > 0 && r == 0)}' <<<"$ps_out"; }
only_8080_outside() {
  awk '/:8080$/ {p++; next} !/^127\.0\.0\.1:[0-9]+$/ {o++} END {exit !(p > 0 && o == 0)}' <<<"$listen"
}
root_fs_read_only() { ! docker exec "$NAME" touch /opt/has/yazilabilir 2>/dev/null; }
check "kiwix-serve root değil / not root" kiwix_not_root
check "nginx süreçleri root değil / nginx not root" nginx_not_root
check "yalnız 8080 dışa açık / only 8080 listens outside ($(echo $listen))" only_8080_outside
check "kök dosya sistemi salt okunur / read-only root fs" root_fs_read_only

# Panel durursa ana sayfa ve Kiwix açık kalmalı, panel kendiliğinden geri gelmeli.
# If the panel stops, the homepage and Kiwix must stay up and the panel must come back by itself.
docker exec "$NAME" pkill -x has-admin
sleep 2
check "panel durunca ana sayfa açık / homepage up while the panel is down" test "$(code "$BASE/home/")" = 200
check "panel durunca Kiwix açık / Kiwix up while the panel is down" test "$(code "$BASE/kiwix/?has=1")" = 200
back=0
for _ in $(seq 1 60); do
  if [ "$(code "$API/session")" = 200 ]; then back=1; break; fi
  sleep 1
done
check "panel kendiliğinden geri geldi / panel restarted by itself" test "$back" = 1

# Hatalı denemede bekleme (en sonda: bu adresi bir dakika kilitler).
# Growing wait after failed attempts (last: it locks this address for a minute).
for _ in 1 2 3 4 5; do NOJAR=1 req POST /login "{\"user\":\"$ADMIN\",\"password\":\"yanlis-sifre-00\"}"; done
NOJAR=1 req POST /login "{\"user\":\"$ADMIN\",\"password\":\"$PASS2\"}"; expect "5 hatadan sonra bekleme / wait after 5 failures" 429 too_many_attempts

# ---------------------------------------------------------------- özet / summary
size=$(docker image inspect "$IMAGE" -f '{{.Size}}' 2>/dev/null || echo 0)
versions=$(docker exec "$NAME" sh -c 'kiwix-serve --version 2>&1 | head -1; nginx -v 2>&1; echo "alpine $(cat /etc/alpine-release)"' | tr '\n' ' ')
echo "# boyut / size: $((size / 1000000)) MB · $versions"
echo "# sonuç / result: $passed ok, $failed hata / failed"
if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then
  {
    echo "### ${PLATFORM:-local}: $passed ok, $failed failed"
    echo "Image size $((size / 1000000)) MB · $versions"
  } >>"$GITHUB_STEP_SUMMARY"
fi
[ "$failed" = 0 ]
