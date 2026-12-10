#!/usr/bin/env bash
# web-unlock: read a public page through a cascade of layers, moving up only when the detector says BLOCKED.
#   L0 http (plain curl -> curl_cffi with a Chrome TLS identity, if the python found can import it)
#   L1 render (oc, if installed -> r.jina.ai -> Lightpanda -> Moli -> Obscura -> Firecrawl Local, each if installed
#              -> Scrapling headless -> Scrapling with a visible window, only when WEB_UNLOCK_HEADFUL=1 and a display exists -> Firecrawl, if installed)
#   Optional rungs: binaries come from PATH or WEB_UNLOCK_LIGHTPANDA / WEB_UNLOCK_MOLI / WEB_UNLOCK_OBSCURA / WEB_UNLOCK_FIRECRAWL_LOCAL;
#   WEB_UNLOCK_NO_<CURL_CFFI|OC|LIGHTPANDA|MOLI|OBSCURA|FIRECRAWL_LOCAL|SCRAPLING|FIRECRAWL>=1 turns a rung off; WEB_UNLOCK_HEADFUL=1 turns the visible-window Scrapling rung ON (off by default).
#   A BLOCKED line ends with "| skipped: ..." naming each rung that did not run and why.
#   L2 unlock (a known route from sites.json -> Bright Data Web Unlocker, if keys are set)
# Usage: fetch.sh <url> [-o output] [--start L0|L1|L2] [--stop L0|L1|L2]
# Output: one line, "OK <layer> <file> <bytes>" or "BLOCKED <last layer> <reason>".
# The page body always goes to a file, never to the terminal.
# Exit code: 0 = OK, 2 = blocked, 1 = usage error or the output could not be written.
#
# Optional server mode (off unless WEB_UNLOCK_REMOTE or WEB_UNLOCK_PROXY is set; off = everything above, unchanged):
#   pass 1  the L0-L1 ladder on your server over ssh (WEB_UNLOCK_REMOTE)
#   pass 2  curl, curl_cffi and Scrapling through a proxy: on the server (WEB_UNLOCK_REMOTE_PROXY) or here
#           (WEB_UNLOCK_PROXY), at most WEB_UNLOCK_PROXY_LIMIT passes per host per hour
#   pass 3  the L0-L1 ladder on this computer: after a real block on the server only if WEB_UNLOCK_REMOTE_LOCAL=1
#           (default); always when the server could not be reached or failed
#   pass 4  L2 on this computer (keys never leave it)
#   Each pass gets WEB_UNLOCK_PASS_BUDGET seconds (30). Only http(s) URLs. An OK line ends with via=remote,
#   via=remote+proxy, via=local or via=local+proxy. A pass that failed for another reason than the site (ssh,
#   timeout, busy server, proxy down) is never a block: when no pass reached a real block, the line is
#   "FAILED ... (infra)" with exit code 1. A sites.json entry with "via": "proxy" starts at the proxy pass.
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
if ! command -v node >/dev/null; then
  # Server mode (or a pass of it): a missing tool is the machine's fault, not the site's.
  if [ -n "${WEB_UNLOCK_ROLE:-}${WEB_UNLOCK_REMOTE:-}${WEB_UNLOCK_PROXY:-}" ]; then echo "FAILED none node-missing: fetch.sh needs node on PATH for the block detector (infra)"; exit 1; fi
  echo "BLOCKED none node-missing | fetch.sh needs node on PATH for the block detector"; exit 2
fi
# Server mode. ROLE is empty for you; "runner" on a server running a pass for you; "pass" for a pass this script
# starts on this computer. The _WU_* values are set only by those passes, never by you.
ROLE="${WEB_UNLOCK_ROLE:-}"
[ -z "$ROLE" ] && unset _WU_PROXY _WU_DEADLINE _WU_LOCK _WU_MAXBYTES
_WU_PROXY="${_WU_PROXY:-}"
MODE=0
if [ -z "$ROLE" ] && { [ -n "${WEB_UNLOCK_REMOTE:-}" ] || [ -n "${WEB_UNLOCK_PROXY:-}" ]; }; then MODE=1; fi
if [ "$MODE" = 1 ] || [ -n "$ROLE" ]; then
  # Only http:// and https://: file://, gopher:// and the rest are refused before anything runs.
  if printf '%s' "$URL" | LC_ALL=C grep -q '[[:cntrl:]]'; then echo "REFUSED: the URL has control characters"; exit 1; fi
  case "$URL" in [hH][tT][tT][pP]://?*|[hH][tT][tT][pP][sS]://?*) ;; *) echo "REFUSED: only http:// and https:// URLs (server or proxy mode is on)"; exit 1;; esac
fi
if [ -n "$_WU_PROXY" ]; then
  # Proxy pass: curl and curl_cffi take the proxy from the environment, not the command line.
  export http_proxy="$_WU_PROXY" https_proxy="$_WU_PROXY" HTTPS_PROXY="$_WU_PROXY" _WU_PROXY
  unset no_proxy NO_PROXY ALL_PROXY all_proxy
fi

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
REACHED=0  # server mode: 1 once a step got an HTTP status or a detector verdict (the site answered)
check() { # $1 file, $2 optional HTTP status -> 0 if the page is OK
  local r rc; r=$(node "$HERE/blocked" "$1" ${2:+--status "$2"} --expect-page 2>/dev/null 9>&-); rc=$?
  REASON="$r"; REACHED=1; return $rc
}
# Time budget of a pass (server mode only; without _WU_DEADLINE these change nothing).
cap() { # $1 seconds -> $1, or the time left in this pass when that is less
  if [ -n "${_WU_DEADLINE:-}" ]; then local l=$(( _WU_DEADLINE - $(date +%s) )); [ "$l" -lt "$1" ] && { [ "$l" -lt 6 ] && l=6; printf '%s' "$l"; return; }; fi
  printf '%s' "$1"
}
out_of_time() { [ -n "${_WU_DEADLINE:-}" ] && [ $(( _WU_DEADLINE - $(date +%s) )) -lt 6 ]; }
PROXY_ONLY="proxy pass: curl, curl_cffi and Scrapling only"
SLOT=0
SLOT_WAIT=10
# One browser at a time on a shared server (_WU_LOCK). Waits at most SLOT_WAIT seconds (less if the pass has less
# left); if the slot stays taken (the logged-in Chrome holds it while it runs), returns 1 and the caller skips
# only that browser rung, with a note. Every rung runs with 9>&- so no browser it starts keeps the slot.
browser_slot() {
  [ -n "${_WU_LOCK:-}" ] || return 0
  case "$SLOT" in 1) return 0;; busy) return 1;; esac
  command -v flock >/dev/null 2>&1 || return 0
  exec 9>>"$_WU_LOCK" 2>/dev/null || return 0
  local w="$SLOT_WAIT" l; if [ -n "${_WU_DEADLINE:-}" ]; then l=$(( _WU_DEADLINE - $(date +%s) - 6 )); [ "$l" -lt "$w" ] && w="$l"; fi
  [ "$w" -lt 1 ] && w=1
  if flock -w "$w" 9; then SLOT=1; return 0; fi
  exec 9>&-; SLOT=busy; return 1
}
SLOT_BUSY="browser slot busy on the server"

# Server mode: passes 1-3 (see the top of this file). Off (MODE=0): nothing here runs and the ladder below is the
# same as without server mode. On: the passes cover L0-L1, and what is left below is L2, on this computer.
BW=BLOCKED; BX=2; VIA_L2=""; PASSES=""
passnote() { [ -n "$PASSES" ] && printf ' | passes: %s' "$PASSES"; return 0; }
if [ "$MODE" = 1 ]; then
  # shellcheck source=../lib/remote.sh
  . "$SKILL/lib/remote.sh"
  VIA_L2=" via=local"
  SRV="${WEB_UNLOCK_REMOTE:-}"
  if [ -n "$SRV" ] && ! wu_remote_ok; then echo "REFUSED: WEB_UNLOCK_REMOTE must be an ssh host name (no spaces, not starting with -)"; exit 1; fi
  BUDGET="${WEB_UNLOCK_PASS_BUDGET:-30}"; case "$BUDGET" in ''|*[!0-9]*) BUDGET=30;; esac; [ "$BUDGET" -lt 5 ] && BUDGET=5
  PSTOP="$STOP"; ge "$PSTOP" L2 && PSTOP=L1
  UP=1; SAID=0; CHILD_SKIPS=""
  addpass() { PASSES="${PASSES:+$PASSES, }$1"; }
  px_where() { # where the proxy pass runs now: remote, local, or nothing
    if [ -n "$SRV" ] && [ -n "${WEB_UNLOCK_REMOTE_PROXY:-}" ] && [ "$UP" = 1 ]; then echo remote
    elif [ -n "${WEB_UNLOCK_PROXY:-}" ]; then echo local; fi
  }
  deliver_pass() { # $1 body, $2 layer, $3 extra fields, $4 via
    local dst
    if [ "$OUT_GIVEN" = 1 ]; then dst="$OUT"; else case "$2" in L0-*|L1-moli|L1-obscura) dst="${OUT%.md}.html";; *) dst="$OUT";; esac; fi
    LAST="$2"; deliver "$1" "$dst"; echo "OK $2 $dst $(size "$1")${3:+ $3} via=$4"; exit 0
  }
  local_pass() { # $1 proxy or "", $2 body file -> RP_* as wu_remote_pass sets them
    local line rc rest
    RP_STATE=infra RP_STATUS="" RP_LAYER="" RP_EXTRA="" RP_NOTE=""
    # The proxy (maybe with a password) goes in the environment of a subshell, never on a command line (ps).
    line="$(WEB_UNLOCK_ROLE=pass; _WU_PROXY="$1"; _WU_DEADLINE=$(( $(date +%s) + BUDGET ))
      export WEB_UNLOCK_ROLE _WU_PROXY _WU_DEADLINE
      wu_timeout $((BUDGET + 5)) bash "$HERE/fetch.sh" "$URL" -o "$2" --start "$START" --stop "$PSTOP" 2>/dev/null)"; rc=$?
    line="${line##*$'\n'}"
    case "$rc:$line" in
      "0:OK "*) rest="${line#OK }"; RP_LAYER="${rest%% *}"; rest="${rest#"$RP_LAYER"}"; rest="${rest# }"; rest="${rest#"$2"}"; rest="${rest# }"
                [ "$rest" != "${rest%% *}" ] && RP_EXTRA="${rest#* }"
                [ -s "$2" ] && RP_STATE=ok || RP_NOTE="no page file" ;;
      "2:BLOCKED "*) RP_STATE=blocked; RP_STATUS="$line" ;;
      *":FAILED "*) RP_NOTE="${line#FAILED }"; RP_NOTE="${RP_NOTE% (infra)}" ;;
      124:*) RP_NOTE="no result within ${BUDGET}s" ;;
      *) RP_NOTE="exit $rc: $(printf '%s' "$line" | cut -c1-100)" ;;
    esac
  }
  took_block() { # $1 pass name: a real block, from the BLOCKED line in RP_STATUS
    local rest="${RP_STATUS#BLOCKED }"
    LAST="${rest%% *}"; rest="${rest#"$LAST"}"; rest="${rest# }"
    REASON="${rest%% | skipped: *}"; CHILD_SKIPS=""
    case "$rest" in *" | skipped: "*) CHILD_SKIPS="${rest#* | skipped: }";; esac
    BW=BLOCKED; BX=2; addpass "$1 blocked ($LAST)"
  }
  run_pass() { # $1 remote|proxy|local
    local via where b
    case "$1" in
      remote) b="$WORK/pass.remote"; wu_remote_pass "$URL" "" "$BUDGET" "$START" "$PSTOP" "$b" "$WORK"; via=remote ;;
      proxy)
        where="$(px_where)"
        if [ -z "$where" ]; then
          if [ -n "$SRV" ] && [ -n "${WEB_UNLOCK_REMOTE_PROXY:-}" ]; then skip proxy "the server could not be reached"
          else skip proxy "not set: WEB_UNLOCK_REMOTE_PROXY or WEB_UNLOCK_PROXY"; fi
          return 0
        fi
        if ! wu_proxy_room "$TMP" "$HOST"; then skip proxy "limit of $(wu_proxy_limit)/h for $HOST reached"; return 0; fi
        b="$WORK/pass.proxy"
        if [ "$where" = remote ]; then wu_remote_pass "$URL" "$WEB_UNLOCK_REMOTE_PROXY" "$BUDGET" "$START" "$PSTOP" "$b" "$WORK"; via=remote+proxy
        else local_pass "$WEB_UNLOCK_PROXY" "$b"; via=local+proxy; fi
        case "$RP_STATE:$RP_NOTE" in down:*|*:proxy-down*|*:proxy-auth*) ;; *) wu_proxy_used "$TMP" "$HOST";; esac ;;
      local)
        if [ -n "$SRV" ] && [ "$SAID" = 1 ] && [ "${WEB_UNLOCK_REMOTE_LOCAL:-1}" = 0 ]; then
          skip computer "WEB_UNLOCK_REMOTE_LOCAL=0 and the server got a real block"; return 0
        fi
        b="$WORK/pass.local"; local_pass "" "$b"; via=local ;;
    esac
    case "$RP_STATE" in
      ok) deliver_pass "$b" "$RP_LAYER" "$RP_EXTRA" "$via" ;;
      blocked) case "$via" in remote*) SAID=1;; esac; took_block "$1" ;;
      down) UP=0; skip remote "$RP_NOTE"; addpass "$1 unreachable" ;;
      *) skip "$1" "$RP_NOTE"; addpass "$1 failed (infra)" ;;
    esac
  }
  if ! ge "$START" L2; then
    BW=FAILED; BX=1        # until a pass reaches a real block: then BLOCKED, exit 2 (--start L2 runs no pass)
    if [ -n "$SRV" ]; then ORDER="remote proxy local"; else ORDER="local proxy"; fi
    if [ "$(wu_registry via "$HOST" 2>/dev/null)" = proxy ] && [ -n "$(px_where)" ] && wu_proxy_room "$TMP" "$HOST"; then
      ORDER="proxy local"; [ -n "$SRV" ] && skip remote "sites.json says via=proxy for $HOST"
    fi
    for p in $ORDER; do run_pass "$p"; done
    [ -n "$CHILD_SKIPS" ] && SKIPPED="${SKIPPED:+$SKIPPED, }$CHILD_SKIPS"
    if [ "$BW" = FAILED ]; then LAST=passes; REASON="no pass reached the site (infra)"; fi
    START=L2
  fi
fi

# L0: plain HTTP
if ge L0 "$START" && ge "$STOP" L0; then
  LAST=L0-curl; f="$WORK/L0.html"; rm -f "$f"
  cw='%{http_code}'; [ -n "$_WU_PROXY" ] && cw='%{http_code} %{http_connect}'
  code=$(curl -sL --compressed -A "$UA" -H "Accept-Language: $LANG_HDR" --max-time "$(cap 30)" ${_WU_MAXBYTES:+--max-filesize "$_WU_MAXBYTES"} -o "$f" -w "$cw" "$URL" 2>/dev/null); crc=$?
  if [ -n "$_WU_PROXY" ]; then
    pc=""; case "$code" in *" "*) pc="${code#* }"; code="${code%% *}";; esac
    # The proxy wants a (different) user and password: the proxy's answer, not the site's.
    if [ "$pc" = 407 ] || [ "$code" = 407 ]; then echo "FAILED proxy-auth (the proxy answered 407) (infra)"; exit 1; fi
    # The proxy itself is down (or refused the tunnel): stop this pass now, it is not the site's answer.
    case "$crc" in 5|7|56|97) echo "FAILED proxy-down (curl exit $crc) (infra)"; exit 1;; esac
    case "$pc" in 502|503|504) echo "FAILED proxy-down (the proxy answered $pc) (infra)"; exit 1;; esac
  fi
  case "$code" in [1-5][0-9][0-9]) REACHED=1;; esac   # the site sent a status (even if the transfer broke)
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
  elif out_of_time; then skip curl_cffi "pass time budget used up"
  elif [ -z "$PY" ]; then skip curl_cffi "no python on PATH"
  elif ! "$PY" -c 'import curl_cffi' >/dev/null 2>&1; then skip curl_cffi "python package curl_cffi not importable by $PY"
  else
    LAST=L0-curl_cffi; f="$WORK/L0.cffi.html"; rm -f "$f"
    code=$(${TO:+$TO $(cap "$RUNG_TIMEOUT")} "$PY" -c '
import os, sys
from curl_cffi import requests
url, out, lang = sys.argv[1:4]
kw = {}
p = os.environ.get("_WU_PROXY")  # proxy pass only: from the environment, never the command line
if p:
    kw["proxies"] = {"http": p, "https": p}
lim = int(os.environ.get("_WU_MAXBYTES") or 0)  # server only: stop reading past this size
if lim:
    r = requests.get(url, impersonate="chrome", headers={"Accept-Language": lang}, timeout=30, allow_redirects=True, max_redirects=10, stream=True, **kw)
    body, n = [], 0
    for c in r.iter_content():
        n += len(c)
        if n > lim:
            print("000")
            sys.exit(0)
        body.append(c)
    open(out, "wb").write(b"".join(body))
else:
    r = requests.get(url, impersonate="chrome", headers={"Accept-Language": lang}, timeout=30, allow_redirects=True, max_redirects=10, **kw)
    open(out, "wb").write(r.content)
print(r.status_code)
' "$URL" "$f" "$LANG_HDR" 2>/dev/null | tail -n 1)
    [ -n "$code" ] || code=000
    if [ -n "$_WU_PROXY" ] && [ "$code" = 407 ]; then echo "FAILED proxy-auth (the proxy answered 407) (infra)"; exit 1; fi
    case "$code" in [1-5][0-9][0-9]) REACHED=1;; esac
    case "$code" in 2??|3??) ;; *) [ "$code" = 000 ] && REASON="BLOCKED:curl_cffi-failed" || REASON="BLOCKED:http-$code";; esac
    if case "$code" in 2??|3??) true;; *) false;; esac && [ -s "$f" ] && check "$f" "$code"; then
      dst="$(html_dst)"
      deliver "$f" "$dst"; echo "OK L0-curl_cffi $dst $(size "$f") http=$code"; exit 0
    fi
  fi
fi

# L1: render. oc (only-cli, free, local, Chrome TLS identity; if installed), then r.jina.ai (free), then the optional
# local engines (Lightpanda, Moli, Obscura, Firecrawl Local), then Scrapling headless and with a visible window (free, local),
# then Firecrawl (paid credits). Every optional rung that does not run is named in the BLOCKED line.
if ge L1 "$START" && ge "$STOP" L1; then
  if [ "${WEB_UNLOCK_NO_OC:-0}" = 1 ]; then skip oc "WEB_UNLOCK_NO_OC=1"
  elif [ -n "$_WU_PROXY" ]; then skip oc "$PROXY_ONLY"
  elif out_of_time; then skip oc "pass time budget used up"
  elif ! command -v oc >/dev/null 2>&1; then skip oc "not installed"
  elif ! oc --help 2>/dev/null | grep -q 'oc open'; then skip oc "installed but not the only-cli oc"
  else
    LAST=L1-oc; f="$WORK/L1.oc.md"
    OC_HOME="$TMP/oc-home" ${TO:+$TO $(cap "$RUNG_TIMEOUT")} oc raw "$URL" >"$f" 2>"$WORK/oc.err"; ocrc=$?
    if [ "$ocrc" -eq 0 ] && [ -s "$f" ] && check "$f"; then deliver "$f" "$OUT"; echo "OK L1-oc $OUT $(size "$f")"; exit 0; fi
    [ "$ocrc" -eq 2 ] && { REASON="BLOCKED:oc-no-readable-text (JavaScript-only page, challenge or wall)"; REACHED=1; }
  fi
  if [ -n "$_WU_PROXY" ]; then skip r.jina.ai "$PROXY_ONLY"
  elif out_of_time; then skip r.jina.ai "pass time budget used up"
  else
  LAST=L1-jina; f="$WORK/L1.jina.md"; rm -f "$f"
  # API keys go to curl via stdin (--config -), never on the command line (visible in ps).
  { [ -n "${JINA_API_KEY:-}" ] && printf 'header = "Authorization: Bearer %s"\n' "$JINA_API_KEY"; :; } | curl -s --config - --max-time "$(cap 60)" ${_WU_MAXBYTES:+--max-filesize "$_WU_MAXBYTES"} -o "$f" -H "Accept: text/markdown" "https://r.jina.ai/$URL" 2>/dev/null; crc=${PIPESTATUS[1]:-$?}
  if [ $crc -eq 0 ] && [ -s "$f" ] && check "$f"; then deliver "$f" "$OUT"; echo "OK L1-jina $OUT $(size "$f")"; exit 0; fi
  fi

  # Lightpanda: it refuses any User-Agent containing "Mozilla", so no UA is passed.
  if [ "${WEB_UNLOCK_NO_LIGHTPANDA:-0}" = 1 ]; then skip lightpanda "WEB_UNLOCK_NO_LIGHTPANDA=1"
  elif [ -n "$_WU_PROXY" ]; then skip lightpanda "$PROXY_ONLY"
  elif out_of_time; then skip lightpanda "pass time budget used up"
  elif ! LPB="$(opt_bin lightpanda "${WEB_UNLOCK_LIGHTPANDA:-}")" || [ -z "$LPB" ]; then skip lightpanda "not installed (PATH or WEB_UNLOCK_LIGHTPANDA)"
  elif ! browser_slot; then skip lightpanda "$SLOT_BUSY"
  else
    LAST=L1-lightpanda; f="$WORK/L1.lp.md"; rm -f "$f"
    ${TO:+$TO $(cap "$RUNG_TIMEOUT")} "$LPB" fetch --dump markdown "$URL" >"$f" 2>"$WORK/lp.err" 9>&- || true
    if [ -s "$f" ] && check "$f"; then deliver "$f" "$OUT"; echo "OK L1-lightpanda $OUT $(size "$f")"; exit 0; fi
  fi
  # Moli
  if [ "${WEB_UNLOCK_NO_MOLI:-0}" = 1 ]; then skip moli "WEB_UNLOCK_NO_MOLI=1"
  elif [ -n "$_WU_PROXY" ]; then skip moli "$PROXY_ONLY"
  elif out_of_time; then skip moli "pass time budget used up"
  elif ! MOB="$(opt_bin moli "${WEB_UNLOCK_MOLI:-}")" || [ -z "$MOB" ]; then skip moli "not installed (PATH or WEB_UNLOCK_MOLI)"
  elif ! browser_slot; then skip moli "$SLOT_BUSY"
  else
    LAST=L1-moli; f="$WORK/L1.moli.html"; rm -f "$f"; rt=$(cap "$RUNG_TIMEOUT")
    ${TO:+$TO $rt} "$MOB" fetch --dump html --wait "done" -t $(( (rt - 5) * 1000 )) -A "$UA" -H "Accept-Language: $LANG_HDR" "$URL" >"$f" 2>"$WORK/moli.err" 9>&- || true
    if [ -s "$f" ] && check "$f"; then dst="$(html_dst)"; deliver "$f" "$dst"; echo "OK L1-moli $dst $(size "$f")"; exit 0; fi
  fi
  # Obscura
  if [ "${WEB_UNLOCK_NO_OBSCURA:-0}" = 1 ]; then skip obscura "WEB_UNLOCK_NO_OBSCURA=1"
  elif [ -n "$_WU_PROXY" ]; then skip obscura "$PROXY_ONLY"
  elif out_of_time; then skip obscura "pass time budget used up"
  elif ! OBB="$(opt_bin obscura "${WEB_UNLOCK_OBSCURA:-}")" || [ -z "$OBB" ]; then skip obscura "not installed (PATH or WEB_UNLOCK_OBSCURA)"
  elif ! browser_slot; then skip obscura "$SLOT_BUSY"
  else
    LAST=L1-obscura; f="$WORK/L1.obscura.html"; rm -f "$f"; rt=$(cap "$RUNG_TIMEOUT")
    ${TO:+$TO $rt} "$OBB" fetch --stealth --dump html --timeout $((rt - 5)) -q --user-agent "$UA" "$URL" >"$f" 2>"$WORK/obscura.err" 9>&- || true
    if [ -s "$f" ] && check "$f"; then dst="$(html_dst)"; deliver "$f" "$dst"; echo "OK L1-obscura $dst $(size "$f")"; exit 0; fi
  fi

  # Firecrawl Local (the free Rust build, `cargo install firecrawl-local`): FIRECRAWL_CLOUD=off so a page that will
  # not load here is never sent to Firecrawl Cloud behind your back. Needs Chrome/Chromium for JavaScript pages.
  if [ "${WEB_UNLOCK_NO_FIRECRAWL_LOCAL:-0}" = 1 ]; then skip firecrawl-local "WEB_UNLOCK_NO_FIRECRAWL_LOCAL=1"
  elif [ -n "$_WU_PROXY" ]; then skip firecrawl-local "$PROXY_ONLY"
  elif out_of_time; then skip firecrawl-local "pass time budget used up"
  elif ! FLB="$(opt_bin firecrawl-local "${WEB_UNLOCK_FIRECRAWL_LOCAL:-}")" || [ -z "$FLB" ]; then skip firecrawl-local "not installed (PATH or WEB_UNLOCK_FIRECRAWL_LOCAL)"
  elif ! browser_slot; then skip firecrawl-local "$SLOT_BUSY"
  else
    LAST=L1-firecrawl-local; f="$WORK/L1.fcl.md"; rm -f "$f"; rt=$(cap "$RUNG_TIMEOUT")
    FIRECRAWL_CLOUD=off ${TO:+$TO $rt} "$FLB" scrape "$URL" --markdown --public-only --timeout $(( (rt - 5) * 1000 )) >"$f" 2>"$WORK/fcl.err" 9>&- || true
    if [ -s "$f" ] && check "$f"; then deliver "$f" "$OUT"; echo "OK L1-firecrawl-local $OUT $(size "$f")"; exit 0; fi
  fi

  if [ "${WEB_UNLOCK_NO_SCRAPLING:-0}" = 1 ]; then skip scrapling "WEB_UNLOCK_NO_SCRAPLING=1"; skip "headed Scrapling" "WEB_UNLOCK_NO_SCRAPLING=1"
  elif ! command -v scrapling >/dev/null; then skip scrapling "not installed"; skip "headed Scrapling" "not installed"
  elif out_of_time; then skip scrapling "pass time budget used up"; skip "headed Scrapling" "pass time budget used up"
  elif ! browser_slot; then skip scrapling "$SLOT_BUSY"; skip "headed Scrapling" "$SLOT_BUSY"
  else
    LAST=L1-scrapling; f="$WORK/L1.scrapling.md"; rm -f "$f"
    # Scrapling takes a proxy only on its command line (visible in the server's process list): see the README.
    ${TO:+$TO $(cap "$RUNG_TIMEOUT")} scrapling extract fetch "$URL" "$f" --solve-cloudflare ${_WU_PROXY:+--proxy "$_WU_PROXY"} >"$WORK/scrapling.log" 2>&1 9>&- || true
    if [ -s "$f" ] && check "$f"; then deliver "$f" "$OUT"; echo "OK L1-scrapling $OUT $(size "$f")"; exit 0; fi
    # Opt-in (WEB_UNLOCK_HEADFUL=1): same tool with a visible browser window on the screen (it closes by itself): passes some Cloudflare Turnstile / Imperva pages
    # the headless run fails. Needs a display: macOS, or DISPLAY / WAYLAND_DISPLAY set.
    if [ -n "$_WU_PROXY" ]; then skip "headed Scrapling" "$PROXY_ONLY"
    elif [ "${WEB_UNLOCK_HEADFUL:-0}" != 1 ]; then skip "headed Scrapling" "set WEB_UNLOCK_HEADFUL=1"
    elif out_of_time; then skip "headed Scrapling" "pass time budget used up"
    elif [ "$(uname -s 2>/dev/null)" != Darwin ] && [ -z "${DISPLAY:-}" ] && [ -z "${WAYLAND_DISPLAY:-}" ]; then skip "headed Scrapling" "no display (DISPLAY/WAYLAND_DISPLAY unset)"
    else
      LAST=L1-scrapling-headed; f="$WORK/L1.scrapling-headed.md"; rm -f "$f"
      ${TO:+$TO $(cap "$RUNG_TIMEOUT")} scrapling extract fetch "$URL" "$f" --solve-cloudflare --no-headless >"$WORK/scrapling-headed.log" 2>&1 9>&- || true
      if [ -s "$f" ] && check "$f"; then deliver "$f" "$OUT"; echo "OK L1-scrapling-headed $OUT $(size "$f")"; exit 0; fi
    fi
  fi
  if [ "${WEB_UNLOCK_NO_FIRECRAWL:-0}" = 1 ]; then skip firecrawl "WEB_UNLOCK_NO_FIRECRAWL=1"
  elif [ -n "$_WU_PROXY" ]; then skip firecrawl "$PROXY_ONLY"
  elif out_of_time; then skip firecrawl "pass time budget used up"
  elif ! command -v firecrawl >/dev/null; then skip firecrawl "not installed"
  else
    LAST=L1-firecrawl; f="$WORK/L1.fc.md"; rm -f "$f"
    ${TO:+$TO $(cap "$RUNG_TIMEOUT")} firecrawl scrape "$URL" --format markdown --only-main-content -o "$f" >/dev/null 2>"$WORK/fc.err" 9>&- || true
    if [ -s "$f" ] && check "$f"; then deliver "$f" "$OUT"; echo "OK L1-firecrawl $OUT $(size "$f")"; exit 0; fi
    grep -qi "do not support\|no longer supported" "$WORK/fc.err" 2>/dev/null && REASON="BLOCKED:provider-refused (firecrawl)"
  fi
fi

# L2: unlock. A route that already worked for this host (registry: bundled + yours), else Bright Data.
if ge L2 "$START" && ge "$STOP" L2; then
  KNOWN=$(wu_registry route "$HOST" 2>/dev/null)  # the bundled registry with yours on top
  if [ -n "$KNOWN" ]; then
    echo "$BW $LAST ${REASON:-blocked} | L2: use the known route for $HOST -> $KNOWN$(skipnote)$(passnote)"; exit $BX
  fi
  if [ -n "${BRIGHTDATA_API_KEY:-}" ] && [ -n "${BRIGHTDATA_UNLOCKER_ZONE:-}" ]; then
    LAST=L2-brightdata; f="$WORK/L2.bd.md"; rm -f "$f"
    # Built by node so quotes or backslashes in the URL or zone cannot break the JSON.
    BODY=$(node -e 'console.log(JSON.stringify({zone:process.argv[1],url:process.argv[2],format:"raw",data_format:"markdown"}))' "$BRIGHTDATA_UNLOCKER_ZONE" "$URL")
    printf 'header = "Authorization: Bearer %s"\n' "$BRIGHTDATA_API_KEY" | curl -s --config - --max-time 90 -o "$f" -X POST "https://api.brightdata.com/request" \
      -H "Content-Type: application/json" \
      -d "$BODY" 2>/dev/null; crc=$?
    if [ $crc -eq 0 ] && [ -s "$f" ] && check "$f"; then deliver "$f" "$OUT"; echo "OK L2-brightdata $OUT $(size "$f")$VIA_L2"; exit 0; fi
    [ "$MODE" = 1 ] && [ $crc -eq 0 ] && [ -s "$f" ] && { BW=BLOCKED; BX=2; }  # Bright Data reached the site: a real block
  else
    echo "$BW $LAST ${REASON:-blocked} | L2 unavailable: no route for $HOST in the registry ($SITES over the bundled one) and no BRIGHTDATA_API_KEY/BRIGHTDATA_UNLOCKER_ZONE in $ENV_FILE. Next: a site-specific scraper or API, or a real headed browser (bin/chrome-real.sh + bin/cdp.mjs).$(skipnote)$(passnote)"; exit $BX
  fi
fi
# A pass (server or this computer) where no step got an answer from the site (DNS, network, missing tools) is the
# machine's failure, not a block: the caller then tries its next pass instead of trusting a false block.
if [ -n "$ROLE" ] && [ "$REACHED" = 0 ]; then
  r="${REASON:-no answer}"; echo "FAILED $LAST no step got an answer from the site (last: ${r#BLOCKED:}) (infra)"; exit 1
fi
echo "$BW $LAST ${REASON:-blocked}$(skipnote)$(passnote)"; exit $BX
