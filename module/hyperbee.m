#
# hyperbee - the B-tree a Hypercore feed carries
#
# Block 0 is a header ("hyperbee", with optional metadata such as a
# drive's content feed).  Every other block is a node: a key, a value
# (absent for a deleted key), and one or more tree nodes, each a list
# of pointers to the blocks that hold the keys and to child subtrees.
#
# This reads bees: get, ordered traversal and prefix scans.
Hyperbee: module
{
	PATH: con "/dis/lib/hyperbee.dis";

	Entry: adt {
		key:	array of byte;
		value:	array of byte;
	};

	Bee: adt {
		feed:		ref Hypercore->Feed;
		content:	array of byte;	# contentFeed from the header, if any

		get:		fn(b: self ref Bee, key: array of byte): (array of byte, string);
		all:		fn(b: self ref Bee): (list of ref Entry, string);
		has:		fn(b: self ref Bee, key: array of byte): int;
	};

	init: fn(): string;
	open: fn(feed: ref Hypercore->Feed): (ref Bee, string);
};
