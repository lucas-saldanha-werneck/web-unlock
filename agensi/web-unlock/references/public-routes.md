# Public routes by kind of site

Official, documented endpoints that return the same content as the HTML page, meant for programs. Prefer
them over the HTML page whenever they exist. `scripts/fetch_page.py <url> --suggest` prints the matching
line for a given URL. Save each response to a file and read the file.

| Site or kind | Route | Notes |
|---|---|---|
| GitHub repo, issue, PR | `https://api.github.com/repos/<owner>/<repo>` (and `/issues/<n>`, `/pulls/<n>`) | Unauthenticated limit is about 60 requests an hour. If the user has the GitHub CLI signed in, `gh api` works too |
| GitHub file | `https://raw.githubusercontent.com/<owner>/<repo>/<branch>/<path>` | Plain file, no HTML |
| Reddit post | the post URL with `.json` at the end | Send a descriptive User-Agent; slow down on 429 |
| Wikipedia article | `https://<lang>.wikipedia.org/api/rest_v1/page/summary/<Title>` or `/page/html/<Title>` | Free, generous limits |
| YouTube video | `https://www.youtube.com/oembed?format=json&url=<video url>` | Title and channel only. For the transcript, ask the user or use a caption tool they have |
| X / Twitter post | `https://publish.twitter.com/oembed?url=<post url>` | Public post text only |
| Hacker News | `https://hn.algolia.com/api/v1/items/<id>` or `/search?query=<q>` | Full threads |
| arXiv paper | `https://export.arxiv.org/api/query?id_list=<id>` | Abstract and metadata (Atom XML) |
| Stack Overflow | `https://api.stackexchange.com/2.3/questions/<id>?site=stackoverflow&filter=withbody` | Answers: `/questions/<id>/answers` |
| PyPI package | `https://pypi.org/pypi/<name>/json` | |
| npm package | `https://registry.npmjs.org/<name>` | |
| News sites, blogs | the site's RSS/Atom feed (`/feed`, `/rss`, `/atom.xml`, or the `<link rel="alternate">` in the page head) | Feeds often carry the full article |
| Any site | `/sitemap.xml`, the site's documented API, an official data download | Check the site's developer or help pages |
| Old or removed page | the Internet Archive (`fetch_page.py` tries it as its last route) | Always tell the user the snapshot date |
| Login-walled sites (LinkedIn, Facebook, Instagram, private dashboards) | none | Stop. Ask the user to paste the text or export it from their account |

## Search

- Your agent's built-in web search first.
- With Agensi tools: `agensi:google.serp.organic`, sending `q` (the query) and `limit` (how many results).
  Results come back in `results`. Run one query at a time and open the links before searching again.
- Search by an exact code (model number, ISBN, DOI, ticker) and by a plain description; they find different
  things.

## Reading one page through Agensi

- `agensi:web.extract`: send the URL, get the page as clean text. One call per page.
- `agensi:web.extract.structured`: send the URL and a plain-English description or a JSON schema of the
  fields you need; the fields come back in `data`.
- If the tool's result is itself a block page or near empty, run it through `scripts/check_blocked.py` like
  any other output and stop on that page.
