#!/bin/sh
# interop.sh - limbo-hyper against the reference Node packages.
#
#   1. A feed hypercore itself wrote (v1 manifest, multisig head,
#      fork from a truncation): loaded and verified here.
#   2. A feed written here (manifest feed): verified by hypercore's own
#      Verifier, not by a reimplementation of its signable.
#   3. An older compat feed (bare signature): verified here.
#   4. A deep Hyperbee (300 keys, deletions, 319 blocks): every entry
#      compared with hyperbee's own ordered stream.
#   5. A Hyperdrive (26 paths, 4 directories, 0..200 KB files, a
#      symlink): both cores verified, listing compared, every file
#      compared byte for byte.
#
# Needs: an emu root under build/root (make stage), Node with
# hypercore/hyperbee/hyperdrive/corestore on NODE_PATH, python3.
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
	"$root/emu" -c1 -r "$root" /dis/sh.dis -c "$1" </dev/null
}

mkdir -p "$root/tmp"
chmod 777 "$root/tmp" 2>/dev/null || true

# --- 1. hypercore's own feed, verified here ------------------------
"$node" "$repo/tools/node/mkreal.js" /tmp/opencode/real.txt 12 >/dev/null
cp /tmp/opencode/real.txt "$root/tmp/real.txt"
chmod 666 "$root/tmp/real.txt"
rrepo=$(mktemp -d "$root/tmp/hcr.XXXXXX")
rp=/tmp/$(basename "$rrepo")
out=$(emu "hyper load /tmp/real.txt $rp; hyper verify $rp" 2>&1 | grep -v '^fs: fsqid' | tail -1)
case $out in
ok\ *)	ok "hypercore 11 feed (manifest, fork) verified here ($out)" ;;
*)	bad "could not verify hypercore's feed: $out" ;;
esac

# --- 2. a feed written here, verified by hypercore -----------------
lrepo=$(mktemp -d "$root/tmp/hcl.XXXXXX")
lp=/tmp/$(basename "$lrepo")
cat >"$root/tmp/mkfeed.rc" <<EOF
#!/dis/sh
hyper create $lp
hyper append $lp hello
hyper append $lp world
hyper append $lp hypercore
hyper append $lp in
hyper append $lp limbo
hyper append $lp '!!!'
hyper verify $lp
hyper dump $lp /tmp/limbo-feed.txt
EOF
chmod 777 "$root/tmp/mkfeed.rc"
emu "/tmp/mkfeed.rc" >"$work/mk.log" 2>&1 || true
if grep -q '^ok ' "$work/mk.log" && "$node" "$repo/tools/node/verify.js" \
	"$root/tmp/limbo-feed.txt" >"$work/verify.out" 2>&1; then
	ok "feed written here accepted by hypercore/Verifier ($(tail -1 "$work/verify.out"))"
else
	bad "hypercore refused the feed written here: $(tail -2 "$work/mk.log" | tr '\n' ' ') $(cat "$work/verify.out" 2>/dev/null)"
fi

# --- 3. the older compat form, verified here -----------------------
"$node" "$repo/tools/node/dump.js" /tmp/opencode/feed1.txt >/dev/null
cp /tmp/opencode/feed1.txt "$root/tmp/feed1.txt"
chmod 666 "$root/tmp/feed1.txt"
crepo=$(mktemp -d "$root/tmp/hcc.XXXXXX")
cp=/tmp/$(basename "$crepo")
out=$(emu "hyper load /tmp/feed1.txt $cp; hyper verify $cp" 2>&1 | grep -v '^fs: fsqid' | tail -1)
case $out in
ok\ *)	ok "compat feed verified here ($out)" ;;
*)	bad "compat feed: $out" ;;
esac

# --- 4. a deep Hyperbee --------------------------------------------
"$node" "$repo/tools/node/mkhbee.js" >"$work/bee.mk" 2>&1
cp /tmp/opencode/hbee.txt "$root/tmp/hbee.txt"
chmod 666 "$root/tmp/hbee.txt"
brepo=$(mktemp -d "$root/tmp/hcb.XXXXXX")
bp=/tmp/$(basename "$brepo")
emu "hyper load /tmp/hbee.txt $bp; hyper verify $bp" >"$work/bee.load" 2>&1 || true
emu "hyper bee $bp ls" 2>&1 | grep -v '^fs: fsqid' | tr '\t' ' ' >"$work/bee.out" || true
awk '/^expect /{sub(/^expect /,""); print}' /tmp/opencode/hbee.txt >"$work/bee.want"
if diff -u "$work/bee.want" "$work/bee.out" >"$work/bee.diff" 2>&1; then
	ok "deep Hyperbee read in order, $(wc -l <"$work/bee.out") entries ($(head -1 "$work/bee.mk"))"
else
	bad "Hyperbee differs from hyperbee: $(head -3 "$work/bee.diff" | tr '\n' ' ')"
fi
if grep -q '^ok ' "$work/bee.load"; then
	ok "the bee's 319-block feed verified ($(tail -1 "$work/bee.load"))"
else
	bad "the bee's feed did not verify: $(tail -2 "$work/bee.load")"
fi

# --- 5. a Hyperdrive ----------------------------------------------
"$node" "$repo/tools/node/mkhdrive.js" >"$work/drive.mk" 2>&1
cp /tmp/opencode/hdrive-meta.txt /tmp/opencode/hdrive-blobs.txt \
	/tmp/opencode/hdrive-expect.txt "$root/tmp/"
chmod 666 "$root/tmp/hdrive-"*.txt
mrepo=$(mktemp -d "$root/tmp/hcm.XXXXXX"); mp=/tmp/$(basename "$mrepo")
drepo=$(mktemp -d "$root/tmp/hcd.XXXXXX"); dp=/tmp/$(basename "$drepo")
emu "hyper load /tmp/hdrive-meta.txt $mp" >/dev/null 2>&1
emu "hyper load /tmp/hdrive-blobs.txt $dp" >/dev/null 2>&1
emu "hyper verify $mp; hyper verify $dp" >"$work/drive.ver" 2>&1 || true
if [ "$(grep -c '^ok ' "$work/drive.ver")" = 2 ]; then
	ok "both drive feeds verified ($(head -1 "$work/drive.mk"))"
else
	bad "drive feeds did not verify: $(tail -2 "$work/drive.ver")"
fi
emu "hyper drive $mp $dp ls /" 2>&1 | grep -v '^fs: fsqid' \
	| awk '{print $2}' >"$work/drive.paths" || true
if diff -u /tmp/opencode/hdrive-expect.txt "$work/drive.paths" >"$work/drive.diff" 2>&1; then
	ok "Hyperdrive listing matches hyperdrive ($(wc -l <"$work/drive.paths") paths)"
else
	bad "Hyperdrive listing differs: $(head -3 "$work/drive.diff" | tr '\n' ' ')"
fi
bad_files=0
while read -r f; do
	[ -n "$f" ] || continue
	[ "$f" = "/link-to-hello" ] && continue
	[ -f "/tmp/opencode/hdrive-files$f" ] || continue
	emu "hyper drive $mp $dp cat $f" >"$root/tmp/read.bin" 2>/dev/null || true
	if ! cmp -s "$root/tmp/read.bin" "/tmp/opencode/hdrive-files$f"; then
		bad_files=$((bad_files + 1))
		echo "     differs: $f"
	fi
done </tmp/opencode/hdrive-expect.txt
if [ "$bad_files" -eq 0 ]; then
	ok "every drive file read byte for byte ($(wc -l < /tmp/opencode/hdrive-expect.txt) paths, 0..200 KB)"
else
	bad "$bad_files drive files differ"
fi

echo
if [ $fail -eq 0 ]; then
	echo "interop: every check agrees with the Node packages"
else
	echo "interop: FAILURES above"
fi
exit $fail
