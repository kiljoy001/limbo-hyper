implement Hyper;

#
# hyper - Hypercore feeds from the command line
#

include "sys.m";
	sys: Sys;

include "draw.m";

include "arg.m";
	arg: Arg;

include "string.m";
	str: String;

include "hypercore.m";
	hc: Hypercore;
	Feed: import hc;
	Node: import hc;

include "hyperbee.m";
	hbee: Hyperbee;
	Bee: import hbee;
	Entry: import hbee;

include "hyperdrive.m";
	hdrive: Hyperdrive;
	Drive: import hdrive;
	File: import hdrive;

include "hyperfs.m";
	hfs: Hyperfs;

include "post9p.m";
	post9p: Post9p;

Hyper: module
{
	init: fn(ctxt: ref Draw->Context, args: list of string);
};

stderr: ref Sys->FD;
stdout: ref Sys->FD;
progname := "hyper";

init(nil: ref Draw->Context, args: list of string)
{
	sys = load Sys Sys->PATH;
	stderr = sys->fildes(2);
	stdout = sys->fildes(1);
	arg = load Arg Arg->PATH;
	if(arg == nil)
		fail("cannot load Arg");
	str = load String String->PATH;
	if(str == nil)
		fail("cannot load String");
	hc = load Hypercore Hypercore->PATH;
	if(hc == nil)
		fail("cannot load Hypercore");
	if((e := hc->init()) != nil)
		fail(e);
	hbee = load Hyperbee Hyperbee->PATH;
	if(hbee == nil)
		fail("cannot load Hyperbee");
	if((e = hbee->init()) != nil)
		fail(e);
	hdrive = load Hyperdrive Hyperdrive->PATH;
	if(hdrive == nil)
		fail("cannot load Hyperdrive");
	if((e = hdrive->init()) != nil)
		fail(e);

	arg->init(args);
	arg->setusage("hyper command [args]");
	argv := arg->argv();
	if(argv == nil)
		usage();
	cmd := hd argv;
	rest := tl argv;

	case cmd {
	"create" =>	docreate(rest);
	"append" =>	doappend(rest);
	"get" =>	doget(rest);
	"verify" =>	doverify(rest);
	"tree" =>	dotree(rest);
	"key" =>		dotree(rest);
	"dump" =>	dodump(rest);
	"load" =>	doload(rest);
	"truncate" =>	dotruncate(rest);
	"bee" =>		dobee(rest);
	"drive" =>	dodrive(rest);
	"serve" =>	doserve(rest);
	* =>		usage();
	}
}

usage()
{
	sys->fprint(stderr, "usage: hyper command [args]\n");
	sys->fprint(stderr, "commands:\n");
	sys->fprint(stderr, "  create <dir>                  a new feed\n");
	sys->fprint(stderr, "  append <dir> <text> | -f file add a block\n");
	sys->fprint(stderr, "  get <dir> <index> [file]     one block\n");
	sys->fprint(stderr, "  verify <dir>                 every hash and the head\n");
	sys->fprint(stderr, "  tree <dir>                   length, fork, roots, tree hash\n");
	sys->fprint(stderr, "  key <dir>                    key and discovery key\n");
	sys->fprint(stderr, "  dump <dir> <file>            write the interop text\n");
	sys->fprint(stderr, "  load <file> <dir>            read the interop text\n");
	sys->fprint(stderr, "  truncate <dir> <length>\n");
	sys->fprint(stderr, "  bee <dir> ls | get <key>     the bee in a feed\n");
	sys->fprint(stderr, "  drive <metadir> <blobdir> ls [prefix] | cat <path>\n");
	sys->fprint(stderr, "  serve -m <metadir> -b <blobdir> [-s spec] [-n name]\n");
	fail(nil);
}

fail(msg: string)
{
	if(msg != nil)
		sys->fprint(stderr, "%s: %s\n", progname, msg);
	if(msg == nil)
		raise "fail:usage";
	raise "fail:" + msg;
}

openfeed(dir: string): ref Feed
{
	(f, e) := hc->open(dir);
	if(e != nil)
		fail(e);
	return f;
}

docreate(args: list of string)
{
	if(args == nil)
		usage();
	dir := hd args;
	(kp, e) := hc->genkeypair();
	if(e != nil)
		fail(e);
	(f, e2) := hc->create(dir, kp);
	if(e2 != nil)
		fail(e2);
	f = nil;
	sys->print("%s\n", hexstr(kp.public));
}

doappend(args: list of string)
{
	if(args == nil)
		usage();
	dir := hd args;
	args = tl args;
	if(args == nil)
		usage();
	f := openfeed(dir);
	what := hd args;
	d: array of byte;
	if(len what >= 2 && what[0] == '-' && what[1] == 'f'){
		if(tl args == nil)
			usage();
		(dd, de) := readfile(hd tl args);
		if(de != nil)
			fail(de);
		d = dd;
	}else
		d = array of byte what;
	if(d == nil)
		d = array[0] of byte;
	(idx, e) := f.append(d);
	if(e != nil)
		fail(e);
	sys->print("%bd\n", idx);
}

doget(args: list of string)
{
	if(args == nil)
		usage();
	f := openfeed(hd args);
	if(tl args == nil)
		usage();
	(idx, ok) := str->tobig(hd tl args, 10);
	if(ok == nil)
		fail("bad block index");
	(d, e) := f.get(idx);
	if(e != nil)
		fail(e);
	if(tl tl args != nil){
		if((e = writefile(hd tl tl args, d)) != nil)
			fail(e);
	}else
		writeall(stdout, d);
}

doverify(args: list of string)
{
	if(args == nil)
		usage();
	f := openfeed(hd args);
	if((e := f.verify()) != nil)
		fail(e);
	sys->print("ok %bd blocks %bd bytes\n", f.length, f.byteLength);
}

dotree(args: list of string)
{
	if(args == nil)
		usage();
	f := openfeed(hd args);
	sys->print("key %s\n", hexstr(f.key));
	sys->print("discovery %s\n", hexstr(hc->discoverykey(f.key)));
	sys->print("length %bd\n", f.length);
	sys->print("fork %bd\n", f.fork);
	sys->print("bytes %bd\n", f.byteLength);
	th := hc->treehash(f.roots);
	sys->print("treehash %s\n", hexstr(th));
	if(f.signature != nil)
		sys->print("signature %s\n", hexstr(f.signature));
	for(l := f.roots; l != nil; l = tl l)
		sys->print("root %bd %s %bd\n", (hd l).index, hexstr((hd l).hash), (hd l).size);
}

dodump(args: list of string)
{
	if(args == nil || tl args == nil)
		usage();
	f := openfeed(hd args);
	if((e := hc->savetext(f, hd tl args)) != nil)
		fail(e);
}

doload(args: list of string)
{
	if(args == nil || tl args == nil)
		usage();
	(f, e) := hc->loadtext(hd tl args, hd args);
	if(e != nil)
		fail(e);
	if(f.secret != nil && (e = f.verify()) != nil)
		fail("loaded but does not verify: " + e);
	sys->print("%s\n", hexstr(f.key));
}

dotruncate(args: list of string)
{
	if(args == nil || tl args == nil)
		usage();
	f := openfeed(hd args);
	(n, ok) := str->tobig(hd tl args, 10);
	if(ok == nil)
		fail("bad length");
	if((e := f.truncate(n)) != nil)
		fail(e);
	sys->print("%bd %bd\n", f.length, f.fork);
}

# --- bee and drive -------------------------------------------------

dobee(args: list of string)
{
	if(args == nil || tl args == nil)
		usage();
	feed := openfeed(hd args);
	if((e := hbee->init()) != nil)
		fail(e);
	(bb, e2) := hbee->open(feed);
	if(e2 != nil)
		fail(e2);
	case hd tl args {
	"ls" =>
		(ents, e8) := bb.all();
		if(e8 != nil)
			fail(e8);
		for(; ents != nil; ents = tl ents)
			sys->print("%s\t%s\n", show((hd ents).key), show((hd ents).value));
	"get" =>
		if(tl tl args == nil)
			usage();
		(v, e9) := bb.get(array of byte hd tl tl args);
		if(e9 != nil)
			fail(e9);
		writeall(stdout, v);
	* =>
		usage();
	}
}

dodrive(args: list of string)
{
	if(args == nil || tl args == nil || tl tl args == nil)
		usage();
	meta := openfeed(hd args);
	blobs := openfeed(hd tl args);
	if((e := hbee->init()) != nil)
		fail(e);
	if((e = hdrive->init()) != nil)
		fail(e);
	(b, e2) := hbee->open(meta);
	if(e2 != nil)
		fail(e2);
	(d, e3) := hdrive->open(b, blobs);
	if(e3 != nil)
		fail(e3);
	cmd := hd tl tl args;
	rest := tl tl tl args;
	case cmd {
	"ls" =>
		prefix := "/";
		if(rest != nil)
			prefix = hd rest;
		(files, e5) := d.files(prefix);
		if(e5 != nil)
			fail(e5);
		for(; files != nil; files = tl files)
			sys->print("%bd\t%s\n", (hd files).size, (hd files).path);
	"cat" =>
		if(rest == nil)
			usage();
		(data, e6) := d.read(hd rest);
		if(e6 != nil)
			fail(e6);
		writeall(stdout, data);
	* =>
		usage();
	}
}

doserve(args: list of string)
{
	spec := "hyper";
	name := "fs";
	mdir: string;
	bdir: string;
	for(; args != nil; args = tl args){
		a := hd args;
		if(a == "-m"){
			args = tl args;
			if(args == nil)
				usage();
			mdir = hd args;
		}
		else if(a == "-b"){
			args = tl args;
			if(args == nil)
				usage();
			bdir = hd args;
		}
		else if(a == "-s"){
			args = tl args;
			if(args == nil)
				usage();
			spec = hd args;
		}
		else if(a == "-n"){
			args = tl args;
			if(args == nil)
				usage();
			name = hd args;
		}
		else
			usage();
	}
	if(mdir == nil || bdir == nil)
		usage();
	meta := openfeed(mdir);
	blobs := openfeed(bdir);
	if((e := hbee->init()) != nil)
		fail(e);
	if((e = hdrive->init()) != nil)
		fail(e);
	(b, e2) := hbee->open(meta);
	if(e2 != nil)
		fail(e2);
	(d, e3) := hdrive->open(b, blobs);
	if(e3 != nil)
		fail(e3);
	hfs = load Hyperfs Hyperfs->PATH;
	if(hfs == nil)
		fail("cannot load Hyperfs");
	if((e2 = hfs->init(d)) != nil)
		fail(e2);
	post9p = load Post9p Post9p->PATH;
	if(post9p == nil)
		fail("cannot load Post9p");
	post9p->init();
	conns := chan of ref Sys->FD;
	(post, e7) := post9p->postas(spec, name, conns);
	if(e7 != nil)
		fail("post: " + e7);
	sys->print("%s\n", post.path);
	for(;;){
		fd := <-conns;
		spawn srvproc(fd);
	}
}

srvproc(fd: ref Sys->FD)
{
	hfs->serve(fd);
}

show(b: array of byte): string
{
	o := "";
	for(i := 0; i < len b; i++){
		c := int b[i];
		if(c < 32 || c > 126)
			o += "\\x" + hex2(c);
		else{
			ch := array[1] of byte;
			ch[0] = byte c;
			o += string ch;
		}
	}
	return o;
}

hex2(c: int): string
{
	d := "0123456789abcdef";
	o := array[2] of byte;
	o[0] = byte d[(c >> 4) & 15];
	o[1] = byte d[c & 15];
	return string o;
}

# --- helpers -------------------------------------------------------

hexstr(b: array of byte): string
{
	d := "0123456789abcdef";
	o := array[len b * 2] of byte;
	for(i := 0; i < len b; i++){
		o[2*i] = byte d[int b[i] >> 4];
		o[2*i+1] = byte d[int b[i] & 16rF];
	}
	return string o;
}

readfile(path: string): (array of byte, string)
{
	fd := sys->open(path, Sys->OREAD);
	if(fd == nil)
		return (nil, sys->sprint("%s: %r", path));
	buf := array[8192] of byte;
	out: array of byte;
	for(;;){
		n := sys->read(fd, buf, len buf);
		if(n < 0)
			return (nil, sys->sprint("%s: %r", path));
		if(n == 0)
			break;
		na := array[len out + n] of byte;
		na[0:] = out;
		na[len out:] = buf[0:n];
		out = na;
	}
	fd = nil;
	return (out, nil);
}

writefile(path: string, d: array of byte): string
{
	fd := sys->create(path, Sys->OWRITE, 8r666);
	if(fd == nil)
		return sys->sprint("%s: %r", path);
	if(len d > 0 && sys->write(fd, d, len d) != len d)
		return sys->sprint("%s: write: %r", path);
	fd = nil;
	return nil;
}

writeall(fd: ref Sys->FD, d: array of byte)
{
	off := 0;
	while(off < len d){
		n := sys->write(fd, d[off:], len d - off);
		if(n <= 0)
			return;
		off += n;
	}
}
