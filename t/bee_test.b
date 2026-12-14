implement BeeTest;

#
# bee_test - read a Hyperbee that Node's hyperbee wrote: every entry, in
# order, and the lookups a drive does.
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

BeeTest: module
{
	init: fn(ctxt: ref Draw->Context, args: list of string);
};

stderr: ref Sys->FD;
reptest := "/tmp/hbee-test";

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

	t := testing->newT("hyperbee");

	dump := "/tmp/hbee.txt";
	(expected, e0) := expectlines(dump);
	if(expected == nil){
		t.log("no dump at " + dump + " (run tools/node/mkhbee.js)");
		finish(t);
		return;
	}

	(f, e) := hc->loadtext(reptest, dump);
	if(e != nil){
		t.fatal("load feed: " + e);
		return;
	}
	# the deep bee is a manifest feed; the whole feed must verify
	if((e = f.verify()) != nil)
		t.error("verify bee feed: " + e);
	(b, e2) := hbee->open(f);
	if(e2 != nil){
		t.fatal("open bee: " + e2);
		return;
	}

	(ents, e3) := b.all();
	if(e3 != nil){
		t.fatal("walk: " + e3);
		return;
	}
	n := 0;
	for(l := ents; l != nil; l = tl l){
		got := string (hd l).key + " " + string (hd l).value;
		if(expected == nil){
			t.error("more entries than expected");
			break;
		}
		if(got != (hd expected))
			t.error("entry " + string n + ": got " + got + ", want " + (hd expected));
		expected = tl expected;
		n++;
	}
	if(expected != nil)
		t.error("fewer entries than expected");

	# lookups
	(v, e4) := b.get(array of byte "k010");
	if(e4 != nil)
		t.error("get k010: " + e4);
	else
		t.assertseq(string v, "value for k010", "get k010");
	t.assert(b.has(array of byte "k001"), "has k001");
	t.assert(!b.has(array of byte "k000"), "k000 was deleted");
	t.assert(!b.has(array of byte "k017"), "k017 was deleted");
	(_, e5) := b.get(array of byte "zzz");
	t.assertnotnil(e5, "missing key is an error");

	finish(t);
}

# expectlines collects the "expect <key> <value>" lines of the dump.
expectlines(path: string): (list of string, string)
{
	fd := sys->open(path, Sys->OREAD);
	if(fd == nil)
		return (nil, "no dump");
	buf := array[1024*1024] of byte;
	n := sys->read(fd, buf, len buf);
	fd = nil;
	if(n <= 0)
		return (nil, "empty dump");
	txt := string buf[0:n];
	rev: list of string;
	start := 0;
	for(i := 0; i <= len txt; i++){
		if(i < len txt && txt[i] != '\n')
			continue;
		l := txt[start:i];
		start = i + 1;
		if(len l > 7 && l[0:7] == "expect ")
			rev = l[7:] :: rev;
	}
	out: list of string;
	for(; rev != nil; rev = tl rev)
		out = hd rev :: out;
	return (out, nil);
}

finish(t: ref Testing->T)
{
	if(testing->done(t)){
		testing->summary(1, 0, 0);
		return;
	}
	testing->summary(1, 1, 0);
	raise "fail:hyperbee tests failed";
}
