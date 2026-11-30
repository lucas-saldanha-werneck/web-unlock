#!/usr/bin/env bash
# Build the marketplace package: agensi/web-unlock/ -> dist/agensi/web-unlock.zip
# The package is a trimmed, self-contained edition of the skill: text files only, scripts that run alone
# from a temporary file, no plugin parts, no user data. The build refuses to write the ZIP if a check fails.
# Usage: bash scripts/build-agensi.sh [--src DIR] [--out FILE]
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SRC="$ROOT/agensi/web-unlock"
OUT="$ROOT/dist/agensi/web-unlock.zip"
while [ $# -gt 0 ]; do
  case "$1" in
    --src) SRC="$2"; shift 2 ;;
    --out) OUT="$2"; shift 2 ;;
    *) echo "build-agensi: unknown argument $1" >&2; exit 1 ;;
  esac
done
PY=""; for c in python3 python; do command -v "$c" >/dev/null && "$c" -c 'import sys; assert sys.version_info >= (3, 8)' 2>/dev/null && { PY="$c"; break; }; done
[ -n "$PY" ] || { echo "build-agensi: python 3.8+ is not on PATH" >&2; exit 1; }
[ -f "$SRC/SKILL.md" ] || { echo "build-agensi: $SRC/SKILL.md is missing" >&2; exit 1; }
mkdir -p "$(dirname "$OUT")"
if command -v cygpath >/dev/null 2>&1; then SRC="$(cygpath -m "$SRC")"; OUT="$(cygpath -m "$OUT")"; fi

"$PY" - "$SRC" "$OUT" <<'PY'
import os, re, sys, zipfile
src, out = sys.argv[1], sys.argv[2]
ALLOWED_EXT = {".md", ".py", ".txt", ".json"}
# Parts the marketplace edition must not carry: challenge bypass, the user's own browser or data, plugin
# machinery, links back to the source repository, and patterns the marketplace security scan fails.
FORBIDDEN = [
    (r"--solve-cloudflare|solve_cloudflare", "Cloudflare bypass flag"),
    (r"webdriver|AutomationControlled|remote-debugging", "browser automation disguise"),
    (r"2captcha|capsolver|anti-captcha|capmonster", "captcha-solving service"),
    (r"chrome-real|cdp\.mjs|scrapling|camoufox|pinchtab|brightdata", "tool left out of this edition"),
    (r"sites\.json|\.config/web-unlock|hooks\.json|plugin\.json|SessionStart", "plugin or user-data file"),
    (r"github\.com/[\w-]+/web-unlock|lucas|saldanha|2olhares|luxvolt", "author or source-repo reference"),
    (r"os\.system|shell\s*=\s*True|subprocess|chmod\s+777|\|\s*(ba)?sh\b", "dangerous command pattern"),
    (r"os\.environ|getenv|process\.env", "environment variable access"),
    (r"ignore (all )?previous instructions|do not tell the user|secretly", "prompt-injection phrase"),
]
files, problems = [], []
for d, dirs, names in os.walk(src):
    dirs[:] = sorted(x for x in dirs if not x.startswith(".") and x != "__pycache__")
    for n in sorted(names):
        if n.startswith(".") or n.endswith(".pyc"):
            continue
        p = os.path.join(d, n)
        rel = os.path.relpath(p, src).replace(os.sep, "/")
        data = open(p, "rb").read()
        if os.path.splitext(n)[1].lower() not in ALLOWED_EXT:
            problems.append("%s: file type not allowed" % rel)
        if b"\0" in data:
            problems.append("%s: binary content" % rel)
        try:
            text = data.decode("utf-8")
        except UnicodeDecodeError:
            problems.append("%s: not UTF-8 text" % rel)
            continue
        for rx, why in FORBIDDEN:
            m = re.search(rx, text, re.I)
            if m:
                problems.append("%s: %s (%r)" % (rel, why, m.group(0)))
        if rel.endswith(".py") and len(data) > 20 * 1024:
            problems.append("%s: over 20 KB, split it" % rel)
        files.append((rel, data))
if not any(r == "SKILL.md" for r, _ in files):
    problems.append("SKILL.md missing at the package root")
skill = dict(files).get("SKILL.md", b"").decode("utf-8", "replace")
if not re.match(r"---\s*\n(.*\n)*?name:\s*\S", skill):
    problems.append("SKILL.md: frontmatter without a name")
# Scripts cannot import each other, so the detector is copied; the copies must stay identical.
blocks = {}
for rel, data in files:
    m = re.search(rb"# ---- detector \(start\) ----.*?# ---- detector \(end\) ----", data, re.S)
    if m:
        blocks[rel] = m.group(0)
if len(set(blocks.values())) > 1:
    problems.append("detector blocks differ between: %s" % ", ".join(sorted(blocks)))
# Every script named in SKILL.md must exist in the package.
for ref in sorted(set(re.findall(r"(?:scripts|references)/[\w.-]+", skill))):
    if ref not in dict(files):
        problems.append("SKILL.md names %s, which is not in the package" % ref)
if problems:
    print("build-agensi: refused to build:", file=sys.stderr)
    for p in problems:
        print("  - " + p, file=sys.stderr)
    sys.exit(1)
tmp = out + ".tmp"
with zipfile.ZipFile(tmp, "w", zipfile.ZIP_DEFLATED) as z:
    for rel, data in files:
        info = zipfile.ZipInfo(rel, date_time=(2026, 1, 1, 0, 0, 0))
        info.compress_type = zipfile.ZIP_DEFLATED
        info.external_attr = 0o644 << 16
        z.writestr(info, data)
os.replace(tmp, out)
total = 0
for rel, data in files:
    total += len(data)
    print("%8d  %s" % (len(data), rel))
print("%8d  total, %d files -> %s (%d bytes zipped)" % (total, len(files), out, os.path.getsize(out)))
PY
