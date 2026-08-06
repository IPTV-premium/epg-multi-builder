#!/usr/bin/env bash
# Builds one merged guide per CorexEPG account.
#
# The console writes feeds/index.json and feeds/<account>.json into R2; this
# walks that directory and writes acct/<account>/guide.xml.gz back. No account
# credentials are involved — the pipeline reads a directory, not the console's
# database.
#
#   R2_GET   command template to fetch an object: "%s" is the key, "%s" the file
#   R2_PUT   command template to store one:       "%s" is the key, "%s" the file
#   WORK     scratch directory (default build/accounts)
#   CACHE_DIR feeds already downloaded this run, shared across accounts
#   OWNER_GUIDE  a master already built for the owner, reused instead of
#                merging the same feeds a second time
#
# Injecting the R2 commands keeps this runnable outside GitHub — see
# test/accounts.sh, which passes plain `cp`.

set -u

WORK="${WORK:-build/accounts}"
CACHE_DIR="${CACHE_DIR:-build/cache}"
OWNER_GUIDE="${OWNER_GUIDE:-}"
HERE="$(cd "$(dirname "$0")" && pwd)"

mkdir -p "$WORK" "$CACHE_DIR"

r2get(){ eval "$(printf "$R2_GET" "$1" "$2")"; }
r2put(){ eval "$(printf "$R2_PUT" "$1" "$2")"; }

INDEX="$WORK/index.json"
if ! r2get "feeds/index.json" "$INDEX" || [ ! -s "$INDEX" ]; then
  echo "::warning::no feeds/index.json - no per-account guide to build"
  # Same shape as the normal ending: the caller reads the last line.
  echo "built=0 failed=0"
  exit 0
fi

ids=$(python -c "
import json,sys
d=json.load(open(sys.argv[1]))
for a in d.get('accounts', []):
    print(a['account_id'], '1' if a.get('is_owner') else '0')
" "$INDEX")

built=0
failed=0
while read -r id owner; do
  # Python's print ends lines with CRLF on Windows, which would leave the owner
  # flag as "1\r" — never equal to "1", so the owner's guide would be merged a
  # second time instead of reused, silently and only on that platform.
  id="${id%$'\r'}"; owner="${owner%$'\r'}"
  [ -z "$id" ] && continue
  echo "--- account $id"
  dir="$WORK/$id"
  rm -rf "$dir"; mkdir -p "$dir/sources" "$dir/paid" "$dir/out"

  if ! r2get "feeds/$id.json" "$dir/feeds.json" || [ ! -s "$dir/feeds.json" ]; then
    echo "::warning::$id: feed list unreadable, skipped"
    failed=$((failed + 1))
    continue
  fi

  python -c "
import json,sys,pathlib
d=json.load(open(sys.argv[1]))
out=pathlib.Path(sys.argv[2])
req=d.get('required_sources')
if req is None:
    pub={s['url'] for s in d['public_sources']}
    req=[s for s in d['sources'] if s['url'] not in pub]
# write_bytes, not write_text: on Windows the text writer turns every
# newline into CRLF, and the shell then hands curl a url with a carriage
# return glued to the end. Trailing newline on purpose — a read loop drops
# a last line without one.
def w(name, items):
    (out/name).write_bytes(''.join(s['url']+chr(10) for s in items).encode())
w('feeds.txt', d['sources'])
w('required.txt', req)
print(f\"  {len(d['sources'])} feed(s), {len(req)} required\")
" "$dir/feeds.json" "$dir"

  ok=$(FEEDS_FILE="$dir/feeds.txt" REQUIRED_FILE="$dir/required.txt" \
       MASTER_DIR="$dir/sources" PAID_DIR="$dir/paid" CACHE_DIR="$CACHE_DIR" \
       bash "$HERE/collect_master.sh" 2>&1 | tee /dev/stderr \
       | sed -n 's/^ok=\([a-z]*\).*/\1/p' | tail -1)

  if [ "$ok" != "true" ]; then
    # A required feed is missing. Publishing anyway would replace this
    # account's guide with a smaller one that still looks perfectly valid.
    echo "::warning::$id: a required feed is missing, guide not republished"
    failed=$((failed + 1))
    continue
  fi

  if [ "$owner" = "1" ] && [ -n "$OWNER_GUIDE" ] && [ -s "$OWNER_GUIDE" ]; then
    # Same feeds, already merged for the legacy urls.
    guide="$OWNER_GUIDE"
    echo "  reusing the master already built"
  else
    SRC_DIR="$dir/sources" OUT_DIR="$dir/out" python "$HERE/build_master.py"
    guide="$dir/out/master_epg.xml.gz"
  fi

  if [ ! -s "$guide" ] || ! gzip -t "$guide"; then
    echo "::warning::$id: the merged guide is unusable, not republished"
    failed=$((failed + 1))
    continue
  fi

  r2put "acct/$id/guide.xml.gz" "$guide"
  echo "  published acct/$id/guide.xml.gz"
  built=$((built + 1))
done <<EOF
$ids
EOF

echo "built=$built failed=$failed"
