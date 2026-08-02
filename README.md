# epg-multi-builder

Merges 11 public XMLTV EPG sources (curated for the IPTV "8K" universe) into one deduplicated XMLTV file.

## What it does

- Streams each gzipped XMLTV source
- Deduplicates channels by `id` (merges display-names across sources for richer matching)
- Deduplicates programmes by `(channel, start, stop)`
- Outputs a single `merged_epg.xml` (~375 MB) and `merged_epg.xml.gz` (~43 MB)
- Publishes to GitHub Release tag `latest`

## Sources

11 sources from [ferteque/Curated-M3U-Repository](https://github.com/ferteque/Curated-M3U-Repository):
`epg1`, `epg2`, `epg6`, `epg13`, `epg14`, `epg31`, `epg32`, `epg38`, `epg42`, `epg43`, `epg47`.

Combined: 30 000+ unique channels, 1.1M+ programmes.

## How to consume

Two outputs published in each release:

| File | What | Best for |
|---|---|---|
| `merged_epg.xml.gz` | 11 public sources, deduplicated (~30k channels) | Free, anglo-saxon-focused (UK/US/CA/DE/GR) |
| `master_epg.xml.gz` | 11 public + paid (epg-merger-v2), deduplicated (~60k channels) | Maximum coverage |

Direct release URLs:
```
https://github.com/IPTV-premium/epg-multi-builder/releases/download/latest/merged_epg.xml.gz
https://github.com/IPTV-premium/epg-multi-builder/releases/download/latest/master_epg.xml.gz
```

### Where the Workers read from

The Workers read the `.gz` from the **Cloudflare R2 bucket `epg-artifacts`**,
refreshed by this repo's workflow on every build. R2 is the only source: this
repo is private, so its Release assets return 404 to unauthenticated requests
and cannot serve as a runtime fallback.

The Releases are still published and act as an **archive** — if the bucket is
ever lost, they let you repopulate it by hand:

```bash
wrangler r2 object put epg-artifacts/master_epg.xml.gz --file=master_epg.xml.gz --content-type=application/gzip --remote
```

Only the `.gz` files live in R2 (119 MB instead of 1.07 GB). Requests for a
plain `.xml` are decompressed on the fly by the Worker.

> Historical note: `.xml` URLs never actually worked before August 2026. The
> Worker used to check `Accept-Encoding` and hand back raw gzip bytes tagged as
> XML — but Cloudflare always presents `Accept-Encoding: gzip` to a Worker
> regardless of what the client sent, so every `.xml` request returned binary
> gzip that no player could parse. The Worker now always decompresses for
> `.xml`; Cloudflare re-compresses on the wire, so nothing is lost in transfer.

Cloudflare Worker proxies (shorter, with correct headers, faster via cache):
```
https://m.epglive.workers.dev/1.gz    # public sources only
https://x.epglive.workers.dev/1.gz    # MASTER (public + paid)
```

The account subdomain used to be `xcube.workers.dev`. It no longer resolves —
any URL still using it is dead. Comments inside `worker.js` /
`worker_master.js` still mention it in their help text.

### The three feeds

| Worker | Serves | R2 object | Size |
|---|---|---|---|
| `x`, `epg`, `8ktv`, `boxlinktv`, `iptvusca`, `redixel`, `xtreamcube`, `epg-tv`, `epg-proxy` | master — public + paid | `master_epg.xml.gz` | ~75 MB |
| `m` | public sources only | `merged_epg.xml.gz` | ~47 MB |
| `e` | paid feed only | `paid_epg.xml.gz` | ~40 MB |

All three are read from R2. `e` used to pull the `epg-merger-v2` release
directly; that stopped working when the repo went private, so the build mirrors
the paid feed into the bucket.

### Branded mirrors

The same `worker_master.js` is deployed under several names so each brand can be
handed a distinct URL. All of them serve the identical master feed, and **any**
path ending in `.gz` / `.xml` / `.xmltv` / `.txt` works — so a unique-looking URL
can be given to every client without redeploying anything:

```
https://x.epglive.workers.dev/epg.gz
https://epg.epglive.workers.dev/epg.gz
https://8ktv.epglive.workers.dev/epg.gz
https://boxlinktv.epglive.workers.dev/epg.gz
https://iptvusca.epglive.workers.dev/epg.gz
https://redixel.epglive.workers.dev/epg.gz
https://xtreamcube.epglive.workers.dev/epg.gz
```

Deploy or add a mirror with:

```bash
wrangler deploy --name <brand>
```

⚠️ These URLs are already in customers' hands. Never rename or delete one of
these Workers.

## Build cadence

GitHub Actions runs every 6 hours (cron `0 */6 * * *`) and refreshes the release.

## Local build

```bash
python scripts/build_epg.py
ls -la build/
```
