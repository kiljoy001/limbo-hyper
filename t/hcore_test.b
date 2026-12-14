implement HcoreTest;

#
# hcore_test - the hypercore data layer against a feed Node's
# hypercore-crypto built: the same tree hash, the same signature, and
# every block verifiable, provable and tamper-evident.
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

HcoreTest: module
{
	init: fn(ctxt: ref Draw->Context, args: list of string);
};

stderr: ref Sys->FD;
reptest := "/tmp/hc-test";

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

	# what the dump says the feed is
	dump := "/tmp/feed1.txt";
	(keyhex, treehex, sighex, dischex, lenstr) := dumpfields(dump);
	if(keyhex == nil){
		t.log("no vector at " + dump + " (run tools/node/dump.js)");
		finish(t);
		return;
	}

	# open the dump as a feed and rebuild its tree
	(f, e) := hc->loadtext(reptest, dump);
	if(e != nil){
		t.fatal("load feed: " + e);
		return;
	}
	t.assertseq(hex(f.key), keyhex, "feed key");
	t.assertseq(string f.length, lenstr, "feed length");

	# discovery key is a keyed BLAKE2b of "hypercore"
	t.assertseq(hex(hc->discoverykey(f.key)), dischex, "discovery key");

	# the tree hash and the signature are the ones Node signed
	th := hc->treehash(f.roots);
	t.assertseq(hex(th), treehex, "tree hash");
	t.assertseq(hex(f.signature), sighex, "signature from the dump");
	if((e = f.headok()) != nil)
		t.error("head: " + e);
	# signing again from the secret gives the same bytes (Ed25519 is
	# deterministic)
	if((e = f.signhead()) != nil)
		t.error("sign: " + e);
	t.assertseq(hex(f.signature), sighex, "signature re-derived from the seed");

	# every leaf and parent, and the whole feed
	if((e = f.verify()) != nil)
		t.error("verify: " + e);

	# the blocks are the ones that were appended
	want := array[] of { "hello", "world", "hypercore", "in", "limbo", "!!!" };
	ok := 1;
	for(i := 0; i < len want; i++){
		(d, er) := f.get(big i);
		if(er != nil || string d != want[i])
			ok = 0;
	}
	t.assert(ok, "blocks read back");

	# an inclusion proof per block, verified against the signed head
	for(k := 0; k < len want; k++){
		(pr, er) := f.proof(big k);
		if(er != nil){
			t.error("proof " + string k + ": " + er);
			continue;
		}
		(d, er2) := f.get(big k);
		if(er2 != nil){
			t.error("get " + string k + ": " + er2);
			continue;
		}
		if((er2 = f.verifyblock(big k, d, pr)) != nil)
			t.error("verifyblock " + string k + ": " + er2);
	}

	# a proof does not carry a different block
	(pr0, e2) := f.proof(big 2);
	if(e2 == nil){
		bad := array of byte "hypercorX";
		if((e2 = f.verifyblock(big 2, bad, pr0)) == nil)
			t.error("a changed block passed its proof");
	}

	# truncation: three blocks, fork 1, and a head that still verifies
	if((e = f.truncate(big 3)) != nil)
		t.error("truncate: " + e);
	t.assert(f.length == big 3, "length after truncate");
	t.assert(f.fork == big 1, "fork after truncate");
	if((e = f.verify()) != nil)
		t.error("verify after truncate: " + e);

	# a reopened feed rebuilds the same tree from its data
	f.close();
	(g, e3) := hc->open(reptest);
	if(e3 != nil){
		t.fatal("reopen: " + e3);
		return;
	}
	if((e3 = g.verify()) != nil)
		t.error("verify after reopen: " + e3);
	t.assert(g.length == big 3, "reopened length");

	finish(t);
}

# dumpfields reads the vector's key, tree hash, signature, discovery
# key and length as text.
dumpfields(path: string): (string, string, string, string, string)
{
	fd := sys->open(path, Sys->OREAD);
	if(fd == nil)
		return (nil, nil, nil, nil, nil);
	buf := array[65536] of byte;
	n := sys->read(fd, buf, len buf);
	fd = nil;
	if(n <= 0)
		return (nil, nil, nil, nil, nil);
	text := string buf[0:n];
	return (lineval(text, "key "), lineval(text, "treehash "),
		lineval(text, "signature "), lineval(text, "discovery "),
		lineval(text, "length "));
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
