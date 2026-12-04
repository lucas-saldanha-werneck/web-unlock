# Why do my scrapers get the Vercel Security Checkpoint page?

Since Vercel turned on its bot protection for many hobby and pro projects, a lot of people have asked why a plain
HTTP request to their own site returns a small page titled **Vercel Security Checkpoint** instead of the HTML they
expected. This post explains what that page is, when it shows up and what you can do about it as the site owner.

## What the page looks like

When the firewall decides a request needs a browser check, it answers with a short page that shows a spinner and a
single line of text:

We're verifying your browser

Below it there is a request id such as `gru1::1796329450-abc`. The page runs a small script, and a real browser
passes the check in a second or two and is sent on to the page it asked for. A script that does not run JavaScript
never gets past it, so it saves the checkpoint page instead of your content.

## When it shows up

The check is triggered by the Attack Challenge Mode setting, by custom firewall rules that challenge a path or a
country, and by the managed bot protection rules. Requests from datacenter IP ranges are much more likely to be
challenged than requests from home connections, which is why a scraper that works on your laptop can fail on a CI
runner or a cloud function.

## What you can do as the owner

1. Add a bypass rule for the paths your own jobs read, such as `/api/` or `/sitemap.xml`, limited to the IP ranges
   or the secret header your jobs send.
2. Turn off Attack Challenge Mode once an attack is over; leaving it on challenges every visitor.
3. Use the protection bypass for automation token in your end-to-end tests instead of turning protection off.
4. Check the firewall log in the dashboard: each challenged request is listed with the rule that matched.

## What you should not do

Do not try to solve the challenge from a headless browser on someone else's site: the checkpoint is there because
the owner asked for it. If you need data from a site you do not own, ask the owner for an API or a feed.

## Summary

The Vercel Security Checkpoint page is the firewall's browser check. It is expected for unknown automated clients,
and the fix for your own projects is a bypass rule or a test token, not a different scraping library.
