#!/usr/bin/env bash
# web-unlock: read a public page through a cascade of layers, moving up only when the detector says BLOCKED.
#   L0 http (plain curl -> curl_cffi with a Chrome TLS identity, if the python found can import it)
#   L1 render (oc, if installed -> r.jina.ai -> Lightpanda -> Moli -> Obscura, each if installed
#              -> Scrapling headless -> Scrapling with a visible window, only when WEB_UNLOCK_HEADFUL=1 and a display exists -> Firecrawl, if installed)
#   Optional rungs: binaries come from PATH or WEB_UNLOCK_LIGHTPANDA / WEB_UNLOCK_MOLI / WEB_UNLOCK_OBSCURA;
#   WEB_UNLOCK_NO_<CURL_CFFI|OC|LIGHTPANDA|MOLI|OBSCURA|SCRAPLING|FIRECRAWL>=1 turns a rung off; WEB_UNLOCK_HEADFUL=1 turns the visible-window Scrapling rung ON (off by default).
#   A BLOCKED line ends with "| skipped: ..." naming each rung that did not run and why.
#   L2 unlock (a known route from sites.json -> Bright Data Web Unlocker, if keys are set)
# Usage: fetch.sh <url> [-o output] [--start L0|L1|L2] [--stop L0|L1|L2]
# Output: one line, "OK <layer> <file> <bytes>" or "BLOCKED <last layer> <reason>".
# The page body always goes to a file, never to the terminal.
# Exit code: 0 = OK, 2 = blocked, 1 = usage error or the output could not be written.
set -uo pipefail
# Find this script's real folder, following symlinks (readlink without -f works on macOS bash 3.2 too).
_self="$0"; _n=0
while [ -L "$_self" ] && [ $_n -lt 40 ]; do _n=$((_n+1)); _l="$(readlink "$_self")"; case "$_l" in /*) _self="$_l";; *) _self="$(dirname "$_self")/$_l";; esac; done
HERE="$(cd "$(dirname "$_self")" && pwd)"; SKILL="$(dirname "$HERE")"
usage() { echo "usage: fetch.sh <url> [-o output] [--start L0|L1|L2] [--stop L0|L1|L2]"; }
case "${1:-}" in ""|-h|--help) usage; [ -n "${1:-}" ] && exit 0; exit 1;; esac
URL="$1"; shift
OUT=""; START=L0; STOP=L2
while [ $# -gt 0 ]; do case "$1" in
  -o) OUT="$2"; shift 2;; --start) START="$2"; shift 2;; --stop) STOP="$2"; shift 2;;
  *) echo "fetch.sh: unknown option $1" >&2; usage >&2; exit 1;; esac; done

# Your folder ($WEB_UNLOCK_HOME, default ~/.config/web-unlock): optional env file with keys and settings
# (JINA_API_KEY, BRIGHTDATA_API_KEY, BRIGHTDATA_UNLOCKER_ZONE, WEB_UNLOCK_*), and your sites.json.
# shellcheck source=../lib/config.sh
. "$SKILL/lib/config.sh"
wu_load_env export
SITES="$(wu_sites)"
PY="$(command -v python3 || command -v python || true)"
command -v node >/dev/null || { echo "BLOCKED none node-missing | fetch.sh needs node on PATH for the block detector"; exit 2; }

HOST=$(printf '%s' "$URL" | sed -E 's#^[a-zA-Z]+://##; s#/.*##; s#:.*##; s#^www\.##' | tr 'A-Z' 'a-z')
SLUG=$(printf '%s' "$URL" | sed -E 's#^[a-zA-Z]+://##; s#[^A-Za-z0-9]+#-#g' | cut -c1-80)
TMP="${WEB_UNLOCK_TMP:-${TMPDIR:-/tmp}/web-unlock}"; mkdir -p "$TMP" 2>/dev/null
# /tmp can be shared between users: use the folder only if it is ours and not a symlink, and keep it private.
if [ -L "$TMP" ] || [ ! -d "$TMP" ] || [ ! -O "$TMP" ]; then
  echo "REFUSED: temp folder $TMP is a symlink, missing or owned by another user. Set WEB_UNLOCK_TMP to a folder of yours."; exit 1
fi
chmod 700 "$TMP" 2>/dev/null
# Work files go to a fresh folder per run: no file left by an earlier run (or planted) is ever read or written through.
WORK="$(mktemp -d "$TMP/run.XXXXXX")" || { echo "FAILED: cannot create a work folder in $TMP"; exit 1; }
trap 'rm -rf "$WORK"' EXIT
OUT_GIVEN=0; [ -n "$OUT" ] && OUT_GIVEN=1
OUT="${OUT:-$TMP/$SLUG.md}"
mkdir -p "$(dirname "$OUT")" 2>/dev/null
UA="${WEB_UNLOCK_UA:-Mozilla/5.0 (Macintosh; Intel Mac OS X 14_0) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/140.0.0.0 Safari/537.36}"
LANG_HDR="${WEB_UNLOCK_ACCEPT_LANGUAGE:-en-US,en;q=0.9}"
ge() { [ "${1#L}" -ge "${2#L}" ]; }  # ge L1 L0 -> true
size() { wc -c < "$1" | tr -d ' '; }
LAST="none"; REASON=""
deliver() { # $1 work file, $2 destination: copy or fail loudly (never "OK" for a file that is not there)
  cp "$1" "$2" 2>/dev/null || { echo "FAILED $LAST cannot write $2"; exit 1; }
}
SKIPPED=""
skip() { SKIPPED="${SKIPPED:+$SKIPPED, }$1 ($2)"; }  # $1 rung, $2 why it did not run
skipnote() { [ -n "$SKIPPED" ] && printf ' | skipped: %s' "$SKIPPED"; return 0; }
TO="$(command -v timeout || command -v gtimeout || true)"  # caps each rung below when a timeout tool exists
# Seconds per optional rung (oc, curl_cffi, Lightpanda, Moli, Obscura, each Scrapling run, Firecrawl): whole seconds,
# 10 to 3600; anything else ("90s", "5", empty) falls back to 60. Worst case with every rung installed and blocked:
# 30 s (curl) + 60 s (r.jina.ai) + 90 s (Bright Data) + 8 x WEB_UNLOCK_RUNG_TIMEOUT, about 11 minutes at 60.
RUNG_TIMEOUT="${WEB_UNLOCK_RUNG_TIMEOUT:-60}"
case "$RUNG_TIMEOUT" in ''|*[!0-9]*|?????*) RUNG_TIMEOUT=60;; esac
RUNG_TIMEOUT=$((10#$RUNG_TIMEOUT)); { [ "$RUNG_TIMEOUT" -ge 10 ] && [ "$RUNG_TIMEOUT" -le 3600 ]; } || RUNG_TIMEOUT=60
opt_bin() { # $1 binary name, $2 override from env -> prints the path if it is an executable file
  if [ -n "$2" ]; then [ -f "$2" ] && [ -x "$2" ] && printf '%s' "$2"; else command -v "$1" 2>/dev/null; fi
}
html_dst() { # engines that save raw HTML: the default name (.md) gets .html, an -o you passed is used as is
  if [ "$OUT_GIVEN" = 1 ]; then printf '%s' "$OUT"; else printf '%s' "${OUT%.md}.html"; fi
}
check() { # $1 file, $2 optional HTTP status -> 0 if the page is OK
  local r rc; r=$(node "$HERE/blocked" "$1" ${2:+--status "$2"} --expect-page 2>/dev/null); rc=$?
  REASON="$r"; return $rc
}

# L0: plain HTTP
if ge L0 "$START" && ge "$STOP" L0; then
  LAST=L0-curl; f="$WORK/L0.html"; rm -f "$f"
  code=$(curl -sL --compressed -A "$UA" -H "Accept-Language: $LANG_HDR" --max-time 30 -o "$f" -w '%{http_code}' "$URL" 2>/dev/null); crc=$?
  [ $crc -eq 0 ] || code=000
  # Only a complete transfer with a 2xx/3xx status is a page; an error page (404, 500...) moves on like a block.
  case "$code" in 2??|3??) ;; *) [ "$code" = 000 ] && REASON="BLOCKED:curl-failed (exit $crc)" || REASON="BLOCKED:http-$code";; esac
  if [ $crc -eq 0 ] && case "$code" in 2??|3??) true;; *) false;; esac && [ -s "$f" ] && check "$f" "$code"; then
    # The default name ends in .md; plain HTTP gives HTML, so it gets .html (html_dst). An -o you passed is used as is.
    dst="$(html_dst)"
    deliver "$f" "$dst"; echo "OK L0-curl $dst $(size "$f") http=$code"; exit 0
  fi
  # curl_cffi: same request with a Chrome TLS/HTTP2 identity (only if the python found can import it). No User-Agent
  # is passed: impersonate="chrome" sends the one that matches its TLS fingerprint.
  if [ "${WEB_UNLOCK_NO_CURL_CFFI:-0}" = 1 ]; then skip curl_cffi "WEB_UNLOCK_NO_CURL_CFFI=1"
  elif [ -z "$PY" ]; then skip curl_cffi "no python on PATH"
  elif ! "$PY" -c 'import curl_cffi' >/dev/null 2>&1; then skip curl_cffi "python package curl_cffi not importable by $PY"
  else
    LAST=L0-curl_cffi; f="$WORK/L0.cffi.html"; rm -f "$f"
    code=$(${TO:+$TO $RUNG_TIMEOUT} "$PY" -c '
import sys
from curl_cffi import requests
url, out, lang = sys.argv[1:4]
r = requests.get(url, impersonate="chrome", headers={"Accept-Language": lang}, timeout=30, allow_redirects=True, max_redirects=10)
open(out, "wb").write(r.content)
print(r.status_code)
' "$URL" "$f" "$LANG_HDR" 2>/dev/null | tail -n 1)
    [ -n "$code" ] || code=000
    case "$code" in 2??|3??) ;; *) [ "$code" = 000 ] && REASON="BLOCKED:curl_cffi-failed" || REASON="BLOCKED:http-$code";; esac
    if case "$code" in 2??|3??) true;; *) false;; esac && [ -s "$f" ] && check "$f" "$code"; then
      dst="$(html_dst)"
      deliver "$f" "$dst"; echo "OK L0-curl_cffi $dst $(size "$f") http=$code"; exit 0
    fi
  fi
fi

# L1: render. oc (only-cli, free, local, Chrome TLS identity; if installed), then r.jina.ai (free), then the optional
# local engines (Lightpanda, Moli, Obscura), then Scrapling headless and with a visible window (free, local),
# then Firecrawl (paid credits). Every optional rung that does not run is named in the BLOCKED line.
if ge L1 "$START" && ge "$STOP" L1; then
  if [ "${WEB_UNLOCK_NO_OC:-0}" = 1 ]; then skip oc "WEB_UNLOCK_NO_OC=1"
  elif ! command -v oc >/dev/null 2>&1; then skip oc "not installed"
  elif ! oc --help 2>/dev/null | grep -q 'oc open'; then skip oc "installed but not the only-cli oc"
  else
    LAST=L1-oc; f="$WORK/L1.oc.md"
    OC_HOME="$TMP/oc-home" ${TO:+$TO $RUNG_TIMEOUT} oc raw "$URL" >"$f" 2>"$WORK/oc.err"; ocrc=$?
    if [ "$ocrc" -eq 0 ] && [ -s "$f" ] && check "$f"; then deliver "$f" "$OUT"; echo "OK L1-oc $OUT $(size "$f")"; exit 0; fi
    [ "$ocrc" -eq 2 ] && REASON="BLOCKED:oc-no-readable-text (JavaScript-only page, challenge or wall)"
  fi
  LAST=L1-jina; f="$WORK/L1.jina.md"; rm -f "$f"
  # API keys go to curl via stdin (--config -), never on the command line (visible in ps).
  { [ -n "${JINA_API_KEY:-}" ] && printf 'header = "Authorization: Bearer %s"\n' "$JINA_API_KEY"; :; } | curl -s --config - --max-time 60 -o "$f" -H "Accept: text/markdown" "https://r.jina.ai/$URL" 2>/dev/null; crc=${PIPESTATUS[1]:-$?}
  if [ $crc -eq 0 ] && [ -s "$f" ] && check "$f"; then deliver "$f" "$OUT"; echo "OK L1-jina $OUT $(size "$f")"; exit 0; fi

  # Lightpanda: it refuses any User-Agent containing "Mozilla", so no UA is passed.
  if [ "${WEB_UNLOCK_NO_LIGHTPANDA:-0}" = 1 ]; then skip lightpanda "WEB_UNLOCK_NO_LIGHTPANDA=1"
  elif ! LPB="$(opt_bin lightpanda "${WEB_UNLOCK_LIGHTPANDA:-}")" || [ -z "$LPB" ]; then skip lightpanda "not installed (PATH or WEB_UNLOCK_LIGHTPANDA)"
  else
    LAST=L1-lightpanda; f="$WORK/L1.lp.md"; rm -f "$f"
    ${TO:+$TO $RUNG_TIMEOUT} "$LPB" fetch --dump markdown "$URL" >"$f" 2>"$WORK/lp.err" || true
    if [ -s "$f" ] && check "$f"; then deliver "$f" "$OUT"; echo "OK L1-lightpanda $OUT $(size "$f")"; exit 0; fi
  fi
  # Moli
  if [ "${WEB_UNLOCK_NO_MOLI:-0}" = 1 ]; then skip moli "WEB_UNLOCK_NO_MOLI=1"
  elif ! MOB="$(opt_bin moli "${WEB_UNLOCK_MOLI:-}")" || [ -z "$MOB" ]; then skip moli "not installed (PATH or WEB_UNLOCK_MOLI)"
  else
    LAST=L1-moli; f="$WORK/L1.moli.html"; rm -f "$f"
    ${TO:+$TO $RUNG_TIMEOUT} "$MOB" fetch --dump html --wait "done" -t $(( (RUNG_TIMEOUT - 5) * 1000 )) -A "$UA" -H "Accept-Language: $LANG_HDR" "$URL" >"$f" 2>"$WORK/moli.err" || true
    if [ -s "$f" ] && check "$f"; then dst="$(html_dst)"; deliver "$f" "$dst"; echo "OK L1-moli $dst $(size "$f")"; exit 0; fi
  fi
  # Obscura
  if [ "${WEB_UNLOCK_NO_OBSCURA:-0}" = 1 ]; then skip obscura "WEB_UNLOCK_NO_OBSCURA=1"
  elif ! OBB="$(opt_bin obscura "${WEB_UNLOCK_OBSCURA:-}")" || [ -z "$OBB" ]; then skip obscura "not installed (PATH or WEB_UNLOCK_OBSCURA)"
  else
    LAST=L1-obscura; f="$WORK/L1.obscura.html"; rm -f "$f"
    ${TO:+$TO $RUNG_TIMEOUT} "$OBB" fetch --stealth --dump html --timeout $((RUNG_TIMEOUT - 5)) -q --user-agent "$UA" "$URL" >"$f" 2>"$WORK/obscura.err" || true
    if [ -s "$f" ] && check "$f"; then dst="$(html_dst)"; deliver "$f" "$dst"; echo "OK L1-obscura $dst $(size "$f")"; exit 0; fi
  fi

  if [ "${WEB_UNLOCK_NO_SCRAPLING:-0}" = 1 ]; then skip scrapling "WEB_UNLOCK_NO_SCRAPLING=1"; skip "headed Scrapling" "WEB_UNLOCK_NO_SCRAPLING=1"
  elif ! command -v scrapling >/dev/null; then skip scrapling "not installed"; skip "headed Scrapling" "not installed"
  else
    LAST=L1-scrapling; f="$WORK/L1.scrapling.md"; rm -f "$f"
    ${TO:+$TO $RUNG_TIMEOUT} scrapling extract fetch "$URL" "$f" --solve-cloudflare >"$WORK/scrapling.log" 2>&1 || true
    if [ -s "$f" ] && check "$f"; then deliver "$f" "$OUT"; echo "OK L1-scrapling $OUT $(size "$f")"; exit 0; fi
    # Opt-in (WEB_UNLOCK_HEADFUL=1): same tool with a visible browser window on the screen (it closes by itself): passes some Cloudflare Turnstile / Imperva pages
    # the headless run fails. Needs a display: macOS, or DISPLAY / WAYLAND_DISPLAY set.
    if [ "${WEB_UNLOCK_HEADFUL:-0}" != 1 ]; then skip "headed Scrapling" "set WEB_UNLOCK_HEADFUL=1"
    elif [ "$(uname -s 2>/dev/null)" != Darwin ] && [ -z "${DISPLAY:-}" ] && [ -z "${WAYLAND_DISPLAY:-}" ]; then skip "headed Scrapling" "no display (DISPLAY/WAYLAND_DISPLAY unset)"
    else
      LAST=L1-scrapling-headed; f="$WORK/L1.scrapling-headed.md"; rm -f "$f"
      ${TO:+$TO $RUNG_TIMEOUT} scrapling extract fetch "$URL" "$f" --solve-cloudflare --no-headless >"$WORK/scrapling-headed.log" 2>&1 || true
      if [ -s "$f" ] && check "$f"; then deliver "$f" "$OUT"; echo "OK L1-scrapling-headed $OUT $(size "$f")"; exit 0; fi
    fi
  fi
  if [ "${WEB_UNLOCK_NO_FIRECRAWL:-0}" = 1 ]; then skip firecrawl "WEB_UNLOCK_NO_FIRECRAWL=1"
  elif ! command -v firecrawl >/dev/null; then skip firecrawl "not installed"
  else
    LAST=L1-firecrawl; f="$WORK/L1.fc.md"; rm -f "$f"
    ${TO:+$TO $RUNG_TIMEOUT} firecrawl scrape "$URL" --format markdown --only-main-content -o "$f" >/dev/null 2>"$WORK/fc.err" || true
    if [ -s "$f" ] && check "$f"; then deliver "$f" "$OUT"; echo "OK L1-firecrawl $OUT $(size "$f")"; exit 0; fi
    grep -qi "do not support\|no longer supported" "$WORK/fc.err" 2>/dev/null && REASON="BLOCKED:provider-refused (firecrawl)"
  fi
fi

# L2: unlock. A route that already worked for this host (registry: bundled + yours), else Bright Data.
if ge L2 "$START" && ge "$STOP" L2; then
  KNOWN=$(wu_registry route "$HOST" 2>/dev/null)  # the bundled registry with yours on top
  if [ -n "$KNOWN" ]; then
    echo "BLOCKED $LAST ${REASON:-blocked} | L2: use the known route for $HOST -> $KNOWN$(skipnote)"; exit 2
  fi
  if [ -n "${BRIGHTDATA_API_KEY:-}" ] && [ -n "${BRIGHTDATA_UNLOCKER_ZONE:-}" ]; then
    LAST=L2-brightdata; f="$WORK/L2.bd.md"; rm -f "$f"
    # Built by node so quotes or backslashes in the URL or zone cannot break the JSON.
    BODY=$(node -e 'console.log(JSON.stringify({zone:process.argv[1],url:process.argv[2],format:"raw",data_format:"markdown"}))' "$BRIGHTDATA_UNLOCKER_ZONE" "$URL")
    printf 'header = "Authorization: Bearer %s"\n' "$BRIGHTDATA_API_KEY" | curl -s --config - --max-time 90 -o "$f" -X POST "https://api.brightdata.com/request" \
      -H "Content-Type: application/json" \
      -d "$BODY" 2>/dev/null; crc=$?
    if [ $crc -eq 0 ] && [ -s "$f" ] && check "$f"; then deliver "$f" "$OUT"; echo "OK L2-brightdata $OUT $(size "$f")"; exit 0; fi
  else
    echo "BLOCKED $LAST ${REASON:-blocked} | L2 unavailable: no route for $HOST in the registry ($SITES over the bundled one) and no BRIGHTDATA_API_KEY/BRIGHTDATA_UNLOCKER_ZONE in $ENV_FILE. Next: a site-specific scraper or API, or a real headed browser (bin/chrome-real.sh + bin/cdp.mjs).$(skipnote)"; exit 2
  fi
fi
echo "BLOCKED $LAST ${REASON:-blocked}$(skipnote)"; exit 2
