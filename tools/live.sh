#!/bin/sh
# live.sh - read a real hyper:// drive with the Limbo implementations.
#
#   sh tools/live.sh <64-hex-key> [seconds]
#
# The port has no swarm, so the drive is fetched with the Node stack
# (hyperswarm + corestore + hyperdrive), which also writes the files it
# read.  Then:
#
#   1. the metadata core (a v1 manifest feed) is verified here: every
#      block and tree node, the manifest hash and the head signature;
#   2. the bee's paths are compared with hyperdrive's own listing;
#   3. the blob core is dumped as the contiguous runs of blocks that
#      are actually on the network — publishers prune old blobs, so a
#      live core has holes — and every file a run covers is read and
#      compared byte for byte.
#
# Needs: Node with hyperswarm/corestore/hyperdrive/hyperbee/corestore
# on NODE_PATH, an emu root under build/root, and network.
set -eu

repo=$(cd "$(dirname "$0")/.." && pwd)
root=$repo/build/root
node=${NODE:-node}
export NODE_PATH=${NODE_PATH:-/tmp/opencode/hyp/node_modules}
key=${1:?usage: live.sh <64-hex-key> [seconds]}
secs=${2:-90}
work=$(mktemp -d /tmp/opencode/live.XXXXXX)
trap 'rm -rf "$work"' EXIT

emu() { "$root/emu" -c1 -r "$root" /dis/sh.dis -c "$1" </dev/null; }

echo "== fetch"
if [ -n "${LIVE_DIR:-}" ] && [ -d "$LIVE_DIR/store" ]; then
	# reuse a previous fetch: the swarm is the flaky part, the reading
	# is what this script is about
	echo "   reusing $LIVE_DIR"
	cp -a "$LIVE_DIR/store" "$LIVE_DIR/files" "$LIVE_DIR/expect.txt" "$work/"
else
	"$node" "$repo/tools/node/fetchdrive.js" "$key" "$work" "$secs" >"$work/fetch.log" 2>&1
	sed 's/^/   /' "$work/fetch.log"
fi
echo "== cores"
"$node" "$repo/tools/node/dumpfeed.js" "$work/store" "$key" "$work/meta" >"$work/meta.log" 2>&1
sed 's/^/   /' "$work/meta.log"
"$node" "$repo/tools/node/dumpruns.js" "$work/store" "$key" "$work/runs" >"$work/runs.log" 2>&1
sed 's/^/   /' "$work/runs.log"

mkdir -p "$root/tmp"
chmod 777 "$root/tmp" 2>/dev/null || true
cp -r "$work/meta" "$root/tmp/live-meta"
cp "$work/expect.txt" "$root/tmp/live-expect.txt"
chmod -R a+rw "$root/tmp/live-meta" "$root/tmp/live-expect.txt"

echo "== metadata core"
out=$(emu "hyper verify /tmp/live-meta" 2>&1 | grep -v '^fs: fsqid' | tail -1)
case $out in
ok\ *)	echo "   ok   $out" ;;
*)	echo "   FAIL $out"; exit 1 ;;
esac

emu "hyper bee /tmp/live-meta ls" 2>&1 | grep -v '^fs: fsqid' \
	| awk -F'\t' '{print $1}' | tail -n +1 | cut -c10- | LC_ALL=C sort >"$work/paths"
LC_ALL=C sort "$work/expect.txt" >"$work/want"
if diff -q "$work/want" "$work/paths" >/dev/null; then
	echo "   ok   $(wc -l <"$work/want") paths match hyperdrive's listing"
else
	echo "   FAIL paths differ"; diff "$work/want" "$work/paths" | head -4; exit 1
fi

total=0
for rundir in "$work"/runs/run-*; do
	[ -d "$rundir" ] || continue
	name=$(basename "$rundir")
	cp -r "$rundir" "$root/tmp/live-$name"
	chmod -R a+rw "$root/tmp/live-$name"
	n=0
	bad=0
	bytes=0
	while read -r f; do
		[ -n "$f" ] || continue
		n=$((n + 1))
		if ! emu "hyper drive /tmp/live-meta /tmp/live-$name cat $f" \
			>"$root/tmp/live-one.bin" 2>/dev/null; then
			echo "   FAIL read $f"
			bad=$((bad + 1))
			continue
		fi
		if cmp -s "$root/tmp/live-one.bin" "$work/files$f"; then
			bytes=$((bytes + $(wc -c <"$root/tmp/live-one.bin")))
		else
			echo "   FAIL bytes $f"
			bad=$((bad + 1))
		fi
	done <"$rundir/files.txt"
	total=$((total + bytes))
	if [ "$bad" -eq 0 ]; then
		echo "   ok   $name: $n files, $bytes bytes identical"
	else
		echo "   FAIL $name: $bad of $n files"
		exit 1
	fi
done

echo
echo "live: $total bytes read from $(basename "$key") match hyperdrive"
