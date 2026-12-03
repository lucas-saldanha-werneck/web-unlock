#!/usr/bin/env bash
# web-unlock server side. Run only by the bundle that bin/fetch.sh and bin/remote.sh send over ssh; it lives in a
# temp folder on the server for one call and is deleted afterwards.
#   runner.sh fetch  <bundle dir>   one pass of the ladder (L0-L1) for WU_URL, through WU_PROXY if set
#   runner.sh status <bundle dir>   the tools found, the memory, and the exit IP of each tool (direct / proxy)
# Reads WU_URL, WU_PROXY, WU_BUDGET, WU_START, WU_STOP from the bundle.
# fetch: the page goes to stdout and one "WU-STATUS OK|BLOCKED|FAILED ..." line to stderr.
# Exit: 0 OK, 2 BLOCKED, 1 FAILED (infra), 124 out of time.
set -uo pipefail
mode="${1:-}"; d="${2:-}"
st() { printf 'WU-STATUS %s\n' "$*" >&2; }
[ -n "$d" ] && [ -d "$d" ] || { st "FAILED remote-error: no bundle folder (infra)"; exit 1; }

# No keys and no settings file here: the runner reads no env file and never calls another server.
export WEB_UNLOCK_ENV=/dev/null WEB_UNLOCK_ROLE=runner
for v in $(compgen -e); do
  case "$v" in
    WEB_UNLOCK_REMOTE*|WEB_UNLOCK_PROXY*|WEB_UNLOCK_HOME|WEB_UNLOCK_SITES|WEB_UNLOCK_TMP|*_API_KEY|*_TOKEN|*_SECRET|BRIGHTDATA_*) unset "$v";;
  esac
done
TO="$(command -v timeout || command -v gtimeout || true)"
budget="${WU_BUDGET:-30}"; case "$budget" in ''|*[!0-9]*) budget=30;; esac
[ "$budget" -lt 5 ] && budget=5
http_url() { case "$1" in [hH][tT][tT][pP]://?*|[hH][tT][tT][pP][sS]://?*) return 0;; esac; return 1; }

case "$mode" in
fetch)
  url="${WU_URL:-}"
  http_url "$url" || { st "FAILED remote-error: not an http(s) URL (infra)"; exit 1; }
  mkdir -p "$d/tmp"; export WEB_UNLOCK_TMP="$d/tmp"
  export _WU_DEADLINE=$(( $(date +%s) + budget - 2 ))
  export _WU_MAXBYTES=20971520      # 20 MB per page, cut on the server
  if [ -n "${WU_PROXY:-}" ]; then export _WU_PROXY="$WU_PROXY"; else unset _WU_PROXY; fi
  # One browser at a time on this server (shared with the logged-in Chrome container, if any).
  if [ -n "${WEB_UNLOCK_LOCK_DIR:-}" ]; then export _WU_LOCK="$WEB_UNLOCK_LOCK_DIR/browser.lock"
  else _WU_LOCK="${TMPDIR:-/tmp}/web-unlock-browser-$(id -u).lock"; export _WU_LOCK; fi
  out="$d/page"
  if [ -n "$TO" ]; then
    line="$("$TO" -k 5 "$budget" bash "$d/bin/fetch.sh" "$url" -o "$out" --start "${WU_START:-L0}" --stop "${WU_STOP:-L1}" 2>/dev/null)"; rc=$?
  else
    line="$(bash "$d/bin/fetch.sh" "$url" -o "$out" --start "${WU_START:-L0}" --stop "${WU_STOP:-L1}" 2>/dev/null)"; rc=$?
  fi
  line="${line##*$'\n'}"
  case "$rc:$line" in
    "0:OK "*)
      rest="${line#OK }"; layer="${rest%% *}"; rest="${rest#"$layer"}"; rest="${rest# }"; rest="${rest#"$out"}"; rest="${rest# }"
      extra=""; [ "$rest" != "${rest%% *}" ] && extra="${rest#* }"
      [ -s "$out" ] || { st "FAILED remote-error: OK without a page file (infra)"; exit 1; }
      st "OK $layer $(wc -c < "$out" | tr -d ' ')${extra:+ $extra}"
      cat "$out"; exit 0 ;;
    "2:BLOCKED "*) st "$line"; exit 2 ;;
    124:*|137:*) st "FAILED remote-timeout: no result within ${budget}s (infra)"; exit 124 ;;
    *":FAILED "*) case "$line" in *"(infra)") st "$line";; *) st "$line (infra)";; esac; exit 1 ;;
    *) st "FAILED remote-error: fetch.sh exit $rc: $(printf '%s' "$line" | cut -c1-120) (infra)"; exit 1 ;;
  esac ;;

status)
  echo "server $(uname -sm 2>/dev/null) | bash ${BASH_VERSION:-?}"
  for t in curl node python3 scrapling lightpanda moli obscura flock timeout; do
    p="$(command -v "$t" 2>/dev/null)" && echo "tool $t $p" || echo "tool $t missing"
  done
  if python3 -c 'import curl_cffi' >/dev/null 2>&1; then echo "tool curl_cffi importable"; else echo "tool curl_cffi missing"; fi
  if [ -r /sys/fs/cgroup/memory.max ]; then echo "memory limit $(cat /sys/fs/cgroup/memory.max)"; fi
  awk '/^MemAvailable:/ {printf "memory available %d MB\n", $2/1024}' /proc/meminfo 2>/dev/null
  echo "lock ${WEB_UNLOCK_LOCK_DIR:-${TMPDIR:-/tmp}} (one browser at a time)"
  ipurl="${WU_URL:-https://api.ipify.org}"
  ipof() { grep -Eo '([0-9]{1,3}\.){3}[0-9]{1,3}|([0-9a-fA-F]{0,4}:){2,7}[0-9a-fA-F]{0,4}' "$1" 2>/dev/null | head -n 1; }
  w="$d/ip"; mkdir -p "$w"
  for via in direct proxy; do
    if [ "$via" = proxy ]; then
      [ -n "${WU_PROXY:-}" ] || { echo "exit-ip proxy: no proxy set (WEB_UNLOCK_REMOTE_PROXY)"; continue; }
      export http_proxy="$WU_PROXY" https_proxy="$WU_PROXY" HTTPS_PROXY="$WU_PROXY"
    fi
    ${TO:+$TO 20} curl -s --max-time 15 -o "$w/curl" "$ipurl" >/dev/null 2>&1
    echo "exit-ip $via curl $(ipof "$w/curl" || true)"
    if python3 -c 'import curl_cffi' >/dev/null 2>&1; then
      ${TO:+$TO 20} python3 -c '
import os, sys
from curl_cffi import requests
p = os.environ.get("https_proxy")
kw = {"proxies": {"http": p, "https": p}} if p else {}
open(sys.argv[2], "wb").write(requests.get(sys.argv[1], impersonate="chrome", timeout=15, **kw).content)' "$ipurl" "$w/cffi" >/dev/null 2>&1
      echo "exit-ip $via curl_cffi $(ipof "$w/cffi" || true)"
    fi
    if command -v scrapling >/dev/null 2>&1; then
      ${TO:+$TO 40} scrapling extract get "$ipurl" "$w/scr.txt" ${http_proxy:+--proxy "$http_proxy"} >/dev/null 2>&1
      echo "exit-ip $via scrapling $(ipof "$w/scr.txt" || true)"
    fi
    if [ "$via" = direct ]; then
      command -v lightpanda >/dev/null 2>&1 && { ${TO:+$TO 30} lightpanda fetch --dump markdown "$ipurl" > "$w/lp" 2>/dev/null; echo "exit-ip direct lightpanda $(ipof "$w/lp" || true)"; }
      command -v moli >/dev/null 2>&1 && { ${TO:+$TO 30} moli fetch --dump html "$ipurl" > "$w/moli" 2>/dev/null; echo "exit-ip direct moli $(ipof "$w/moli" || true)"; }
      command -v obscura >/dev/null 2>&1 && { ${TO:+$TO 30} obscura fetch --dump html -q "$ipurl" > "$w/obs" 2>/dev/null; echo "exit-ip direct obscura $(ipof "$w/obs" || true)"; }
    fi
    unset http_proxy https_proxy HTTPS_PROXY
  done
  exit 0 ;;

*) st "FAILED remote-error: unknown runner mode (infra)"; exit 1 ;;
esac
