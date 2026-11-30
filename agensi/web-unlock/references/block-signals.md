# Block signals (what `scripts/check_blocked.py` recognizes)

Load this when the detector says OK but the page looks wrong, or when you need to explain a `BLOCKED` reason
to the user. Every reason below means the same thing for you: this route did not return the page. Switch
route or stop; do not retry the same route.

## Strong signals (always count)

| Reason | What it looks like | What it means |
|---|---|---|
| `cloudflare-js-challenge`, `cloudflare-challenge`, `cloudflare-turnstile`, `cloudflare-verification-page` | "Just a moment...", "Performing security verification", `cf-mitigated: challenge`, "Enable JavaScript and cookies to continue" | Cloudflare is asking for a human check. Not the page |
| `cloudflare-waf-block` | "Attention Required! \| Cloudflare", "Sorry, you have been blocked" | The site's firewall refused the request |
| `datadome`, `perimeterx`, `kasada`, `incapsula`, `akamai-block` | vendor markers such as `captcha-delivery.com`, `px-captcha`, `KPSDK`, `_Incapsula_Resource`, "Access Denied ... Reference #" | Another anti-bot vendor refused the request |
| `mercadolibre-*` | Mercado Libre / Mercado Livre error, captcha and login walls | That marketplace refused the request |
| `authwall` | LinkedIn `authwall` | Login required. Stop on this site |
| `reader-target-error` | "Warning: Target URL returned error 403" from the public reader | The reader got blocked too; the text after it is not the page |
| `reader-anonymous-blocked` | `AbuseAlleviationError`, "Anonymous access to domain ... blocked" | The reader refuses this domain without a key |
| `provider-refused` | "we do not support this site" | A scraping service refuses the site |
| `access-denied` | `<title>Access Denied</title>` or a heading with it | Generic refusal |
| `http-blocked-status`, `http-401/403/406/429/451/503` | a blocked HTTP status | Refused, rate-limited or unavailable for legal reasons |

## Signals that count only on a thin page

Under 600 visible characters of HTML, or under 2000 characters of plain text: "Verify you are human", the
Turnstile widget, `challenges.cloudflare.com`, `/cdn-cgi/challenge-platform/`, `g-recaptcha`,
`recaptcha/api.js`, `hcaptcha.com/1/api.js`. Ordinary pages embed these in contact forms, so on a full page
they do not count.

## Structural signals

- `shell-page`: more than 10 KB of HTML with under 600 visible characters. Usually a page that builds itself
  with JavaScript, or a hidden block page. Look for an official API, a feed or another source.
- `short-error-page`: a page under 2000 characters with "Access Denied", "Too Many Requests", "Forbidden",
  "Service Unavailable", "try again later".
- `error-wall`: a short page whose only text is a generic "an error occurred, please try again".
- `suspiciously-short` (only with `--expect-page`): fewer than 100 visible characters.
- `http-NNN` for any 4xx or 5xx status when `--expect-page` is on (404, 410, 500...): an error page, not the
  page you wanted.

## Does not count

The word "captcha" in ordinary prose, and a JSON API response that contains an error string.
