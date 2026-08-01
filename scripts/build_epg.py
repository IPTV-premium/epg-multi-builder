#!/usr/bin/env python3
"""
Build a single merged XMLTV EPG from multiple gzipped sources.

- Streams each source via iterparse to limit memory.
- Deduplicates channels by id (merges display-names from all sources).
- Deduplicates programmes by (channel_id, start, stop).
- Writes merged_epg.xml and merged_epg.xml.gz.
"""
import os
import sys
import io
import gzip
import time
import urllib.request
from pathlib import Path
from xml.sax.saxutils import escape as xml_escape

# The feed list is owned by the CorexEPG console, not by this file: it is
# editable there without a commit. The workflow writes the chosen feeds to a
# text file and points FEEDS_FILE at it.
#
# FALLBACK_SOURCES is only used when that file is missing — a first run, or a
# console that could not be reached. Keeping it means an outage of the console
# can never stop the guide from being rebuilt.
FALLBACK_SOURCES = [
    "https://github.com/ferteque/Curated-M3U-Repository/raw/refs/heads/main/epg1.xml.gz",
    "https://github.com/ferteque/Curated-M3U-Repository/raw/refs/heads/main/epg2.xml.gz",
    "https://github.com/ferteque/Curated-M3U-Repository/raw/refs/heads/main/epg6.xml.gz",
    "https://github.com/ferteque/Curated-M3U-Repository/raw/refs/heads/main/epg13.xml.gz",
    "https://github.com/ferteque/Curated-M3U-Repository/raw/refs/heads/main/epg14.xml.gz",
    "https://github.com/ferteque/Curated-M3U-Repository/raw/refs/heads/main/epg31.xml.gz",
    "https://github.com/ferteque/Curated-M3U-Repository/raw/refs/heads/main/epg32.xml.gz",
    "https://github.com/ferteque/Curated-M3U-Repository/raw/refs/heads/main/epg38.xml.gz",
    "https://github.com/ferteque/Curated-M3U-Repository/raw/refs/heads/main/epg42.xml.gz",
    "https://github.com/ferteque/Curated-M3U-Repository/raw/refs/heads/main/epg43.xml.gz",
    "https://github.com/ferteque/Curated-M3U-Repository/raw/refs/heads/main/epg47.xml.gz",
]


def load_sources():
    """Feeds listed by CorexEPG, or the fallback list."""
    path = os.environ.get("FEEDS_FILE", "")
    if path and Path(path).is_file():
        urls = [l.strip() for l in Path(path).read_text().splitlines() if l.strip()]
        if urls:
            print(f"=== {len(urls)} feed(s) from CorexEPG ===")
            return urls
        print("::warning::CorexEPG returned an empty feed list, using the built-in one")
    return FALLBACK_SOURCES


SOURCES = load_sources()

OUT_DIR = Path(os.environ.get("OUT_DIR", "build"))
OUT_XML = OUT_DIR / "merged_epg.xml"
OUT_GZ = OUT_DIR / "merged_epg.xml.gz"
UA = "epg-multi-builder/1.0 (+github.com/IPTV-premium/epg-multi-builder)"

# We use a streaming XML parser to keep memory bounded.
# pyexpat is faster than ElementTree for this volume.
import xml.parsers.expat


def download(url: str, dest: Path) -> int:
    """Download URL to dest. Returns bytes written."""
    req = urllib.request.Request(url, headers={"User-Agent": UA})
    with urllib.request.urlopen(req, timeout=300) as r, open(dest, "wb") as f:
        n = 0
        while True:
            chunk = r.read(1 << 20)
            if not chunk:
                break
            f.write(chunk)
            n += len(chunk)
        return n


def parse_source(path: Path, on_channel, on_programme):
    """Stream-parse a gzipped XMLTV file. Calls callbacks for each entity."""
    parser = xml.parsers.expat.ParserCreate()
    current = {"tag": None, "attrs": None, "text": [], "subs": []}

    def start(name, attrs):
        if name in ("channel", "programme"):
            current["tag"] = name
            current["attrs"] = attrs
            current["text"] = []
            current["subs"] = []
            current["depth"] = 1
        elif current["tag"]:
            current["depth"] += 1
            current["subs"].append({"name": name, "attrs": dict(attrs), "text": []})

    def chars(data):
        if not current["tag"]:
            return
        if current["subs"]:
            current["subs"][-1]["text"].append(data)
        else:
            current["text"].append(data)

    def end(name):
        if name in ("channel", "programme") and current["depth"] == 1:
            attrs = current["attrs"]
            subs = current["subs"]
            if name == "channel":
                on_channel(attrs, subs)
            else:
                on_programme(attrs, subs)
            current["tag"] = None
            current["attrs"] = None
            current["text"] = []
            current["subs"] = []
            current["depth"] = 0
        elif current["tag"]:
            current["depth"] -= 1

    parser.StartElementHandler = start
    parser.EndElementHandler = end
    parser.CharacterDataHandler = chars

    with gzip.open(path, "rb") as g:
        while True:
            buf = g.read(1 << 20)
            if not buf:
                break
            parser.Parse(buf, False)
        parser.Parse(b"", True)


def serialize_element(name: str, attrs: dict, text_or_children) -> str:
    """Render a single XML element."""
    parts = [f"<{name}"]
    for k, v in attrs.items():
        parts.append(f' {k}="{xml_escape(v, {chr(34): "&quot;"})}"')
    parts.append(">")
    if isinstance(text_or_children, str):
        parts.append(xml_escape(text_or_children))
    else:
        for c in text_or_children:
            parts.append(serialize_element(c["name"], c["attrs"], "".join(c["text"])))
    parts.append(f"</{name}>")
    return "".join(parts)


def main() -> int:
    OUT_DIR.mkdir(parents=True, exist_ok=True)
    src_dir = Path(os.environ.get("SRC_DIR", OUT_DIR / "sources"))
    src_dir.mkdir(parents=True, exist_ok=True)

    # 1) Download all sources
    print(f"=== Download {len(SOURCES)} sources ===", flush=True)
    sizes = {}
    for i, url in enumerate(SOURCES, 1):
        name = url.split("/")[-1]
        dest = src_dir / name
        t0 = time.time()
        try:
            n = download(url, dest)
            sizes[name] = n
            print(f"  [{i:2}/{len(SOURCES)}] {name:<18} {n/(1024*1024):>6.1f} MB  ({time.time()-t0:.1f}s)", flush=True)
        except Exception as e:
            print(f"  [{i:2}/{len(SOURCES)}] {name:<18} FAIL: {e}", flush=True)

    # 2) Stream-parse and dedup
    print(f"\n=== Merge & deduplicate ===", flush=True)
    channels_acc: dict[str, dict] = {}  # id -> {"attrs":..., "display_names": set[str], "icons": set[str], "subs": list}
    seen_progs: set = set()
    out_xml_path = OUT_XML
    f_out = open(out_xml_path, "wb")
    f_out.write(b'<?xml version="1.0" encoding="UTF-8"?>\n')
    f_out.write(b'<tv generator-info-name="epg-multi-builder">\n')

    total_progs = 0
    written_progs = 0

    def on_channel(attrs, subs):
        cid = attrs.get("id")
        if not cid:
            return
        rec = channels_acc.get(cid)
        if not rec:
            channels_acc[cid] = {
                "attrs": dict(attrs),
                "display_names": [],
                "display_names_seen": set(),
                "icons": [],
                "icons_seen": set(),
                "extras": [],
            }
            rec = channels_acc[cid]
        # Merge lang attr if missing
        if "lang" not in rec["attrs"] and "lang" in attrs:
            rec["attrs"]["lang"] = attrs["lang"]
        for s in subs:
            nm = s["name"]
            txt = "".join(s["text"]).strip()
            if nm == "display-name":
                k = (s["attrs"].get("lang", ""), txt.lower())
                if txt and k not in rec["display_names_seen"]:
                    rec["display_names"].append({"attrs": s["attrs"], "text": txt})
                    rec["display_names_seen"].add(k)
            elif nm == "icon":
                src = s["attrs"].get("src", "")
                if src and src not in rec["icons_seen"]:
                    rec["icons"].append({"attrs": s["attrs"]})
                    rec["icons_seen"].add(src)
            else:
                rec["extras"].append(s)

    def on_programme(attrs, subs):
        nonlocal total_progs, written_progs
        total_progs += 1
        key = (attrs.get("channel", ""), attrs.get("start", ""), attrs.get("stop", ""))
        if key in seen_progs:
            return
        seen_progs.add(key)
        # Render and write
        parts = ['  <programme']
        for k, v in attrs.items():
            parts.append(f' {k}="{xml_escape(v, {chr(34): "&quot;"})}"')
        parts.append(">")
        for s in subs:
            txt = "".join(s["text"])
            parts.append(serialize_element(s["name"], s["attrs"], txt))
        parts.append("</programme>\n")
        f_out.write("".join(parts).encode("utf-8"))
        written_progs += 1

    for i, url in enumerate(SOURCES, 1):
        name = url.split("/")[-1]
        path = src_dir / name
        if not path.exists():
            print(f"  [{i:2}/{len(SOURCES)}] SKIP {name} (download failed)", flush=True)
            continue
        ch_before = len(channels_acc)
        pg_before = written_progs
        try:
            parse_source(path, on_channel, on_programme)
        except Exception as e:
            print(f"  [{i:2}/{len(SOURCES)}] {name} PARSE ERROR: {e}", flush=True)
            continue
        print(f"  [{i:2}/{len(SOURCES)}] {name:<18}  +{len(channels_acc)-ch_before} ch  +{written_progs-pg_before} pg", flush=True)

    # 3) Write channels (sorted by id for stability)
    print(f"\n=== Write channels block ===", flush=True)
    # We wrote programmes already, but channels should come first.
    # Solution: write to two temp parts, then concat.
    f_out.close()

    # Re-build the final XML with channels before programmes
    channels_part = io.BytesIO()
    for cid in sorted(channels_acc.keys()):
        rec = channels_acc[cid]
        parts = ['  <channel']
        for k, v in rec["attrs"].items():
            parts.append(f' {k}="{xml_escape(v, {chr(34): "&quot;"})}"')
        parts.append(">")
        for dn in rec["display_names"]:
            parts.append(serialize_element("display-name", dn["attrs"], dn["text"]))
        for ic in rec["icons"]:
            parts.append(serialize_element("icon", ic["attrs"], ""))
        for ex in rec["extras"]:
            parts.append(serialize_element(ex["name"], ex["attrs"], "".join(ex["text"])))
        parts.append("</channel>\n")
        channels_part.write("".join(parts).encode("utf-8"))

    # Read the programmes-only file we wrote, then re-write final with proper order
    progs_data = open(out_xml_path, "rb").read()
    # The file currently has header + programmes (channels block missing). Reconstruct:
    with open(out_xml_path, "wb") as f:
        f.write(b'<?xml version="1.0" encoding="UTF-8"?>\n')
        f.write(b'<tv generator-info-name="epg-multi-builder">\n')
        f.write(channels_part.getvalue())
        # Strip the prior header from progs_data
        marker = b'<tv generator-info-name="epg-multi-builder">\n'
        idx = progs_data.find(marker)
        if idx != -1:
            f.write(progs_data[idx + len(marker):])
        else:
            f.write(progs_data)
        f.write(b"</tv>\n")

    xml_size = out_xml_path.stat().st_size
    print(f"  XML written: {xml_size/(1024*1024):.1f} MB ({len(channels_acc)} channels, {written_progs} programmes)", flush=True)

    # 4) Gzip
    print(f"\n=== Gzip ===", flush=True)
    with open(out_xml_path, "rb") as fin, gzip.open(OUT_GZ, "wb", compresslevel=6) as fout:
        while True:
            buf = fin.read(1 << 20)
            if not buf:
                break
            fout.write(buf)
    gz_size = OUT_GZ.stat().st_size
    print(f"  GZ written: {gz_size/(1024*1024):.1f} MB", flush=True)

    print(f"\n=== Summary ===")
    print(f"  Channels (unique):  {len(channels_acc)}")
    print(f"  Programmes (raw):   {total_progs}")
    print(f"  Programmes (dedup): {written_progs}")
    print(f"  Saved by dedup:     {total_progs - written_progs} ({100*(total_progs-written_progs)/max(total_progs,1):.1f}%)")
    print(f"  Output XML:         {xml_size/(1024*1024):.1f} MB")
    print(f"  Output GZ:          {gz_size/(1024*1024):.1f} MB")

    if xml_size < 10_000:
        print("ERROR: output too small", file=sys.stderr)
        return 2
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
