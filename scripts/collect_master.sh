#!/usr/bin/env bash
# Downloads every feed of the master guide and decides whether the result may
# be published.
#
# Lived inline in the workflow, where nothing could run it. The rule it used
# was "a url containing epg-merger-v2 was downloaded" — so the day those urls
# were replaced by the real provider ones, the gate would have stayed shut
# forever while the build still reported success. It is a script now so the
# decision can be tested without GitHub.
#
#   FEEDS_FILE      one url per line: every feed of the master guide
#   REQUIRED_FILE   one url per line: the feeds the guide is worthless without
#   MASTER_DIR      where every downloaded feed lands
#   PAID_DIR        where the required feeds are copied, for the paid-only build
#   CACHE_DIR       optional: feeds already downloaded, keyed by url. Accounts
#                   share feeds, so without it the same 20 MB file is fetched
#                   once per account that lists it.
#   TRIES           download attempts per url (default 3)
#
# Prints a trace, then `ok=true` or `ok=false` on the last line, and appends the
# same to $GITHUB_OUTPUT when running under Actions. Always exits 0: publishing
# is the caller's decision, and a hard failure here would lose the trace.

set -u

FEEDS_FILE="${FEEDS_FILE:-feeds.txt}"
REQUIRED_FILE="${REQUIRED_FILE:-feeds_required.txt}"
MASTER_DIR="${MASTER_DIR:-build/sources_master}"
PAID_DIR="${PAID_DIR:-build/sources_paid}"
TRIES="${TRIES:-3}"

mkdir -p "$MASTER_DIR" "$PAID_DIR"
[ -n "${CACHE_DIR:-}" ] && mkdir -p "$CACHE_DIR"
GOT="$(mktemp)"
trap 'rm -f "$GOT"' EXIT

warn(){ echo "::warning::$*" >&2; }

cachefile(){ # url -> the cache path it would occupy
  printf '%s/%s.xml.gz' "$CACHE_DIR" "$(printf '%s' "$1" | sha1sum | cut -c1-40)"
}

download(){ # url dest — must arrive non-empty and survive gzip -t
  local i c
  if [ -n "${CACHE_DIR:-}" ]; then
    c=$(cachefile "$1")
    if [ -s "$c" ]; then cp "$c" "$2"; echo "cached $1" >&2; return 0; fi
  fi
  for i in $(seq 1 "$TRIES"); do
    if curl -sL --max-time 300 "$1" -o "$2" && [ -s "$2" ] && gzip -t "$2" 2>/dev/null; then
      [ -n "${CACHE_DIR:-}" ] && cp "$2" "$(cachefile "$1")"
      return 0
    fi
    [ "$i" -lt "$TRIES" ] && sleep 5
  done
  rm -f "$2"
  return 1
}

# `|| [ -n "$url" ]` is not decoration. read returns false on the last line when
# the file has no trailing newline, and the lists are written with
# "\n".join(...), which produces exactly that. The paid feed sits last, so it
# was the one silently dropped: the master guide stopped being republished and
# every run still reported success.
n=0
while IFS= read -r url || [ -n "$url" ]; do
  url="${url%$'\r'}"   # the list is written elsewhere; a CRLF file must not
  [ -z "$url" ] && continue
  n=$((n + 1))
  dest="$MASTER_DIR/corex-$n.xml.gz"
  if download "$url" "$dest"; then
    echo "ok   $url"
    printf '%s\t%s\n' "$url" "$dest" >> "$GOT"
  else
    warn "unreadable feed skipped: $url"
  fi
done < "$FEEDS_FILE"

# A required feed is one you pay for. Losing it costs tens of thousands of
# channels, and a guide that size still looks perfectly valid — so the only
# safe answer is to keep serving yesterday's copy.
req=0
missing=0
if [ -f "$REQUIRED_FILE" ]; then
  while IFS= read -r url || [ -n "$url" ]; do
    url="${url%$'\r'}"   # the list is written elsewhere; a CRLF file must not
  [ -z "$url" ] && continue
    req=$((req + 1))
    got=$(awk -F'\t' -v u="$url" '$1==u {print $2; exit}' "$GOT")
    if [ -n "$got" ]; then
      cp "$got" "$PAID_DIR/"
    else
      missing=$((missing + 1))
      warn "required feed missing: $url"
    fi
  done < "$REQUIRED_FILE"
fi

echo "downloaded=$n required=$req missing=$missing"

if [ "$req" -eq 0 ]; then
  # Not an error in itself, but it means nothing is protected: say so loudly
  # rather than publish a guide nobody vouched for.
  warn "no feed is marked required - mark your paid feeds in the CorexEPG console"
  ok=false
elif [ "$missing" -eq 0 ]; then
  ok=true
else
  warn "$missing required feed(s) missing - the master guide will not be published"
  ok=false
fi

echo "ok=$ok"
[ -n "${GITHUB_OUTPUT:-}" ] && echo "ok=$ok" >> "$GITHUB_OUTPUT"
exit 0
