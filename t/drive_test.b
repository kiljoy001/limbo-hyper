implement DriveTest;

#
# drive_test - read a Hyperdrive Node's hyperdrive wrote: the bee names
# the blob core, the paths and sizes, and the bytes come from the blob
# core in blob-sized ranges.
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
metadir := "/tmp/hdrive-meta";
blobdir := "/tmp/hdrive-blobs";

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

	(meta, e) := hc->loadtext(metadir, "/tmp/hdrive-meta.txt");
	if(e != nil){
		t.log("no drive fixture (" + e + "); run tools/node/mkhdrive.js");
		finish(t);
		return;
	}
	(blobs, e2) := hc->loadtext(blobdir, "/tmp/hdrive-blobs.txt");
	if(e2 != nil){
		t.fatal("load blobs: " + e2);
		return;
	}
	(b, e3) := hbee->open(meta);
	if(e3 != nil){
		t.fatal("open bee: " + e3);
		return;
	}
	# a compat bee names its blob core in the header; a new drive
	# derives the blob key from a manifest instead, and the core is
	# given to the reader directly here.
	if(b.content != nil){
		t.asserteq(len b.content, 32, "content feed key is 32 bytes");
		same := 1;
		for(i := 0; i < 32; i++)
			if(b.content[i] != blobs.key[i])
				same = 0;
		t.assert(same, "content feed is the blob core");
	}else
		t.log("content key is derived from a manifest; blob core given");

	(d, e4) := hdrive->open(b, blobs);
	if(e4 != nil){
		t.fatal("open drive: " + e4);
		return;
	}

	(files, e5) := d.files("/");
	if(e5 != nil){
		t.error("files: " + e5);
	}else{
		want := array[] of { "/big.bin", "/dir/a.txt", "/dir/b.txt", "/empty", "/hello.txt" };
		n := 0;
		for(l := files; l != nil; l = tl l)
			n++;
		t.asserteq(n, len want, "five files listed");
		i := 0;
		for(l = files; l != nil && i < len want; l = tl l){
			t.assertseq((hd l).path, want[i], "file " + string i);
			i++;
		}
	}

	# the small file
	(h, e6) := d.read("/hello.txt");
	t.assert(e6 == nil, "read hello: " + e6);
	if(e6 == nil)
		t.assertseq(string h, "hello from a hyperdrive\n", "hello contents");
	# a file in a directory
	(a, e7) := d.read("/dir/a.txt");
	t.assert(e7 == nil, "read a.txt: " + e7);
	if(e7 == nil)
		t.assertseq(string a, "a\n", "a.txt contents");
	# the empty file
	(z, e8) := d.read("/empty");
	t.assert(e8 == nil, "read empty: " + e8);
	if(e8 == nil)
		t.asserteq(len z, 0, "empty file is empty");
	# a file that crosses a blob block boundary
	(bigdata, e9) := d.read("/big.bin");
	t.assert(e9 == nil, "read big.bin: " + e9);
	if(e9 == nil){
		t.asserteq(len bigdata, 100*1024, "big.bin size");
		ok := 1;
		for(i := 0; i < len bigdata; i++)
			if(int bigdata[i] != (i*7+3) % 251)
				ok = 0;
		t.assert(ok, "big.bin bytes");
	}
	# reading a path that is not there is an error
	(_, e10) := d.read("/nope");
	t.assertnotnil(e10, "missing file is an error");

	finish(t);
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
