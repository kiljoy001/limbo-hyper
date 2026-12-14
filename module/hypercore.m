#
# hypercore - the Hypercore protocol's data layer
#
# A feed is an append-only log of blocks.  Blocks are hashed into a
# flat Merkle tree; the tree hash, the length and the fork are signed
# with Ed25519, and that signature is the feed's head.  Everything
# here follows hypercore-crypto exactly: BLAKE2b-256 leaves and
# parents with a type byte and a little-endian size, a tree hash over
# the roots, and the namespace'd signable.
#
Hypercore: module
{
	PATH: con "/dis/lib/hypercore.dis";

	MaxBlock:	con 15*1024*1024;

	init: fn(): string;

	# A node of the flat tree.  Block i is leaf 2*i.
	Node: adt {
		index:	big;
		hash:	array of byte;
		size:	big;
	};

	KeyPair: adt {
		public:	array of byte;	# 32 bytes
		secret:	array of byte;	# 64: seed || public, as sodium keeps it
	};

	# --- hypercore-crypto ------------------------------------------

	# genkeypair makes a fresh Ed25519 key; the seed is the first
	# half of secret, for signing.
	genkeypair: fn(): (ref KeyPair, string);

	# keypairfromseed takes a seed and the public key that belongs
	# to it (Inferno has no raw Ed25519 public-key derivation).
	keypairfromseed: fn(seed, public: array of byte): (ref KeyPair, string);

	# discoverykey is BLAKE2b-256 of "hypercore" keyed with the feed key.
	discoverykey: fn(key: array of byte): array of byte;

	namespace: fn(name: string, count: int): array of array of byte;

	datahash: fn(d: array of byte): array of byte;
	parenthash: fn(a: ref Node, b: ref Node): array of byte;
	treehash: fn(roots: list of ref Node): array of byte;

	# treesignable is the 80 bytes a compat feed signs:
	# TREE || treeHash || length || fork.
	treesignable: fn(th: array of byte, length, fork: big): array of byte;

	# A v1 manifest's hash is the feed key; its signers sign heads.
	Manifest: adt {
		version:	int;
		allowpatch:	int;
		quorum:		int;
		signers:	list of ref Signer;
	};
	Signer: adt {
		namespace:	array of byte;
		publickey:	array of byte;
	};
	manifestparse: fn(raw: array of byte): (ref Manifest, string);
	manifesthash: fn(raw: array of byte): array of byte;

	# multisig envelope: the ed25519 signature of one signer in it
	unwrap: fn(sig: array of byte): (int, array of byte, string);

	sign: fn(seed: array of byte, msg: array of byte): (array of byte, string);
	verify: fn(pk: array of byte, msg: array of byte, sig: array of byte): int;

	# flat tree geometry, block i is leaf 2*i
	depth: fn(index: big): int;
	offsetof: fn(index: big, d: int): big;
	indexof: fn(d: int, o: big): big;
	sibling: fn(index: big): big;
	parent: fn(index: big): big;
	span: fn(index: big): big;
	fullroots: fn(length: big): array of big;

	# --- the feed --------------------------------------------------

	Feed: adt {
		dir:		string;
		key:		array of byte;
		secret:		array of byte;
		manifest:	array of byte;	# raw v1 manifest, when the feed is signed by one
		# a partial replica stores blocks first..length-1, whose
		# bytes begin at base in the feed's byte stream
		first:		big;
		base:		big;
		length:		big;
		fork:		big;
		byteLength:	big;
		signature:	array of byte;
		roots:		list of ref Node;
		nodes:		array of ref Node;	# by flat index
		offsets:	array of big;		# block starts in data

		append:		fn(f: self ref Feed, d: array of byte): (big, string);
		get:		fn(f: self ref Feed, i: big): (array of byte, string);
		signhead:	fn(f: self ref Feed): string;
		headok:		fn(f: self ref Feed): string;
		verify:		fn(f: self ref Feed): string;
		proof:		fn(f: self ref Feed, i: big): (list of ref Node, string);
		verifyblock:	fn(f: self ref Feed, i: big, d: array of byte,
					proof: list of ref Node): string;
		truncate:	fn(f: self ref Feed, n: big): string;
		close:		fn(f: self ref Feed);
	};

	# create makes a new feed with kp; open reads one, with the tree
	# rebuilt from its blocks.
	create: fn(dir: string, kp: ref KeyPair): (ref Feed, string);
	open: fn(dir: string): (ref Feed, string);

	# loadtext reads the interop dump: key, secret, signature, and
	# one block per line, all hex, length and fork as decimal.
	loadtext: fn(dir: string, path: string): (ref Feed, string);
	savetext: fn(f: ref Feed, path: string): string;
};
