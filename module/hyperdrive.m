#
# hyperdrive - a drive: a Hyperbee of paths and a Hypercore of blobs
#
# A drive's metadata is a bee whose keys are "files\0/path" and whose
# values are JSON entries: a blob is a range of the blob core, given
# as block and byte offsets.  The blob core is named in the bee's
# header (metadata.contentFeed), and its blocks are plain data.
#
Hyperdrive: module
{
	PATH: con "/dis/lib/hyperdrive.dis";

	File: adt {
		path:	string;
		size:	big;
		executable: int;
		link:	string;		# a symlink's target, or nil
	};

	Drive: adt {
		bee:	ref Hyperbee->Bee;
		blobs:	ref Hypercore->Feed;

		# list returns the files whose path starts with prefix.
		files:	fn(d: self ref Drive, prefix: string): (list of ref File, string);
		read:	fn(d: self ref Drive, path: string): (array of byte, string);
	};

	init: fn(): string;
	open: fn(bee: ref Hyperbee->Bee, blobs: ref Hypercore->Feed): (ref Drive, string);
};
