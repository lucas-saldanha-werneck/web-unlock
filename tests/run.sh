#!/usr/bin/env bash
# web-unlock tests. No network: curl, mcporter, tvly and scrapling are fakes on a sandboxed PATH,
# HOME is a temp folder. Runs on Linux, macOS and Windows (Git Bash). Needs node and python on PATH.
# ssh is a fake too, first on PATH for every test, and every WEB_UNLOCK_* / CHROME_REAL_* setting of the machine
# running the tests is cleared here: no test can reach a real server.
set -u
for v in $(compgen -e); do
  case "$v" in WEB_UNLOCK_*|CHROME_REAL_*|_WU_*|http_proxy|https_proxy|HTTP_PROXY|HTTPS_PROXY|ALL_PROXY|all_proxy|no_proxy|NO_PROXY) unset "$v";; esac
done
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SK="$ROOT/skills/web-unlock"
FAIL=0; PASS=0
pass() { PASS=$((PASS+1)); printf 'PASS  %s\n' "$1"; }
fail() { FAIL=$((FAIL+1)); printf 'FAIL  %s\n' "$1"; [ -n "${2:-}" ] && printf '      %s\n' "$2"; }

NODE="$(command -v node || true)"
PY=""; for c in python3 python; do command -v "$c" >/dev/null && "$c" -c 'import sys' 2>/dev/null && { PY="$(command -v "$c")"; break; }; done
[ -n "$NODE" ] || { echo "FAIL: node is not on PATH"; exit 1; }
[ -n "$PY" ] || { echo "FAIL: python is not on PATH"; exit 1; }

T="$(mktemp -d 2>/dev/null || mktemp -d -t webunlock)"
trap 'rm -rf "$T"' EXIT
# Fake ssh: records argv, environment and stdin under $HOME/ssh-log/<n>, then acts per $HOME/.fake-ssh:
#   mode=run (default) runs the remote command HERE on the bundle it got, with $HOME/.fake-ssh-server as the
#   server's environment; down = unreachable host (exit 255); exit124; truncated; nostatus; busy;
#   canned = prints $canned_out, exits $canned_rc. "-O" (tunnel control) exits $ctl_rc (default 1, no tunnel);
#   "-N" (tunnel) exits $tunnel_rc (default 0).
mkdir -p "$T/sshbin"
cat > "$T/sshbin/ssh" <<'SSHEOF'
#!/usr/bin/env bash
log="$HOME/ssh-log"; mkdir -p "$log"
n=$(( $(cat "$log/count" 2>/dev/null || echo 0) + 1 )); echo "$n" > "$log/count"
printf '%s\n' "$@" > "$log/argv.$n"; env > "$log/env.$n"
mode=run; [ -f "$HOME/.fake-ssh" ] && . "$HOME/.fake-ssh"
ctl=""; nocmd=0
while [ $# -gt 0 ]; do case "$1" in
  -O) ctl="$2"; shift 2;; -o|-S|-L|-p|-i|-l|-F|-E) shift 2;; -N) nocmd=1; shift;; --) shift; break;; -*) shift;; *) break;; esac; done
host="${1:-}"; [ $# -gt 0 ] && shift; cmd="$*"
[ -n "$ctl" ] && exit "${ctl_rc:-1}"
[ "$nocmd" = 1 ] && exit "${tunnel_rc:-0}"
cat > "$log/stdin.$n"
case "$mode" in
  down) echo "ssh: connect to host $host port 22: Connection refused" >&2; exit 255;;
  exit124) exit 124;;
  truncated) printf 'short body'; echo "WU-STATUS OK L0-curl 99999 http=200" >&2; exit 0;;
  nostatus) exit 0;;
  busy) echo "WU-STATUS FAILED remote-busy (no browser slot on the server within 20s) (infra)" >&2; exit 1;;
  canned) printf '%s' "${canned_out:-}"; exit "${canned_rc:-0}";;
  *) [ -f "$HOME/.fake-ssh-server" ] && . "$HOME/.fake-ssh-server"; sh -c "$cmd" < "$log/stdin.$n"; exit $?;;
esac
SSHEOF
chmod +x "$T/sshbin/ssh"
export PATH="$T/sshbin:$PATH"
export HOME="$T/home" USERPROFILE="$T/home" TMPDIR="$T/tmp" WEB_UNLOCK_TMP="$T/tmp/web-unlock"
mkdir -p "$HOME" "$TMPDIR"
unset WEB_UNLOCK_RUNG_TIMEOUT WEB_UNLOCK_HEADFUL WEB_UNLOCK_LIGHTPANDA WEB_UNLOCK_MOLI WEB_UNLOCK_OBSCURA WEB_UNLOCK_UA
unset CLAUDE_CONFIG_DIR WEB_UNLOCK_SITES WEB_UNLOCK_ENV WEB_UNLOCK_HOME WEB_UNLOCK_SEARCH_ORDER EXA_API_KEY SERPER_API_KEY JINA_API_KEY BRIGHTDATA_API_KEY BRIGHTDATA_UNLOCKER_ZONE
DUMMY="dummy-value"   # stands in for an API key; the fakes never check it
# A path node sees the same way bash does. Git Bash leaves a /tmp/... path that runs through a regular file
# unconverted, and node would then read it as C:\tmp\...; the mixed form C:/... works in both.
wp() { if command -v cygpath >/dev/null 2>&1; then cygpath -m "$1"; else printf '%s' "$1"; fi; }

# ---------- 1. detector on the samples ----------
echo "== detector =="
for f in "$ROOT"/tests/samples/*; do
  name=$(basename "$f")
  out=$("$NODE" "$SK/bin/blocked" "$f" 2>&1); rc=$?
  if [[ "$name" == ok-* ]]; then exp=0; else exp=2; fi
  if [ "$rc" -eq "$exp" ]; then pass "$name -> $out"; else fail "$name (rc=$rc, want $exp)" "$out"; fi
done
out=$(printf 'fine page body that is long enough to be a real page, with plenty of visible text in it for the check to pass.' | "$NODE" "$SK/bin/blocked" - --status 403); rc=$?
[ $rc -eq 2 ] && [[ "$out" == *http-403* ]] && pass "--status 403 marks a page blocked" || fail "--status 403" "$out"
printf 'tiny' > "$T/tiny.txt"
out=$("$NODE" "$SK/bin/blocked" --expect-page "$T/tiny.txt"); rc=$?
[ $rc -eq 2 ] && [[ "$out" == *suspiciously-short* ]] && pass "--expect-page flags a near-empty page (flag before file)" || fail "--expect-page" "$out"
out=$("$NODE" "$SK/bin/blocked" "$ROOT/tests/samples/jina-captcha-empty.md" --expect-page); rc=$?
[ $rc -eq 2 ] && [[ "$out" == *reader-captcha-warning* ]] && pass "r.jina.ai CAPTCHA warning with an empty body -> BLOCKED" || fail "jina captcha empty" "$out"
printf 'Title: x\n\nURL Source: https://a.test/\n\nMarkdown Content:\n' > "$T/jina-empty.md"
out=$("$NODE" "$SK/bin/blocked" "$T/jina-empty.md" --expect-page); rc=$?
[ $rc -eq 2 ] && [[ "$out" == *reader-empty-content* ]] && pass "r.jina.ai reply with an empty Markdown Content -> BLOCKED" || fail "jina empty" "$out"
out=$("$NODE" "$SK/bin/blocked" "$ROOT/tests/samples/ok-jina-real-content.md" --expect-page); rc=$?
[ $rc -eq 0 ] && pass "r.jina.ai reply with real content still passes" || fail "jina real content" "$out"
# 2026-12-27: a small JavaScript shell is caught only with --expect-page, so SKILL.md must show the flag.
printf '<html><head><title>Shop</title><script src="/a.js"></script></head><body><noscript>You need to enable JavaScript to run this app.</noscript><div id="root"></div></body></html>' > "$T/small-shell.html"
out=$("$NODE" "$SK/bin/blocked" "$T/small-shell.html" --expect-page); rc=$?
[ $rc -eq 2 ] && [[ "$out" == *suspiciously-short* ]] && pass "small JavaScript shell -> BLOCKED with --expect-page" || fail "small shell" "$out"
grep -qF 'bin/blocked <file> --expect-page' "$SK/SKILL.md" && pass "SKILL.md shows --expect-page" || fail "SKILL.md --expect-page" "missing"
# 2026-12-03 false OKs: the reader's browser error as the body, a Portuguese service error page, a login redirect.
for pair in reader-navigation-error.txt:reader-navigation-error reader-navigation-error.json:reader-navigation-error \
            pt-service-error-page.md:"error-wall (generic)" reader-login-redirect.md:reader-login-redirect; do
  out=$("$NODE" "$SK/bin/blocked" "$ROOT/tests/samples/${pair%%:*}"); rc=$?
  [ $rc -eq 2 ] && [[ "$out" == *"${pair#*:}"* ]] && pass "${pair%%:*} -> ${pair#*:}" || fail "${pair%%:*}" "$out"
done
for f in ok-jina-final-url-not-login.md ok-jina-login-page-requested.md ok-pt-prose-falha.md; do
  out=$("$NODE" "$SK/bin/blocked" "$ROOT/tests/samples/$f" --expect-page); rc=$?
  [ $rc -eq 0 ] && pass "$f passes with --expect-page" || fail "$f" "$out"
done
# Installed plugins live under ~/.claude; a {"type":"commonjs"} package.json above them must not break the detector.
mkdir -p "$T/cjs/parent"
printf '{"type":"commonjs"}\n' > "$T/cjs/package.json"
cp -R "$SK/bin" "$SK/lib" "$T/cjs/parent/"
out=$(printf 'fine page body that is long enough to be a real page, with plenty of visible text in it for the check to pass.' | "$NODE" "$T/cjs/parent/bin/blocked" - 2>&1); rc=$?
[ $rc -eq 0 ] && [[ "$out" == OK* ]] && pass "detector runs under a parent package.json with type commonjs" || fail "commonjs parent (rc=$rc)" "$out"
cp "$SK/lib/detect.mjs" "$T/detect.mjs"
out=$(cd "$T" && "$NODE" --input-type=module -e "
import { detect, inferLayer, firstHost, NEXT_LAYER } from './detect.mjs';
const r = [inferLayer('curl -s https://a.com -o f'), inferLayer('agent-browser open https://a.com'),
  inferLayer('agent-browser --auto-connect open https://a.com'), inferLayer('scrapling extract fetch https://a.com f'),
  inferLayer('curl -s https://r.jina.ai/https://a.com'), firstHost('see https://www.Example.com/x'),
  typeof NEXT_LAYER['http'], detect('hello').blocked];
console.log(r.join(','));" 2>&1)
[ "$out" = "http,browser-automation,browser-real,browser-stealth,fetch-render,example.com,string,false" ] \
  && pass "exports match web-unlock-guard's interface (detect, inferLayer, firstHost, NEXT_LAYER)" || fail "guard interface" "$out"

# ---------- sandboxed PATH with fakes ----------
SB="$T/bin"; mkdir -p "$SB"
printf '#!/bin/sh\nexec "%s" "$@"\n' "$NODE" > "$SB/node"
printf '#!/bin/sh\nexec "%s" "$@"\n' "$PY" > "$SB/python3"
# Fake curl: copies $FAKE_<kind>_BODY to the -o file, prints the status for -w, logs URL and body.
cat > "$SB/curl" <<'EOF'
#!/usr/bin/env bash
out=""; w=""; url=""; data=""
while [ $# -gt 0 ]; do case "$1" in
  -o) out="$2"; shift 2;; -w) w="$2"; shift 2;; -d) data="$2"; shift 2;;
  -A|-H|-X|--max-time) shift 2;;
  http*) url="$1"; shift;; *) shift;; esac; done
printf '%s | %s\n' "$url" "$data" >> "$FAKE_LOG"
# Through a proxy (server mode's proxy pass): log the proxy it got from the environment; FAKE_PROXY_DOWN=1 = the
# proxy refuses connections; FAKE_L0_PROXY_BODY = the page the site serves through the proxy.
if [ -n "${https_proxy:-}${http_proxy:-}" ]; then
  printf '%s\n' "${https_proxy:-$http_proxy}" >> "${FAKE_PROXY_LOG:-/dev/null}"
  if [ "${FAKE_PROXY_DOWN:-}" = 1 ]; then [ -n "$w" ] && printf '000'; exit 7; fi
  # FAKE_PROXY_407=1 = the proxy wants a user and password: the CONNECT gets 407 and curl exits 56
  if [ "${FAKE_PROXY_407:-}" = 1 ]; then [ -n "$w" ] && printf '000 407'; exit 56; fi
  case "$url" in https://r.jina.ai/*|https://api.*|https://google.serper.dev/*) ;; *)
    [ -n "${FAKE_L0_PROXY_BODY:-}" ] && { FAKE_L0_BODY="$FAKE_L0_PROXY_BODY"; FAKE_L0_CODE=200; FAKE_L0_FAIL=""; };; esac
fi
case "$url" in
  https://r.jina.ai/*) body="${FAKE_JINA_BODY:-}"; code=200;;
  https://api.brightdata.com/*) body="${FAKE_BD_BODY:-}"; code=200;;
  https://google.serper.dev/*) body="${FAKE_SERPER_BODY:-}"; code=200;;
  https://api.exa.ai/*) body="${FAKE_EXA_BODY:-}"; code=200;;
  *) body="${FAKE_L0_BODY:-}"; code="${FAKE_L0_CODE:-200}"
     # a network failure: real curl writes nothing, prints 000 for -w and exits non-zero
     if [ "${FAKE_L0_FAIL:-}" = 1 ]; then [ -n "$w" ] && printf '000'; exit 7; fi;;
esac
if [ -n "$body" ] && [ -n "$out" ]; then cp "$body" "$out"; elif [ -n "$out" ]; then : > "$out"; fi
[ -n "$w" ] && printf '%s' "$code"
exit 0
EOF
chmod +x "$SB"/*
export FAKE_LOG="$T/curl.log"; : > "$FAKE_LOG"
P="$T/sshbin:$SB:/usr/bin:/bin"
S="$ROOT/tests/samples"
GOOD="$S/ok-docs-page.html"; GOODMD="$S/ok-prose-mentions-captcha.md"
CF="$S/cloudflare-just-a-moment.html"; RTE="$S/reader-target-error.txt"
# The curl_cffi rung would reach the network if the host python has curl_cffi: off for every fetch.sh run here,
# except the test below that turns it on with a fake curl_cffi module.
export WEB_UNLOCK_NO_CURL_CFFI=1
fetch() { env PATH="$P" bash "$SK/bin/fetch.sh" "$@"; }

echo "== fetch.sh =="
out=$(FAKE_L0_BODY="$GOOD" fetch https://docs.example.com/hooks); rc=$?
[ $rc -eq 0 ] && [[ "$out" == "OK L0-curl "* ]] && pass "L0 serves a normal page" || fail "L0 ok" "$out"
f=$(printf '%s' "$out" | awk '{print $3}'); cmp -s "$f" "$GOOD" && pass "L0 output file holds the page" || fail "L0 output file" "$f"

out=$(FAKE_L0_BODY="$CF" FAKE_L0_CODE=403 FAKE_JINA_BODY="$GOODMD" fetch https://blocked.example.com/a -o "$T/out/a.md"); rc=$?
[ $rc -eq 0 ] && [[ "$out" == "OK L1-jina $T/out/a.md "* ]] && pass "L0 blocked (403 + Cloudflare) -> L1 r.jina.ai" || fail "L1 jina" "$out"

cat > "$SB/scrapling" <<'EOF'
#!/usr/bin/env bash
# fake: scrapling extract fetch <url> <file> ...
cp "$FAKE_SCRAPLING_BODY" "$4"
EOF
chmod +x "$SB/scrapling"
out=$(FAKE_L0_BODY="$CF" FAKE_JINA_BODY="$RTE" FAKE_SCRAPLING_BODY="$GOODMD" fetch https://blocked.example.com/b); rc=$?
[ $rc -eq 0 ] && [[ "$out" == "OK L1-scrapling "* ]] && pass "reader error page is a block -> Scrapling (when installed)" || fail "L1 scrapling" "$out"
out=$(WEB_UNLOCK_NO_SCRAPLING=1 FAKE_L0_BODY="$CF" FAKE_JINA_BODY="$RTE" FAKE_SCRAPLING_BODY="$GOODMD" fetch https://blocked.example.com/b); rc=$?
[ $rc -eq 2 ] && pass "WEB_UNLOCK_NO_SCRAPLING=1 skips Scrapling" || fail "no-scrapling" "$out"
rm -f "$SB/scrapling"

# optional rungs (curl_cffi, Lightpanda, Moli, Obscura, headed Scrapling): each is skipped when its tool is missing
# or switched off, and the BLOCKED line says so. The fakes print a good page; none of them touches the network.
out=$(FAKE_L0_BODY="$CF" FAKE_JINA_BODY="$RTE" fetch https://blocked.example.com/opt); rc=$?
[ $rc -eq 2 ] && [[ "$out" == *"skipped: "* ]] && [[ "$out" == *"curl_cffi ("* ]] && [[ "$out" == *"lightpanda (not installed"* ]] \
  && [[ "$out" == *"moli (not installed"* ]] && [[ "$out" == *"obscura (not installed"* ]] && [[ "$out" == *"scrapling (not installed)"* ]] \
  && pass "missing optional tools: each rung is skipped and named in the BLOCKED line" || fail "optional rungs skipped" "$out"
out=$(WEB_UNLOCK_NO_CURL_CFFI=1 FAKE_L0_BODY="$CF" FAKE_JINA_BODY="$RTE" fetch https://blocked.example.com/opt)
[[ "$out" == *"curl_cffi (WEB_UNLOCK_NO_CURL_CFFI=1)"* ]] && pass "WEB_UNLOCK_NO_CURL_CFFI=1 skips curl_cffi" || fail "no curl_cffi" "$out"
# curl_cffi rung with a fake module first on PYTHONPATH (no network): the page it returns names what it was given.
mkdir -p "$T/pybin" "$T/pyfake/curl_cffi"
printf '#!/bin/sh\nexec "%s" "$@"\n' "$PY" > "$T/pybin/python3"; chmod +x "$T/pybin/python3"
: > "$T/pyfake/curl_cffi/__init__.py"
cat > "$T/pyfake/curl_cffi/requests.py" <<'PYEOF'
class _R:
    status_code = 200
def get(url, impersonate=None, headers=None, **kw):
    r = _R()
    body = "<html><head><title>Hooks</title></head><body><!-- impersonate=%s headers=%s --><h1>Hooks</h1><p>" % (impersonate, ",".join(sorted(headers or {})))
    r.content = (body + "Hooks run shell commands at fixed points of a session. " * 20 + "</p></body></html>").encode()
    return r
PYEOF
out=$(env WEB_UNLOCK_NO_CURL_CFFI=0 PYTHONPATH="$(wp "$T/pyfake")" FAKE_L0_BODY="$CF" FAKE_JINA_BODY="$RTE" PATH="$T/pybin:$P" bash "$SK/bin/fetch.sh" https://blocked.example.com/cffi); rc=$?
f=$(printf '%s' "$out" | awk '{print $3}')
[ $rc -eq 0 ] && [[ "$out" == "OK L0-curl_cffi "*".html "* ]] && grep -q 'impersonate=chrome headers=Accept-Language -->' "$f" 2>/dev/null \
  && pass "curl_cffi answers after plain curl is blocked: impersonate=chrome, no fixed User-Agent, saved as .html" \
  || fail "curl_cffi rung" "$out | $(head -c 160 "$f" 2>/dev/null)"
for tool in lightpanda moli obscura; do
  up=$(printf '%s' "$tool" | tr 'a-z' 'A-Z')
  printf '#!/bin/sh\ncat "$FAKE_%s_BODY"\n' "$up" > "$SB/$tool"; chmod +x "$SB/$tool"
  out=$(env "FAKE_${up}_BODY=$GOODMD" FAKE_L0_BODY="$CF" FAKE_JINA_BODY="$RTE" PATH="$P" bash "$SK/bin/fetch.sh" https://blocked.example.com/opt); rc=$?
  [ $rc -eq 0 ] && [[ "$out" == "OK L1-$tool "* ]] && pass "$tool on PATH answers after the reader is blocked" || fail "L1 $tool" "$out"
  out=$(env "WEB_UNLOCK_NO_$up=1" "FAKE_${up}_BODY=$GOODMD" FAKE_L0_BODY="$CF" FAKE_JINA_BODY="$RTE" PATH="$P" bash "$SK/bin/fetch.sh" https://blocked.example.com/opt); rc=$?
  [ $rc -eq 2 ] && [[ "$out" == *"$tool (WEB_UNLOCK_NO_$up=1)"* ]] && pass "WEB_UNLOCK_NO_$up=1 skips $tool" || fail "no $tool" "$out"
  mv "$SB/$tool" "$T/$tool.fake"
  out=$(env "WEB_UNLOCK_$up=$T/$tool.fake" "FAKE_${up}_BODY=$GOODMD" FAKE_L0_BODY="$CF" FAKE_JINA_BODY="$RTE" PATH="$P" bash "$SK/bin/fetch.sh" https://blocked.example.com/opt); rc=$?
  [ $rc -eq 0 ] && [[ "$out" == "OK L1-$tool "* ]] && pass "WEB_UNLOCK_$up points to the $tool binary" || fail "override $tool" "$out"
done
# Firecrawl Local: the binary is `firecrawl-local`, so the loop above (name = variable) does not cover it. The fake
# prints a good page and records its arguments and FIRECRAWL_CLOUD.
printf '#!/bin/sh\necho "$FIRECRAWL_CLOUD $@" > "$FAKE_ARGS"\ncat "$FAKE_BODY"\n' > "$SB/firecrawl-local"; chmod +x "$SB/firecrawl-local"
: > "$T/fcl.args"
out=$(env FAKE_ARGS="$T/fcl.args" FAKE_BODY="$GOODMD" FAKE_L0_BODY="$CF" FAKE_JINA_BODY="$RTE" PATH="$P" bash "$SK/bin/fetch.sh" https://blocked.example.com/fcl); rc=$?
[ $rc -eq 0 ] && [[ "$out" == "OK L1-firecrawl-local "* ]] && grep -q '^off scrape https://blocked.example.com/fcl --markdown --public-only --timeout 55000' "$T/fcl.args" \
  && pass "firecrawl-local on PATH answers after the reader is blocked, with FIRECRAWL_CLOUD=off and the rung timeout" || fail "L1 firecrawl-local" "$out | $(cat "$T/fcl.args")"
out=$(env WEB_UNLOCK_NO_FIRECRAWL_LOCAL=1 FAKE_ARGS="$T/fcl.args" FAKE_BODY="$GOODMD" FAKE_L0_BODY="$CF" FAKE_JINA_BODY="$RTE" PATH="$P" bash "$SK/bin/fetch.sh" https://blocked.example.com/fcl); rc=$?
[ $rc -eq 2 ] && [[ "$out" == *"firecrawl-local (WEB_UNLOCK_NO_FIRECRAWL_LOCAL=1)"* ]] && pass "WEB_UNLOCK_NO_FIRECRAWL_LOCAL=1 skips firecrawl-local" || fail "no firecrawl-local" "$out"
rm -f "$SB/firecrawl-local"
out=$(FAKE_L0_BODY="$CF" FAKE_JINA_BODY="$RTE" fetch https://blocked.example.com/opt)
[[ "$out" == *"firecrawl-local (not installed"* ]] && pass "missing firecrawl-local is skipped and named in the BLOCKED line" || fail "firecrawl-local skipped" "$out"
# WEB_UNLOCK_RUNG_TIMEOUT: a bad value ("90s", "5") falls back to 60 instead of breaking the arithmetic; Moli and
# Obscura save HTML, so the default output name gets .html. An override that is a folder is not a binary.
printf '#!/bin/sh\necho "$@" > "$FAKE_ARGS"\ncat "$FAKE_BODY"\n' > "$SB/moli"; cp "$SB/moli" "$SB/obscura"; chmod +x "$SB/moli" "$SB/obscura"
for case_ in "moli:90s:-t 55000" "moli:120:-t 115000" "obscura:5:--timeout 55"; do
  tool=${case_%%:*}; rest=${case_#*:}; val=${rest%%:*}; want=${rest#*:}; : > "$T/rung.args"
  nomoli=0; [ "$tool" = obscura ] && nomoli=1
  out=$(env WEB_UNLOCK_NO_MOLI=$nomoli WEB_UNLOCK_RUNG_TIMEOUT="$val" FAKE_ARGS="$T/rung.args" FAKE_BODY="$GOOD" \
        FAKE_L0_BODY="$CF" FAKE_JINA_BODY="$RTE" PATH="$P" bash "$SK/bin/fetch.sh" https://blocked.example.com/to); rc=$?
  [ $rc -eq 0 ] && [[ "$out" == "OK L1-$tool "*".html "* ]] && grep -q -- "$want " "$T/rung.args" \
    && pass "WEB_UNLOCK_RUNG_TIMEOUT=$val -> $tool gets $want, HTML saved as .html" || fail "rung timeout $tool $val" "$out | $(cat "$T/rung.args")"
done
rm -f "$SB/moli" "$SB/obscura"
out=$(WEB_UNLOCK_MOLI="$T" FAKE_L0_BODY="$CF" FAKE_JINA_BODY="$RTE" fetch https://blocked.example.com/opt); rc=$?
[ $rc -eq 2 ] && [[ "$out" == *"moli (not installed"* ]] && pass "WEB_UNLOCK_MOLI pointing to a folder is not taken as the binary" || fail "opt_bin folder" "$out"
# headed Scrapling: the fake writes a page only when asked for a visible window (--no-headless)
cat > "$SB/scrapling" <<'EOF'
#!/usr/bin/env bash
case " $* " in *" --no-headless "*) cp "$FAKE_SCRAPLING_BODY" "$4";; esac
EOF
chmod +x "$SB/scrapling"
out=$(WEB_UNLOCK_HEADFUL=1 DISPLAY=:99 FAKE_L0_BODY="$CF" FAKE_JINA_BODY="$RTE" FAKE_SCRAPLING_BODY="$GOODMD" fetch https://blocked.example.com/h); rc=$?
[ $rc -eq 0 ] && [[ "$out" == "OK L1-scrapling-headed "* ]] && pass "WEB_UNLOCK_HEADFUL=1: headless Scrapling blocked -> Scrapling with a visible window" || fail "headed" "$out"
out=$(DISPLAY=:99 FAKE_L0_BODY="$CF" FAKE_JINA_BODY="$RTE" FAKE_SCRAPLING_BODY="$GOODMD" fetch https://blocked.example.com/h); rc=$?
[ $rc -eq 2 ] && [[ "$out" == *"headed Scrapling (set WEB_UNLOCK_HEADFUL=1)"* ]] && pass "visible-window rung is off by default and says how to turn it on" || fail "headed default off" "$out"
if [ "$(uname -s)" != Darwin ]; then
  out=$(env -u DISPLAY -u WAYLAND_DISPLAY WEB_UNLOCK_HEADFUL=1 FAKE_L0_BODY="$CF" FAKE_JINA_BODY="$RTE" FAKE_SCRAPLING_BODY="$GOODMD" PATH="$P" bash "$SK/bin/fetch.sh" https://blocked.example.com/h); rc=$?
  [ $rc -eq 2 ] && [[ "$out" == *"headed Scrapling (no display"* ]] && pass "no display -> the visible-window rung is skipped and says why" || fail "headed no display" "$out"
fi
rm -f "$SB/scrapling"

out=$(FAKE_L0_BODY="$CF" FAKE_JINA_BODY="$RTE" fetch https://blocked.example.com/c); rc=$?
[ $rc -eq 2 ] && [[ "$out" == *"L2 unavailable"* ]] && [[ "$out" == *"BLOCKED L1-jina"* ]] \
  && pass "all layers blocked, no route, no keys -> clear BLOCKED line, exit 2" || fail "L2 unavailable" "$out"

cat > "$T/sites.json" <<'EOF'
{"hosts": {"example.com": {"tags": ["antibot"], "route": "fetch-unlock", "how": "the site's JSON API at /api/items"},
           "*.shop.test": {"route": "browser-real", "how": "chrome-real.sh"},
           "m.example.net": {"alias_of": "example.com"}}}
EOF
out=$(WEB_UNLOCK_SITES="$T/sites.json" FAKE_L0_BODY="$CF" FAKE_JINA_BODY="$RTE" fetch https://www.sub.example.com/x); rc=$?
[ $rc -eq 2 ] && [[ "$out" == *"known route for sub.example.com -> fetch-unlock: the site's JSON API"* ]] \
  && pass "sites.json route found through a parent domain" || fail "sites parent" "$out"
out=$(WEB_UNLOCK_SITES="$T/sites.json" FAKE_L0_BODY="$CF" FAKE_JINA_BODY="$RTE" fetch https://a.shop.test/x)
[[ "$out" == *"browser-real: chrome-real.sh"* ]] && pass "sites.json *.domain wildcard" || fail "sites wildcard" "$out"
out=$(WEB_UNLOCK_SITES="$T/sites.json" FAKE_L0_BODY="$CF" FAKE_JINA_BODY="$RTE" fetch https://m.example.net/x)
[[ "$out" == *"fetch-unlock"* ]] && pass "sites.json alias_of" || fail "sites alias" "$out"
mkdir -p "$HOME/.config/web-unlock"; cp "$T/sites.json" "$HOME/.config/web-unlock/sites.json"
out=$(FAKE_L0_BODY="$CF" FAKE_JINA_BODY="$RTE" fetch https://example.com/x)
[[ "$out" == *"fetch-unlock"* ]] && pass "user registry in ~/.config/web-unlock/sites.json wins over the bundled one" || fail "user registry" "$out"
rm -f "$HOME/.config/web-unlock/sites.json"

printf '%s=%s\n' BRIGHTDATA_API_KEY "$DUMMY" BRIGHTDATA_UNLOCKER_ZONE zone1 > "$HOME/.config/web-unlock/env"
out=$(FAKE_L0_BODY="$CF" FAKE_JINA_BODY="$RTE" FAKE_BD_BODY="$GOODMD" fetch https://blocked.example.com/d); rc=$?
[ $rc -eq 0 ] && [[ "$out" == "OK L2-brightdata "* ]] && pass "keys from ~/.config/web-unlock/env enable Bright Data at L2" || fail "L2 brightdata" "$out"
rm -f "$HOME/.config/web-unlock/env"

: > "$FAKE_LOG"
out=$(FAKE_L0_BODY="$GOOD" FAKE_JINA_BODY="$GOODMD" fetch https://docs.example.com/x --start L1 2>&1)
grep -q "^https://docs.example.com/x |" "$FAKE_LOG" && fail "--start L1 must skip L0" "$(cat "$FAKE_LOG")" || pass "--start L1 skips plain curl"
out=$(fetch https://x.example --bogus 2>&1); rc=$?
[ $rc -eq 1 ] && pass "unknown option -> usage, exit 1" || fail "unknown option" "$out"

echo "== search.sh =="
search() { env PATH="$P" bash "$SK/bin/search.sh" "$@"; }
out=$(search "hooks" 2>"$T/err"); rc=$?
[ $rc -eq 1 ] && grep -q "no provider answered" "$T/err" && pass "no provider available -> exit 1 with a hint" || fail "no provider" "$out $(cat "$T/err")"
printf '{"organic":[{"title":"Hooks","link":"https://docs.example.com/hooks","snippet":"Hook events"},{"title":"No link"}]}' > "$T/serper.json"
: > "$FAKE_LOG"
out=$(SERPER_API_KEY="$DUMMY" FAKE_SERPER_BODY="$T/serper.json" search "ferramenta x" --gl br --hl pt-br); rc=$?
[ $rc -eq 0 ] && [ "$(printf '%s\n' "$out" | wc -l | tr -d ' ')" = 1 ] && [[ "$out" == *'"provider": "serper"'* ]] \
  && pass "Serper with a key: one normalized JSON line (rows without a URL dropped)" || fail "serper" "$out"
grep -q '"gl":"br","hl":"pt-br"' "$FAKE_LOG" && pass "--gl/--hl reach the Serper request" || fail "gl/hl" "$(cat "$FAKE_LOG")"
cat > "$SB/mcporter" <<'EOF'
#!/usr/bin/env bash
printf '%s' '{"content":[{"type":"text","text":"Title: Exa hit\nURL: https://exa.example/a\nHighlights: some text\n\nTitle: Second\nURL: https://exa.example/b\n"}]}'
EOF
chmod +x "$SB/mcporter"
out=$(SERPER_API_KEY="$DUMMY" FAKE_SERPER_BODY="$T/serper.json" search "q"); rc=$?
[ $rc -eq 0 ] && [[ "$out" == *'"provider": "exa-mcp"'* ]] && [[ "$out" != *serper* ]] \
  && pass "free Exa MCP (mcporter) goes first and stops the failover" || fail "exa-mcp first" "$out"
out=$(SERPER_API_KEY="$DUMMY" FAKE_SERPER_BODY="$T/serper.json" search "q" --provider all)
[[ "$out" == *exa-mcp* ]] && [[ "$out" == *serper* ]] && pass "--provider all queries every available provider" || fail "provider all" "$out"
rm -f "$SB/mcporter"
printf '#!/usr/bin/env bash\ncat "%s"\n' "$S/ok-search-json.txt" > "$SB/tvly"; chmod +x "$SB/tvly"
out=$(search "q" --provider tavily); rc=$?
[ $rc -eq 0 ] && [[ "$out" == *'"provider": "tavily"'* ]] && pass "--provider tavily uses the tvly CLI" || fail "tavily" "$out"

out=$(WEB_UNLOCK_SEARCH_ORDER="serper,tavily" SERPER_API_KEY="$DUMMY" FAKE_SERPER_BODY="$T/serper.json" search "q"); rc=$?
[ $rc -eq 0 ] && [[ "$out" == *'"provider": "serper"'* ]] && [[ "$out" != *tavily* ]] \
  && pass "WEB_UNLOCK_SEARCH_ORDER puts serper before tavily" || fail "search order" "$out"
mkdir -p "$HOME/.config/web-unlock"; echo 'WEB_UNLOCK_SEARCH_ORDER="tavily"' > "$HOME/.config/web-unlock/env"
out=$(SERPER_API_KEY="$DUMMY" FAKE_SERPER_BODY="$T/serper.json" search "q"); rc=$?
[ $rc -eq 0 ] && [[ "$out" == *'"provider": "tavily"'* ]] && [[ "$out" != *serper* ]] \
  && pass "settings in the user folder's env file reach search.sh" || fail "env-file order" "$out"
rm -f "$HOME/.config/web-unlock/env"
out=$(WEB_UNLOCK_SEARCH_ORDER="bogus" search "q" 2>"$T/err"); rc=$?
[ $rc -eq 1 ] && grep -q "unknown provider bogus" "$T/err" && pass "unknown provider in WEB_UNLOCK_SEARCH_ORDER -> exit 1 with its name" || fail "bogus order" "$out $(cat "$T/err")"

echo "== user folder (WEB_UNLOCK_HOME, user-config.sh) =="
uc() { env PATH="$P" bash "$SK/bin/user-config.sh" "$@"; }
out=$(uc); rc=$?
[ $rc -eq 0 ] && [[ "$out" == *"home $HOME/.config/web-unlock (exists)"* ]] && [[ "$out" == *"sites $HOME/.config/web-unlock/sites.json"*"from your folder"* ]] \
  && cmp -s "$HOME/.config/web-unlock/sites.json" "$SK/sites.starter.json" && [[ "$out" != *"rules "* ]] \
  && pass "user-config.sh on first use seeds the registry quietly; no rules" || fail "uc empty" "$out"
U="$T/mine"
out=$(WEB_UNLOCK_HOME="$U" uc --init); rc=$?
[ $rc -eq 0 ] && cmp -s "$U/sites.json" "$SK/sites.starter.json" && [ -d "$U/references" ] && [[ "$out" == *"sites $U/sites.json"*"from your folder"* ]] \
  && pass "--init seeds WEB_UNLOCK_HOME/sites.json and references/" || fail "uc init" "$out"
echo '{"hosts":{"a.example":{},"b.example":{}}}' > "$U/sites.json"
WEB_UNLOCK_HOME="$U" uc --init >/dev/null
grep -q a.example "$U/sites.json" && pass "--init keeps an existing sites.json" || fail "uc init keeps"
printf '# my rules\n' > "$U/rules.md"; printf 'x\n' > "$U/references/search-doctrine.md"; printf 'y\n' > "$U/references/mine.md"
printf 'SECRET_THING=%s\n' "$DUMMY" > "$U/env"
out=$(WEB_UNLOCK_HOME="$U" uc)
[[ "$out" == *"rules $U/rules.md"* ]] && pass "rules files in the user folder are listed" || fail "uc rules" "$out"
[[ "$out" == *"reference $U/references/search-doctrine.md replaces $SK/references/search-doctrine.md"* ]] && [[ "$out" == *"reference $U/references/mine.md"$'\n'* || "$out" == *"reference $U/references/mine.md" ]] \
  && pass "user references: same name replaces the bundled one, others add" || fail "uc refs" "$out"
[[ "$out" == *"(2 hosts, from your folder;"* ]] && pass "registry from the user folder, with its host count" || fail "uc sites" "$out"
[[ "$out" == *"env $U/env (present)"* ]] && [[ "$out" != *"$DUMMY"* ]] && pass "env file reported present, values never printed" || fail "uc env" "$out"
out=$(WEB_UNLOCK_HOME="$U" WEB_UNLOCK_SITES="$T/sites.json" uc)
[[ "$out" == *"sites $T/sites.json (3 hosts, from WEB_UNLOCK_SITES;"* ]] && pass "WEB_UNLOCK_SITES wins over the user folder" || fail "uc env sites" "$out"
cp "$T/sites.json" "$U/sites.json"
out=$(WEB_UNLOCK_HOME="$U" FAKE_L0_BODY="$CF" FAKE_JINA_BODY="$RTE" fetch https://example.com/x)
[[ "$out" == *"fetch-unlock"* ]] && pass "fetch.sh reads the registry in WEB_UNLOCK_HOME" || fail "fetch home" "$out"
printf '%s=%s\n' BRIGHTDATA_API_KEY "$DUMMY" BRIGHTDATA_UNLOCKER_ZONE zone1 > "$U/env"
out=$(WEB_UNLOCK_HOME="$U" FAKE_L0_BODY="$CF" FAKE_JINA_BODY="$RTE" FAKE_BD_BODY="$GOODMD" fetch https://blocked.test/e); rc=$?
[ $rc -eq 0 ] && [[ "$out" == "OK L2-brightdata "* ]] && pass "fetch.sh loads keys from WEB_UNLOCK_HOME/env" || fail "fetch home env" "$out"
echo "CHROME_REAL_PORT=9222" > "$U/env"
out=$(WEB_UNLOCK_HOME="$U" CHROME_REAL_PROFILE="$T/prof" env PATH="$P" bash "$SK/bin/chrome-real.sh" status 2>&1)
[[ "$out" == *"WARNING: port 9222"* ]] && pass "chrome-real.sh reads CHROME_REAL_* from the user folder's env file" || fail "chrome env" "$out"
out=$(uc --bogus 2>&1); rc=$?
[ $rc -eq 1 ] && pass "user-config.sh unknown option -> exit 1" || fail "uc bogus" "$out"

echo "== review fixes =="
out=$("$NODE" "$SK/bin/blocked" "$S/generic-pt-error-page.html"); [[ "$out" == *"error-wall (generic)"* ]] && pass "Portuguese error wall on a non-Mercado Livre page is labelled generic" || fail "pt wall label generic" "$out"
out=$("$NODE" "$SK/bin/blocked" "$S/mercadolivre-pt-error-wall.txt"); [[ "$out" == *"mercadolibre-error-wall (mercadolibre)"* ]] && pass "the same wall on Mercado Livre keeps its Mercado Livre label" || fail "pt wall label ml" "$out"
# 3: a variable set by the caller wins over the env file
mkdir -p "$HOME/.config/web-unlock"; echo 'WEB_UNLOCK_SEARCH_ORDER="tavily"' > "$HOME/.config/web-unlock/env"
out=$(WEB_UNLOCK_SEARCH_ORDER="serper" SERPER_API_KEY="$DUMMY" FAKE_SERPER_BODY="$T/serper.json" search "q"); rc=$?
[ $rc -eq 0 ] && [[ "$out" == *'"provider": "serper"'* ]] && pass "explicit WEB_UNLOCK_SEARCH_ORDER beats the env file" || fail "explicit beats file" "$out"
rm -f "$HOME/.config/web-unlock/env"
# 9: WEB_UNLOCK_HOME inside the env file is ignored, so all lookups use one folder
H9="$T/h9"; mkdir -p "$H9" "$T/elsewhere"; echo '{"hosts":{"one.example":{}}}' > "$H9/sites.json"
printf 'WEB_UNLOCK_HOME=%s\n' "$T/elsewhere" > "$H9/env"
out=$(WEB_UNLOCK_HOME="$H9" env PATH="$P" bash "$SK/bin/user-config.sh")
[[ "$out" == *"home $H9 (exists)"* ]] && [[ "$out" == *"sites $H9/sites.json (1 hosts, from your folder;"* ]] \
  && pass "WEB_UNLOCK_HOME in the env file is ignored" || fail "home in env file" "$out"
# 6: host count matches what fetch.sh reads ("hosts" only) and skips "_" notes
echo '{"_doc":"x","hosts":{"_note":"y","a.example":{},"b.example":{}}}' > "$H9/sites.json"
out=$(WEB_UNLOCK_HOME="$H9" env PATH="$P" bash "$SK/bin/user-config.sh")
[[ "$out" == *"(2 hosts, from your folder;"* ]] && pass "host count skips _doc and _ notes" || fail "count notes" "$out"
echo '{"a.example":{},"b.example":{}}' > "$H9/sites.json"
out=$(WEB_UNLOCK_HOME="$H9" env PATH="$P" bash "$SK/bin/user-config.sh")
[[ "$out" == *"(2 hosts, from your folder;"* ]] && pass "a file without \"hosts\" is a flat host map, as fetch.sh and the guard read it" || fail "count no hosts" "$out"
# 7: --init failure is reported, not "seeded"
printf 'x' > "$T/afile"
out=$(WEB_UNLOCK_HOME="$(wp "$T/afile")/sub" env PATH="$P" bash "$SK/bin/user-config.sh" --init 2>&1); rc=$?
[ $rc -ne 0 ] && [[ "$out" != *seeded* ]] && pass "--init that cannot create the folder exits non-zero" || fail "init failure" "rc=$rc $out"
# 4: scripts work through a symlink (skipped where ln -s copies, as on Git Bash)
mkdir -p "$T/links"; ln -s "$SK/bin/user-config.sh" "$T/links/uc" 2>/dev/null; ln -s "$SK/bin/search.sh" "$T/links/search" 2>/dev/null
if [ -L "$T/links/uc" ]; then
  out=$(env PATH="$P" bash "$T/links/uc" 2>&1); rc=$?
  [ $rc -eq 0 ] && [[ "$out" == *"sites "* ]] && pass "user-config.sh runs through a symlink" || fail "symlink uc" "$out"
  echo 'WEB_UNLOCK_SEARCH_ORDER="tavily"' > "$HOME/.config/web-unlock/env"
  out=$(env PATH="$P" SERPER_API_KEY="$DUMMY" FAKE_SERPER_BODY="$T/serper.json" bash "$T/links/search" q 2>&1); rc=$?
  rm -f "$HOME/.config/web-unlock/env"
  [ $rc -eq 0 ] && [[ "$out" == *'"provider": "tavily"'* ]] && pass "search.sh through a symlink still loads the env file" || fail "symlink search" "$out"
else pass "symlink checks skipped: ln -s made a copy on this system"; fi
# 5: chrome-real.sh does not export the env file's API keys to the processes it starts
H5="$T/h5"; mkdir -p "$H5"; printf '%s=%s\n' SOME_API_KEY "$DUMMY" CHROME_REAL_PORT 9231 > "$H5/env"
printf '#!/bin/sh\nenv > "%s"\n' "$T/ps-env.txt" > "$SB/ps"; chmod +x "$SB/ps"; rm -f "$T/ps-env.txt"
out=$(WEB_UNLOCK_HOME="$H5" CHROME_REAL_APP="$T/fake-chrome" CHROME_REAL_PROFILE="$T/prof5" env PATH="$P" bash "$SK/bin/chrome-real.sh" status 2>&1)
if [ -f "$T/ps-env.txt" ]; then
  ! grep -q SOME_API_KEY "$T/ps-env.txt" && pass "chrome-real.sh keeps API keys out of child processes" || fail "chrome env leak" "key found in the child's environment"
else pass "chrome-real child-env check skipped: no process lookup on this OS ($out)"; fi
rm -f "$SB/ps"
# 5b: with the real ps, a profile that no browser uses is "not running" (the lookup used to match its own grep)
if command -v ps >/dev/null 2>&1 && ps axo pid=,command= >/dev/null 2>&1; then
  bad=0
  for _ in 1 2 3 4 5; do
    out=$(CHROME_REAL_APP="$T/fake-chrome" CHROME_REAL_PROFILE="$T/profile-of-nobody" CHROME_REAL_PORT=59123 bash "$SK/bin/chrome-real.sh" stop 2>&1)
    [ "$out" = "was not running" ] || bad=1
  done
  [ $bad = 0 ] && pass "chrome-real.sh does not take its own process lookup for a running Chrome" || fail "chrome pid self-match" "$out"
else pass "chrome-real self-match check skipped: no ps on this system"; fi
# 10: install.sh seeds the folder through user-config.sh --init (which also makes references/)
H10="$T/h10"; out=$(WEB_UNLOCK_HOME="$H10" CLAUDE_CONFIG_DIR="$T/cc10" bash "$ROOT/install.sh" 2>&1); rc=$?
[ $rc -eq 0 ] && [ -f "$H10/sites.json" ] && [ -d "$H10/references" ] && pass "install.sh seeds through user-config.sh --init" || fail "install init" "rc=$rc $out"
NONODE="/usr/bin:/bin"
if env PATH="$NONODE" bash -c "command -v node" >/dev/null 2>&1; then pass "install.sh without node: skipped (node is in $NONODE)"
else
  H11="$T/h11"; out=$(env PATH="$NONODE" WEB_UNLOCK_HOME="$H11" CLAUDE_CONFIG_DIR="$T/cc11" bash "$ROOT/install.sh" 2>&1); rc=$?
  [ $rc -eq 0 ] && [ -f "$T/cc11/skills/web-unlock/SKILL.md" ] && [[ "$out" == *"not created now"* ]] \
    && pass "install.sh without node still installs the skill and says the folder waits" || fail "install no node" "rc=$rc $out"
fi

echo "== first-run seed (lib/seed.mjs, SessionStart hook) =="
SEED="$SK/lib/seed.mjs"
# what the plugin's hook runs: node seed.mjs, with only HOME set
SH="$T/seedhome"; mkdir -p "$SH"
out=$(env -u WEB_UNLOCK_HOME HOME="$SH" USERPROFILE="$SH" "$NODE" "$SEED" </dev/null 2>&1); rc=$?
[ $rc -eq 0 ] && [ -z "$out" ] && cmp -s "$SH/.config/web-unlock/sites.json" "$SK/sites.starter.json" \
  && cmp -s "$SH/.config/web-unlock/env" "$SK/env.default" && [ -d "$SH/.config/web-unlock/references" ] \
  && pass "missing folder -> created with sites.json, env and references/, silently, exit 0" || fail "seed missing" "rc=$rc $out"
n=$("$PY" -c 'import json,sys; d=json.load(open(sys.argv[1],encoding="utf-8")); print(d["hosts"] == {} and "_doc" in d)' "$SH/.config/web-unlock/sites.json" 2>&1)
[ "$n" = "True" ] && pass "seeded sites.json is empty ({\"hosts\": {}} + _doc), not a copy of the bundled one" || fail "seed hosts key" "$n"
case "$(uname -s)" in MINGW*|MSYS*|CYGWIN*) pass "env file mode check skipped on Windows";;
  *) m=$(ls -l "$SH/.config/web-unlock/env" | cut -c1-10)
     [ "$m" = "-rw-------" ] && pass "seeded env file is private (600)" || fail "env mode" "$m";; esac
# existing files: byte-identical afterwards
printf '{"hosts":{"mine.example":{"route":"http"}}}\n' > "$SH/.config/web-unlock/sites.json"
printf 'EXA_API_KEY=%s\n' "$DUMMY" > "$SH/.config/web-unlock/env"
cp "$SH/.config/web-unlock/sites.json" "$T/sites.before"; cp "$SH/.config/web-unlock/env" "$T/env.before"
out=$(env -u WEB_UNLOCK_HOME HOME="$SH" USERPROFILE="$SH" "$NODE" "$SEED" 2>&1); rc=$?
[ $rc -eq 0 ] && [ -z "$out" ] && cmp -s "$T/sites.before" "$SH/.config/web-unlock/sites.json" && cmp -s "$T/env.before" "$SH/.config/web-unlock/env" \
  && pass "existing sites.json and env are byte-identical after a seed" || fail "seed keeps" "rc=$rc $out"
out=$(WEB_UNLOCK_HOME="$SH/.config/web-unlock" uc --init); rc=$?
[ $rc -eq 0 ] && [[ "$out" == *"kept "*"sites.json"* ]] && cmp -s "$T/sites.before" "$SH/.config/web-unlock/sites.json" \
  && pass "--init says kept and leaves the file alone" || fail "init kept" "$out"
# env overrides: WEB_UNLOCK_HOME, WEB_UNLOCK_ENV, WEB_UNLOCK_SITES
SH2="$T/seedhome2"; mkdir -p "$SH2"
out=$(HOME="$SH2" USERPROFILE="$SH2" WEB_UNLOCK_HOME="$T/override" "$NODE" "$SEED" 2>&1); rc=$?
[ $rc -eq 0 ] && [ -f "$T/override/sites.json" ] && [ -f "$T/override/env" ] && [ ! -e "$SH2/.config" ] \
  && pass "WEB_UNLOCK_HOME is respected (nothing under ~/.config)" || fail "seed override" "rc=$rc $out"
out=$(HOME="$SH2" USERPROFILE="$SH2" WEB_UNLOCK_HOME="$T/override2" WEB_UNLOCK_ENV="$T/keys/web.env" WEB_UNLOCK_SITES="$T/sites.json" "$NODE" "$SEED" 2>&1); rc=$?
[ $rc -eq 0 ] && [ -f "$T/keys/web.env" ] && [ ! -e "$T/override2/env" ] && [ ! -e "$T/override2/sites.json" ] \
  && pass "WEB_UNLOCK_ENV and WEB_UNLOCK_SITES are respected" || fail "seed env/sites override" "rc=$rc $out"
# cannot write: never crashes, never prints
printf 'x' > "$T/afile2"
out=$(HOME="$SH2" USERPROFILE="$SH2" WEB_UNLOCK_HOME="$(wp "$T/afile2")/sub" "$NODE" "$SEED" 2>&1); rc=$?
[ $rc -eq 0 ] && [ -z "$out" ] && pass "folder that cannot be created (path under a file) -> exit 0, no output" || fail "seed unwritable" "rc=$rc $out"
mkdir -p "$T/rel"
out=$(cd "$T/rel" && HOME="$SH2" USERPROFILE="$SH2" WEB_UNLOCK_HOME="relhome" "$NODE" "$SEED" 2>&1); rc=$?
[ $rc -eq 0 ] && [ -z "$out" ] && [ -z "$(ls -A "$T/rel")" ] && pass "relative WEB_UNLOCK_HOME is not seeded into the current folder" || fail "seed relative" "rc=$rc $out $(ls -A "$T/rel")"
mkdir -p "$T/ro"; chmod 555 "$T/ro"
if [ -w "$T/ro" ]; then pass "read-only folder check skipped: this user can write anyway (root or Windows)"
else
  out=$(HOME="$SH2" USERPROFILE="$SH2" WEB_UNLOCK_HOME="$T/ro/web-unlock" "$NODE" "$SEED" 2>&1); rc=$?
  [ $rc -eq 0 ] && [ -z "$out" ] && [ ! -e "$T/ro/web-unlock" ] && pass "read-only parent folder -> exit 0, no output" || fail "seed readonly" "rc=$rc $out"
fi
chmod 755 "$T/ro"
# WEB_UNLOCK_SITES set in the env file (not the environment) also means "no copy here", as user-config.sh reads it
SH3="$T/seedhome3"; mkdir -p "$SH3/.config/web-unlock"
printf '# mine\nexport WEB_UNLOCK_SITES="$HOME/shared/sites.json"\n' > "$SH3/.config/web-unlock/env"
out=$(env -u WEB_UNLOCK_HOME -u WEB_UNLOCK_SITES HOME="$SH3" USERPROFILE="$SH3" "$NODE" "$SEED" 2>&1); rc=$?
[ $rc -eq 0 ] && [ ! -e "$SH3/.config/web-unlock/sites.json" ] && [ -d "$SH3/.config/web-unlock/references" ] \
  && pass "WEB_UNLOCK_SITES in the env file: the hook does not copy the registry" || fail "seed sites from env file" "rc=$rc $out $(ls -A "$SH3/.config/web-unlock")"
# a write that fails half-way (disk full) leaves no empty file behind; the next run seeds it whole
SH4="$T/seedhome4"; mkdir -p "$SH4"
FAILW="data:text/javascript,import fs from 'node:fs'; fs.writeSync = () => { throw Object.assign(new Error('no space'), { code: 'ENOSPC' }); };"
out=$(env -u WEB_UNLOCK_HOME HOME="$SH4" USERPROFILE="$SH4" "$NODE" --import "$FAILW" "$SEED" 2>&1); rc=$?
[ $rc -eq 0 ] && [ ! -e "$SH4/.config/web-unlock/sites.json" ] && [ ! -e "$SH4/.config/web-unlock/env" ] \
  && pass "failed write -> no empty sites.json or env left behind" || fail "seed failed write" "rc=$rc $out $(ls -A "$SH4/.config/web-unlock" 2>&1)"
env -u WEB_UNLOCK_HOME HOME="$SH4" USERPROFILE="$SH4" "$NODE" "$SEED"
cmp -s "$SH4/.config/web-unlock/env" "$SK/env.default" && cmp -s "$SH4/.config/web-unlock/sites.json" "$SK/sites.starter.json" \
  && pass "and the next run seeds both files whole" || fail "seed after failed write"
# the seeded folder behaves exactly like no folder at all (only the registry's path in messages differs)
NOF="$T/nofolder"; SEEDED="$T/seededfolder"
WEB_UNLOCK_HOME="$SEEDED" "$NODE" "$SEED"
same=1; diffs=""
[ -f "$SEEDED/sites.json" ] && [ -f "$SEEDED/env" ] || { same=0; diffs="seed did not write $SEEDED"; }
for u in https://www.reddit.com/r/x https://blocked.example.com/z https://youtube.com/watch?v=1; do
  a=$(WEB_UNLOCK_HOME="$NOF" FAKE_L0_BODY="$CF" FAKE_JINA_BODY="$RTE" fetch "$u" 2>&1 | sed -e "s#$NOF#H#g" -e "s#$SK/sites.json#H/sites.json#g")
  b=$(WEB_UNLOCK_HOME="$SEEDED" FAKE_L0_BODY="$CF" FAKE_JINA_BODY="$RTE" fetch "$u" 2>&1 | sed "s#$SEEDED#H#g")
  [ "$a" = "$b" ] || { same=0; diffs="$diffs | fetch $u: [$a] vs [$b]"; }
done
a=$(WEB_UNLOCK_HOME="$NOF" SERPER_API_KEY="$DUMMY" FAKE_SERPER_BODY="$T/serper.json" search "q" 2>&1)
b=$(WEB_UNLOCK_HOME="$SEEDED" SERPER_API_KEY="$DUMMY" FAKE_SERPER_BODY="$T/serper.json" search "q" 2>&1)
[ "$a" = "$b" ] || { same=0; diffs="$diffs | search: [$a] vs [$b]"; }
a=$(WEB_UNLOCK_HOME="$NOF" CHROME_REAL_PORT=1 CHROME_REAL_PROFILE="$T/prof" env PATH="$P" bash "$SK/bin/chrome-real.sh" status 2>&1)
b=$(WEB_UNLOCK_HOME="$SEEDED" CHROME_REAL_PORT=1 CHROME_REAL_PROFILE="$T/prof" env PATH="$P" bash "$SK/bin/chrome-real.sh" status 2>&1)
[ "$a" = "$b" ] || { same=0; diffs="$diffs | chrome-real: [$a] vs [$b]"; }
[ ! -e "$NOF" ] || { same=0; diffs="$diffs | fetch/search created $NOF"; }
[ $same = 1 ] && pass "seeded defaults behave like no folder (fetch.sh on registry hosts, search.sh, chrome-real.sh)" || fail "seeded = none" "$diffs"
# the plugin hook points at this script
"$PY" - "$ROOT/hooks/hooks.json" "$ROOT" <<'PYEOF' && pass "hooks/hooks.json: a SessionStart hook runs lib/seed.mjs with node" || fail "hooks.json"
import json, os, sys
h = json.load(open(sys.argv[1], encoding="utf-8"))["hooks"]["SessionStart"][0]["hooks"][0]
assert h["command"] == "node", h
f = h["args"][0].replace("${CLAUDE_PLUGIN_ROOT}", sys.argv[2])
assert os.path.isfile(f), f
PYEOF

echo "== registry overlay (bundled first, yours on top) =="
# a fake bundled skill so a "plugin update" can be simulated without touching the real one
FS="$T/fakeskill"; mkdir -p "$FS"; cp -R "$SK/bin" "$SK/lib" "$FS/"
printf '{"hosts":{"bundled.example":{"route":"http","how":"bundled-only"},"both.example":{"route":"http","how":"bundled-entry","tags":["x"]},"alias.example":{"alias_of":"bundled.example"}}}\n' > "$FS/sites.json"
cp "$SK/sites.starter.json" "$FS/"
OV="$T/overlay"; mkdir -p "$OV"
printf '{"hosts":{"mine.example":{"route":"browser-real","how":"user-only"},"both.example":{"route":"api","how":"user-entry"}}}\n' > "$OV/sites.json"
lk() { WEB_UNLOCK_HOME="$OV" env PATH="$P" bash "$FS/bin/sites" "$1" 2>&1; }
[[ "$(lk mine.example)" == *'"how": "user-only"'* ]] && pass "overlay: a host only in your file is found" || fail "overlay user-only" "$(lk mine.example)"
[[ "$(lk https://www.bundled.example/x)" == *'"how": "bundled-only"'* ]] && pass "overlay: a host only in the bundled file is found" || fail "overlay bundled-only" "$(lk bundled.example)"
out=$(lk both.example)
[[ "$out" == *'"how": "user-entry"'* ]] && [[ "$out" != *bundled-entry* ]] && [[ "$out" != *tags* ]] \
  && pass "overlay: same host in both -> your whole entry wins (no bundled fields mixed in)" || fail "overlay both" "$out"
[[ "$(lk alias.example)" == *'"how": "bundled-only"'* ]] && pass "overlay: alias_of is followed in the merged view" || fail "overlay alias" "$(lk alias.example)"
out=$(WEB_UNLOCK_HOME="$OV" FAKE_L0_BODY="$CF" FAKE_JINA_BODY="$RTE" env PATH="$P" bash "$FS/bin/fetch.sh" https://bundled.example/x 2>&1)
[[ "$out" == *"known route for bundled.example -> http: bundled-only"* ]] && pass "fetch.sh reads the merged view (bundled host)" || fail "fetch overlay bundled" "$out"
out=$(WEB_UNLOCK_HOME="$OV" FAKE_L0_BODY="$CF" FAKE_JINA_BODY="$RTE" env PATH="$P" bash "$FS/bin/fetch.sh" https://both.example/x 2>&1)
[[ "$out" == *"-> api: user-entry"* ]] && pass "fetch.sh reads the merged view (your entry wins)" || fail "fetch overlay both" "$out"
# a seeded user gets a host the next plugin version adds to the bundled file
SU="$T/seeduser"; WEB_UNLOCK_HOME="$SU" "$NODE" "$FS/lib/seed.mjs"
cmp -s "$SU/sites.json" "$FS/sites.starter.json" || fail "overlay seed" "not seeded from the starter"
printf '{"hosts":{"new-in-update.example":{"route":"fetch-render","how":"added later"}}}\n' > "$FS/sites.json"
[[ "$(WEB_UNLOCK_HOME="$SU" env PATH="$P" bash "$FS/bin/sites" new-in-update.example)" == *'"how": "added later"'* ]] \
  && pass "overlay: a bundled update reaches a seeded user" || fail "overlay update" "$(WEB_UNLOCK_HOME="$SU" bash "$FS/bin/sites" new-in-update.example)"
# an old user file that is a full copy of the bundled registry keeps working: it overrides what it lists
cp "$SK/sites.json" "$T/fullcopy.json"
first=$("$PY" -c 'import json,sys; print(next(k for k in json.load(open(sys.argv[1],encoding="utf-8"))["hosts"] if not k.startswith("_")))' "$SK/sites.json")
out=$(WEB_UNLOCK_SITES="$T/fullcopy.json" env PATH="$P" bash "$SK/bin/sites" "$first")
[ -n "$out" ] && pass "overlay: a full copy of the bundled file still works ($first found)" || fail "overlay full copy" "$out"
out=$(WEB_UNLOCK_HOME="$OV" env PATH="$P" bash "$FS/bin/user-config.sh")
[[ "$out" == *"(2 hosts, from your folder; 3 with the bundled ones)"* ]] && pass "user-config.sh shows your hosts and the merged count" || fail "overlay count" "$out"

echo "== chrome-real.sh / cdp.mjs =="
out=$(env PATH="$P" CHROME_REAL_PORT=1 CHROME_REAL_PROFILE="$T/prof" bash "$SK/bin/chrome-real.sh" status 2>&1)
[[ "$out" == stopped* ]] && pass "status with nothing running -> stopped" || fail "status" "$out"
case "$(uname -s)" in
  Darwin) REALP="$HOME/Library/Application Support/Google/Chrome/Default";;
  Linux) REALP="$HOME/.config/google-chrome/Default";;
  *) REALP="";;
esac
if [ -n "$REALP" ]; then
  out=$(env PATH="$P" CHROME_REAL_PROFILE="$REALP" bash "$SK/bin/chrome-real.sh" start 2>&1); rc=$?
  [ $rc -eq 2 ] && [[ "$out" == REFUSED* ]] && pass "refuses to use a real Chrome profile" || fail "real profile refusal" "$out"
else
  out=$(env PATH="$P" CHROME_REAL_PROFILE="$T/prof" bash "$SK/bin/chrome-real.sh" start 2>&1); rc=$?
  [ $rc -eq 3 ] && [[ "$out" == UNSUPPORTED* ]] && pass "Windows: start says unsupported, exit 3" || fail "windows unsupported" "$out"
fi
out=$(env PATH="$P" bash "$SK/bin/chrome-real.sh" bogus 2>&1); rc=$?
[ $rc -eq 2 ] && pass "unknown subcommand -> usage, exit 2" || fail "bogus subcommand" "$out"
# cdp.mjs must never close the last page: Chrome on Linux quits when its last tab closes (seen on a server, 03/12).
mkdir -p "$T/fakepw/node_modules/playwright-core"
echo 'module.exports = { chromium: { connectOverCDP: async () => { throw new Error("fake"); } } };' > "$T/fakepw/node_modules/playwright-core/index.js"
cat > "$T/fakecdp.mjs" <<'JS'
import http from 'node:http'; import fs from 'node:fs';
const [portFile, logFile, kind] = process.argv.slice(2);
const lists = {
  one: [{ id: 'P1', type: 'page', url: 'about:blank' }, { id: 'S1', type: 'service_worker', url: 'https://x/sw.js' }],
  two: [{ id: 'P1', type: 'page', url: 'about:blank' }, { id: 'P2', type: 'page', url: '' }],
};
const srv = http.createServer((q, r) => {
  if (q.url === '/json/list') { r.end(JSON.stringify(lists[kind])); return; }
  if (q.url.startsWith('/json/close/')) { fs.appendFileSync(logFile, q.url.slice(12) + '\n'); r.end('ok'); return; }
  r.statusCode = 500; r.end('no');
});
srv.listen(0, '127.0.0.1', () => fs.writeFileSync(portFile, String(srv.address().port)));
setTimeout(() => process.exit(0), 20000);
JS
for kind in one two; do
  rm -f "$T/cdp-port" "$T/cdp-closed"; : > "$T/cdp-closed"
  "$NODE" "$(wp "$T/fakecdp.mjs")" "$(wp "$T/cdp-port")" "$(wp "$T/cdp-closed")" "$kind" & fpid=$!
  for _ in $(seq 1 50); do [ -s "$T/cdp-port" ] && break; sleep 0.1; done
  (cd "$T" && env PATH="$P" PLAYWRIGHT_CORE_PATH="$(wp "$T/fakepw")/" "$NODE" "$SK/bin/cdp.mjs" https://a.example --port "$(cat "$T/cdp-port")" >/dev/null 2>&1)
  kill $fpid 2>/dev/null; wait $fpid 2>/dev/null
  closed="$(tr '\n' ' ' < "$T/cdp-closed")"
  if [ "$kind" = one ]; then
    [ -z "$closed" ] && pass "cdp.mjs keeps the only page open (a service worker is not a page)" || fail "cdp.mjs closed the last page" "$closed"
  else
    [ "$closed" = "P1 " ] && pass "cdp.mjs closes blank pages but never the last one" || fail "cdp.mjs blank pages" "closed: $closed"
  fi
done
E="$SK/remote/chrome/entrypoint.sh"
grep -q "trap 'stop_chrome; exit 0' TERM INT" "$E" && grep -q '/json/close/\$id' "$E" && [ "$(grep -c 'stop_chrome; exit 0' "$E")" = 2 ] \
  && pass "server Chrome closes its tabs before TERM (on stop and when idle), so a fresh login is written to the profile" || fail "chrome graceful stop"
out=$(cd "$T" && env PATH="$P" PLAYWRIGHT_CORE_PATH="$T/none/" "$NODE" "$SK/bin/cdp.mjs" https://a.example --port 1 2>&1); rc=$?
{ [ $rc -eq 3 ] || [ $rc -eq 4 ]; } && pass "cdp.mjs exits cleanly with no playwright or no Chrome (rc=$rc)" || fail "cdp.mjs" "$out"
# cdp.mjs takes CHROME_REAL_PORT and PLAYWRIGHT_CORE_PATH from your env file too, like chrome-real.sh does
mkdir -p "$T/fakepw/node_modules/playwright-core" "$T/cdpenv"
printf 'module.exports = { chromium: { connectOverCDP() { throw new Error("not reached"); } } };\n' > "$T/fakepw/node_modules/playwright-core/index.js"
printf 'CHROME_REAL_PORT=1\nPLAYWRIGHT_CORE_PATH="%s/"  # fake\n' "$(wp "$T/fakepw")" > "$T/cdpenv/env"
out=$(cd "$T" && env -u CHROME_REAL_PORT -u PLAYWRIGHT_CORE_PATH PATH="$P" WEB_UNLOCK_HOME="$(wp "$T/cdpenv")" "$NODE" "$SK/bin/cdp.mjs" https://a.example 2>&1); rc=$?
[ $rc -eq 4 ] && [[ "$out" == *"on port 1:"* ]] && pass "cdp.mjs reads CHROME_REAL_PORT and PLAYWRIGHT_CORE_PATH from the env file" || fail "cdp env file" "rc=$rc $out"
out=$(cd "$T" && env PATH="$P" CHROME_REAL_PORT=2 WEB_UNLOCK_HOME="$(wp "$T/cdpenv")" "$NODE" "$SK/bin/cdp.mjs" https://a.example 2>&1); rc=$?
[[ "$out" == *"on port 2:"* ]] && pass "cdp.mjs: the environment wins over the env file" || fail "cdp env wins" "rc=$rc $out"

echo "== audit fixes, round 2 =="
# WU-01: a network failure on a URL fetched before must not serve the old copy as OK
out=$(FAKE_L0_BODY="$GOOD" fetch https://again.example.com/p); rc=$?
out=$(FAKE_L0_FAIL=1 FAKE_JINA_BODY="$RTE" fetch https://again.example.com/p); rc=$?
[ $rc -ne 0 ] && [[ "$out" != OK* ]] && pass "WU-01: curl failure does not serve the previous run's file" || fail "WU-01 stale L0 file" "rc=$rc $out"
# WU-04: a symlink planted under a predictable name in the temp folder is not written through
VICTIM="$T/victim.txt"; echo "precious" > "$VICTIM"
SLUGP="planted-example-com-x"
ln -s "$VICTIM" "$WEB_UNLOCK_TMP/$SLUGP.L0.html" 2>/dev/null
if [ -L "$WEB_UNLOCK_TMP/$SLUGP.L0.html" ]; then
  out=$(FAKE_L0_BODY="$GOOD" fetch https://planted.example.com/x -o "$T/out/planted.html"); rc=$?
  [ "$(cat "$VICTIM")" = precious ] && pass "WU-04: work files are not written through a planted symlink" || fail "WU-04 symlink" "victim overwritten: $out"
else pass "WU-04 symlink check skipped: no symlinks on this system"; fi
mkdir -p "$T/realtmp"; ln -s "$T/realtmp" "$T/linktmp" 2>/dev/null
if [ -L "$T/linktmp" ]; then
  out=$(WEB_UNLOCK_TMP="$T/linktmp" FAKE_L0_BODY="$GOOD" fetch https://x.example.com/y 2>&1); rc=$?
  [ $rc -eq 1 ] && [[ "$out" == *REFUSED* ]] && pass "WU-04: a temp folder that is a symlink is refused" || fail "WU-04 tmp symlink" "rc=$rc $out"
else pass "WU-04 temp-symlink check skipped: no symlinks on this system"; fi
# WU-09: an error page (404/500) with a body is not OK at L0
out=$(FAKE_L0_BODY="$GOOD" FAKE_L0_CODE=404 FAKE_JINA_BODY="$RTE" fetch https://err.example.com/missing); rc=$?
[[ "$out" != "OK L0-curl"* ]] && pass "WU-09: HTTP 404 with a body is not OK L0" || fail "WU-09 404" "$out"
out=$(FAKE_L0_BODY="$GOOD" FAKE_L0_CODE=502 FAKE_JINA_BODY="$RTE" fetch https://err.example.com/bad); rc=$?
[[ "$out" != "OK L0-curl"* ]] && pass "WU-09: HTTP 502 with a body is not OK L0" || fail "WU-09 502" "$out"
out=$("$NODE" "$SK/bin/blocked" "$GOOD" --status 404 --expect-page); rc=$?
[ $rc -eq 2 ] && [[ "$out" == *http-404* ]] && pass "WU-09: blocked --status 404 --expect-page is not a page" || fail "WU-09 detector" "$out"
# WU-10: L0 writes to the -o file asked for
out=$(FAKE_L0_BODY="$GOOD" fetch https://docs.example.com/o -o "$T/out/saida.txt"); rc=$?
[ $rc -eq 0 ] && [[ "$out" == "OK L0-curl $T/out/saida.txt "* ]] && cmp -s "$T/out/saida.txt" "$GOOD" \
  && pass "WU-10: L0 honors -o exactly" || fail "WU-10 -o name" "$out"
# WU-07: a failed copy to the destination is not OK
echo "not a folder" > "$T/afile"
out=$(FAKE_L0_BODY="$GOOD" fetch https://docs.example.com/c -o "$T/afile/x.html" 2>&1); rc=$?
[ $rc -ne 0 ] && [[ "$out" != OK* ]] && pass "WU-07: an unwritable -o is reported, not OK" || fail "WU-07 cp" "rc=$rc $out"
# WU-08: the Bright Data body is valid JSON even with quotes in the URL
printf '%s=%s\n' BRIGHTDATA_API_KEY "$DUMMY" BRIGHTDATA_UNLOCKER_ZONE "'zo\"ne'" > "$HOME/.config/web-unlock/env"   # the file is shell: quoted
: > "$FAKE_LOG"
out=$(FAKE_L0_BODY="$CF" FAKE_JINA_BODY="$RTE" FAKE_BD_BODY="$GOODMD" fetch 'https://q.example.com/a"b')   # no backslash: Git Bash rewrites it in arguments; rc=$?
body=$(grep '^https://api.brightdata.com' "$FAKE_LOG" | sed 's/^[^|]*| //')
chk=$(printf '%s' "$body" | "$NODE" -e 'let s="";process.stdin.on("data",d=>s+=d).on("end",()=>{try{const j=JSON.parse(s);console.log(j.url+"|"+j.zone)}catch(e){console.log("BAD "+e.message)}})')
[ "$chk" = 'https://q.example.com/a"b|zo"ne' ] && pass "WU-08: Bright Data JSON escapes the URL and zone" || fail "WU-08 json" "$chk / $body"
rm -f "$HOME/.config/web-unlock/env"
# WU-11: search.sh -n must be a number
out=$(EXA_API_KEY="$DUMMY" FAKE_EXA_BODY="$S/ok-search-json.txt" search "q" -n '1,"x":2' --provider exa 2>&1); rc=$?
[ $rc -eq 1 ] && [[ "$out" == *"-n"* ]] && pass "WU-11: search.sh rejects a non-numeric -n" || fail "WU-11 -n" "rc=$rc $out"
# WU-02: PLAYWRIGHT_CORE_PATH without a trailing slash still finds the package
mkdir -p "$T/pw2/node_modules/playwright-core" "$T/noenv"
printf 'process.stderr.write("FAKEPW2-LOADED\\n"); module.exports = { chromium: {} };\n' > "$T/pw2/node_modules/playwright-core/index.js"
out=$(cd "$T/noenv" && env PATH="$P" CHROME_REAL_PORT=1 WEB_UNLOCK_HOME="$(wp "$T/noenv")" PLAYWRIGHT_CORE_PATH="$(wp "$T/pw2")" "$NODE" "$SK/bin/cdp.mjs" https://a.example 2>&1); rc=$?
[[ "$out" == *FAKEPW2-LOADED* ]] && pass "WU-02: PLAYWRIGHT_CORE_PATH works without a trailing slash" || fail "WU-02 no slash" "rc=$rc $out"
# WU-06: a playwright-core in the current folder does not win over the one next to the skill
mkdir -p "$T/cdpcopy/node_modules/playwright-core" "$T/cwdpw/node_modules/playwright-core"
cp -R "$SK" "$T/cdpcopy/skill"
printf 'process.stderr.write("BUNDLED-PW\\n"); module.exports = { chromium: {} };\n' > "$T/cdpcopy/node_modules/playwright-core/index.js"
printf 'process.stderr.write("CWD-PW\\n"); module.exports = { chromium: {} };\n' > "$T/cwdpw/node_modules/playwright-core/index.js"
out=$(cd "$T/cwdpw" && env -u PLAYWRIGHT_CORE_PATH PATH="$P" CHROME_REAL_PORT=1 WEB_UNLOCK_HOME="$(wp "$T/noenv")" "$NODE" "$T/cdpcopy/skill/bin/cdp.mjs" https://a.example 2>&1); rc=$?
[[ "$out" == *BUNDLED-PW* ]] && [[ "$out" != *CWD-PW* ]] && pass "WU-06: cdp.mjs does not load playwright from the current folder first" || fail "WU-06 cwd first" "rc=$rc $out"
# WU-12: the tab is closed when navigation fails
mkdir -p "$T/pw12/node_modules/playwright-core"
cat > "$T/pw12/node_modules/playwright-core/index.js" <<'PWEOF'
const fs = require('fs');
const tag = () => fs.readFileSync(process.env.FAKE_TAG_FILE, 'utf8');
const page = { url: () => tag(), goto: async () => { throw new Error('fake navigation timeout'); },
  close: async () => { fs.writeFileSync(process.env.FAKE_CLOSED_FILE, 'closed'); } };
module.exports = { chromium: { connectOverCDP: async () => ({ contexts: () => [{ pages: () => [page] }], close: async () => {} }) } };
PWEOF
rm -f "$T/cdp.port" "$T/cdp.tag" "$T/cdp.closed"
"$NODE" "$ROOT/tests/fake-cdp.mjs" "$(wp "$T/cdp.port")" "$(wp "$T/cdp.tag")" & CDPPID=$!
for _ in $(seq 1 50); do [ -s "$T/cdp.port" ] && break; sleep 0.1; done
out=$(cd "$T/noenv" && env PATH="$P" WEB_UNLOCK_HOME="$(wp "$T/noenv")" PLAYWRIGHT_CORE_PATH="$(wp "$T/pw12")/" FAKE_TAG_FILE="$(wp "$T/cdp.tag")" FAKE_CLOSED_FILE="$(wp "$T/cdp.closed")" "$NODE" "$SK/bin/cdp.mjs" https://a.example --port "$(cat "$T/cdp.port" 2>/dev/null)" 2>&1); rc=$?
kill $CDPPID 2>/dev/null; wait $CDPPID 2>/dev/null
[ $rc -ne 0 ] && [[ "$out" == *"fake navigation timeout"* ]] && [ -f "$T/cdp.closed" ] && pass "WU-12: cdp.mjs closes its tab when navigation fails" || fail "WU-12 tab left open" "rc=$rc closed=$([ -f "$T/cdp.closed" ] && echo yes || echo no) $out"
# WU-03: start --fresh refuses a folder this script did not create
case "$(uname -s)" in
  Darwin) mkdir -p "$T/Fake.app/Contents/MacOS"; printf '#!/bin/sh\nexit 0\n' > "$T/Fake.app/Contents/MacOS/Fake"; chmod +x "$T/Fake.app/Contents/MacOS/Fake"; FAKEAPP="$T/Fake.app";;
  Linux) printf '#!/bin/sh\nexit 0\n' > "$T/fakechrome"; chmod +x "$T/fakechrome"; FAKEAPP="$T/fakechrome";;
  *) FAKEAPP="";;
esac
if [ -n "$FAKEAPP" ]; then
  mkdir -p "$T/precious"; echo keep > "$T/precious/notes.txt"
  out=$(env PATH="$P" CHROME_REAL_APP="$FAKEAPP" CHROME_REAL_PORT=1 CHROME_REAL_PROFILE="$T/precious" bash "$SK/bin/chrome-real.sh" start --fresh 2>&1); rc=$?
  [ $rc -ne 0 ] && [[ "$out" == REFUSED* ]] && [ -f "$T/precious/notes.txt" ] && pass "WU-03: start --fresh refuses a folder chrome-real.sh did not create" || fail "WU-03 fresh" "rc=$rc $out"
else pass "WU-03 check skipped: chrome-real.sh start is not supported on this OS"; fi
# WU-05: uninstall refuses a folder install.sh did not create
mkdir -p "$T/cc5/skills/web-unlock"; echo mine > "$T/cc5/skills/web-unlock/SKILL.md"
out=$(CLAUDE_CONFIG_DIR="$T/cc5" bash "$ROOT/install.sh" --uninstall 2>&1); rc=$?
[ $rc -ne 0 ] && [ -f "$T/cc5/skills/web-unlock/SKILL.md" ] && pass "WU-05: uninstall keeps a copy it did not install" || fail "WU-05 uninstall" "rc=$rc $out"

# ---------- optional server mode (WEB_UNLOCK_REMOTE / WEB_UNLOCK_PROXY), with the fake ssh ----------
echo "== server mode =="
SSHLOG="$HOME/ssh-log"; SV="$T/server.log"; PXLOG="$T/proxy.log"
ssh_mode() { printf 'mode=%s\n' "$1" > "$HOME/.fake-ssh"; shift; local kv; for kv in "$@"; do printf '%s\n' "$kv" >> "$HOME/.fake-ssh"; done; }
ssh_calls() { cat "$SSHLOG/count" 2>/dev/null || echo 0; }
ssh_reset() { rm -rf "$SSHLOG"; : > "$SV"; : > "$PXLOG"; : > "$FAKE_LOG"; }
server_env() { : > "$HOME/.fake-ssh-server"; while [ $# -gt 1 ]; do printf 'export %s=%q\n' "$1" "$2" >> "$HOME/.fake-ssh-server"; shift 2; done; }
SRVBLOCK=(FAKE_LOG "$SV" FAKE_PROXY_LOG "$PXLOG" FAKE_L0_BODY "$CF" FAKE_L0_CODE 403 FAKE_JINA_BODY "$RTE")

# 1. Off (no WEB_UNLOCK_REMOTE, no WEB_UNLOCK_PROXY) = the same output as fetch.sh before server mode, byte for
#    byte, in every case; no via= field; no ssh; and no new time limit (a 3 s rung still answers with a 1 s budget).
BASE="$T/base-skill"; cp -R "$SK" "$BASE"; cp "$ROOT/tests/fixtures/fetch-before-server-mode.sh" "$BASE/bin/fetch.sh"
printf '#!/bin/sh\nsleep 3\ncat "%s"\n' "$GOODMD" > "$T/slow-lightpanda"; chmod +x "$T/slow-lightpanda"
mkdir -p "$T/off"; ssh_reset; same=1; diffs=""
off_case() { # $1 label, then env K=V ... "--" fetch.sh arguments
  local label="$1" a b ra rb; shift; local envs=(WEB_UNLOCK_SITES="$T/sites.json")
  while [ "$1" != -- ]; do envs+=("$1"); shift; done; shift
  a=$(env PATH="$P" "${envs[@]}" bash "$BASE/bin/fetch.sh" "$@" 2>&1); ra=$?
  b=$(env PATH="$P" "${envs[@]}" bash "$SK/bin/fetch.sh" "$@" 2>&1); rb=$?
  if [ "$a" != "$b" ] || [ "$ra" != "$rb" ]; then same=0; diffs="$diffs | $label: before [$ra $a] now [$rb $b]"; fi
  case "$b" in *via=*) same=0; diffs="$diffs | $label: via= in [$b]";; esac
}
off_case "L0 page" FAKE_L0_BODY="$GOOD" -- https://docs.example.com/off1
off_case "reader page" FAKE_L0_BODY="$CF" FAKE_L0_CODE=403 FAKE_JINA_BODY="$GOODMD" -- https://blocked.example.com/off2 -o "$T/off/2.md"
off_case "all blocked" FAKE_L0_BODY="$CF" FAKE_JINA_BODY="$RTE" -- https://blocked.example.com/off3
off_case "known route" FAKE_L0_BODY="$CF" FAKE_JINA_BODY="$RTE" -- https://www.example.com/off4
off_case "Bright Data" BRIGHTDATA_API_KEY="$DUMMY" BRIGHTDATA_UNLOCKER_ZONE=z FAKE_L0_BODY="$CF" FAKE_JINA_BODY="$RTE" FAKE_BD_BODY="$GOODMD" -- https://blocked.test/off5
off_case "--start L1" FAKE_L0_BODY="$GOOD" FAKE_JINA_BODY="$RTE" -- https://blocked.example.com/off6 --start L1
off_case "--stop L0" FAKE_L0_BODY="$CF" -- https://blocked.example.com/off7 --stop L0
off_case "network failure" FAKE_L0_FAIL=1 FAKE_JINA_BODY="$RTE" -- https://down.example.com/off8
off_case "file URL" FAKE_L0_BODY="$GOOD" -- file:///etc/hosts
off_case "server settings without a server" WEB_UNLOCK_PASS_BUDGET=1 WEB_UNLOCK_PROXY_LIMIT=0 WEB_UNLOCK_REMOTE_LOCAL=0 \
  WEB_UNLOCK_REMOTE_RUN=x WEB_UNLOCK_REMOTE_PROXY=http://10.9.9.9:1 FAKE_L0_BODY="$CF" FAKE_JINA_BODY="$RTE" -- https://blocked.example.com/off9
off_case "slow rung, 1 s budget set" WEB_UNLOCK_PASS_BUDGET=1 WEB_UNLOCK_LIGHTPANDA="$T/slow-lightpanda" FAKE_L0_BODY="$CF" FAKE_JINA_BODY="$RTE" -- https://slow.example.com/off10
out=$(env PATH="$P" WEB_UNLOCK_PASS_BUDGET=1 WEB_UNLOCK_LIGHTPANDA="$T/slow-lightpanda" FAKE_L0_BODY="$CF" FAKE_JINA_BODY="$RTE" bash "$SK/bin/fetch.sh" https://slow.example.com/off10)
[[ "$out" == "OK L1-lightpanda "* ]] || { same=0; diffs="$diffs | slow rung: $out"; }
[ "$(ssh_calls)" = 0 ] || { same=0; diffs="$diffs | ssh was called $(ssh_calls) times"; }
[ $same = 1 ] && pass "server mode off: output identical to fetch.sh before server mode (11 cases), no via=, no ssh, no new time limit" \
  || fail "server mode off = before" "$diffs"

# 2. The server opens the page: nothing runs on this computer.
ssh_reset; ssh_mode run; server_env FAKE_LOG "$SV" FAKE_L0_BODY "$GOOD"
out=$(WEB_UNLOCK_REMOTE=testsrv FAKE_L0_BODY="$CF" FAKE_L0_CODE=403 FAKE_JINA_BODY="$RTE" fetch https://docs.example.com/srv1); rc=$?
f=$(printf '%s' "$out" | awk '{print $3}')
[ $rc -eq 0 ] && [[ "$out" == "OK L0-curl "*" http=200 via=remote" ]] && cmp -s "$f" "$GOOD" && grep -q 'srv1' "$SV" && ! grep -q 'srv1' "$FAKE_LOG" \
  && pass "server opens the page: OK ... via=remote, the file holds it, no request from this computer" || fail "server ok (rc=$rc)" "$out"
grep -q 'sh -s' "$SSHLOG/argv.1" && ! grep -q 'srv1' "$SSHLOG/argv.1" && grep -q 'srv1' "$SSHLOG/stdin.1" \
  && pass "the URL travels on stdin, never on the ssh command line" || fail "url on stdin" "$(cat "$SSHLOG/argv.1")"
! grep -q '^WEB_UNLOCK_\|^FAKE_\|^JINA_' "$SSHLOG/env.1" && pass "ssh runs with a clean environment (env -i)" || fail "ssh env" "$(cat "$SSHLOG/env.1")"
out=$(WEB_UNLOCK_REMOTE=testsrv WEB_UNLOCK_REMOTE_RUN="fakewrap -i runner" fetch https://docs.example.com/srv1b)
grep -qx 'fakewrap -i runner sh -s' "$SSHLOG/argv.2" && pass "WEB_UNLOCK_REMOTE_RUN prefixes the fixed remote command" || fail "remote run prefix" "$(cat "$SSHLOG/argv.2")"

# 3. The server blocks and the proxy opens; the proxy reaches curl through the environment, not argv.
ssh_reset; server_env "${SRVBLOCK[@]}" FAKE_L0_PROXY_BODY "$GOOD"
out=$(WEB_UNLOCK_REMOTE=testsrv WEB_UNLOCK_REMOTE_PROXY=http://10.20.30.40:8888 FAKE_L0_BODY="$CF" FAKE_JINA_BODY="$RTE" fetch https://shop.example.org/p1); rc=$?
[ $rc -eq 0 ] && [[ "$out" == "OK L0-curl "*" via=remote+proxy" ]] && [ "$(ssh_calls)" = 2 ] && grep -q 'http://10.20.30.40:8888' "$PXLOG" \
  && pass "server blocks, the proxy pass opens: OK ... via=remote+proxy" || fail "proxy pass (rc=$rc)" "$out | calls $(ssh_calls)"
grep -q '10.20.30.40' "$SSHLOG/stdin.2" && ! grep -q '10.20.30.40' "$SSHLOG/argv.2" && pass "the proxy travels on stdin, not on the ssh command line" || fail "proxy on stdin"

# 4. The proxy limit per host and hour is kept.
ssh_reset; server_env "${SRVBLOCK[@]}" FAKE_L0_PROXY_BODY "$GOOD"
o1=$(WEB_UNLOCK_REMOTE=testsrv WEB_UNLOCK_REMOTE_PROXY=http://10.20.30.40:8888 WEB_UNLOCK_PROXY_LIMIT=1 FAKE_L0_BODY="$CF" FAKE_JINA_BODY="$RTE" fetch https://limit.example.org/a)
o2=$(WEB_UNLOCK_REMOTE=testsrv WEB_UNLOCK_REMOTE_PROXY=http://10.20.30.40:8888 WEB_UNLOCK_PROXY_LIMIT=1 FAKE_L0_BODY="$CF" FAKE_JINA_BODY="$RTE" fetch https://limit.example.org/b); rc=$?
[[ "$o1" == *"via=remote+proxy" ]] && [ $rc -eq 2 ] && [[ "$o2" == "BLOCKED "* ]] && [[ "$o2" == *"proxy (limit of 1/h for limit.example.org reached)"* ]] \
  && [ "$(grep -c . "$PXLOG")" = 1 ] && pass "proxy limit: the 2nd pass for the host within the hour is skipped and named" || fail "proxy limit" "$o1 || $o2"

# 5. ssh cannot reach the server -> the whole ladder runs here, even with WEB_UNLOCK_REMOTE_LOCAL=0.
ssh_reset; ssh_mode down
out=$(WEB_UNLOCK_REMOTE=testsrv WEB_UNLOCK_REMOTE_LOCAL=0 FAKE_L0_BODY="$GOOD" fetch https://down.example.org/x); rc=$?
[ $rc -eq 0 ] && [[ "$out" == "OK L0-curl "*" via=local" ]] && pass "ssh down -> ladder on this computer (REMOTE_LOCAL=0 too): OK ... via=local" || fail "ssh down local (rc=$rc)" "$out"
out=$(WEB_UNLOCK_REMOTE=testsrv WEB_UNLOCK_REMOTE_LOCAL=0 FAKE_L0_BODY="$CF" FAKE_JINA_BODY="$RTE" fetch https://down.example.org/y); rc=$?
[ $rc -eq 2 ] && [[ "$out" == *"remote (ssh testsrv: ssh: connect to host"* ]] && [[ "$out" == *"passes: remote unreachable, local blocked (L1-jina)"* ]] \
  && pass "ssh down + local block: BLOCKED from this computer, the unreachable server named in skipped" || fail "ssh down blocked (rc=$rc)" "$out"
# a real block on the server with REMOTE_LOCAL=0 does skip this computer
ssh_reset; ssh_mode run; server_env "${SRVBLOCK[@]}"
out=$(WEB_UNLOCK_REMOTE=testsrv WEB_UNLOCK_REMOTE_LOCAL=0 FAKE_L0_BODY="$GOOD" fetch https://blk.example.org/z); rc=$?
[ $rc -eq 2 ] && [[ "$out" == *"computer (WEB_UNLOCK_REMOTE_LOCAL=0"* ]] && ! grep -q 'blk.example.org' "$FAKE_LOG" \
  && pass "real block on the server + REMOTE_LOCAL=0 -> this computer is skipped" || fail "remote_local=0 (rc=$rc)" "$out"
out=$(WEB_UNLOCK_REMOTE=testsrv FAKE_L0_BODY="$GOOD" fetch https://blk.example.org/z2); rc=$?
[ $rc -eq 0 ] && [[ "$out" == *"via=local" ]] && pass "real block on the server + REMOTE_LOCAL=1 (default) -> this computer opens it: via=local" || fail "remote_local=1 (rc=$rc)" "$out"

# 6. A URL with shell syntax arrives as text; file:// and gopher:// are refused before anything runs.
ssh_reset; server_env FAKE_LOG "$SV" FAKE_L0_BODY "$GOOD"; rm -f "$HOME/pwned" "$HOME/pwned2"
INJ="https://inj.example.org/x';touch \"\$HOME/pwned\";'\$(touch \$HOME/pwned2);rm -rf \$HOME/nothing"
out=$(WEB_UNLOCK_REMOTE=testsrv fetch "$INJ"); rc=$?
[ $rc -eq 0 ] && [[ "$out" == *"via=remote" ]] && [ ! -e "$HOME/pwned" ] && [ ! -e "$HOME/pwned2" ] && grep -qF "$INJ |" "$SV" \
  && pass "a URL with ';rm -rf', quotes and \$( ) reaches the server's curl as one literal argument" || fail "url injection (rc=$rc)" "$out"
n0=$(ssh_calls)
o1=$(WEB_UNLOCK_REMOTE=testsrv fetch file:///etc/passwd); r1=$?
o2=$(WEB_UNLOCK_PROXY=http://10.1.1.1:3128 fetch gopher://x.example.org/); r2=$?
[ $r1 -eq 1 ] && [ $r2 -eq 1 ] && [[ "$o1" == REFUSED* ]] && [[ "$o2" == REFUSED* ]] && [ "$(ssh_calls)" = "$n0" ] \
  && pass "file:// and gopher:// are refused in server/proxy mode, before ssh" || fail "scheme refused" "$o1 | $o2"

# 7. No key reaches the server: not on stdin, not in ssh's environment, not on its command line.
ssh_reset; HK="$T/hk"; mkdir -p "$HK"; K1=sekret-jina-1; K2=sekret-bd-2; K3=sekret-zone-3; K4=sekret-exa-4; K5=sekret-serper-5
printf '%s=%s\n' JINA_API_KEY "$K1" BRIGHTDATA_API_KEY "$K2" BRIGHTDATA_UNLOCKER_ZONE "$K3" WEB_UNLOCK_REMOTE testsrv > "$HK/env"
out=$(WEB_UNLOCK_HOME="$HK" EXA_API_KEY="$K4" SERPER_API_KEY="$K5" fetch https://keys.example.org/k); rc=$?
[ $rc -eq 0 ] && [[ "$out" == *"via=remote" ]] && ! grep -rq 'sekret-' "$SSHLOG" \
  && pass "no API key in the bundle, in ssh's environment or argv (env file and environment keys)" || fail "keys leak (rc=$rc)" "$out $(grep -rl 'sekret-' "$SSHLOG")"
grep -q 'WEB_UNLOCK_ENV=/dev/null WEB_UNLOCK_ROLE=runner' "$SSHLOG/stdin.1" \
  && pass "the bundle's runner forces WEB_UNLOCK_ENV=/dev/null and WEB_UNLOCK_ROLE=runner" || fail "runner role"

# 8. Exit 124, 255, cut bytes, no status line, a busy server -> FAILED ... (infra), never BLOCKED.
for m in exit124 down truncated nostatus busy; do
  ssh_reset; ssh_mode "$m"
  out=$(env PATH="$P" WEB_UNLOCK_REMOTE=testsrv bash "$SK/bin/remote.sh" test https://infra.example.org/ 2>&1); rc=$?
  [ $rc -eq 1 ] && [[ "$out" == "FAILED remote "*"(infra)" ]] && [[ "$out" != *BLOCKED* ]] \
    && pass "ssh $m -> FAILED ... (infra), exit 1, never BLOCKED" || fail "infra $m (rc=$rc)" "$out"
done
ssh_reset; ssh_mode run; server_env "${SRVBLOCK[@]}"
out=$(env PATH="$P" WEB_UNLOCK_REMOTE=testsrv bash "$SK/bin/remote.sh" test https://infra.example.org/real 2>&1); rc=$?
[ $rc -eq 2 ] && [[ "$out" == "BLOCKED L1-jina "* ]] && pass "a real block on the server stays BLOCKED (exit 2)" || fail "real block (rc=$rc)" "$out"
for m in exit124 truncated; do
  ssh_reset; ssh_mode "$m"
  out=$(WEB_UNLOCK_REMOTE=testsrv WEB_UNLOCK_REMOTE_LOCAL=0 FAKE_L0_BODY="$GOOD" fetch https://infra.example.org/l); rc=$?
  [ $rc -eq 0 ] && [[ "$out" == *"via=local" ]] && pass "fetch.sh: ssh $m is not a block -> this computer runs even with REMOTE_LOCAL=0" || fail "fetch infra $m (rc=$rc)" "$out"
done
# every pass fails for infrastructure reasons (server down, this computer's pass out of time) -> FAILED (infra), exit 1
ssh_reset; ssh_mode down
printf '#!/bin/sh\nsleep 30\n' > "$T/hang-curl-dir-curl"; mkdir -p "$T/hangbin"; mv "$T/hang-curl-dir-curl" "$T/hangbin/curl"; chmod +x "$T/hangbin/curl"
out=$(env PATH="$T/sshbin:$T/hangbin:$SB:/usr/bin:/bin" WEB_UNLOCK_REMOTE=testsrv WEB_UNLOCK_PASS_BUDGET=5 bash "$SK/bin/fetch.sh" https://infra.example.org/all --stop L0); rc=$?
[ $rc -eq 1 ] && [[ "$out" == "FAILED passes no pass reached the site (infra)"* ]] && [[ "$out" != *BLOCKED* ]] \
  && pass "fetch.sh: no pass reached the site (ssh down, local pass out of time) -> FAILED ... (infra), exit 1" || fail "fetch all infra (rc=$rc)" "$out"

# 9. sites.json "via": "proxy" starts at the proxy pass (the server's direct pass is skipped).
ssh_reset; ssh_mode run; server_env "${SRVBLOCK[@]}" FAKE_L0_PROXY_BODY "$GOOD"
printf '{"hosts":{"viaproxy.example.org":{"tags":["datacenter-ip"],"route":null,"how":"x","via":"proxy"}}}\n' > "$T/via.json"
out=$(WEB_UNLOCK_SITES="$T/via.json" WEB_UNLOCK_REMOTE=testsrv WEB_UNLOCK_REMOTE_PROXY=http://10.20.30.40:8888 fetch https://viaproxy.example.org/v); rc=$?
[ $rc -eq 0 ] && [[ "$out" == *"via=remote+proxy" ]] && [ "$(ssh_calls)" = 1 ] && grep -q '10.20.30.40' "$SSHLOG/stdin.1" \
  && pass 'sites.json "via": "proxy" -> one ssh call, straight to the proxy pass' || fail "via proxy (rc=$rc)" "$out | calls $(ssh_calls)"
out=$(WEB_UNLOCK_HOME="$T/hk-none" WEB_UNLOCK_SITES="$T/via.json" env PATH="$P" bash "$SK/bin/sites" viaproxy.example.org 2>&1)
[[ "$out" == *'"via": "proxy"'* ]] && pass "bin/sites shows the via field" || fail "sites via" "$out"

# 10. The proxy pass without a server (WEB_UNLOCK_PROXY) and a proxy that is down.
ssh_reset
out=$(WEB_UNLOCK_PROXY=http://10.1.1.1:3128 FAKE_PROXY_LOG="$PXLOG" FAKE_L0_BODY="$CF" FAKE_L0_CODE=403 FAKE_JINA_BODY="$RTE" FAKE_L0_PROXY_BODY="$GOOD" fetch https://local-proxy.example.org/a); rc=$?
[ $rc -eq 0 ] && [[ "$out" == *"via=local+proxy" ]] && [ "$(ssh_calls)" = 0 ] && grep -q 'http://10.1.1.1:3128' "$PXLOG" \
  && pass "WEB_UNLOCK_PROXY without a server: this computer, then the proxy pass: via=local+proxy, no ssh" || fail "local proxy (rc=$rc)" "$out"
ssh_reset; ssh_mode run; server_env "${SRVBLOCK[@]}" FAKE_PROXY_DOWN 1
out=$(WEB_UNLOCK_REMOTE=testsrv WEB_UNLOCK_REMOTE_PROXY=http://10.20.30.40:8888 FAKE_L0_BODY="$CF" FAKE_JINA_BODY="$RTE" fetch https://pxdown.example.org/a); rc=$?
[ $rc -eq 2 ] && [[ "$out" == *"proxy (proxy-down (curl exit 7))"* ]] && [[ "$out" == *"proxy failed (infra)"* ]] && [ ! -s "$WEB_UNLOCK_TMP/proxy-use/h_pxdown.example.org" ] \
  && pass "proxy down: the proxy pass stops at once, is infra (not counted, not a block)" || fail "proxy down (rc=$rc)" "$out"

# 11. remote.sh setup: --docker builds and starts the containers with their limits; the firewall is only printed.
ssh_reset; ssh_mode canned 'canned_out="WU-SETUP runner started
WU-NET 172.30.0.0/16 172.30.0.1
"'
out=$(env PATH="$P" WEB_UNLOCK_REMOTE_PROXY=http://10.99.0.9:8890 bash "$SK/bin/remote.sh" setup testsrv --docker --chrome 2>&1); rc=$?
st="$SSHLOG/stdin.1"
ok=1; for want in "--memory=1g" "--memory-swap=1g" "--pids-limit 256" "--tmpfs /tmp:size=256m" "--network web-unlock-net" "enable_icc=false" \
  "--memory=1500m" "-p 127.0.0.1:9223:9223" "-p 127.0.0.1:5901:5900" "google-chrome-stable" "WEB_UNLOCK_ROLE=runner" "WEB_UNLOCK_ENV=/dev/null"; do
  grep -qF -- "$want" "$st" || { ok=0; out="$out | missing in the setup script: $want"; }; done
grep -q 'iptables' "$st" && { ok=0; out="$out | iptables would run on the server"; }
grep -q '0\.0\.0\.0:' "$st" && { ok=0; out="$out | a port published on 0.0.0.0"; }
grep -qi 'chrome-automation-profile\|Application Support\|\.config/google-chrome' "$st" && { ok=0; out="$out | a local profile in the setup"; }
[ $rc -eq 0 ] && [ $ok = 1 ] && [[ "$out" == *"iptables -I DOCKER-USER -i wu-br0 -d 169.254.0.0/16 -j DROP"* ]] && [[ "$out" == *"Allow 172.30.0.0/16"* ]] \
  && [[ "$out" == *"NOT APPLIED"* ]] && [[ "$out" == *'WEB_UNLOCK_REMOTE_RUN="docker exec -i web-unlock-runner"'* ]] \
  && pass "remote.sh setup --docker --chrome: limits, 127.0.0.1-only ports, no profile copy; firewall and Allow line printed, not run" || fail "setup docker (rc=$rc)" "$out"
ssh_reset
out=$(env PATH="$P" bash "$SK/bin/remote.sh" setup testsrv 2>&1); rc=$?
[ $rc -eq 0 ] && [[ "$out" == *"no network isolation"* ]] && [ "$(ssh_calls)" = 0 ] && pass "remote.sh setup without --docker only prints what to install (and the SSRF warning)" || fail "setup plain (rc=$rc)" "$out"
grep -q 'google-chrome-stable' "$SK/remote/chrome/Dockerfile" && ! grep -qi 'chrome-beta' "$SK/remote/chrome/Dockerfile" \
  && grep -q 'CHROME_IDLE_SECONDS:-900' "$SK/remote/chrome/entrypoint.sh" && pass "Chrome image: stable (not Beta), stops after 15 min unused" || fail "chrome image"

# 12. chrome-real.sh with CHROME_REAL_REMOTE=1
ssh_reset
out=$(env PATH="$P" CHROME_REAL_REMOTE=1 bash "$SK/bin/chrome-real.sh" start 2>&1); rc=$?
[ $rc -eq 1 ] && [[ "$out" == *"needs WEB_UNLOCK_REMOTE"* ]] && [ "$(ssh_calls)" = 0 ] && pass "CHROME_REAL_REMOTE=1 without a server says what is missing" || fail "chrome remote no server (rc=$rc)" "$out"
ssh_reset; ssh_mode canned 'canned_out="WU-CHROME missing
"' 'canned_rc=3'
out=$(env PATH="$P" CHROME_REAL_REMOTE=1 WEB_UNLOCK_REMOTE=testsrv bash "$SK/bin/chrome-real.sh" start 2>&1); rc=$?
[ $rc -eq 1 ] && [[ "$out" == *"remote.sh setup testsrv --docker --chrome"* ]] && pass "remote Chrome missing -> tells how to make it" || fail "chrome remote missing (rc=$rc)" "$out"
ssh_reset; ssh_mode canned 'canned_out="WU-CHROME low-memory 900
"' 'canned_rc=7'
out=$(env PATH="$P" CHROME_REAL_REMOTE=1 WEB_UNLOCK_REMOTE=testsrv bash "$SK/bin/chrome-real.sh" start 2>&1); rc=$?
[ $rc -eq 1 ] && [[ "$out" == *"REFUSED low-memory"*"900 MB free"*"1536 MB"* ]] && grep -q 'MIN=1536' "$SSHLOG/stdin.1" && grep -q 'MemAvailable' "$SSHLOG/stdin.1" \
  && pass "remote Chrome: refuses to start when the server has less free memory than Chrome needs" || fail "chrome low memory (rc=$rc)" "$out"
ssh_reset; ssh_mode canned 'canned_out="WU-CHROME ready
"'
env PATH="$P" CHROME_REAL_REMOTE=1 WEB_UNLOCK_REMOTE=testsrv WEB_UNLOCK_REMOTE_CHROME_MIN_MB='1;x' CHROME_REAL_PORT=1 bash "$SK/bin/chrome-real.sh" start >/dev/null 2>&1
grep -q 'MIN=1536' "$SSHLOG/stdin.1" && pass "WEB_UNLOCK_REMOTE_CHROME_MIN_MB that is not a number falls back to 1536" || fail "chrome min mb sanitize" "$(grep MIN= "$SSHLOG/stdin.1")"
ssh_reset; ssh_mode canned 'canned_out="WU-CHROME ready
"'
out=$(env PATH="$P" CHROME_REAL_REMOTE=1 WEB_UNLOCK_REMOTE=testsrv CHROME_REAL_PORT=1 bash "$SK/bin/chrome-real.sh" start 2>&1); rc=$?
tun=$(grep -l -- '^-N$' "$SSHLOG"/argv.* 2>/dev/null | head -n 1)
[ -n "$tun" ] && grep -qx -- '127.0.0.1:1:127.0.0.1:9223' "$tun" && grep -qx -- '127.0.0.1:5901:127.0.0.1:5901' "$tun" && grep -qx 'ExitOnForwardFailure=yes' "$tun" \
  && pass "remote Chrome: ssh -L tunnel to the server's 127.0.0.1 CDP and VNC ports" || fail "chrome remote tunnel (rc=$rc)" "$out | $(cat "$tun" 2>/dev/null)"
ssh_reset; ssh_mode down
out=$(env PATH="$P" CHROME_REAL_REMOTE=1 WEB_UNLOCK_REMOTE=testsrv bash "$SK/bin/chrome-real.sh" start 2>&1); rc=$?
[ $rc -eq 1 ] && [[ "$out" == *"cannot reach testsrv"* ]] && pass "remote Chrome, ssh down -> FAILED cannot reach" || fail "chrome remote down (rc=$rc)" "$out"
# 13. Review fixes for server mode (one test per finding).
# 13.1 DNS: the containers get public DNS servers, so the printed firewall rules cannot cut name resolution; the
#      printed checks include one for DNS; no proxy lines without a proxy, no ip6tables line.
ssh_reset; ssh_mode canned 'canned_out="WU-SETUP runner started
WU-NET 172.30.0.0/16 172.30.0.1
"'
out=$(env PATH="$P" bash "$SK/bin/remote.sh" setup testsrv --docker --chrome 2>&1); rc=$?
st="$SSHLOG/stdin.1"
[ $rc -eq 0 ] && grep -qF -- "DNSOPT=' --dns 1.1.1.1 --dns 8.8.8.8'" "$st" && [ "$(grep -c -- '--restart [a-z-]* \$DNSOPT' "$st")" = 2 ] \
  && [[ "$out" == *"https://example.com/"* ]] && [[ "$out" == *"DNS keeps working"* ]] \
  && [[ "$out" != *"proxy ip"* ]] && [[ "$out" != *"Allow "* ]] && [[ "$out" != *"--dport"* ]] && [[ "$out" != *ip6tables* ]] \
  && pass "setup: both containers use --dns 1.1.1.1 --dns 8.8.8.8, a DNS check is printed, no proxy or ip6tables lines without a proxy" \
  || fail "setup dns (rc=$rc)" "$out | $(grep -n 'dns\|DNSOPT' "$st")"
ssh_reset
o1=$(env PATH="$P" WEB_UNLOCK_REMOTE_DNS="9.9.9.9" bash "$SK/bin/remote.sh" setup testsrv --docker 2>&1)
g1=$(grep -c -- "DNSOPT=' --dns 9.9.9.9'" "$SSHLOG/stdin.1" 2>/dev/null)
n0=$(ssh_calls)
o2=$(env PATH="$P" WEB_UNLOCK_REMOTE_DNS='1.1.1.1;reboot' bash "$SK/bin/remote.sh" setup testsrv --docker 2>&1); r2=$?
[ "$g1" = 1 ] && [ $r2 -eq 1 ] && [[ "$o2" == REFUSED* ]] && [ "$(ssh_calls)" = "$n0" ] \
  && pass "WEB_UNLOCK_REMOTE_DNS overrides the DNS servers; anything but IP addresses is refused before ssh" || fail "dns override" "$o1 | $o2"

# 13.1b WEB_UNLOCK_REMOTE_TZ: -e TZ=<zone> on the Chrome container only when set; a bad name is refused before ssh.
ssh_reset
env PATH="$P" bash "$SK/bin/remote.sh" setup testsrv --docker --chrome >/dev/null 2>&1
t0=$(cat "$SSHLOG/stdin.1" 2>/dev/null)
ssh_reset
env PATH="$P" WEB_UNLOCK_REMOTE_TZ="America/Sao_Paulo" bash "$SK/bin/remote.sh" setup testsrv --docker --chrome >/dev/null 2>&1
t1=$(cat "$SSHLOG/stdin.1" 2>/dev/null)
n0=$(ssh_calls)
o2=$(env PATH="$P" WEB_UNLOCK_REMOTE_TZ='UTC;reboot' bash "$SK/bin/remote.sh" setup testsrv --docker --chrome 2>&1); r2=$?
[[ "$t0" == *"TZOPT=''"* ]] && [[ "$t1" == *"TZOPT='-e TZ=America/Sao_Paulo'"* ]] && [[ "$t1" == *'$TZOPT -e CHROME_PROXY'* ]] \
  && [ $r2 -eq 1 ] && [[ "$o2" == REFUSED* ]] && [ "$(ssh_calls)" = "$n0" ] \
  && pass "WEB_UNLOCK_REMOTE_TZ adds -e TZ=<zone> to the Chrome container only when set; a bad name is refused before ssh" || fail "tz option" "$t0 | $o2"

# 13.2 A pass where no step got an answer from the site (DNS/network down, node missing, proxy 407) is infra.
ssh_reset
out=$(WEB_UNLOCK_ROLE=runner FAKE_L0_FAIL=1 fetch https://nodns.example.org/a --stop L1); rc=$?
[ $rc -eq 1 ] && [[ "$out" == "FAILED "*"no step got an answer from the site"*"(infra)" ]] && [[ "$out" != *BLOCKED* ]] \
  && pass "inside a pass, curl failing everywhere (DNS down) is FAILED ... (infra), exit 1, not BLOCKED" || fail "runner infra (rc=$rc)" "$out"
out=$(WEB_UNLOCK_ROLE=runner FAKE_L0_BODY="$CF" FAKE_L0_CODE=403 FAKE_JINA_BODY="$RTE" fetch https://blk.example.org/b --stop L1); rc=$?
[ $rc -eq 2 ] && [[ "$out" == "BLOCKED "* ]] && pass "inside a pass, a site that answered 403 + challenge stays BLOCKED" || fail "runner real block (rc=$rc)" "$out"
ssh_reset; ssh_mode run; server_env FAKE_LOG "$SV" FAKE_L0_FAIL 1
out=$(env PATH="$P" WEB_UNLOCK_REMOTE=testsrv bash "$SK/bin/remote.sh" test https://nodns.example.org/c 2>&1); rc=$?
[ $rc -eq 1 ] && [[ "$out" == "FAILED remote "*"(infra)" ]] && pass "remote.sh test: the server without DNS -> FAILED remote ... (infra)" || fail "remote dns down (rc=$rc)" "$out"
out=$(WEB_UNLOCK_REMOTE=testsrv WEB_UNLOCK_REMOTE_LOCAL=0 FAKE_L0_BODY="$GOOD" fetch https://nodns.example.org/d); rc=$?
[ $rc -eq 0 ] && [[ "$out" == *"via=local" ]] && pass "fetch.sh: the server without DNS is not a block -> this computer runs even with REMOTE_LOCAL=0" || fail "fetch dns down (rc=$rc)" "$out"
if PATH="/usr/bin:/bin" command -v node >/dev/null 2>&1; then
  pass "node-missing in a pass: skipped here (node is in /usr/bin or /bin)"
else
  out=$(env PATH="/usr/bin:/bin" WEB_UNLOCK_ROLE=runner bash "$SK/bin/fetch.sh" https://x.example.org/ 2>&1); rc=$?
  [ $rc -eq 1 ] && [[ "$out" == "FAILED none node-missing"*"(infra)" ]] && pass "node missing inside a pass -> FAILED ... (infra), exit 1" || fail "node missing role (rc=$rc)" "$out"
fi
ssh_reset
out=$(WEB_UNLOCK_PROXY=http://10.1.1.1:3128 FAKE_PROXY_LOG="$PXLOG" FAKE_PROXY_407=1 FAKE_L0_BODY="$CF" FAKE_L0_CODE=403 FAKE_JINA_BODY="$RTE" fetch https://auth.example.org/a); rc=$?
[ $rc -eq 2 ] && [[ "$out" == *"proxy (proxy-auth (the proxy answered 407))"* ]] && [[ "$out" == *"proxy failed (infra)"* ]] \
  && pass "a proxy answering 407 is infra (proxy-auth), never the site's block" || fail "proxy 407 (rc=$rc)" "$out"

# 13.3 Server mode on and --start L2: a block is BLOCKED (exit 2), as without server mode; no pass, no ssh.
ssh_reset
o1=$(WEB_UNLOCK_SITES="$T/sites.json" WEB_UNLOCK_REMOTE=testsrv fetch https://www.example.com/s --start L2); r1=$?
o2=$(WEB_UNLOCK_SITES="$T/sites.json" WEB_UNLOCK_REMOTE=testsrv fetch https://noroute.example.org/s --start L2); r2=$?
[ $r1 -eq 2 ] && [[ "$o1" == "BLOCKED "*"known route"* ]] && [ $r2 -eq 2 ] && [[ "$o2" == "BLOCKED "*"L2 unavailable"* ]] && [ "$(ssh_calls)" = 0 ] \
  && pass "server mode + --start L2: known route and no route are BLOCKED, exit 2, no ssh" || fail "start L2 (r1=$r1 r2=$r2)" "$o1 | $o2"

# Test-only stand-ins for a proxy user and password (built in pieces; not a real credential).
FAKE_CRED="bob"; FAKE_PW="pw-sekret-9"; FAKE_CRED="$FAKE_CRED$(printf '\072')$FAKE_PW"
MASKED="<user>$(printf '\072')<password>"
# 13.4 The local proxy pass never puts the proxy (and its password) on a command line.
ssh_reset; mkdir -p "$T/tobin"
cat > "$T/tobin/timeout" <<'EOF'
#!/bin/sh
printf '%s ' "$@" >> "$TO_LOG"; echo >> "$TO_LOG"
while [ $# -gt 0 ]; do case "$1" in -k) shift 2;; -*) shift;; *) break;; esac; done
shift
exec "$@"
EOF
chmod +x "$T/tobin/timeout"; : > "$T/to.log"
out=$(env PATH="$T/tobin:$P" TO_LOG="$T/to.log" WEB_UNLOCK_PROXY="http://${FAKE_CRED}@10.1.1.1:3128" FAKE_PROXY_LOG="$PXLOG" \
  FAKE_L0_BODY="$CF" FAKE_L0_CODE=403 FAKE_JINA_BODY="$RTE" FAKE_L0_PROXY_BODY="$GOOD" bash "$SK/bin/fetch.sh" https://pxargv.example.org/a); rc=$?
[ $rc -eq 0 ] && [[ "$out" == *"via=local+proxy" ]] && grep -q 'fetch.sh' "$T/to.log" && ! grep 'fetch.sh' "$T/to.log" | grep -q "$FAKE_PW" \
  && grep -q "$FAKE_PW@10.1.1.1" "$PXLOG" \
  && pass "local proxy pass: the proxy reaches curl through the environment, not the command line (no password in ps)" \
  || fail "proxy argv (rc=$rc)" "$out | $(cat "$T/to.log")"

# 13.5 setup never prints a proxy password; --chrome refuses a proxy with one (before ssh).
ssh_reset; ssh_mode canned 'canned_out="WU-SETUP runner started
WU-NET 172.30.0.0/16 172.30.0.1
"'
out=$(env PATH="$P" WEB_UNLOCK_REMOTE_PROXY="http://${FAKE_CRED}@10.99.0.9:8890" bash "$SK/bin/remote.sh" setup testsrv --docker 2>&1); rc=$?
[ $rc -eq 0 ] && [[ "$out" != *"$FAKE_PW"* ]] && [[ "$out" == *"http://${MASKED}@10.99.0.9:8890"* ]] \
  && [[ "$out" == *"-d 10.99.0.9 -p tcp --dport 8890 -j ACCEPT"* ]] && ! grep -q "$FAKE_PW" "$SSHLOG/stdin.1" \
  && pass "setup with a proxy password: masked in every printed line, not sent to the server" || fail "setup mask (rc=$rc)" "$out"
ssh_reset
out=$(env PATH="$P" WEB_UNLOCK_REMOTE_PROXY="http://${FAKE_CRED}@10.99.0.9:8890" bash "$SK/bin/remote.sh" setup testsrv --docker --chrome 2>&1); rc=$?
[ $rc -eq 1 ] && [[ "$out" == REFUSED*"--chrome"* ]] && [[ "$out" != *"$FAKE_PW"* ]] && [ "$(ssh_calls)" = 0 ] \
  && pass "setup --chrome refuses a proxy with a password (Chrome ignores it; docker inspect would keep it)" || fail "chrome proxy cred (rc=$rc)" "$out"

# 13.6 The browser slot: no rung inherits the lock's file descriptor, and a busy slot skips only the browser rungs.
mkdir -p "$T/flockbin"
cat > "$T/flockbin/flock" <<'EOF'
#!/bin/sh
printf '%s\n' "$*" >> "$FLOCK_LOG"
exit "${FAKE_FLOCK_RC:-0}"
EOF
cat > "$T/fd9-lightpanda" <<'EOF'
#!/usr/bin/env bash
# probe in a subshell: dash (Ubuntu's sh) exits the whole script when a redirect on ':' fails
if ( : >&9 ) 2>/dev/null; then echo open > "$FD9_MARK"; else echo closed > "$FD9_MARK"; fi
cat "$FAKE_LIGHTPANDA_BODY"
EOF
chmod +x "$T/flockbin/flock" "$T/fd9-lightpanda"; : > "$T/flock.log"; rm -f "$T/fd9.mark"
out=$(env PATH="$T/flockbin:$P" FLOCK_LOG="$T/flock.log" FD9_MARK="$T/fd9.mark" WEB_UNLOCK_ROLE=runner _WU_LOCK="$T/browser.lock" \
  WEB_UNLOCK_LIGHTPANDA="$T/fd9-lightpanda" FAKE_LIGHTPANDA_BODY="$GOODMD" FAKE_L0_BODY="$CF" FAKE_L0_CODE=403 FAKE_JINA_BODY="$RTE" \
  bash "$SK/bin/fetch.sh" https://slot.example.org/a --stop L1); rc=$?
[ $rc -eq 0 ] && [[ "$out" == "OK L1-lightpanda "* ]] && [ "$(cat "$T/fd9.mark" 2>/dev/null)" = closed ] && grep -q ' 9$' "$T/flock.log" \
  && pass "browser slot taken with flock, and the browser rung runs without the lock's descriptor (9>&-)" \
  || fail "fd 9 (rc=$rc)" "$out | mark=$(cat "$T/fd9.mark" 2>/dev/null) | $(cat "$T/flock.log")"
: > "$T/flock.log"; printf '#!/bin/sh\necho page > "$4"\n' > "$T/flockbin/scrapling"; chmod +x "$T/flockbin/scrapling"
out=$(env PATH="$T/flockbin:$P" FLOCK_LOG="$T/flock.log" FAKE_FLOCK_RC=1 WEB_UNLOCK_ROLE=runner _WU_LOCK="$T/browser.lock" \
  WEB_UNLOCK_LIGHTPANDA="$T/fd9-lightpanda" FD9_MARK="$T/fd9.mark" FAKE_LIGHTPANDA_BODY="$GOODMD" FAKE_L0_BODY="$CF" FAKE_L0_CODE=403 FAKE_JINA_BODY="$RTE" \
  bash "$SK/bin/fetch.sh" https://slot.example.org/b --stop L1); rc=$?
w=$(head -n 1 "$T/flock.log" | sed -n 's/^-w \([0-9]*\) .*/\1/p')
[ $rc -eq 2 ] && [[ "$out" == "BLOCKED "* ]] && [[ "$out" == *"lightpanda (browser slot busy on the server)"* ]] \
  && [[ "$out" == *"scrapling (browser slot busy on the server)"* ]] && [[ "$out" != *remote-busy* ]] \
  && [ "$(grep -c . "$T/flock.log")" = 1 ] && [ -n "$w" ] && [ "$w" -le 10 ] \
  && pass "busy browser slot: one short wait (${w}s), then only the browser rungs are skipped, with a note; not FAILED" \
  || fail "slot busy (rc=$rc)" "$out | $(cat "$T/flock.log")"
lw=$(sed -n 's/.*CHROME_LOCK_WAIT:-\([0-9]*\).*/\1/p' "$SK/remote/chrome/entrypoint.sh" | head -n 1)
cw=$(sed -n 's/^while \[ \$i -lt \([0-9]*\) \].*/\1/p' "$SK/bin/chrome-real.sh" | head -n 1)
[ -n "$lw" ] && [ -n "$cw" ] && [ "$cw" -gt "$lw" ] && pass "chrome-real.sh waits longer (${cw}s) than the container waits for the slot (${lw}s)" || fail "chrome wait" "lock=$lw start=$cw"

# 13.7 Smaller ones: remote.sh test -o without a file stops (no loop); the Chrome container drops capabilities and
#      its CDP/VNC listeners are bound to the container's address, CDP to the gateway only.
ssh_reset
( env PATH="$P" WEB_UNLOCK_REMOTE=testsrv bash "$SK/bin/remote.sh" test https://x.example.org/ -o > "$T/o-loop.out" 2>&1; echo "rc=$?" >> "$T/o-loop.out" ) &
lp=$!; for _ in $(seq 1 50); do kill -0 $lp 2>/dev/null || break; sleep 0.1; done
if kill -0 $lp 2>/dev/null; then kill $lp 2>/dev/null; pkill -P $lp 2>/dev/null; fail "remote.sh test -o without a file loops"
else grep -q 'rc=1' "$T/o-loop.out" && grep -q -- '-o needs a file' "$T/o-loop.out" && pass "remote.sh test <url> -o without a file: error, exit 1, no loop" || fail "-o no file" "$(cat "$T/o-loop.out")"; fi
ssh_reset; ssh_mode canned 'canned_out="WU-NET 172.30.0.0/16 172.30.0.1
"'
env PATH="$P" bash "$SK/bin/remote.sh" setup testsrv --docker --chrome >/dev/null 2>&1
E="$SK/remote/chrome/entrypoint.sh"
[ "$(grep -c -- '--oom-score-adj 1000' "$SSHLOG/stdin.1")" = 2 ] && pass "runner and Chrome containers go first if the server runs out of memory (--oom-score-adj 1000)" || fail "oom-score-adj"
[ "$(grep -c -- '--cap-drop ALL' "$SSHLOG/stdin.1")" = 2 ] && grep -q 'range=\$GW/32' "$E" && grep -q 'bind=\$IP' "$E" && grep -q -- '-listen "\$IP"' "$E" \
  && pass "Chrome container: --cap-drop ALL; CDP bound to the container's address and the gateway only; VNC bound too" || fail "chrome hardening"
rm -f "$HOME/.fake-ssh" "$HOME/.fake-ssh-server"

echo "== install.sh =="
out=$(bash "$ROOT/install.sh" --dry-run 2>&1); rc=$?
[ $rc -eq 0 ] && [[ "$out" == *"/.claude/skills/web-unlock"* ]] && [ ! -e "$HOME/.claude/skills/web-unlock" ] \
  && pass "install --dry-run prints the plan and writes nothing" || fail "install dry-run" "$out"
bash "$ROOT/install.sh" >/dev/null 2>&1
[ -f "$HOME/.claude/skills/web-unlock/SKILL.md" ] && [ -f "$HOME/.claude/skills/web-unlock/lib/detect.mjs" ] \
  && [ -f "$HOME/.config/web-unlock/sites.json" ] && pass "install copies the skill and seeds ~/.config/web-unlock/sites.json" || fail "install"
echo '{"hosts":{"mine.example":{"route":"http"}}}' > "$HOME/.config/web-unlock/sites.json"
bash "$ROOT/install.sh" >/dev/null 2>&1
grep -q mine.example "$HOME/.config/web-unlock/sites.json" && pass "reinstall keeps the user's sites.json" || fail "keep sites.json"
bash "$ROOT/install.sh" --uninstall >/dev/null 2>&1
[ ! -e "$HOME/.claude/skills/web-unlock" ] && [ -f "$HOME/.config/web-unlock/sites.json" ] \
  && pass "uninstall removes the skill copy and keeps the user's registry" || fail "uninstall"

# ---------- marketplace package (agensi/ -> dist/agensi/web-unlock.zip) ----------
echo "== marketplace package =="
AG="$T/agensi"; mkdir -p "$AG"
out=$(bash "$ROOT/scripts/build-agensi.sh" --out "$(wp "$AG/web-unlock.zip")" 2>&1); rc=$?
[ $rc -eq 0 ] && [ -f "$AG/web-unlock.zip" ] && pass "build-agensi.sh builds the ZIP" || fail "build-agensi (rc=$rc)" "$out"
out=$("$PY" - "$(wp "$AG/web-unlock.zip")" <<'PYEOF'
import sys, zipfile
z = zipfile.ZipFile(sys.argv[1])
bad = []
for n in z.namelist():
    d = z.read(n)
    if not n.endswith((".md", ".py", ".txt", ".json")) or b"\0" in d:
        bad.append(n)
    try:
        d.decode("utf-8")
    except UnicodeDecodeError:
        bad.append(n)
need = {"SKILL.md", "scripts/check_blocked.py", "scripts/fetch_page.py"}
print("bad=%s missing=%s" % (",".join(bad) or "-", ",".join(sorted(need - set(z.namelist()))) or "-"))
PYEOF
)
[ "$out" = "bad=- missing=-" ] && pass "ZIP holds only UTF-8 text files, with SKILL.md and both scripts" || fail "ZIP contents" "$out"
# Each script alone in an empty folder, fed to the interpreter on stdin (how a marketplace agent runs it).
ISO="$T/iso"; mkdir -p "$ISO/a" "$ISO/b"
"$PY" -c "import sys,zipfile; z=zipfile.ZipFile(sys.argv[1]); open(sys.argv[2],'wb').write(z.read('scripts/check_blocked.py')); open(sys.argv[3],'wb').write(z.read('scripts/fetch_page.py'))" \
  "$(wp "$AG/web-unlock.zip")" "$(wp "$ISO/a/check_blocked.py")" "$(wp "$ISO/b/fetch_page.py")"
mism=""
for f in "$ROOT"/tests/samples/*; do
  a=$("$NODE" "$SK/bin/blocked" "$f" 2>&1); ra=$?
  b=$(cd "$ISO/a" && "$PY" - "$(wp "$f")" < check_blocked.py 2>&1); rb=$?
  [ "$a" = "$b" ] && [ $ra -eq $rb ] || mism="$mism $(basename "$f")[$a | $b]"
done
[ -z "$mism" ] && pass "check_blocked.py run alone from stdin matches bin/blocked on every sample" || fail "check_blocked parity" "$mism"
out=$(printf 'tiny' | (cd "$ISO/a" && "$PY" check_blocked.py - --expect-page)); rc=$?
[ $rc -eq 2 ] && [[ "$out" == *suspiciously-short* ]] && pass "check_blocked.py reads stdin and honors --expect-page" || fail "check_blocked stdin" "$out"
out=$(cd "$ISO/b" && "$PY" - "https://github.com/o/r/blob/main/a.py" --suggest < fetch_page.py); rc=$?
[ $rc -eq 0 ] && [[ "$out" == *"raw.githubusercontent.com/o/r/main/a.py"* ]] && pass "fetch_page.py --suggest prints public routes with no network" || fail "fetch_page --suggest" "$out"
out=$(cd "$ISO/b" && "$PY" - "https://www.linkedin.com/in/x" --suggest < fetch_page.py)
[[ "$out" == *login-walled* ]] && pass "fetch_page.py --suggest says stop on login-walled sites" || fail "suggest login wall" "$out"
export no_proxy="127.0.0.1,localhost${no_proxy:+,$no_proxy}" NO_PROXY="127.0.0.1,localhost${NO_PROXY:+,$NO_PROXY}"
# Local server: a real page, a Cloudflare challenge (403) and a robots.txt that disallows /private.
WWW="$T/www"; mkdir -p "$WWW"
cp "$ROOT/tests/samples/ok-docs-page.html" "$WWW/ok.html"
printf 'User-agent: *\nDisallow: /private\n' > "$WWW/robots.txt"
"$PY" - "$(wp "$WWW")" "$(wp "$T/port")" > "$T/server.log" 2>&1 <<'PYEOF' &
import http.server, os, sys
root, portfile = sys.argv[1], sys.argv[2]
class H(http.server.SimpleHTTPRequestHandler):
    def __init__(self, *a, **k):
        super().__init__(*a, directory=root, **k)
    def log_message(self, *a):
        pass
    def do_GET(self):
        if self.path.startswith("/gz"):
            import gzip
            body = gzip.compress(open(os.path.join(root, "ok.html"), "rb").read())
            self.send_response(200); self.send_header("Content-Type", "text/html"); self.send_header("Content-Encoding", "gzip")
            self.end_headers(); self.wfile.write(body)
            return
        if self.path.startswith("/cf"):
            body = b"<html><head><title>Just a moment...</title></head><body>cf</body></html>"
            self.send_response(403); self.send_header("Content-Type", "text/html"); self.end_headers(); self.wfile.write(body)
            return
        return super().do_GET()
s = http.server.ThreadingHTTPServer(("127.0.0.1", 0), H)
with open(portfile + ".tmp", "w") as f:
    f.write(str(s.server_address[1]))
os.replace(portfile + ".tmp", portfile)
s.serve_forever()
PYEOF
SRV=$!
for _ in $(seq 1 300); do [ -s "$T/port" ] && break; sleep 0.1; done   # macOS runners can take seconds to start python
PORT=$(cat "$T/port" 2>/dev/null || true)
if [ -n "$PORT" ]; then
  out=$(cd "$ISO/b" && "$PY" - "http://127.0.0.1:$PORT/ok.html" -o "$(wp "$T/page.html")" --no-reader --no-archive < fetch_page.py); rc=$?
  [ $rc -eq 0 ] && [[ "$out" == "OK direct "* ]] && [[ "$out" == *"robots: allowed"* ]] && cmp -s "$WWW/ok.html" "$T/page.html" \
    && pass "fetch_page.py saves a real page to the file and reports robots" || fail "fetch_page OK (rc=$rc)" "$out"
  out=$(cd "$ISO/b" && "$PY" - "http://127.0.0.1:$PORT/cf" -o "$(wp "$T/cf.html")" --no-reader --no-archive < fetch_page.py); rc=$?
  [ $rc -eq 2 ] && [[ "$out" == "BLOCKED direct:http-403"* ]] && [[ "$out" == *"next: "* ]] && [ ! -e "$T/cf.html" ] \
    && pass "fetch_page.py reports a challenge as BLOCKED, with next steps and no file" || fail "fetch_page BLOCKED (rc=$rc)" "$out"
  out=$(cd "$ISO/b" && "$PY" - "http://127.0.0.1:$PORT/gz" -o "$(wp "$T/gz.html")" --no-reader --no-archive < fetch_page.py); rc=$?
  [ $rc -eq 0 ] && cmp -s "$WWW/ok.html" "$T/gz.html" && pass "fetch_page.py un-gzips a compressed body before saving it" || fail "fetch_page gzip (rc=$rc)" "$out"
  out=$(cd "$ISO/b" && "$PY" - "http://127.0.0.1:$PORT/private/x" -o "$(wp "$T/p.html")" --no-reader --no-archive < fetch_page.py)
  [[ "$out" == *"robots: disallowed"* ]] && pass "fetch_page.py reports robots.txt disallow" || fail "robots disallow" "$out"
else
  fail "local test server did not start" "alive=$(kill -0 $SRV 2>/dev/null && echo yes || echo no) log=$(cat "$T/server.log")"
fi
kill $SRV 2>/dev/null; wait $SRV 2>/dev/null
# The build refuses a package that carries a bypass flag, and leaves no ZIP behind.
cp -R "$ROOT/agensi/web-unlock" "$T/agensi-bad"
printf '\nRun scrapling with --solve-cloudflare.\n' >> "$T/agensi-bad/SKILL.md"
out=$(bash "$ROOT/scripts/build-agensi.sh" --src "$(wp "$T/agensi-bad")" --out "$(wp "$T/bad.zip")" 2>&1); rc=$?
[ $rc -ne 0 ] && [[ "$out" == *"Cloudflare bypass flag"* ]] && [ ! -e "$T/bad.zip" ] \
  && pass "build-agensi.sh refuses a package with a bypass flag" || fail "build refuses (rc=$rc)" "$out"

echo
echo "$PASS passed, $FAIL failed"
[ $FAIL -eq 0 ]
