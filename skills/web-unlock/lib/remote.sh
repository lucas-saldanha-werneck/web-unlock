# shellcheck shell=bash
# shellcheck disable=SC2034  # RP_* are read by the scripts that source this file
# web-unlock: optional server mode, the computer's side. Sourced by bin/fetch.sh, bin/remote.sh and
# bin/chrome-real.sh after lib/config.sh (SKILL set). Not meant to be run on its own.
#
# How it talks to the server: plain SSH, nothing else (no new port, no web service). Each call sends, on stdin,
# a small shell bundle: fetch.sh, the block detector, config.sh and remote/runner.sh as quoted heredocs, plus the
# URL and the proxy as quoted shell words. The server writes them to a temp folder, runs, and deletes the folder.
# So the server never keeps an old copy, and the URL and the proxy never show on a command line.
# The ssh process gets a clean environment (env -i): no API key from this computer reaches it.

# wu_squote <text>: <text> as one single-quoted shell word.
wu_squote() { local s="$1" q="'"; s="${s//$q/$q\\$q$q}"; printf "'%s'" "$s"; }

# wu_timeout <seconds> <command...>: run with a time limit (timeout, gtimeout, else perl alarm, else none).
# Returns 124 when the limit was hit.
wu_timeout() {
  local s="$1" t rc; shift
  t="$(command -v timeout || command -v gtimeout || true)"
  if [ -n "$t" ]; then "$t" -k 5 "$s" "$@"; rc=$?
  elif command -v perl >/dev/null 2>&1; then perl -e 'alarm shift @ARGV; exec @ARGV or exit 127' "$s" "$@"; rc=$?
  else "$@"; rc=$?; fi
  case "$rc" in 124|137|142) return 124;; esac
  return "$rc"
}

# wu_remote_ok: 0 if WEB_UNLOCK_REMOTE looks like an ssh host name (not an option, no spaces).
wu_remote_ok() {
  case "${WEB_UNLOCK_REMOTE:-}" in ""|-*|*[[:space:]]*) return 1;; esac
  return 0
}

# wu_ssh_argv: sets SSH_ARGV to "env -i <minimal env> ssh <safe options>"; callers append options, "--", the
# host and the remote command. BatchMode never stops at a password prompt; ServerAlive notices a dead network.
wu_ssh_argv() {
  SSH_ARGV=(env -i "PATH=$PATH" "HOME=$HOME")
  [ -n "${USER:-}" ] && SSH_ARGV+=("USER=$USER")
  [ -n "${LOGNAME:-}" ] && SSH_ARGV+=("LOGNAME=$LOGNAME")
  [ -n "${SSH_AUTH_SOCK:-}" ] && SSH_ARGV+=("SSH_AUTH_SOCK=$SSH_AUTH_SOCK")
  SSH_ARGV+=(ssh -T -o BatchMode=yes -o ConnectTimeout=5 -o ServerAliveInterval=15 -o ServerAliveCountMax=3)
}

# wu_remote_cmd: the command the server runs. Fixed text: everything variable travels on stdin.
wu_remote_cmd() { printf '%ssh -s' "${WEB_UNLOCK_REMOTE_RUN:+$WEB_UNLOCK_REMOTE_RUN }"; }

WU_BUNDLE="bin/fetch.sh bin/blocked bin/package.json lib/config.sh lib/detect.mjs remote/runner.sh"

# wu_stream <mode fetch|status> <url> <proxy> <budget> <start> <stop>: prints the bundle (a POSIX sh script).
wu_stream() {
  local tag f
  tag="WU_EOF_$(date +%s)_$$_${RANDOM:-0}"
  for f in $WU_BUNDLE; do
    [ -f "$SKILL/$f" ] || return 1
    grep -q "^$tag\$" "$SKILL/$f" && return 1
  done
  printf '{\n'
  printf 'umask 077\n'
  printf 'd=$(mktemp -d 2>/dev/null || mktemp -d -t wu) || { echo "WU-STATUS FAILED remote-error: no temp folder on the server (infra)" >&2; exit 1; }\n'
  printf "trap 'rm -rf \"\$d\"' EXIT\n"
  printf "trap 'exit 143' HUP INT TERM\n"
  printf 'mkdir -p "$d/bin" "$d/lib" "$d/remote"\n'
  for f in $WU_BUNDLE; do
    printf "cat > \"\$d/%s\" <<'%s'\n" "$f" "$tag"
    cat "$SKILL/$f"
    [ -n "$(tail -c 1 "$SKILL/$f")" ] && printf '\n'
    printf '%s\n' "$tag"
  done
  printf 'exec </dev/null\n'
  printf 'WU_URL=%s\n' "$(wu_squote "$2")"
  printf 'WU_PROXY=%s\n' "$(wu_squote "$3")"
  printf 'WU_BUDGET=%s\nWU_START=%s\nWU_STOP=%s\n' "$(wu_squote "$4")" "$(wu_squote "$5")" "$(wu_squote "$6")"
  printf 'export WU_URL WU_PROXY WU_BUDGET WU_START WU_STOP\n'
  printf 'bash "$d/remote/runner.sh" %s "$d"\n' "$1"
  printf 'exit $?\n'
  printf '}\n'
}

# wu_remote_pass <url> <proxy or ""> <budget> <start> <stop> <body file> <work dir>
# One pass on the server. Sets:
#   RP_STATE  ok | blocked | infra | down   (down = ssh could not reach the server)
#   RP_STATUS the runner's status line, without "WU-STATUS "
#   RP_LAYER RP_BYTES RP_EXTRA   (ok)       RP_NOTE   short reason (infra, down)
# Only exit code 2 with a well-formed BLOCKED line is a block. Everything else is an infrastructure failure.
wu_remote_pass() {
  local url="$1" px="$2" budget="$3" st="$4" sp="$5" body="$6" wd="$7" s e rc got rest
  RP_STATE=infra RP_STATUS="" RP_LAYER="" RP_BYTES="" RP_EXTRA="" RP_NOTE=""
  s="$wd/remote.stream"; e="$wd/remote.err"
  if ! wu_stream fetch "$url" "$px" "$budget" "$st" "$sp" > "$s"; then RP_NOTE="remote-error: cannot build the bundle"; return 0; fi
  wu_ssh_argv
  wu_timeout $((budget + 10)) "${SSH_ARGV[@]}" -- "$WEB_UNLOCK_REMOTE" "$(wu_remote_cmd)" < "$s" > "$body" 2> "$e"; rc=$?
  RP_STATUS="$(grep '^WU-STATUS ' "$e" 2>/dev/null | tail -n 1 | tr -d '\r')"; RP_STATUS="${RP_STATUS#WU-STATUS }"
  case "$RP_STATUS" in
    "OK "*)
      rest="${RP_STATUS#OK }"; RP_LAYER="${rest%% *}"; rest="${rest#"$RP_LAYER"}"; rest="${rest# }"
      RP_BYTES="${rest%% *}"; RP_EXTRA=""; [ "$rest" != "$RP_BYTES" ] && RP_EXTRA="${rest#* }"
      got="$(wc -c < "$body" | tr -d ' ')"
      case "$RP_BYTES" in ''|*[!0-9]*) RP_BYTES=x;; esac
      if [ "$rc" = 0 ] && [ "$got" = "$RP_BYTES" ] && [ "$got" -gt 0 ]; then RP_STATE=ok
      else RP_NOTE="remote-error: got $got of $RP_BYTES bytes (exit $rc)"; fi ;;
    "BLOCKED "*)
      if [ "$rc" = 2 ]; then RP_STATE=blocked; else RP_NOTE="remote-error: BLOCKED line with exit $rc"; fi ;;
    "FAILED "*)
      RP_NOTE="${RP_STATUS#FAILED }"; RP_NOTE="${RP_NOTE% (infra)}" ;;
    *)
      if [ "$rc" = 255 ]; then
        RP_STATE=down; RP_NOTE="ssh $WEB_UNLOCK_REMOTE: $(grep -v '^WU-STATUS ' "$e" 2>/dev/null | tail -n 1 | tr -d '\r' | cut -c1-100)"
      elif [ "$rc" = 124 ]; then RP_NOTE="remote-error: no answer within $((budget + 10))s"
      elif [ "$rc" -ge 125 ] && [ "$rc" -le 127 ]; then RP_NOTE="remote-error: the server could not start the runner (exit $rc; check WEB_UNLOCK_REMOTE_RUN)"
      else RP_NOTE="remote-error: no status line (exit $rc)"; fi ;;
  esac
  return 0
}

# Proxy use per host, for WEB_UNLOCK_PROXY_LIMIT (passes per host per hour). Kept in the private temp folder.
wu_proxy_file() { printf '%s/proxy-use/h_%s' "$1" "$(printf '%s' "$2" | tr -c 'A-Za-z0-9.-' '_')"; }  # $1 tmp, $2 host
wu_proxy_limit() { local l="${WEB_UNLOCK_PROXY_LIMIT:-10}"; case "$l" in ''|*[!0-9]*) l=10;; esac; printf '%s' "$l"; }
wu_proxy_room() { # $1 tmp, $2 host -> 0 if the host is under the limit
  local f n lim; lim="$(wu_proxy_limit)"; f="$(wu_proxy_file "$1" "$2")"
  [ -f "$f" ] || { [ "$lim" -gt 0 ]; return; }
  n="$(awk -v t=$(( $(date +%s) - 3600 )) '$1 > t' "$f" | wc -l | tr -d ' ')"
  [ "$n" -lt "$lim" ]
}
wu_proxy_used() { # $1 tmp, $2 host
  local f; f="$(wu_proxy_file "$1" "$2")"
  mkdir -p "$1/proxy-use" 2>/dev/null || return 0
  { [ -f "$f" ] && awk -v t=$(( $(date +%s) - 3600 )) '$1 > t' "$f"; date +%s; } > "$f.new" 2>/dev/null && mv "$f.new" "$f"
  return 0
}
