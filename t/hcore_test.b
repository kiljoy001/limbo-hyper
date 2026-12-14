implement HcoreTest;

#
# hcore_test - the hypercore data layer against feeds Node's hypercore
# built: a v1 manifest feed (the typical one) and an older compat feed.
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
	Node: import hc;
	Manifest: import hc;
	Signer: import hc;

HcoreTest: module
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

	t := testing->newT("hypercore");
	testreal(t);
	testcompat(t);
	finish(t);
}

# testreal is a feed hypercore 11 itself wrote: a v1 manifest, a
# multisig-wrapped head signature, and a fork from a truncation.
testreal(t: ref Testing->T)
{
	path := "/tmp/real.txt";
	(keyhex, treehex, sighex, dischex, lenstr, forkstr, manihex) := dumpfields(path);
	if(keyhex == nil){
		t.log("no real feed fixture; run tools/node/mkreal.js");
		return;
	}
	(f, e) := hc->loadtext("/tmp/hc-real-test", path);
	if(e != nil){
		t.error("load real feed: " + e);
		return;
	}
	t.assertseq(hex(f.key), keyhex, "manifest feed key");
	t.assertseq(hex(hc->discoverykey(f.key)), dischex, "manifest feed discovery key");
	t.assertseq(string f.length, lenstr, "manifest feed length");
	t.assertseq(string f.fork, forkstr, "manifest feed fork");
	t.assertseq(hex(f.manifest), manihex, "manifest bytes");
	t.asserteq(len f.signature, 68, "signature is a multisig envelope");
	t.assertseq(hex(hc->treehash(f.roots)), treehex, "tree hash");
	if((e = f.headok()) != nil)
		t.error("manifest head: " + e);
	if((e = f.verify()) != nil)
		t.error("verify manifest feed: " + e);

	# the signature is by the manifest's signer, not by the feed key
	(m, me) := hc->manifestparse(f.manifest);
	t.assert(me == nil, "manifest parses: " + me);
	if(m != nil){
		t.asserteq(m.version, 1, "manifest version");
		t.asserteq(m.quorum, 1, "quorum");
		t.asserteq(countsigners(m.signers), 1, "one signer");
		if(m.signers != nil)
			t.assert(!eqs((hd m.signers).publickey, f.key), "signer differs from the feed key");
	}

	# every block reads back and an inclusion proof verifies
	ok := 1;
	for(i := big 0; i < f.length; i++){
		(d, er) := f.get(i);
		if(er != nil || d == nil){
			ok = 0;
			continue;
		}
		(pr, ep) := f.proof(i);
		if(ep != nil){
			ok = 0;
			continue;
		}
		if(f.verifyblock(i, d, pr) != nil)
			ok = 0;
	}
	t.assert(ok, "every block and proof verifies");
}

# testcompat is the older form: key is the signer, a bare 64-byte
# signature over TREE || treehash || length || fork.
testcompat(t: ref Testing->T)
{
	path := "/tmp/feed1.txt";
	(keyhex, treehex, sighex, nil, lenstr, nil, nil) := dumpfields(path);
	if(keyhex == nil){
		t.log("no compat fixture; run tools/node/dump.js");
		return;
	}
	(f, e) := hc->loadtext("/tmp/hc-compat-test", path);
	if(e != nil){
		t.error("load compat feed: " + e);
		return;
	}
	t.assertseq(hex(f.key), keyhex, "compat key");
	t.assertseq(string f.length, lenstr, "compat length");
	t.asserteq(len f.signature, 64, "compat signature is bare");
	t.assertseq(hex(hc->treehash(f.roots)), treehex, "compat tree hash");
	if((e = f.headok()) != nil)
		t.error("compat head: " + e);
	if((e = f.verify()) != nil)
		t.error("verify compat feed: " + e);
}

countsigners(l: list of ref Signer): int
{
	n := 0;
	for(; l != nil; l = tl l)
		n++;
	return n;
}

eqs(a, b: array of byte): int
{
	if(a == nil || b == nil)
		return a == b;
	if(len a != len b)
		return 0;
	for(i := 0; i < len a; i++)
		if(a[i] != b[i])
			return 0;
	return 1;
}

# dumpfields reads the fixture's fields as text.
dumpfields(path: string): (string, string, string, string, string, string, string)
{
	fd := sys->open(path, Sys->OREAD);
	if(fd == nil)
		return (nil, nil, nil, nil, nil, nil, nil);
	buf := array[8*1024*1024] of byte;
	n := sys->read(fd, buf, len buf);
	fd = nil;
	if(n <= 0)
		return (nil, nil, nil, nil, nil, nil, nil);
	text := string buf[0:n];
	return (lineval(text, "key "), lineval(text, "treehash "),
		lineval(text, "signature "), lineval(text, "discovery "),
		lineval(text, "length "), lineval(text, "fork "),
		lineval(text, "manifest "));
}

lineval(text, name: string): string
{
	i := 0;
	while(i + len name <= len text){
		if(text[i:i+len name] == name){
			j := i + len name;
			k := j;
			while(k < len text && text[k] != '\n')
				k++;
			return text[j:k];
		}
		i++;
	}
	return nil;
}

hex(b: array of byte): string
{
	d := "0123456789abcdef";
	o := array[len b * 2] of byte;
	for(i := 0; i < len b; i++){
		o[2*i] = byte d[int b[i] >> 4];
		o[2*i+1] = byte d[int b[i] & 16rF];
	}
	return string o;
}

finish(t: ref Testing->T)
{
	if(testing->done(t)){
		testing->summary(1, 0, 0);
		return;
	}
	testing->summary(1, 1, 0);
	raise "fail:hypercore tests failed";
}
