#
# blake2b - BLAKE2b (RFC 7693), with keyed hashing
#
# Hypercore builds everything on BLAKE2b-256: block hashes, the flat
# Merkle tree, tree hashes and the feed's discovery key (a keyed hash
# with the feed's public key).
#
Blake2b: module
{
	PATH: con "/dis/lib/blake2b.dis";

	BlockSize:	con 128;
	MaxOut:		con 64;

	State: adt {
		h:	array of big;
		t:	big;
		buf:	array of byte;
		buflen:	int;
		outlen:	int;

		update: fn(s: self ref State, d: array of byte): int;
		final: fn(s: self ref State): array of byte;
	};

	# init returns a state for an outlen-byte digest (1..64).
	init: fn(outlen: int): ref State;

	# initkey seeds a keyed hash, as libsodium's generichash does.
	initkey: fn(outlen: int, key: array of byte): ref State;

	sum: fn(d: array of byte, outlen: int): array of byte;
	sumkey: fn(key: array of byte, d: array of byte, outlen: int): array of byte;
};
