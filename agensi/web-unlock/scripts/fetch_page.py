#!/usr/bin/env python3
"""Read one public web page through legitimate routes and say plainly whether it worked.
Python 3.8+, standard library only.

Usage:
  python3 fetch_page.py URL [-o FILE] [--no-reader] [--no-archive] [--timeout SECONDS] [--max-bytes N]
  python3 fetch_page.py URL --suggest        (prints public alternatives for the site, no network)

Routes, in order, stopping at the first real page:
  direct   one plain HTTP GET that identifies itself honestly (no browser disguise)
  reader   the public reader r.jina.ai, which returns the page as Markdown
  archive  the newest Internet Archive (Wayback Machine) snapshot of the URL
It never solves captchas, never passes bot challenges and never uses logins or cookies.

Output: the body goes to a file, never to the terminal. The first line is one of
  OK <route> <file> <bytes> [snapshot=<timestamp>] [failed-first=<route>:<reason>,...]
  BLOCKED <route>:<reason> [<route>:<reason> ...]
  ERROR <message>
followed by "robots: allowed|disallowed|unknown" and, when blocked, "next:" lines with public alternatives.
Exit code: 0 = OK, 2 = blocked, 1 = error.
Self-contained: it reads no other file and no environment variable.
"""
import json
import os
import re
import sys
import tempfile
import urllib.error
import urllib.parse
import urllib.request
import urllib.robotparser
import zlib

USER_AGENT = "Mozilla/5.0 (compatible; page-reader-skill/1.0; fetching one page for a user)"
READER = "https://r.jina.ai/"
WAYBACK_API = "https://archive.org/wayback/available?url="

# ---- detector (start) ----
_I = re.I
STRONG = [
    (re.compile(r"cf-mitigated:\s*challenge", _I), "cloudflare-challenge", "cloudflare"),
    (re.compile(r"Performing security verification", _I), "cloudflare-turnstile", "cloudflare"),
    (re.compile(r"__cf_chl_|cf_chl_opt|cType:\s*'managed'", _I), "cloudflare-challenge", "cloudflare"),
    (re.compile(r"<title>\s*Just a moment\.\.\.\s*</title>|(?:^|\n)\s*[✓✗]?\s*Just a moment\.\.\.\s*(?:$|\n)"
                r"|(?:^|\n)Title:\s*Just a moment\.\.\.\s*(?:$|\n)", _I), "cloudflare-js-challenge", "cloudflare"),
    (re.compile(r"Additional Verification Required[\s\S]{0,400}Ray ID for this request"
                r"|Ray ID for this request[\s\S]{0,400}Waiting for [\w.-]+ to respond", _I),
     "cloudflare-verification-page", "cloudflare"),
    (re.compile(r"Attention Required!\s*\|\s*Cloudflare|Sorry, you have been blocked", _I), "cloudflare-waf-block", "cloudflare"),
    (re.compile(r"Enable JavaScript and cookies to continue", _I), "cloudflare-js-challenge", "cloudflare"),
    (re.compile(r"captcha-delivery\.com", _I), "datadome", "datadome"),
    (re.compile(r"_pxAppId|px-captcha", _I), "perimeterx", "perimeterx"),
    (re.compile(r"\bKPSDK\b"), "kasada", "kasada"),
    (re.compile(r"_Incapsula_Resource|Incapsula incident ID", _I), "incapsula", "imperva"),
    (re.compile(r"Access Denied.{0,200}Reference #[0-9a-f.]+", _I | re.S), "akamai-block", "akamai"),
    (re.compile(r"Hubo un error accediendo a esta pagina", _I), "mercadolibre-error-wall", "mercadolibre"),
    (re.compile(r"Por segurança, complete esta etapa", _I), "mercadolibre-captcha-wall", "mercadolibre"),
    (re.compile(r"Para continuar, acesse sua conta", _I), "mercadolibre-login-wall", "mercadolibre"),
    (re.compile(r"linkedin\.com/authwall|\bauthwall\b", _I), "authwall", "linkedin"),
    (re.compile(r"Warning:\s*Target URL returned error\s*(?:4\d\d|5\d\d)", _I), "reader-target-error", "reader"),
    (re.compile(r"\"name\":\s*\"AbuseAlleviationError\"|Anonymous access to domain [a-z0-9.-]+ blocked", _I),
     "reader-anonymous-blocked", "reader"),
    (re.compile(r"(?:^|\n)\s*AssertionFailureError: Failed to goto \S"
                r"|\"name\":\s*\"AssertionFailureError\"[\s\S]{0,400}Failed to goto \S", _I),
     "reader-navigation-error", "reader"),
    (re.compile(r"we do not support this site|This website is no longer supported", _I), "provider-refused", "provider"),
    (re.compile(r"<title>\s*Access Denied\s*</title>|<h1[^>]*>\s*Access Denied\s*</h1>", _I), "access-denied", "generic"),
    (re.compile(r"(?:^|\n)HTTP/[0-9.]+\s+(?:401|403|406|429|451|503)\b", _I), "http-blocked-status", "http"),
    (re.compile(r"curl: \(22\) The requested URL returned error:?\s*(?:401|403|406|429|451|503)\b", _I),
     "http-blocked-status", "http"),
]
# Block pages a docs page or forum answer may quote: they count only when the visible text is short (under 2000
# characters of HTML without scripts, or of plain text that is not JSON). Checked before STRONG.
THIN_STRONG = [
    (re.compile(r"Vercel Security Checkpoint|(^|\n)\s*We(?:'|\u2019)re verifying your browser\s*($|\n)", _I), "vercel-checkpoint", "vercel"),
    (re.compile(r"The requested URL was rejected\. Please consult with your administrator|Your support ID is:\s*\d{6,}", _I), "f5-asm-block", "f5"),
]
# Widget markers: ordinary pages embed these too (a contact form with a captcha), so they count only on a thin page.
WIDGET = [
    (re.compile(r"Verify you are human|Widget containing a Cloudflare security challenge", _I), "cloudflare-turnstile", "cloudflare"),
    (re.compile(r"challenges\.cloudflare\.com|/cdn-cgi/challenge-platform/|cf-turnstile", _I), "cloudflare-challenge", "cloudflare"),
    (re.compile(r"g-recaptcha|recaptcha/api\.js|hcaptcha\.com/1/api\.js", _I), "captcha-widget", "captcha"),
]
SHORT_PAGE = re.compile(r"Too Many Requests|Rate limit exceeded|\bForbidden\b|Access Denied|Request blocked"
                        r"|Something went wrong|try again later|Service Unavailable", _I)
# The service error sentence counts; its generic follow-up ("tente novamente ou volte mais tarde") alone does not.
PT_ERROR_WALL = re.compile(r"Ocorreu um erro\. Por favor, tente novamente|ocorreu uma falha na utiliza[çc][ãa]o do servi[çc]o", _I)
MERCADOLIVRE = re.compile(r"mercado ?li[bv]re", _I)
BLOCKED_STATUS = (401, 403, 406, 429, 451, 503)
# A sign-in page URL: a path segment that is exactly a login page name (/login, /signin, /accounts/login/,
# /business/loginpage/, /p/ug-login-page/login.html, /ServiceLogin), /auth as the first segment (/auth, /auth/login),
# or an accounts.* / login.* host. An article (/how-to-login-to-x) or a repository (github.com/supabase/auth) does not.
LOGIN_SEGMENT = re.compile(r"^(?:login|log-in|signin|sign-in|sign_in|loginpage|servicelogin)(?:\.[a-z]+)?$", _I)


def is_login_url(u):
    m = re.match(r"https?://([^/?#\s]+)(/[^?#\s]*)?", u, _I)
    if not m:
        return False
    if re.match(r"(?:accounts|login)\.", m.group(1), _I):
        return True
    segs = (m.group(2) or "").split("/")[1:]
    return bool((segs and re.match(r"auth$", segs[0], _I)) or any(LOGIN_SEGMENT.search(seg) for seg in segs))


def visible_text(t):
    t = re.sub(r"<script[\s\S]*?</script>|<style[\s\S]*?</style>|<noscript[\s\S]*?</noscript>", " ", t, flags=_I)
    t = re.sub(r"<[^>]+>", " ", t).replace("&nbsp;", " ").replace("&amp;", "&")
    t = re.sub(r"&#\d+;|&[a-z]+;", " ", t, flags=_I)
    return re.sub(r"\s+", " ", t).strip()


def _hit(m, reason, vendor):
    return {"blocked": True, "reason": reason, "vendor": vendor, "match": re.sub(r"\s+", " ", m.group(0)[:80])}


def detect(text, status=None, expect_page=False):
    """Return {blocked, reason, vendor, match}. The word "captcha" in prose does not count."""
    t = str(text or "")
    status = int(status) if status not in (None, "") else None
    if status and (status in BLOCKED_STATUS or (status >= 400 and expect_page)):
        return {"blocked": True, "reason": "http-%d" % status, "vendor": "http", "match": "status %d" % status}
    vis = visible_text(t) if re.search(r"<[a-z!/][^>]*>", t, _I) else None
    page_text = vis if vis is not None else (None if re.match(r"\s*[\[{]", t) else t)
    if page_text is not None and len(page_text) < 2000:
        for rx, reason, vendor in THIN_STRONG:
            m = rx.search(page_text)
            if m:
                return _hit(m, reason, vendor)
    for rx, reason, vendor in STRONG:
        m = rx.search(t) or (vis is not None and rx.search(vis))
        if m:
            return _hit(m, reason, vendor)
    # r.jina.ai reply: header (Title / URL Source / Warning) then "Markdown Content:". An empty or near-empty body is
    # no page, and its CAPTCHA warning on a thin body means the reader hit a challenge.
    jh = re.search(r"(?:^|\n)URL Source:[^\n]*\n[\s\S]*?\nMarkdown Content:[ \t]*([\s\S]*)$", t)
    if jh:
        body = re.sub(r"\s+", " ", jh.group(1)).strip()
        if re.search(r"Warning:\s*This page maybe requiring CAPTCHA", t, _I) and len(body) < 1500:
            return {"blocked": True, "reason": "reader-captcha-warning", "vendor": "reader",
                    "match": "Warning: This page maybe requiring CAPTCHA"}
        if len(body) < 50:
            return {"blocked": True, "reason": "reader-empty-content", "vendor": "reader",
                    "match": "empty Markdown Content (%d chars)" % len(body)}
        # Redirected to a sign-in page (Final URL /login?redirect_to=...): the login form, not the page.
        # Not when the URL asked for was itself a sign-in page.
        head = t[:jh.start(1)]
        fu = re.search(r"(?:^|\n)Final URL:\s*(\S+)", head)
        src = re.search(r"(?:^|\n)URL Source:\s*(\S+)", head)
        if fu and is_login_url(fu.group(1)) and not (src and is_login_url(src.group(1))):
            return {"blocked": True, "reason": "reader-login-redirect", "vendor": "reader",
                    "match": ("Final URL: " + fu.group(1))[:80]}
    thin = len(vis) < 600 if vis is not None else len(t) < 2000
    if thin:
        for rx, reason, vendor in WIDGET:
            m = rx.search(t) or (vis is not None and rx.search(vis))
            if m:
                return _hit(m, reason, vendor)
    if vis is not None and len(t) > 10000 and len(vis) < 600:
        return {"blocked": True, "reason": "shell-page", "vendor": "structural",
                "match": "%d bytes of HTML, %d visible chars" % (len(t), len(vis))}
    if page_text is not None and len(page_text) < 2000:
        m = PT_ERROR_WALL.search(page_text)
        if m:
            ml = bool(MERCADOLIVRE.search(t))
            return _hit(m, "mercadolibre-error-wall" if ml else "error-wall", "mercadolibre" if ml else "generic")
    if len(t) < 2000:
        m = SHORT_PAGE.search(t)
        if m:
            return {"blocked": True, "reason": "short-error-page", "vendor": "http", "match": m.group(0)}
    if expect_page:
        visible = vis if vis is not None else re.sub(r"\s+", " ", t).strip()
        if len(visible) < 100:
            return {"blocked": True, "reason": "suspiciously-short", "vendor": "structural",
                    "match": "%d visible chars" % len(visible)}
    return {"blocked": False, "reason": None, "vendor": None, "match": None}
# ---- detector (end) ----


def http_get(url, timeout, max_bytes, accept="text/html,application/xhtml+xml,*/*;q=0.8"):
    """Return (status, body_bytes, content_type). HTTP errors return their status and body."""
    req = urllib.request.Request(url, headers={"User-Agent": USER_AGENT, "Accept": accept,
                                               "Accept-Language": "en;q=0.9,*;q=0.5"})
    try:
        with urllib.request.urlopen(req, timeout=timeout) as r:
            return r.status, inflate(r.read(max_bytes + 1)[:max_bytes], r.headers), r.headers.get("Content-Type", "")
    except urllib.error.HTTPError as e:
        try:
            body = inflate(e.read(max_bytes), e.headers)
        except Exception:
            body = b""
        return e.code, body, (e.headers.get("Content-Type", "") if e.headers else "")


def inflate(body, headers):
    """Undo gzip/deflate even when the server sends it unasked (archived pages often do)."""
    enc = ((headers.get("Content-Encoding", "") if headers else "") or "").lower()
    if body[:2] == b"\x1f\x8b" or "gzip" in enc or "deflate" in enc:
        for wbits in (47, -15):
            try:
                return zlib.decompress(body, wbits)
            except zlib.error:
                continue
    return body


def decode(body, content_type):
    m = re.search(r"charset=([\w-]+)", content_type or "", re.I)
    try:
        return body.decode(m.group(1) if m else "utf-8", "replace")
    except LookupError:
        return body.decode("utf-8", "replace")


def robots_status(url, timeout):
    p = urllib.parse.urlsplit(url)
    try:
        status, body, ctype = http_get("%s://%s/robots.txt" % (p.scheme, p.netloc), timeout, 512 * 1024, "text/plain")
    except Exception:
        return "unknown"
    if status >= 400:
        return "allowed" if status in (404, 410) else "unknown"
    rp = urllib.robotparser.RobotFileParser()
    rp.parse(decode(body, ctype).splitlines())
    return "allowed" if rp.can_fetch("page-reader-skill", url) else "disallowed"


def suggest(url):
    """Public, documented alternatives for well-known sites. No network."""
    p = urllib.parse.urlsplit(url)
    host = (p.hostname or "").lower()
    host = host[4:] if host.startswith("www.") else host
    parts = [s for s in p.path.split("/") if s]
    q = urllib.parse.quote(url, safe="")
    out = []
    if host == "github.com" and len(parts) >= 2:
        out.append("GitHub REST API: https://api.github.com/repos/%s/%s" % (parts[0], parts[1]))
        if len(parts) >= 5 and parts[2] == "blob":
            out.append("raw file: https://raw.githubusercontent.com/%s/%s/%s" % (parts[0], parts[1], "/".join(parts[3:])))
    elif host.endswith("reddit.com") and "comments" in parts:
        out.append("Reddit JSON: https://www.reddit.com%s.json" % p.path.rstrip("/"))
    elif host.endswith("wikipedia.org") and len(parts) >= 2 and parts[0] == "wiki":
        out.append("Wikipedia REST: https://%s/api/rest_v1/page/summary/%s" % (host, parts[1]))
    elif host in ("youtube.com", "m.youtube.com", "youtu.be"):
        out.append("YouTube oEmbed (title, author): https://www.youtube.com/oembed?format=json&url=%s" % q)
    elif host in ("x.com", "twitter.com"):
        out.append("public oEmbed (post text): https://publish.twitter.com/oembed?url=%s" % q)
    elif host == "news.ycombinator.com" and "id=" in p.query:
        out.append("HN API: https://hn.algolia.com/api/v1/items/%s" % urllib.parse.parse_qs(p.query)["id"][0])
    elif host == "arxiv.org" and len(parts) >= 2:
        out.append("arXiv API: https://export.arxiv.org/api/query?id_list=%s" % parts[-1].replace(".pdf", ""))
    elif host == "stackoverflow.com" and len(parts) >= 2 and parts[0] == "questions":
        out.append("Stack Exchange API: https://api.stackexchange.com/2.3/questions/%s?site=stackoverflow&filter=withbody" % parts[1])
    elif host == "pypi.org" and len(parts) >= 2 and parts[0] == "project":
        out.append("PyPI JSON: https://pypi.org/pypi/%s/json" % parts[1])
    elif host == "npmjs.com" and len(parts) >= 2 and parts[0] == "package":
        out.append("npm registry: https://registry.npmjs.org/%s" % "/".join(parts[1:]))
    elif host.endswith("linkedin.com") or host.endswith("facebook.com") or host.endswith("instagram.com"):
        out.append("login-walled site: stop and ask the user to paste the text or export it themselves")
    out.append("the site's own RSS/Atom feed, sitemap.xml or official API, if it documents one")
    out.append("a search for the same content on another public source (official docs, press release, mirror)")
    return out


def classify(text, status):
    if text and text.count("\ufffd") > max(20, len(text) // 50):
        return {"blocked": True, "reason": "unreadable-body", "vendor": "structural", "match": "binary or compressed"}
    return detect(text, status=status, expect_page=True)


def tried(failures):
    return (" failed-first=" + ",".join(failures)) if failures else ""


def save(path, data):
    with open(path, "wb") as f:
        f.write(data)
    return len(data)


def main(argv):
    # A match can hold non-ASCII text (a Portuguese wall); Windows would print it in the ANSI code page when piped.
    if hasattr(sys.stdout, "reconfigure"):
        sys.stdout.reconfigure(encoding="utf-8", errors="replace")
    if not argv or "-h" in argv or "--help" in argv:
        print(__doc__.strip())
        return 0 if argv else 1
    url, out, timeout, max_bytes = None, None, 20.0, 10 * 1024 * 1024
    i = 0
    while i < len(argv):
        a = argv[i]
        if a in ("-o", "--timeout", "--max-bytes") and i + 1 < len(argv):
            v = argv[i + 1]
            if a == "-o":
                out = v
            elif a == "--timeout":
                timeout = float(v)
            else:
                max_bytes = int(v)
            i += 2
            continue
        if not a.startswith("-") and url is None:
            url = a
        i += 1
    if not url or not re.match(r"https?://", url, re.I):
        print("ERROR need an http(s) URL")
        return 1
    if "--suggest" in argv:
        for s in suggest(url):
            print("next: " + s)
        return 0
    created = out is None
    if created:
        fd, out = tempfile.mkstemp(prefix="page-", suffix=".txt")
        os.close(fd)

    routes = [("direct", url, None)]
    if "--no-reader" not in argv:
        routes.append(("reader", READER + url, "text/plain"))
    failures, robots = [], robots_status(url, timeout)
    for name, target, accept in routes:
        try:
            status, body, ctype = http_get(target, timeout, max_bytes, accept or "text/html,application/xhtml+xml,*/*;q=0.8")
        except Exception as e:
            failures.append("%s:network-error(%s)" % (name, type(e).__name__))
            continue
        r = classify(decode(body, ctype), status)
        if not r["blocked"]:
            print("OK %s %s %d%s" % (name, out, save(out, body), tried(failures)))
            print("robots: " + robots)
            return 0
        failures.append("%s:%s" % (name, r["reason"]))

    if "--no-archive" not in argv:
        try:
            status, body, ctype = http_get(WAYBACK_API + urllib.parse.quote(url, safe=""), timeout, 1024 * 1024,
                                           "application/json")
            snap = (json.loads(decode(body, ctype) or "{}").get("archived_snapshots") or {}).get("closest") or {}
            if snap.get("available") and snap.get("url"):
                raw = re.sub(r"/web/(\d+)/", r"/web/\1id_/", snap["url"], count=1)
                status, body, ctype = http_get(raw, timeout, max_bytes)
                r = classify(decode(body, ctype), status)
                if not r["blocked"]:
                    print("OK archive %s %d snapshot=%s%s" % (out, save(out, body), snap.get("timestamp", "?"), tried(failures)))
                    print("robots: " + robots)
                    return 0
                failures.append("archive:%s" % r["reason"])
            else:
                failures.append("archive:no-snapshot")
        except Exception as e:
            failures.append("archive:error(%s)" % type(e).__name__)

    print("BLOCKED " + " ".join(failures))
    print("robots: " + robots)
    for s in suggest(url):
        print("next: " + s)
    if created:
        try:
            os.remove(out)
        except OSError:
            pass
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
