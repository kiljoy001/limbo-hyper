# limbo-hyper — design

## Scope

The port covers the Hypercore protocol's data layer and the two
structures built on it, plus a file service:

- **hypercore**: key pairs, the flat Merkle tree, the signed head,
  append-only feeds, inclusion proofs, truncation.
- **hyperbee**: the B-tree of key/value pairs a feed carries.
- **hyperdrive**: paths in a bee and bytes in a blob core.
- **hyperfs**: the drive as a Styx (9P) tree.

It does not cover the swarm (Noise, protomux, UDX, DHT, holepunching),
so blocks move as files, not from peers.  It reads bees and drives; it
does not write them.

## Identity and keys

A feed's key is an Ed25519 public key.  The secret key is kept the way
libsodium keeps it: `seed || public`, 64 bytes.  Inferno's keyring
signs from the 32-byte seed (`ed25519_sign(seed, msg)`), which is the
RFC 8032 scheme the Node packages use, so signatures are byte-identical.

The **discovery key** is BLAKE2b-256 keyed with the feed key over the
message `"hypercore"`:

```
discovery = BLAKE2b-256(message = "hypercore", key = feed key)
```

`blake2b` in `appl/lib/blake2b.b` is a straight RFC 7693
implementation over Limbo's 64-bit `big`.  `big` is signed, so the
rotations mask the sign extension of `>>`:

```
ror(x, n) = ((x >> n) & ((1 << (64-n)) - 1)) | (x << (64-n))
```

Keyed hashing needs the BLAKE2b parameter block's key length
(`h[0] ^= 0x01010000 ^ (keylen << 8) ^ outlen`) and the key padded to
one 128-byte block, which `initkey` does.

## The flat tree

Block `i` is leaf `2*i` of an infinite binary tree flattened as:

```
index(depth, offset) = (1 + 2*offset) * 2^depth - 1
```

with `depth(i)` the number of trailing zero bits of `i+1`, and a node's
size the number of leaves below it (`2^depth`).  The roots covering
`n` blocks are the binary decomposition of `n`, from the top:

```
roots(6) = [3, 9]      # 4 leaves under 3, 2 under 9
roots(8) = [7]
```

Hashes are type-separated, which is what stops second-preimage attacks
between leaves and parents:

```
leaf   = BLAKE2b(0x00 || u64le(len(data)) || data)
parent = BLAKE2b(0x01 || u64le(sizeA + sizeB) || hashA || hashB)
tree   = BLAKE2b(0x02 || (hash || u64le(index) || u64le(size))* )
```

`tree` hashes the roots **in ascending index order** — our roots list
is kept newest-first for the merge, and `treehash` sorts before
hashing.  Getting this order wrong changes the head signature; it was
one of the two bugs the Node cross-check caught.

Appending merges roots like a binary counter: push the new leaf, then
while the top two are siblings, replace them with their parent.

## The head

hypercore 11 writes **manifest feeds**: the feed key is the hash of a
v1 manifest, a declared Ed25519 signer signs the head, and the
signature is a multisig envelope (68 bytes for one signer: proof count,
signer index, 64-byte signature, no patch).  An older **compat** feed
has no manifest: its key is the signer itself and the signature is a
bare 64 bytes.

The signed bytes are:

```
manifest feed: TREE || manifestHash || treeHash || u64le(length) || u64le(fork)   (112)
compat feed:   TREE || treeHash || u64le(length) || u64le(fork)                    (80)
```

A manifest's hash is `BLAKE2b(MANIFEST_NS || encoded manifest)`, where
`MANIFEST_NS` is `namespace("hypercore", 6)[3]`; because the raw
manifest bytes are kept, hashing never re-encodes them.  Both feed
forms are verified here, and both are written: a new feed gets the
default one-signer manifest and its head is signed with the multisig
envelope, so `hypercore`'s own `Verifier` accepts it.

`TREE` is the first of `namespace("hypercore", 6)`, i.e.

```
ns     = BLAKE2b("hypercore")
ns[i]  = BLAKE2b(ns || byte(i))
```

The signature is the feed's head, stored with the length and fork.
`verify` walks every block and every parent, recomputes the tree hash,
checks the roots cover exactly the leaves, and verifies the signature.
`proof(i)` returns the siblings from the leaf up; `verifyblock` folds
them and requires the result to be one of the signed roots.

A check the tests make worth calling out: truncation rewrites the data
file, bumps the fork, re-signs, and the reopened feed verifies again.

## Feed storage

The repo is a directory:

```
key        32 bytes, the feed key (a manifest hash for a v1 feed)
secret     64 bytes, seed || public (writable feeds only)
manifest   the raw v1 manifest, when the feed has one
first      u64le(first stored block), for a partial replica
base       u64le(byte offset of that block in the core's stream)
data       frames of varint(length) || block, in order
head       u64le(length) || u64le(fork) || signature (64 or 68 bytes)
```

The tree is rebuilt from `data` on open, streaming the frames from the
file rather than holding the whole core in memory: a 39 MB blob run
opens in about two seconds without a large allocation.  A feed without
`head` opens read-only: its blocks still form a tree, it just has no
signed root.

**Partial replicas.** A live drive's blob core is a byte stream of
blocks, and publishers prune old blobs, so a fresh peer can fetch the
current files while whole ranges of blocks are gone from the network.
Such a core can only be stored as the runs of blocks that exist.
`first`/`base` record where the stored suffix sits in the core's byte
stream, which is what keeps `byteOffset` in the bee's entries
meaningful; `verify` refuses a partial replica (the signed tree covers
blocks we do not have) and says so, while reads of stored blocks still
work.  Blob reads compute the stream positions from `base` plus the
stored block lengths, and fill the output array once its size is known
from the entry rather than regrowing it per block.

The text form is the interop format, one line per field:

```
key <hex>
secret <hex>
length <n>
fork <n>
signature <hex>
block <index> <hex>
```

`tools/node/dump.js` writes it with `hypercore-crypto`; `verify.js`
reads one written here and recomputes everything with Node's own
libraries.  That is how both directions are checked without
implementing the swarm.

Node's own storage is not this: hypercore 11 keeps blocks in a
RocksDB-style store (`db/`, `CORESTORE`), so reading a Node repo off
disk is not a reasonable target.  The text form and the CAR-like block
stream are the interchange.

## Hyperbee

Block 0 is a header: `protocol = "hyperbee"`, then optional metadata
(a compat drive's `contentFeed` lives here).  Every other block is a
node:

```
Node    { bytes index = 1; bytes key = 2; bytes value = 3; }   # protobuf
Level   { repeated uint64 keys = 1 [packed]; repeated uint64 children = 2 [packed]; }
YoloIndex { repeated Level levels = 1; }
```

A block's `index` holds one or more tree nodes.  A tree node at offset
`o` interleaves `keys[i]` and `children[i]`: child 0, key 0, child 1,
key 1, ..., key n-1, child n.  `keys[i]` and each child are pointers
`(seq, offset)` into other blocks: the pointed block's `key` field is
the key, its `value` is the value (absent for a deleted key), and
`offset` selects the tree node in that block.

`all` walks the root (the last block) depth first in that order.  A
node with no value is a deletion and is skipped, leaving the ordering
intact — that is why `g` is absent from the listing but the other keys
are still in order.  `get` is a scan today; the ordering is there for
a proper descent when a drive is large enough to need it.

## Hyperdrive

A drive's metadata bee has keys `files\0/path` (the NUL matters: a
Limbo `con` string is cut at a NUL, so the prefix is a function
returning a runtime string).  Values are JSON:

```json
{"executable":false,"linkname":null,
 "blob":{"blockOffset":0,"byteOffset":0,"blockLength":1,"byteLength":24},
 "metadata":null}
```

The blob core is a second hypercore of plain data blocks of up to 64
KiB.  `blockOffset` is the first block, `byteOffset` is the offset in
the core's **whole byte stream**, and `byteLength` is the file's size.
Reading places `byteOffset` by summing block lengths (or `core.seek`
in Node), then copies across blocks until `byteLength` bytes are out.
The test file `/big.bin` is 100 KiB, so it spans two blocks and its
first byte is not at a block boundary — the case that catches an
off-by-one in the placement.

The drive's blob core key is either in the bee header (compat drives)
or derived from a manifest of the drive's own manifest.  This reader
takes the core it is given and checks the header when it is there; the
manifest derivation is the missing piece for opening a drive from its
key alone.

## hyperfs

`hyper serve` posts `#shyper/fs` with `post9p`; each connection gets
`hyperfs->serve`.  The tree is the drive's paths:

```
/            the drive's root
/dir/        a directory, synthesised from the paths below it
/file        a file: read through its blob range
```

A directory entry is a path that is a prefix of some file's path;
`isdir` asks the drive's file list.  Reads materialise the file on
open and honour 9P offsets and counts, so a `cat` and a block-aligned
read both come out of the same bytes.  Writes are refused: the tree is
read-only, which is what a drive from someone else's key is.

## A live drive

`tools/live.sh <key>` fetches a published drive with the Node stack,
verifies its metadata core here, compares the listing with
hyperdrive's, and reads what the network still serves.  Against
`hyper://5f8f2d5ccde0eaced5020a53118997d838edf3927eb6e6d29b3eb5039343b462/`
(a site of 78 files, 40 MB):

```
meta core   81 blocks, 19192 bytes, manifest head verified
bee         78 paths, exactly hyperdrive's listing
blob core   817 blocks, 40727412 bytes; blocks 0-10 and 157-167 gone
runs        11-156 (1.5 MB) and 168-816 (39.0 MB)
reads       78 files, 40543514 bytes identical to hyperdrive
```

The two blob runs are partial replicas, which is why `first`/`base`
exist.  What this does not show is the blob core's own head signature:
22 of its blocks are not on the network, so its tree cannot be
rebuilt.  What it does show is that the signed metadata — every path
and every blob range — verifies, and that the bytes those ranges name
read back exactly.

## Testing

Unit tests (`t/`):

| Test | What it pins |
|---|---|
| blake2b | RFC vectors, keyed vector from libsodium, split updates |
| hcore | hypercore 11's manifest feed (tree hash, signer, proofs, fork) and a compat feed |
| bee | 300 keys, 18 deletions, 319 blocks: order, get, has |
| drive | 26 paths, 0..200 KB files, symlink, missing path, both feeds verified |
| fs | 9P: walk, stat, dir read, three-level walk, offset read, symlink, refusals |

Cross-check (`tools/interop.sh`): Node writes a feed, a bee and a drive
with `hypercore-crypto`, `hyperbee` and `hyperdrive`; this tree reads
and verifies them.  The other direction, a feed written here and
verified by `hypercore-crypto`, closes the loop on the signature.

Bugs found this way, all quiet in a self-check:

- the roots hashing order (descending lists hashed as-is, so the head
  signature was over a different tree hash);
- the repo's byte offsets counting only block bytes rather than the
  varint frame (so `get` read the wrong block after the first);
- BLAKE2b compressing a full 128-byte buffer immediately *and* a final
  empty block, which is wrong exactly when a message length is a
  multiple of 128 — the leaf hash of a 119-byte bee node whose
  `0x00 || len || data` prefix is 128 bytes came out wrong, and only
  the deeper fixtures showed it;
- `open` truncating a 68-byte multisig signature to 64 bytes (a
  fixed 80-byte head record), which turned every manifest feed into a
  bad compat one;
- file offsets and the core's byte base being mixed in a partial
  replica (frame offsets include a varint per block; the core's byte
  stream does not), so the first block read after a base was misaligned.

The first two were found by the small feed; the last two only by the
319-block bee and the 26-path drive.  That is the argument for testing
on "typical" data rather than one 20-byte block.

## Next

- Noise XX + secretstream + protomux + hypercore sync, so feeds move
  between peers instead of as files.
- Bee writing (node splits, insert/delete).
- The content manifest, so a drive opens from its key alone.
- `core.seek`-style byte-index for blob reads without summing blocks.
