#!/usr/bin/env bash
# One merged guide per account.
#
#   bash test/accounts.sh
#
# R2 is replaced by a directory and `cp`, so the whole per-account pipeline runs
# with no network, no Cloudflare and no GitHub. Feeds are served from a local
# file server.

set -u
cd "$(dirname "$0")/.."
ROOT="$(pwd)"
WORK="$(mktemp -d)"
PORT=8792
pass=0; fail=0
trap 'kill $SRV 2>/dev/null; wait $SRV 2>/dev/null; rm -rf "$WORK"' EXIT

check(){ if [ "$2" = "$3" ]; then printf '  OK   %-52s %s\n' "$1" "$3"; pass=$((pass+1));
  else printf '  FAIL %-52s want=%s got=%s\n' "$1" "$2" "$3"; fail=$((fail+1)); fi; }

mkdir -p "$WORK/www" "$WORK/r2/feeds"
mkgz(){ # name channel-id
  printf '<?xml version="1.0"?>\n<tv><channel id="%s"><display-name>%s</display-name></channel>\n<programme start="20260101000000 +0000" stop="20260101010000 +0000" channel="%s"><title>x</title></programme>\n</tv>\n' \
    "$2" "$2" "$2" | gzip -c > "$WORK/www/$1.xml.gz"
}
mkgz shared ch.shared
mkgz alice  ch.alice
mkgz bob    ch.bob

python -m http.server "$PORT" --directory "$WORK/www" > /dev/null 2>&1 &
SRV=$!
for _ in $(seq 1 40); do curl -s -o /dev/null "http://127.0.0.1:$PORT/shared.xml.gz" && break; sleep 0.25; done
U="http://127.0.0.1:$PORT"

# The console's side of the contract, written by hand here.
feedlist(){ # file  public-url...  --  required-url...
  local out="$1"; shift
  python - "$out" "$@" <<'PY'
import json, sys
out = sys.argv[1]
rest = sys.argv[2:]
cut = rest.index("--")
pub, req = rest[:cut], rest[cut+1:]
mk = lambda u: {"name": u.rsplit("/", 1)[-1], "url": u}
json.dump({
    "generated_at": "2026-08-02T00:00:00Z",
    "sources": [mk(u) for u in pub + req],
    "public_sources": [mk(u) for u in pub],
    "required_sources": [mk(u) for u in req],
}, open(out, "w"), indent=2)
PY
}
index(){ python - "$WORK/r2/feeds/index.json" "$@" <<'PY'
import json, sys
out, rest = sys.argv[1], sys.argv[2:]
rows = [{"account_id": rest[i], "is_owner": rest[i+1] == "1", "feeds": 1}
        for i in range(0, len(rest), 2)]
json.dump({"generated_at": "2026-08-02T00:00:00Z", "accounts": rows}, open(out, "w"), indent=2)
PY
}

# Exactly two placeholders — key, then local file. An earlier version put three
# in R2_PUT and passed two arguments, so printf left the destination empty and
# every copy failed without a word while the script still said "published".
R2GET="cp '$WORK/r2/%s' '%s' 2>/dev/null"
R2PUT="bash -c 'mkdir -p \"\$(dirname \"$WORK/r2/\$0\")\" && cp \"\$1\" \"$WORK/r2/\$0\"' '%s' '%s'"

run(){
  rm -rf "$WORK/scratch" "$WORK/cache"
  WORK="$WORK/scratch" CACHE_DIR="$WORK/cache" OWNER_GUIDE="${1:-}" \
  R2_GET="$R2GET" R2_PUT="$R2PUT" \
    bash "$ROOT/scripts/build_accounts.sh" 2>/dev/null | tail -1
}
has(){ [ -s "$WORK/r2/acct/$1/guide.xml.gz" ] && echo 1 || echo 0; }
chans(){ zcat "$WORK/r2/acct/$1/guide.xml.gz" 2>/dev/null | grep -c '<channel '; }

echo "=== Two accounts, two guides ==="
feedlist "$WORK/r2/feeds/alice.json" "$U/shared.xml.gz" -- "$U/alice.xml.gz"
feedlist "$WORK/r2/feeds/bob.json"   "$U/shared.xml.gz" -- "$U/bob.xml.gz"
index alice 0 bob 0
check "both guides are built"                  "built=2 failed=0" "$(run | tr -d '\r')"
check "alice has a guide"                      1 "$(has alice)"
check "bob has one too"                        1 "$(has bob)"
# Presence, not a line count: a channel is named twice, once as a channel and
# once on its programme.
check "alice's guide holds her own channel"    1 "$(zcat "$WORK/r2/acct/alice/guide.xml.gz" | grep -q 'ch.alice' && echo 1 || echo 0)"
# The whole point of per-account merging: one account's paid feed must not
# reach another's guide.
check "and not bob's"                          0 "$(zcat "$WORK/r2/acct/alice/guide.xml.gz" | grep -c 'ch.bob')"
check "bob's holds his and not hers"           0 "$(zcat "$WORK/r2/acct/bob/guide.xml.gz" | grep -c 'ch.alice')"
check "each merged its two feeds"              2 "$(chans alice)"

echo
echo "=== A shared feed is downloaded once ==="
# Accounts overlap heavily in practice; refetching 20 MB per account is the
# difference between a build that fits in the free tier and one that does not.
rm -rf "$WORK/scratch" "$WORK/cache"
OUT=$(WORK="$WORK/scratch" CACHE_DIR="$WORK/cache" \
  R2_GET="$R2GET" R2_PUT="$R2PUT" \
  bash "$ROOT/scripts/build_accounts.sh" 2>&1)
check "the second account reuses the download" 1 "$(printf '%s' "$OUT" | grep -c "cached $U/shared.xml.gz")"

echo
echo "=== A missing required feed protects the guide ==="
# Republishing a guide amputated of a paid feed is the failure nobody notices:
# it is still valid XMLTV, just smaller.
BEFORE=$(chans bob)
feedlist "$WORK/r2/feeds/bob.json" "$U/shared.xml.gz" -- "$U/gone.xml.gz"
check "bob is skipped, alice still built"      "built=1 failed=1" "$(run | tr -d '\r')"
check "and his previous guide is untouched"    "$BEFORE" "$(chans bob)"
feedlist "$WORK/r2/feeds/bob.json" "$U/shared.xml.gz" -- "$U/bob.xml.gz"

echo
echo "=== The owner's master is not merged twice ==="
index alice 1 bob 0
printf 'not-a-real-guide' | gzip -c > "$WORK/owner.xml.gz"
OUT=$(run "$WORK/owner.xml.gz")
check "both still built"                       "built=2 failed=0" "$(printf '%s' "$OUT" | tr -d '\r')"
check "the owner's guide is the one passed in" 1 "$(zcat "$WORK/r2/acct/alice/guide.xml.gz" | grep -c 'not-a-real-guide')"

echo
echo "=== Nothing to do ==="
rm -f "$WORK/r2/feeds/index.json"
check "no directory -> nothing built, no error" "built=0 failed=0" "$(run | tr -d '\r')"

echo
echo "================================"
echo "  passed: $pass   failed: $fail"
[ "$fail" -eq 0 ] || exit 1
