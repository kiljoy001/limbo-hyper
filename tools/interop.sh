#!/bin/sh
# interop.sh - limbo-hyper against the reference Node packages.
#
#   1. Node's hypercore-crypto builds a feed; the Limbo side loads it,
#      rebuilds the tree, and verifies the head signature.
#   2. The Limbo side builds a feed; Node's hypercore-crypto recomputes
#      the tree and verifies the signature with the feed key.
#   3. Node's hyperbee writes a bee; the Limbo side lists it.
#   4. Node's hyperdrive writes a drive; the Limbo side lists it and
#      reads every file, byte for byte.
#
# Needs: an emu root under build/root (make stage), Node with
# hypercore/hyperbee/hyperdrive installed (NODE_PATH), python3.
# Nothing leaves the machine.
set -eu

repo=$(cd "$(dirname "$0")/.." && pwd)
root=$repo/build/root
node=${NODE:-node}
export NODE_PATH=${NODE_PATH:-/tmp/opencode/hyp/node_modules}
work=$(mktemp -d /tmp/opencode/limbo-hyper.XXXXXX)
trap 'rm -rf "$work"' EXIT

fail=0
ok() { printf 'ok   %s\n' "$1"; }
bad() { printf 'FAIL %s\n' "$1"; fail=1; }

emu() {
	"$root/emu" -c1 -r "$root" /dis/sh.dis -c "$1"
}

mkdir -p "$root/tmp"
chmod 777 "$root/tmp" 2>/dev/null || true

# --- 1. Node builds a feed, Limbo verifies it ----------------------
"$node" "$repo/tools/node/dump.js" /tmp/opencode/feed1.txt >/dev/null
cp /tmp/opencode/feed1.txt "$root/tmp/feed1.txt"
chmod 666 "$root/tmp/feed1.txt"
limborepo=$(mktemp -d "$root/tmp/hcx.XXXXXX")
prepo=/tmp/$(basename "$limborepo")
out=$(emu "hyper load /tmp/feed1.txt $prepo; hyper verify $prepo" 2>&1 | tail -1)
case $out in
ok\ *)	ok "Node feed loaded and verified here ($out)" ;;
*)	bad "Limbo could not verify Node's feed: $out" ;;
esac

# --- 2. Limbo builds a feed, Node verifies it ----------------------
lrepo=$(mktemp -d "$root/tmp/hcl.XXXXXX")
lprepo=/tmp/$(basename "$lrepo")
cat >"$root/tmp/mkfeed.rc" <<EOF
hyper create $lprepo
hyper append $lprepo hello
hyper append $lprepo world
hyper append $lprepo hypercore
hyper append $lprepo in
hyper append $lprepo limbo
hyper append $lprepo '!!!'
hyper verify $lprepo
hyper dump $lprepo /tmp/limbo-feed.txt
EOF
out=$(emu "/tmp/mkfeed.rc" 2>&1 | tail -1)
if [ -s "$root/tmp/limbo-feed.txt" ] && "$node" "$repo/tools/node/verify.js" \
	"$root/tmp/limbo-feed.txt" >"$work/verify.out" 2>&1; then
	ok "Limbo feed verified by hypercore-crypto ($(cat "$work/verify.out"))"
else
	bad "Node refused the Limbo feed: $(cat "$work/verify.out" 2>/dev/null)"
fi

# --- 3. Node's hyperbee, read here ---------------------------------
"$node" "$repo/tools/node/mkhbee.js" >/dev/null
cp /tmp/opencode/hbee.txt "$root/tmp/hbee.txt"
chmod 666 "$root/tmp/hbee.txt"
brepo=$(mktemp -d "$root/tmp/hcb.XXXXXX")
bprepo=/tmp/$(basename "$brepo")
emu "hyper load /tmp/hbee.txt $bprepo" >/dev/null
emu "hyper bee $bprepo ls" 2>&1 | grep -v '^fs: fsqid' | tr '\t' ' ' >"$work/bee.out" || true
grep -v '^expect ' /tmp/opencode/hbee.txt >/dev/null 2>&1 || true
# the expected list is what hyperbee itself answered when it wrote the bee
awk '/^expect /{sub(/^expect /,""); print}' /tmp/opencode/hbee.txt >"$work/bee.want"
if diff -u "$work/bee.want" "$work/bee.out" >"$work/bee.diff" 2>&1; then
	ok "Hyperbee read in order, $(wc -l <"$work/bee.out") entries"
else
	bad "Hyperbee differs from hyperbee: $(head -3 "$work/bee.diff")"
fi

# --- 4. Node's hyperdrive, read here -------------------------------
"$node" "$repo/tools/node/mkhdrive.js" >/dev/null
cp /tmp/opencode/hdrive-meta.txt /tmp/opencode/hdrive-blobs.txt "$root/tmp/"
chmod 666 "$root/tmp/hdrive-"*.txt
mrepo=$(mktemp -d "$root/tmp/hcm.XXXXXX")
mp=/tmp/$(basename "$mrepo")
drepo=$(mktemp -d "$root/tmp/hcd.XXXXXX")
dp=/tmp/$(basename "$drepo")
emu "hyper load /tmp/hdrive-meta.txt $mp" >/dev/null
emu "hyper load /tmp/hdrive-blobs.txt $dp" >/dev/null
emu "hyper drive $mp $dp ls /" 2>&1 | grep -v '^fs: fsqid' >"$work/drive.out" || true
awk '{print $2}' "$work/drive.out" >"$work/drive.paths"
if diff -u /tmp/opencode/hdrive-expect.txt "$work/drive.paths" >"$work/drive.diff" 2>&1; then
	ok "Hyperdrive listing matches hyperdrive"
else
	bad "Hyperdrive listing differs: $(head -3 "$work/drive.diff")"
fi
bad_files=0
for f in hello.txt dir/a.txt dir/b.txt empty big.bin; do
	emu "hyper drive $mp $dp cat /$f" >"$root/tmp/read.bin" 2>/dev/null || true
	if cmp -s "$root/tmp/read.bin" "/tmp/opencode/hdrive-files/$f"; then
		:
	else
		bad "drive file /$f differs"
		bad_files=1
	fi
done
if [ $bad_files -eq 0 ]; then
	ok "every drive file read byte for byte (hello, dir/a, dir/b, empty, big)"
fi

echo
if [ $fail -eq 0 ]; then
	echo "interop: every check agrees with the Node packages"
else
	echo "interop: FAILURES above"
fi
exit $fail
