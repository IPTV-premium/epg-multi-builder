#!/usr/bin/env python3
"""
Build the MASTER EPG = 11 public sources + paid EPG (epg-merger-v2).
Reads .gz files from build/sources_master/, outputs master_epg.xml(.gz).
"""
import os, sys, io, gzip, time
from pathlib import Path
from xml.sax.saxutils import escape as xml_escape
import xml.parsers.expat

SRC_DIR = Path(os.environ.get("SRC_DIR", "build/sources_master"))
OUT_DIR = Path(os.environ.get("OUT_DIR", "build"))
OUT_XML = OUT_DIR / "master_epg.xml"
OUT_GZ = OUT_DIR / "master_epg.xml.gz"


def parse_source(path, on_channel, on_programme):
    parser = xml.parsers.expat.ParserCreate()
    current = {"tag": None, "attrs": None, "text": [], "subs": [], "depth": 0}

    def start(name, attrs):
        if name in ("channel", "programme"):
            current["tag"] = name
            current["attrs"] = dict(attrs)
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
            (on_channel if name == "channel" else on_programme)(current["attrs"], current["subs"])
            current["tag"] = None
            current["depth"] = 0
        elif current["tag"]:
            current["depth"] -= 1

    parser.StartElementHandler = start
    parser.EndElementHandler = end
    parser.CharacterDataHandler = chars

    with gzip.open(path, "rb") as g:
        while True:
            buf = g.read(1 << 20)
            if not buf: break
            parser.Parse(buf, False)
        parser.Parse(b"", True)


def serialize_element(name, attrs, text_or_children):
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


def main():
    OUT_DIR.mkdir(parents=True, exist_ok=True)
    files = sorted([p for p in SRC_DIR.glob("*.gz")])
    print(f"=== {len(files)} sources to merge ===")
    for f in files: print(f"  {f.name}  {f.stat().st_size/(1024*1024):.1f} MB")

    channels_acc = {}
    seen_progs = set()
    total_progs = 0
    written_progs = 0

    progs_part = open(OUT_XML.with_suffix(".progs.tmp"), "wb")

    def on_channel(attrs, subs):
        cid = attrs.get("id")
        if not cid: return
        rec = channels_acc.get(cid)
        if not rec:
            channels_acc[cid] = {"attrs": dict(attrs), "display_names": [], "display_names_seen": set(), "icons": [], "icons_seen": set(), "extras": []}
            rec = channels_acc[cid]
        for s in subs:
            nm = s["name"]; txt = "".join(s["text"]).strip()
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
        if key in seen_progs: return
        seen_progs.add(key)
        parts = ['  <programme']
        for k, v in attrs.items():
            parts.append(f' {k}="{xml_escape(v, {chr(34): "&quot;"})}"')
        parts.append(">")
        for s in subs:
            parts.append(serialize_element(s["name"], s["attrs"], "".join(s["text"])))
        parts.append("</programme>\n")
        progs_part.write("".join(parts).encode("utf-8"))
        written_progs += 1

    print(f"\n=== Parse & dedup ===")
    for f in files:
        ch_before = len(channels_acc); pg_before = written_progs
        t0 = time.time()
        try:
            parse_source(f, on_channel, on_programme)
        except Exception as e:
            print(f"  {f.name} ERROR: {e}")
            continue
        print(f"  {f.name:<22}  +{len(channels_acc)-ch_before:>5} ch  +{written_progs-pg_before:>7} pg  ({time.time()-t0:.1f}s)")

    progs_part.close()

    print(f"\n=== Write final XML ===")
    with open(OUT_XML, "wb") as f:
        f.write(b'<?xml version="1.0" encoding="UTF-8"?>\n<tv generator-info-name="epg-master-builder">\n')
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
            f.write("".join(parts).encode("utf-8"))
        # Append programmes part
        with open(OUT_XML.with_suffix(".progs.tmp"), "rb") as p:
            while True:
                buf = p.read(1 << 20)
                if not buf: break
                f.write(buf)
        f.write(b"</tv>\n")

    OUT_XML.with_suffix(".progs.tmp").unlink()

    print(f"  XML: {OUT_XML.stat().st_size/(1024*1024):.1f} MB  ({len(channels_acc)} channels, {written_progs} programmes)")

    print(f"\n=== Gzip ===")
    with open(OUT_XML, "rb") as fin, gzip.open(OUT_GZ, "wb", compresslevel=6) as fout:
        while True:
            buf = fin.read(1 << 20)
            if not buf: break
            fout.write(buf)
    print(f"  GZ: {OUT_GZ.stat().st_size/(1024*1024):.1f} MB")

    print(f"\n=== Summary ===")
    print(f"  Sources merged:      {len(files)}")
    print(f"  Unique channels:     {len(channels_acc)}")
    print(f"  Programmes (raw):    {total_progs}")
    print(f"  Programmes (dedup):  {written_progs}")
    print(f"  Saved by dedup:      {total_progs-written_progs} ({100*(total_progs-written_progs)/max(total_progs,1):.1f}%)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
