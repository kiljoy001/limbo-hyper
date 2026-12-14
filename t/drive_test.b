implement DriveTest;

#
# drive_test - read a Hyperdrive Node's hyperdrive wrote: two manifest
# feeds, 26 paths, files of 0 bytes to 200 KB, a symlink, and a check
# that every byte comes back as hyperdrive itself gave it.
#

include "sys.m";
	sys: Sys;

include "draw.m";

include "testing.m";
	testing: Testing;
	T: import testing;

include "hypercore.m";
	hc: Hypercore;
	Feed: import hc;

include "hyperbee.m";
	hbee: Hyperbee;
	Bee: import hbee;
	Entry: import hbee;

include "hyperdrive.m";
	hdrive: Hyperdrive;
	Drive: import hdrive;
	File: import hdrive;

DriveTest: module
{
	init: fn(ctxt: ref Draw->Context, args: list of string);
};

stderr: ref Sys->FD;

init(nil: ref Draw->Context, nil: list of string)
{
	sys = load Sys Sys->PATH;
	stderr = sys->fildes(2);
	testing = load Testing Testing->PATH;
	if(testing == nil)
		raise "fail:cannot load testing";
	testing->init();
	hc = load Hypercore Hypercore->PATH;
	if(hc == nil)
		raise "fail:cannot load hypercore";
	if((ie := hc->init()) != nil)
		raise "fail:" + ie;
	hbee = load Hyperbee Hyperbee->PATH;
	if(hbee == nil)
		raise "fail:cannot load hyperbee";
	if((be := hbee->init()) != nil)
		raise "fail:" + be;
	hdrive = load Hyperdrive Hyperdrive->PATH;
	if(hdrive == nil)
		raise "fail:cannot load hyperdrive";
	if((dr := hdrive->init()) != nil)
		raise "fail:" + dr;

	t := testing->newT("hyperdrive");

	(meta, e) := hc->loadtext("/tmp/hdrive-meta", "/tmp/hdrive-meta.txt");
	if(e != nil){
		t.log("no drive fixture (" + e + "); run tools/node/mkhdrive.js");
		finish(t);
		return;
	}
	(blobs, e2) := hc->loadtext("/tmp/hdrive-blobs", "/tmp/hdrive-blobs.txt");
	if(e2 != nil){
		t.fatal("load blobs: " + e2);
		return;
	}
	# both cores are manifest feeds and must verify end to end
	if((e = meta.verify()) != nil)
		t.error("verify metadata feed: " + e);
	if((e = blobs.verify()) != nil)
		t.error("verify blob feed: " + e);

	(b, e3) := hbee->open(meta);
	if(e3 != nil){
		t.fatal("open bee: " + e3);
		return;
	}
	(d, e4) := hdrive->open(b, blobs);
	if(e4 != nil){
		t.fatal("open drive: " + e4);
		return;
	}

	(want, e5) := expectlines("/tmp/hdrive-expect.txt");
	if(e5 != nil){
		t.error("expectations: " + e5);
		finish(t);
		return;
	}
	(files, e6) := d.files("/");
	if(e6 != nil){
		t.error("files: " + e6);
		finish(t);
		return;
	}
	n := 0;
	mismatch := 0;
	for(l := files; l != nil; l = tl l){
		if(want == nil){
			mismatch++;
			break;
		}
		if((hd l).path != (hd want))
			mismatch++;
		want = tl want;
		n++;
	}
	if(want != nil)
		mismatch++;
	t.asserteq(n, countfiles(files), "files counted");
	t.assert(mismatch == 0, "listing matches hyperdrive (" + string n + " entries)");
	t.asserteq(n, 26, "26 paths");

	# a 4 KB file, a 200 KB file that spans blobs, and an empty one
	checkfile(t, d, "/dir0/file04.bin", 4096, 4);
	checkfile(t, d, "/dir0/file08.bin", 204800, 8);
	checkfile(t, d, "/dir1/nested/deeper/file05.bin", 65535, 5);
	(z, ez) := d.read("/empty-dir/.keep");
	t.assert(ez == nil, "read .keep: " + ez);
	if(ez == nil)
		t.asserteq(len z, 0, "empty file is empty");

	# a symlink is listed, and is not a blob to read
	(link, el) := d.read("/link-to-hello");
	t.assert(el != nil && link == nil, "a symlink is not read as a blob");
	if(el != nil)
		t.assert(strstr(el, "symlink") >= 0, "the error names the symlink");

	# a path that is not there is an error
	(_, e7) := d.read("/nope");
	t.assertnotnil(e7, "missing file is an error");

	finish(t);
}

# checkfile reads a file and checks its length and its bytes, which
# mkhdrive.js fills with (index*37 + k*11 + 5) % 251.
checkfile(t: ref Testing->T, d: ref Drive, path: string, size, index: int)
{
	(data, e) := d.read(path);
	if(e != nil){
		t.error("read " + path + ": " + e);
		return;
	}
	t.asserteq(len data, size, path + " size");
	ok := 1;
	for(k := 0; k < len data; k++)
		if(int data[k] != (index*37 + k*11 + 5) % 251)
			ok = 0;
	t.assert(ok, path + " bytes");
}

countfiles(l: list of ref File): int
{
	n := 0;
	for(; l != nil; l = tl l)
		n++;
	return n;
}

expectlines(path: string): (list of string, string)
{
	fd := sys->open(path, Sys->OREAD);
	if(fd == nil)
		return (nil, "no expectations");
	buf := array[8*1024*1024] of byte;
	n := sys->read(fd, buf, len buf);
	fd = nil;
	if(n <= 0)
		return (nil, "empty expectations");
	txt := string buf[0:n];
	out := array[256] of string;
	k := 0;
	start := 0;
	for(i := 0; i <= len txt; i++){
		if(i < len txt && txt[i] != '\n')
			continue;
		if(i > start && k < len out)
			out[k++] = txt[start:i];
		start = i + 1;
	}
	l: list of string;
	for(i = k-1; i >= 0; i--)
		l = out[i] :: l;
	return (l, nil);
}

strstr(s, sub: string): int
{
	for(i := 0; i + len sub <= len s; i++)
		if(s[i:i+len sub] == sub)
			return i;
	return -1;
}

finish(t: ref Testing->T)
{
	if(testing->done(t)){
		testing->summary(1, 0, 0);
		return;
	}
	testing->summary(1, 1, 0);
	raise "fail:hyperdrive tests failed";
}
