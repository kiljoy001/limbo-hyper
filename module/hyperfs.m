#
# hyperfs - a Hyperdrive as a Styx (9P) file tree, read-only
#
#   /                 a directory per drive directory
#   /<dir>/...        the drive's directories
#   /<file>           a file, read through its blob range
#
# Paths come from the drive's bee; every byte read comes from the blob
# core, so the 9P view is the drive's, not a copy of it.
#
Hyperfs: module
{
	PATH: con "/dis/lib/hyperfs.dis";

	init: fn(d: ref Hyperdrive->Drive): string;
	serve: fn(fd: ref Sys->FD): string;
};
