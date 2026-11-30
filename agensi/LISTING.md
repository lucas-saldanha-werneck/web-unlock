# Marketplace listing draft (not part of the package)

Fields of the marketplace submit form, ready to paste. The package itself is built from `agensi/web-unlock/`
by `bash scripts/build-agensi.sh` into `dist/agensi/web-unlock.zip`. No links to other websites in any field
below (the form refuses them).

## Skill Name

Web Unlock Blocked Page Reader

## Summary (max 300 characters)

When a web fetch comes back blocked or empty, your agent detects the block (Cloudflare, 403/429, captcha
and login walls, empty JavaScript pages), tries only legitimate routes (public reader, official APIs, web
archive, Agensi page tools) and stops honestly instead of guessing.

## Description

**What it does.** Agents often get a "Just a moment..." page, a 403, a login wall or an empty JavaScript
shell when they read the web, and then either repeat the same failing fetch or answer from the block page as
if it were the real content. Web Unlock gives your agent a clear routine for that moment:

1. **Detect the block.** A bundled detector recognizes more than 30 block signatures (Cloudflare challenges
   and firewall blocks, DataDome, PerimeterX, Kasada, Imperva, Akamai, login walls, reader-proxy errors,
   rate-limit and error pages, empty JavaScript shells) and ignores the word "captcha" in ordinary text and
   captcha widgets on normal contact forms.
2. **Prefer the official route.** For well-known sites (GitHub, Reddit, Wikipedia, YouTube, X, Hacker News,
   arXiv, Stack Overflow, PyPI, npm) it points the agent at the documented API, JSON endpoint, oEmbed or feed
   that returns the same content.
3. **Fetch with a short ladder.** One honest HTTP request, then a public reader that returns Markdown, then
   the newest web archive snapshot, with the snapshot date reported so old prices are never passed off as
   current. The body always goes to a file, never into the chat.
4. **Use Agensi tools when they help.** Read one page as clean text, extract typed fields, or search Google
   for the same facts on another public source.
5. **Stop honestly.** Behind a login, captcha or bot challenge on every route, the agent stops and tells you
   which routes it tried, what each one returned and what you can do next.

It also carries a short search doctrine for the moment before your agent says "it does not exist" or
publishes a price table built from searches: coverage, code and description queries, open the links you
have, and a blocked page is never evidence of absence.

**How it works.** A SKILL.md with the routine, three short reference files, and two single-file Python
scripts (standard library only, no installs): `check_blocked.py` classifies any saved output, and
`fetch_page.py` runs the fetch ladder and prints one status line.

**Where it stops.** It never solves captchas, never passes bot challenges, never disguises itself as a
browser and never uses your cookies, passwords or logged-in browser. It does not click through pages or
operate logged-in sites. Detection is pattern-based: an unknown block page can read as OK.

## See it in action

**The request**

> Read https://www.indeed.com/jobs?q=python and list the Python jobs on it.

**The result** (from a real run on 30 November 2026)

> A plain fetch of that page came back blocked, so I did not use it. I ran `fetch_page.py` on the URL:
>
> ```
> OK archive /tmp/page-k3f9.txt 1620944 snapshot=20251020232047 failed-first=direct:http-403,reader:cloudflare-js-challenge
> robots: allowed
> ```
>
> The direct request got HTTP 403 and the public reader got a Cloudflare "Just a moment..." challenge. Both
> are block pages, not the job list. The newest readable copy is an Internet Archive snapshot from
> 20 October 2025. Job posts change fast, so treat these as what the site listed then, not as open
> positions today:
>
> - Data Engineer / Python / ETL Developer
> - Data Scientist
> - Junior Data Engineer
> - Lead Software Engineer - Python
> - Python Developer
> - Python Developer (Hybrid)
>
> The live page asks for a human check on every route, so I stopped there instead of trying to get around
> it. For current openings, I can search the same query on other public sources (company career pages,
> other job boards) with Google search, or you can open the page in your browser and paste the list and I
> will sort and filter it for you.

## Compatibility Note

Requires Python 3.8+ (standard library only, nothing to install). Works in any agent that can run a terminal
command. Agensi tools (page reading and Google search) are optional and used only when the agent has them.

## Permissions

- [ ] Nothing to install
- [x] Terminal / Shell (runs the two Python scripts)
- [x] Read Files (reads the pages it saved, to classify them)
- [x] Write Files (saves fetched pages to a temporary file)
- [ ] Browser
- [x] Network Access (fetches the page, the public reader r.jina.ai, archive.org and the site's robots.txt)
- [ ] Environment Variables

Requires: Python 3.8+.
Allowed hosts: the URL the user asks for and its robots.txt, r.jina.ai, archive.org, web.archive.org, and
the official API host the skill names for that site (for example api.github.com).

## Pricing

Free.

## Categories (up to 3, the first decides the category page)

1. Research & Analysis
2. Agents & Orchestration
3. Productivity

## Tags and use cases

Tags: web fetch, blocked page, cloudflare, 403, captcha detection, web research, web archive, public API,
search, scraping hygiene

Use cases:
- My agent's fetch came back "Just a moment..." or 403: find a legitimate way to the content, or stop.
- Check whether a saved page is the real page or a block page before quoting it.
- Read GitHub, Reddit, Wikipedia, YouTube or Hacker News content through their official APIs.
- Get an older copy of a page from the web archive, with its date.
- Before saying "it does not exist" or publishing a price list from searches, check coverage.

## Agensi tools to add on the form

- `agensi:web.extract` (read one public page as clean text)
- `agensi:web.extract.structured` (typed fields from one page)
- `agensi:google.serp.organic` (Google organic results)

## Limitations (optional field)

- Pattern-based detection: an unknown block page can read as OK, and a page quoting a block message can read
  as blocked.
- Does not solve captchas, pass bot challenges, log in or click through pages.
- The public reader and the web archive have their own rate limits and gaps; archive copies can be old.

## FAQ (optional field)

**Will it get me past Cloudflare?** No. It tells your agent when a page is a Cloudflare challenge, so it
stops using it, and then tries legitimate routes: an official API, a public reader, an archived copy or
another source.

**Does it need API keys?** No. The scripts use only Python's standard library and public endpoints. The
optional Agensi tools are paid per use from your Agensi balance.

**Does it read sites I am logged into?** No. For login-walled pages it asks you to paste the text.
