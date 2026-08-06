#!/usr/bin/env bash
# The publish gate: whether the master guide may be built and shipped.
#
#   bash test/collect.sh
#
# Needs python (a throwaway file server) and gzip. Nothing else, and no
# network: every url points at 127.0.0.1.
#
# This is the test that did not exist when the gate said "a url containing
# epg-merger-v2 came down". That rule was invisible from the console and would
# have shut the gate for good the day those urls were replaced.

set -u
cd "$(dirname "$0")/.."
ROOT="$(pwd)"
WORK="$(mktemp -d)"
PORT=8791
pass=0; fail=0
trap 'kill $SRV 2>/dev/null; wait $SRV 2>/dev/null; rm -rf "$WORK"' EXIT

check(){ if [ "$2" = "$3" ]; then printf '  OK   %-52s %s\n' "$1" "$3"; pass=$((pass+1));
  else printf '  FAIL %-52s want=%s got=%s\n' "$1" "$2" "$3"; fail=$((fail+1)); fi; }

# Three feeds to serve, plus one url that will never answer.
mkdir -p "$WORK/www"
for n in pub1 pub2 paid1 paid2; do
  printf '<?xml version="1.0"?>\n<tv><channel id="%s.test"/></tv>\n' "$n" \
    | gzip -c > "$WORK/www/$n.xml.gz"
done

# Started directly, not in a subshell: otherwise $! is the subshell and the
# server outlives the trap, holding the port for the next run.
python -m http.server "$PORT" --directory "$WORK/www" > /dev/null 2>&1 &
SRV=$!
for _ in $(seq 1 40); do
  curl -s -o /dev/null "http://127.0.0.1:$PORT/pub1.xml.gz" && break
  sleep 0.25
done

U="http://127.0.0.1:$PORT"
DEAD="$U/does-not-exist.xml.gz"

# Runs the gate on one scenario and echoes ok=true / ok=false.
gate(){ # feeds... -- required...
  rm -rf "$WORK/master" "$WORK/paid"
  : > "$WORK/feeds.txt"; : > "$WORK/req.txt"
  local target="$WORK/feeds.txt"
  for a in "$@"; do
    if [ "$a" = "--" ]; then target="$WORK/req.txt"; continue; fi
    printf '%s\n' "$a" >> "$target"
  done
  FEEDS_FILE="$WORK/feeds.txt" REQUIRED_FILE="$WORK/req.txt" \
  MASTER_DIR="$WORK/master" PAID_DIR="$WORK/paid" TRIES=1 \
  PUBLISHED_AT="${PUBLISHED_AT:-}" STALE_AFTER_H="${STALE_AFTER_H:-24}" \
    bash "$ROOT/scripts/collect_master.sh" 2>/dev/null | sed -n 's/^ok=\([a-z]*\).*/\1/p' | tail -1
}
# Same call, reporting the degraded flag instead of the verdict.
gated(){
  gate "$@" > /dev/null
  FEEDS_FILE="$WORK/feeds.txt" REQUIRED_FILE="$WORK/req.txt" \
  MASTER_DIR="$WORK/master" PAID_DIR="$WORK/paid" TRIES=1 \
  PUBLISHED_AT="${PUBLISHED_AT:-}" STALE_AFTER_H="${STALE_AFTER_H:-24}" \
    bash "$ROOT/scripts/collect_master.sh" 2>/dev/null | sed -n 's/.*degraded=//p' | tail -1
}
count(){ ls "$WORK/$1" 2>/dev/null | grep -c . ; }

echo "=== Everything reachable ==="
check "all feeds down, required present -> publish" true \
  "$(gate "$U/pub1.xml.gz" "$U/paid1.xml.gz" -- "$U/paid1.xml.gz")"
check "both feeds landed in the master dir"        2 "$(count master)"
check "only the required one goes to the paid dir" 1 "$(count paid)"

echo
echo "=== A public feed failing is survivable ==="
# One dead public source must not cost the whole guide: it is skipped.
check "dead public feed -> still publish"          true \
  "$(gate "$DEAD" "$U/pub1.xml.gz" "$U/paid1.xml.gz" -- "$U/paid1.xml.gz")"
check "and the dead one is simply absent"          2 "$(count master)"

echo
echo "=== A required feed failing stops everything ==="
# Publishing here would ship a guide missing tens of thousands of channels,
# and it would look perfectly valid.
check "dead required feed -> do not publish"       false \
  "$(gate "$U/pub1.xml.gz" "$DEAD" -- "$DEAD")"
check "one of two required missing -> do not publish" false \
  "$(gate "$U/paid1.xml.gz" "$DEAD" -- "$U/paid1.xml.gz" "$DEAD")"
check "both required present -> publish"           true \
  "$(gate "$U/paid1.xml.gz" "$U/paid2.xml.gz" -- "$U/paid1.xml.gz" "$U/paid2.xml.gz")"
check "both reach the paid dir"                    2 "$(count paid)"

echo
echo "=== Nothing marked required ==="
# The old gate answered yes here, which is exactly the silent failure: swap the
# paid urls for real ones, nothing is flagged, and the guide ships amputated.
check "no required feed at all -> do not publish"  false \
  "$(gate "$U/pub1.xml.gz" "$U/pub2.xml.gz" --)"

echo
echo "=== The url itself carries no meaning ==="
# The rule must be the console's flag, not a name in the address.
check "a required feed named nothing special"      true \
  "$(gate "$U/pub2.xml.gz" -- "$U/pub2.xml.gz")"
check "a feed named like the old pipeline is not special" false \
  "$(gate "$U/pub1.xml.gz" --)"

echo
echo "=== Empty lines in the lists are ignored ==="
check "blank entries do not count as feeds"        true \
  "$(gate "$U/pub1.xml.gz" "" "$U/paid1.xml.gz" -- "$U/paid1.xml.gz" "")"

echo
echo "=== A list with no trailing newline keeps its last entry ==="
# This is what actually happened in production. The lists are written with
# "\n".join(...), so the last line has no newline, and a plain `read` loop
# returns false on it and discards it. The paid feed was last: the master guide
# quietly stopped being republished while every run reported success.
nonl(){ # feeds... -- required...   (same as gate, but no final newline)
  rm -rf "$WORK/master" "$WORK/paid"
  : > "$WORK/feeds.txt"; : > "$WORK/req.txt"
  local target="$WORK/feeds.txt" first=1
  for a in "$@"; do
    if [ "$a" = "--" ]; then target="$WORK/req.txt"; first=1; continue; fi
    [ "$first" = 1 ] || printf '\n' >> "$target"
    printf '%s' "$a" >> "$target"
    first=0
  done
  FEEDS_FILE="$WORK/feeds.txt" REQUIRED_FILE="$WORK/req.txt" \
  MASTER_DIR="$WORK/master" PAID_DIR="$WORK/paid" TRIES=1 \
  PUBLISHED_AT="${PUBLISHED_AT:-}" STALE_AFTER_H="${STALE_AFTER_H:-24}" \
    bash "$ROOT/scripts/collect_master.sh" 2>/dev/null | sed -n 's/^ok=\([a-z]*\).*/\1/p' | tail -1
}
check "the sole required entry is still read"      true \
  "$(nonl "$U/pub1.xml.gz" "$U/paid1.xml.gz" -- "$U/paid1.xml.gz")"
check "the last feed of the list is downloaded"    2 "$(count master)"
check "and it reaches the paid dir"                1 "$(count paid)"
check "a dead last required entry still stops it"  false \
  "$(nonl "$U/pub1.xml.gz" "$DEAD" -- "$DEAD")"

echo
echo "=== An expired guide is worse than an incomplete one ==="
# Keeping yesterday's guide protects against shipping one amputated of a paid
# feed. Keeping last week's protects nothing: every programme in it is in the
# past, so every player shows an empty EPG. This is what actually happened —
# the paid feed went behind a private repo, the gate held the line, and the
# published guide quietly aged out over five days.
NOW=$(date -u +%s)
PUBLISHED_AT=$((NOW - 3600)) \
  check "published an hour ago -> keep protecting"  false \
  "$(PUBLISHED_AT=$((NOW - 3600)) gate "$U/pub1.xml.gz" "$DEAD" -- "$DEAD")"
check "published 5 days ago -> publish without it"  true \
  "$(PUBLISHED_AT=$((NOW - 5 * 86400)) gate "$U/pub1.xml.gz" "$DEAD" -- "$DEAD")"
check "and that run is flagged degraded"            true \
  "$(PUBLISHED_AT=$((NOW - 5 * 86400)) gated "$U/pub1.xml.gz" "$DEAD" -- "$DEAD")"
check "a complete run is never flagged degraded"    false \
  "$(gated "$U/pub1.xml.gz" "$U/paid1.xml.gz" -- "$U/paid1.xml.gz")"
# A failed lookup must not become a reason to ship an incomplete guide.
check "unknown age -> keep protecting"              false \
  "$(PUBLISHED_AT= gate "$U/pub1.xml.gz" "$DEAD" -- "$DEAD")"
check "the threshold is honoured exactly"           true \
  "$(STALE_AFTER_H=2 PUBLISHED_AT=$((NOW - 3 * 3600)) gate "$U/pub1.xml.gz" "$DEAD" -- "$DEAD")"

echo
echo "================================"
echo "  passed: $pass   failed: $fail"
[ "$fail" -eq 0 ] || exit 1
