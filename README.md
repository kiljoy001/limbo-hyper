# limbo-hyper

The Hypercore protocol's data layer, in **Limbo** for **Inferno**.

A feed is an append-only log; blocks are hashed into a flat Merkle
tree; the tree root, the length and the fork are signed with Ed25519,
and that signature is what a peer trusts.  This implements that, plus
the two structures Hypercore carries: **Hyperbee** (a B-tree of keys
and values) and **Hyperdrive** (a drive of paths and Blobs), and serves
a drive as a Styx (9P) file tree.

Everything is checked against the reference Node packages: the same
tree hashes, the same signatures, the same bee order, the same file
bytes.

```
% hyper create /tmp/feed
3e52c8bb8db2baa4bf763a771fa506db4f11db06dcdd50fbeb176317e353ac24
% hyper append /tmp/feed hello
0
% hyper append /tmp/feed world
1
% hyper verify /tmp/feed
ok 2 blocks 12 bytes
% hyper tree /tmp/feed
key 3e52c8bb8db2baa4bf763a771fa506db4f11db06dcdd50fbeb176317e353ac24
discovery 13d68e4131700d5f4fcf0a502ad3da205aeb168614162575080d2bffc9f8997f
length 2
fork 0
bytes 12
treehash 28ac717e6b6a3fe16b4363f16cf1a308edceccf4a05ec501bd05fdbe5b42215b
signature 3205c199ddd934fe5c92169efb77d39604c5de7c7f6648c266c580065640a9f7e15f4661e75eb0d9afa8e8a5b4778d066e140f3d019f3497f18dd2a9e2954208
root 1 56826d33f98cbe1757d804b3ad818a97b61d7ae83d505ba5ca4fb619646355f9 10
```

## What is here

| Piece | Module | What it does |
|---|---|---|
| blake2b | `appl/lib/blake2b.b` | BLAKE2b-128/256/512 and keyed hashing |
| hypercore | `appl/lib/hypercore.b` | key pairs, tree hashes, signing, the feed, proofs, truncation |
| hyperbee | `appl/lib/hyperbee.b` | the header, nodes and tree nodes of a bee; ordered traversal and get |
| hyperdrive | `appl/lib/hyperdrive.b` | paths from a bee, byte ranges from the blob core |
| hyperfs | `appl/lib/hyperfs.b` | the drive as a read-only Styx tree |
| hyper | `appl/cmd/hyper.b` | create, append, get, verify, tree, dump/load, bee, drive, serve |

## Build

Host side, with a Limbo compiler from an Inferno/InferNode tree:

```sh
make stage        # copy emu, limbo, /dis, /module into build/root
make libs cmds    # compile into build/root/dis
make tests        # run t/*_test.b under limbtest
```

`REFROOT=` (default `/tmp/opencode/infernode-run`) is the Inferno tree
to take `emu`, `limbo`, `/dis` and `/module` from; `LIMBO=` overrides
the compiler alone.  Inside Inferno, `mk install` in `appl/lib`,
`module` and `appl/cmd`.

The tests read fixtures that Node writes: `make fixtures` copies them
from `/tmp/opencode`, or run the scripts in `tools/node` first (they
need `hypercore`, `hyperbee`, `hyperdrive` and `corestore` from npm;
set `NODE_PATH`).

## Use

```sh
hyper create <dir>              # a new feed (random Ed25519 key)
hyper append <dir> <text>       # or -f <file>
hyper get <dir> <index> [file]
hyper verify <dir>              # every leaf, every parent, the head
hyper tree <dir>                # length, fork, roots, tree hash, signature
hyper dump <dir> <file>         # the text form, for another implementation
hyper load <file> <dir>         # read that form back
hyper bee <dir> ls|get <key>    # a Hyperbee in a feed
hyper drive <meta> <blobs> ls [prefix]|cat <path>
hyper serve -m <meta> -b <blobs> # post #shyper/fs
```

The 9P tree is the drive's paths; mount it and `cat` a file:

```sh
mount -A '#shyper/fs' /n/hyper
ls /n/hyper
cat /n/hyper/hello.txt
cat /n/hyper/dir/a.txt
```

## How it is checked

`t/` has five test programs:

| Test | What it covers |
|---|---|
| blake2b | RFC 7693 vectors, keyed hashing, split updates |
| hcore | Node's feed loaded and verified: tree hash, signature, blocks, proofs, truncation, reopen |
| bee | Node's hyperbee read in order, lookups, a deleted key is gone |
| drive | Node's hyperdrive listed and every file read, including one across a blob block |
| fs | the drive over 9P: walk, stat, directory read, offset read, refusals |

`tools/interop.sh` runs the cross-checks with the Node packages:

```
ok   hypercore 11 feed (manifest, fork) verified here (ok 11 blocks 171 bytes)
ok   feed written here accepted by hypercore/Verifier (ok   6 blocks, manifest feed, …)
ok   compat feed verified here (ok 6 blocks 35 bytes)
ok   deep Hyperbee read in order, 282 entries (blocks 319 entries 282)
ok   the bee's 319-block feed verified (ok 319 blocks 26882 bytes)
ok   both drive feeds verified (meta blocks 27 blob blocks 29 entries 26)
ok   Hyperdrive listing matches hyperdrive (26 paths)
ok   every drive file read byte for byte (26 paths, 0..200 KB)
interop: every check agrees with the Node packages
```

The important one is the second line: a feed written here is verified by
`hypercore`'s own `Verifier` — the manifest hash, the multisig head
envelope and the Ed25519 signature over
`TREE || manifestHash || treeHash || length || fork` — not by a
reimplementation of its signable.  In the other direction, a feed
hypercore 11 wrote (manifest, 68-byte multisig signature, a fork from a
truncation) is re-hashed and verified here.  The bee is 300 keys with
deletions across 319 blocks; the drive is 26 paths, four directories,
files from 0 bytes to 200 KB, a symlink, and every byte is compared.

## A live drive

`tools/live.sh <key>` fetches a drive from the swarm with the Node
stack and tests it here.  On
`hyper://5f8f2d5ccde0eaced5020a53118997d838edf3927eb6e6d29b3eb5039343b462/`
(a site: 78 files, 40 MB):

```
meta core   81 blocks, 19192 bytes, manifest head verified
bee         78 paths, exactly hyperdrive's listing
blob core   817 blocks, 40727412 bytes; blocks 0-10 and 157-167 gone
runs        11-156 (1.5 MB) and 168-816 (39.0 MB)
reads       78 files, 40543514 bytes identical to hyperdrive
```

The blob core's own signed tree cannot be rebuilt for this drive: 22
of its blocks are no longer on the network.  The port reads it as two
partial replicas (`first`/`base`), so the signed metadata still
verifies and every file the runs cover reads back exactly.  A fresh
peer sees the same holes, which is what partial replicas are for.

## The bridge: hyper as a 9P file server

`tools/node/hyper9p.js` serves `hyper://` links as a 9P2000 tree, so a
Plan 9, 9front or Inferno machine can mount the hyper world:

```
srv -nqm tcp!10.0.2.2!5699 hyper /n/hyper
cat /n/hyper/site/@tabertron/index.html
```

Tested inside the 9front guest halatha boots: the mount, directory
listings, `ctl` (attaching a link at run time) and a post read back
with the same SHA-1 as hyperdrive's own copy.  See
[docs/BRIDGE.md](docs/BRIDGE.md).

## What this is not

No swarm: there is no Noise handshake, protomux, UDX, DHT or
holepunching here, so feeds are moved as files (the text form) or read
from a store, not fetched from peers.  There is also no bee writing
(the reader only) and no encryption.  Manifests are read for the
single-signer, quorum-1 case: multi-signer quorums, prologues and
patched proofs are refused rather than guessed.  A drive's blob core is
given to the reader rather than looked up by the content key its
manifest would derive.  Those are the next layers.

## Licence

MIT, see LICENSE.
