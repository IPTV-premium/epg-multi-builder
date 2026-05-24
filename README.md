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

Cloudflare Worker proxies (shorter, with correct headers, faster via cache):
```
https://m.xcube.workers.dev/1.gz    # public sources only
https://x.xcube.workers.dev/1.gz    # MASTER (public + paid)
```

## Build cadence

GitHub Actions runs every 6 hours (cron `0 */6 * * *`) and refreshes the release.

## Local build

```bash
python scripts/build_epg.py
ls -la build/
```
