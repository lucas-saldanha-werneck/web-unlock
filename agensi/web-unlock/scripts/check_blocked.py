#!/usr/bin/env python3
"""Classify saved web output as a real page or a block page. Python 3.8+, standard library only.

Usage:
  python3 check_blocked.py FILE [--status N] [--expect-page] [--json]
  python3 check_blocked.py - [--status N] [--expect-page] [--json]    (reads stdin)

Prints OK (exit 0) or BLOCKED:<reason> (<vendor>) - <match> (exit 2). Exit 1 = could not read the input.
Self-contained: it reads no other file and no environment variable, and makes no network call.
"""
import json
import re
import sys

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


def main(argv):
    # A match can hold non-ASCII text (a Portuguese wall); Windows would print it in the ANSI code page when piped.
    if hasattr(sys.stdout, "reconfigure"):
        sys.stdout.reconfigure(encoding="utf-8", errors="replace")
    if "-h" in argv or "--help" in argv:
        print(__doc__.strip())
        return 0
    path, status, i = "-", None, 0
    while i < len(argv):
        a = argv[i]
        if a == "--status" and i + 1 < len(argv):
            status = argv[i + 1]
            i += 2
            continue
        if not a.startswith("--"):
            path = a
        i += 1
    try:
        if path == "-":
            text = sys.stdin.buffer.read().decode("utf-8", "replace")
        else:
            with open(path, "rb") as f:
                text = f.read().decode("utf-8", "replace")
    except OSError as e:
        print("check_blocked: cannot read %s: %s" % (path, e), file=sys.stderr)
        return 1
    r = detect(text, status=status, expect_page="--expect-page" in argv)
    if "--json" in argv:
        print(json.dumps(r))
    else:
        print("BLOCKED:%s (%s) - %s" % (r["reason"], r["vendor"], r["match"]) if r["blocked"] else "OK")
    return 2 if r["blocked"] else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
