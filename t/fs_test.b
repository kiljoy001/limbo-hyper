implement FsTest;

#
# fs_test - a drive over Styx: walk, stat and read the tree on a pipe.
#

include "sys.m";
	sys: Sys;

include "draw.m";

include "testing.m";
	testing: Testing;
	T: import testing;

include "styx.m";
	styx: Styx;
	Tmsg: import styx;
	Rmsg: import styx;

include "hypercore.m";
	hc: Hypercore;
	Feed: import hc;

include "hyperbee.m";
	hbee: Hyperbee;
	Bee: import hbee;

include "hyperdrive.m";
	hdrive: Hyperdrive;
	Drive: import hdrive;

include "hyperfs.m";
	hfs: Hyperfs;

FsTest: module
{
	init: fn(ctxt: ref Draw->Context, args: list of string);
};

stderr: ref Sys->FD;
fd: ref Sys->FD;
tag := 1;

init(nil: ref Draw->Context, nil: list of string)
{
	sys = load Sys Sys->PATH;
	stderr = sys->fildes(2);
	testing = load Testing Testing->PATH;
	if(testing == nil)
		raise "fail:cannot load testing";
	testing->init();
	styx = load Styx Styx->PATH;
	if(styx == nil)
		raise "fail:cannot load styx";
	styx->init();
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
	hfs = load Hyperfs Hyperfs->PATH;
	if(hfs == nil)
		raise "fail:cannot load hyperfs";

	t := testing->newT("hyperfs");

	(meta, e) := hc->loadtext("/tmp/hfs-meta", "/tmp/hdrive-meta.txt");
	if(e != nil){
		t.log("no drive fixture (" + e + "); run tools/node/mkhdrive.js");
		finish(t);
		return;
	}
	(blobs, e2) := hc->loadtext("/tmp/hfs-blobs", "/tmp/hdrive-blobs.txt");
	if(e2 != nil){
		t.fatal("load blobs: " + e2);
		return;
	}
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
	if((e4 = hfs->init(d)) != nil){
		t.fatal("init 9P: " + e4);
		return;
	}

	p := array[2] of ref Sys->FD;
	if(sys->pipe(p) < 0){
		t.fatal("pipe");
		return;
	}
	spawn srv(p[0]);
	fd = p[1];

	r := treq(ref Tmsg.Version(0, 8192, "9P2000"));
	t.assert(r != nil, "version reply");
	r = treq(ref Tmsg.Attach(nt(), 0, Styx->NOFID, "none", ""));
	t.assert(r != nil, "attach reply");

	# a 4 KB file two directories down, read whole
	r = treq(ref Tmsg.Walk(nt(), 0, 1, array[] of { "dir0", "file04.bin" }));
	pick q := r {
	Walk =>	t.asserteq(len q.qids, 2, "walked to dir0/file04.bin");
	Error =>	t.error("walk file04: " + q.ename);
	}
	treq(ref Tmsg.Open(nt(), 1, Styx->OREAD));
	r = treq(ref Tmsg.Read(nt(), 1, big 0, 8192));
	pick q := r {
	Read =>	t.asserteq(len q.data, 4096, "file04 is 4096 bytes over 9P");
		ok := 1;
		for(i := 0; i < len q.data; i++)
			if(int q.data[i] != (4*37 + i*11 + 5) % 251)
				ok = 0;
		t.assert(ok, "file04 bytes");
	Error =>	t.error("read file04: " + q.ename);
	}
	treq(ref Tmsg.Clunk(nt(), 1));

	# stat carries the size
	treq(ref Tmsg.Walk(nt(), 0, 2, array[] of { "dir0", "file04.bin" }));
	r = treq(ref Tmsg.Stat(nt(), 2));
	pick q := r {
	Stat =>	t.assert(q.stat.length == big 4096, "stat length 4096");
	Error =>	t.error("stat file04: " + q.ename);
	}
	treq(ref Tmsg.Clunk(nt(), 2));

	# a directory lists its children
	r = treq(ref Tmsg.Walk(nt(), 0, 3, array[] of { "dir0" }));
	pick q := r {
	Walk =>	t.assert((q.qids[0].qtype & Styx->QTDIR) != 0, "dir is a directory");
	Error =>	t.error("walk dir: " + q.ename);
	}
	treq(ref Tmsg.Open(nt(), 3, Styx->OREAD));
	r = treq(ref Tmsg.Read(nt(), 3, big 0, 8192));
	pick q := r {
	Read =>	t.assert(strstr(string q.data, "file04.bin") >= 0 && strstr(string q.data, "file08.bin") >= 0,
			"dir0 lists its files");
	Error =>	t.error("read dir: " + q.ename);
	}
	treq(ref Tmsg.Clunk(nt(), 3));

	# walking through three levels to a nested file
	r = treq(ref Tmsg.Walk(nt(), 0, 4, array[] of { "dir1", "nested", "deeper", "file05.bin" }));
	pick q := r {
	Walk =>	t.asserteq(len q.qids, 4, "walked to the nested file");
	Error =>	t.error("walk nested file: " + q.ename);
	}
	treq(ref Tmsg.Open(nt(), 4, Styx->OREAD));
	r = treq(ref Tmsg.Read(nt(), 4, big 0, 16));
	pick q := r {
	Read =>	ok := 1;
		for(i := 0; i < len q.data; i++)
			if(int q.data[i] != (5*37 + i*11 + 5) % 251)
				ok = 0;
		t.assert(ok && len q.data == 16, "nested file bytes");
	Error =>	t.error("read nested file: " + q.ename);
	}
	treq(ref Tmsg.Clunk(nt(), 4));

	# a 200 KB file, read from an offset near a blob boundary
	r = treq(ref Tmsg.Walk(nt(), 0, 5, array[] of { "dir0", "file08.bin" }));
	pick q := r {
	Error =>	t.error("walk big.bin: " + q.ename);
	}
	treq(ref Tmsg.Open(nt(), 5, Styx->OREAD));
	r = treq(ref Tmsg.Read(nt(), 5, big 65530, 16));
	pick q := r {
	Read =>
		ok := 1;
		for(i := 0; i < len q.data; i++)
			if(int q.data[i] != (8*37 + (65530+i)*11 + 5) % 251)
				ok = 0;
		t.assert(ok, "file08 bytes at the offset");
		t.asserteq(len q.data, 16, "read 16 bytes at an offset");
	Error =>	t.error("read file08: " + q.ename);
	}
	treq(ref Tmsg.Clunk(nt(), 5));

	# nothing at a path that is not there
	r = treq(ref Tmsg.Walk(nt(), 0, 6, array[] of { "nope" }));
	pick q := r {
	Error =>	t.assert(1, "missing path refused");
	Walk =>	t.error("walked to a path that is not there");
	}

	# writes are refused
	r = treq(ref Tmsg.Open(nt(), 0, Styx->OWRITE));
	pick q := r {
	Error =>	t.assert(1, "write refused");
	Open =>	t.error("opened a directory for writing");
	}

	fd = nil;
	p[0] = nil;
	p[1] = nil;

	finish(t);
}

srv(p: ref Sys->FD)
{
	hfs->serve(p);
}

nt(): int
{
	tag++;
	return tag;
}

treq(m: ref Tmsg): ref Rmsg
{
	b := m.pack();
	if(b == nil || sys->write(fd, b, len b) != len b)
		return nil;
	return Rmsg.read(fd, 8192);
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
	raise "fail:hyperfs tests failed";
}
