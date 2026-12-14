implement Hyperfs;

#
# hyperfs: serve a drive's paths over 9P.
#

include "sys.m";
	sys: Sys;

include "styx.m";
	styx: Styx;
	Tmsg: import styx;
	Rmsg: import styx;

include "hypercore.m";
	hc: Hypercore;

include "hyperbee.m";
	hbee: Hyperbee;

include "hyperdrive.m";
	hdrive: Hyperdrive;
	Drive: import hdrive;
	File: import hdrive;

include "hyperfs.m";

MAXMSIZE: con 8192 + 24;

Fid: adt {
	fid:	int;
	path:	string;
	qid:	Sys->Qid;
	isdir:	int;
	data:	array of byte;
	loaded:	int;
};

drive: ref Drive;
msize: int;
fids: list of ref Fid;

init(d: ref Drive): string
{
	sys = load Sys Sys->PATH;
	styx = load Styx Styx->PATH;
	if(styx == nil)
		return "hyperfs: cannot load Styx";
	styx->init();
	hc = load Hypercore Hypercore->PATH;
	if(hc == nil)
		return "hyperfs: cannot load Hypercore";
	e: string;
	if((e = hc->init()) != nil)
		return e;
	hbee = load Hyperbee Hyperbee->PATH;
	if(hbee == nil)
		return "hyperfs: cannot load Hyperbee";
	if((e = hbee->init()) != nil)
		return e;
	hdrive = load Hyperdrive Hyperdrive->PATH;
	if(hdrive == nil)
		return "hyperfs: cannot load Hyperdrive";
	if((e = hdrive->init()) != nil)
		return e;
	drive = d;
	return nil;
}

qidof(path: string, isdir: int): Sys->Qid
{
	h := big 2166136261;
	for(i := 0; i < len path; i++){
		h = h ^ big int path[i];
		h = (h * big 16777619) & big 16rFFFFFFFFFFFFFFFF;
	}
	qt := 0;
	if(isdir)
		qt = Styx->QTDIR;
	return Sys->Qid(h, 0, qt);
}

# isdir says whether a path names a directory: "/" and any path that
# is a prefix of a file's path.
isdir(path: string): int
{
	if(path == "/")
		return 1;
	(files, e) := drive.files("/");
	if(e != nil)
		return 0;
	p := path + "/";
	for(; files != nil; files = tl files)
		if(len (hd files).path >= len p && (hd files).path[0:len p] == p)
			return 1;
	return 0;
}

exists(path: string): int
{
	if(path == "/")
		return 1;
	(files, e) := drive.files(path);
	if(e != nil)
		return 0;
	for(; files != nil; files = tl files)
		if((hd files).path == path)
			return 1;
	return isdir(path);
}

# names returns the child names of a directory, with a flag each.
children(path: string): (array of string, array of int, string)
{
	(files, e) := drive.files("/");
	if(e != nil)
		return (nil, nil, e);
	names: array of string;
	dirs: array of int;
	prefix := "";
	if(path != "/")
		prefix = path + "/";
	for(; files != nil; files = tl files){
		fp := (hd files).path;
		if(len fp <= len prefix || fp[0:len prefix] != prefix)
			continue;
		rest := fp[len prefix:];
		i := 0;
		while(i < len rest && rest[i] != '/')
			i++;
		name := rest[0:i];
		is := 0;
		if(i < len rest)
			is = 1;
		if(!hasname(names, name)){
			names = appendstr(names, name);
			dirs = appendint(dirs, is);
		}
	}
	return (names, dirs, nil);
}

hasname(a: array of string, s: string): int
{
	for(i := 0; i < len a; i++)
		if(a[i] == s)
			return 1;
	return 0;
}

appendstr(a: array of string, s: string): array of string
{
	n := array[len a + 1] of string;
	n[0:] = a;
	n[len a] = s;
	return n;
}

appendint(a: array of int, v: int): array of int
{
	n := array[len a + 1] of int;
	n[0:] = a;
	n[len a] = v;
	return n;
}

joinpath(dir, name: string): string
{
	if(dir == "/")
		return "/" + name;
	return dir + "/" + name;
}

parent(path: string): string
{
	if(path == "/")
		return "/";
	i := len path - 1;
	while(i > 0 && path[i] != '/')
		i--;
	if(i == 0)
		return "/";
	return path[0:i];
}

# --- protocol ------------------------------------------------------

findfid(n: int): ref Fid
{
	for(l := fids; l != nil; l = tl l)
		if((hd l).fid == n)
			return hd l;
	return nil;
}

delfid(n: int)
{
	out: list of ref Fid;
	for(l := fids; l != nil; l = tl l){
		if((hd l).fid == n)
			continue;
		out = hd l :: out;
	}
	fids = out;
}

newfid(n: int, path: string): ref Fid
{
	is := isdir(path);
	f := ref Fid(n, path, qidof(path, is), is, nil, 0);
	fids = f :: fids;
	return f;
}

serve(fd: ref Sys->FD): string
{
	msize = MAXMSIZE;
	for(;;){
		(buf, err) := styx->readmsg(fd, msize);
		if(err != nil)
			return err;
		if(buf == nil)
			return nil;
		(n, t) := Tmsg.unpack(buf);
		if(t == nil)
			return "hyperfs: cannot unpack a message";
		if(n <= 0)
			return "hyperfs: short message";
		r := handle(t);
		if(r == nil)
			return nil;
		b := r.pack();
		if(b == nil || sys->write(fd, b, len b) != len b)
			return "hyperfs: write: " + sys->sprint("%r");
	}
}

handle(tm: ref Tmsg): ref Rmsg
{
	pick t := tm {
	Version =>
		msize = t.msize;
		if(msize > MAXMSIZE)
			msize = MAXMSIZE;
		return ref Rmsg.Version(t.tag, msize, "9P2000");
	Auth =>
		return ref Rmsg.Error(t.tag, "authentication not required");
	Attach =>
		f := newfid(t.fid, "/");
		return ref Rmsg.Attach(t.tag, f.qid);
	Flush =>
		return ref Rmsg.Flush(t.tag);
	Walk =>
		return dowalk(t);
	Open =>
		return doopen(t);
	Read =>
		return doread(t);
	Clunk =>
		delfid(t.fid);
		return ref Rmsg.Clunk(t.tag);
	Stat =>
		return dostat(t);
	Remove =>
		delfid(t.fid);
		return ref Rmsg.Error(t.tag, "read-only tree");
	Wstat =>
		return ref Rmsg.Error(t.tag, "read-only tree");
	Write =>
		return ref Rmsg.Error(t.tag, "read-only tree");
	Create =>
		return ref Rmsg.Error(t.tag, "read-only tree");
	Readerror =>
		return nil;
	}
	return ref Rmsg.Error(tm.tag, "unknown message");
}

dowalk(t: ref Tmsg.Walk): ref Rmsg
{
	f := findfid(t.fid);
	if(f == nil)
		return ref Rmsg.Error(t.tag, "no such fid");
	path := f.path;
	qids := array[len t.names] of Sys->Qid;
	n := 0;
	for(i := 0; i < len t.names; i++){
		name := t.names[i];
		if(name == "..")
			path = parent(path);
		else if(name != "."){
			child := joinpath(path, name);
			if(!exists(child)){
				if(i == 0)
					return ref Rmsg.Error(t.tag, "no such file or directory");
				break;
			}
			path = child;
		}
		qids[n++] = qidof(path, isdir(path));
	}
	if(n == 0 && len t.names > 0)
		return ref Rmsg.Error(t.tag, "no such file or directory");
	if(t.newfid != t.fid)
		delfid(t.newfid);
	newfid(t.newfid, path);
	return ref Rmsg.Walk(t.tag, qids[0:n]);
}

doopen(t: ref Tmsg.Open): ref Rmsg
{
	f := findfid(t.fid);
	if(f == nil)
		return ref Rmsg.Error(t.tag, "no such fid");
	if((t.mode & 3) != Styx->OREAD)
		return ref Rmsg.Error(t.tag, "read-only tree");
	if(!f.isdir){
		(d, e) := drive.read(f.path);
		if(e != nil)
			return ref Rmsg.Error(t.tag, e);
		f.data = d;
		f.loaded = 1;
	}
	return ref Rmsg.Open(t.tag, f.qid, msize);
}

doread(t: ref Tmsg.Read): ref Rmsg
{
	f := findfid(t.fid);
	if(f == nil)
		return ref Rmsg.Error(t.tag, "no such fid");
	if(f.isdir){
		(d, e) := dirbytes(f.path);
		if(e != nil)
			return ref Rmsg.Error(t.tag, e);
		return ref Rmsg.Read(t.tag, slice(d, int t.offset, t.count));
	}
	if(!f.loaded)
		return ref Rmsg.Error(t.tag, "not open");
	return ref Rmsg.Read(t.tag, slice(f.data, int t.offset, t.count));
}

dostat(t: ref Tmsg.Stat): ref Rmsg
{
	f := findfid(t.fid);
	if(f == nil)
		return ref Rmsg.Error(t.tag, "no such fid");
	return ref Rmsg.Stat(t.tag, statof(f.path));
}

statof(path: string): Sys->Dir
{
	d := Sys->zerodir;
	d.name = base(path);
	d.uid = "hyper";
	d.gid = "hyper";
	d.muid = "hyper";
	is := isdir(path);
	d.qid = qidof(path, is);
	if(is)
		d.mode = Sys->DMDIR | 8r555;
	else{
		d.mode = 8r444;
		(files, e) := drive.files(path);
		if(e == nil)
			for(; files != nil; files = tl files)
				if((hd files).path == path)
					d.length = (hd files).size;
	}
	return d;
}

base(path: string): string
{
	if(path == "/")
		return "/";
	i := len path - 1;
	while(i > 0 && path[i] != '/')
		i--;
	return path[i+1:];
}

slice(d: array of byte, off, count: int): array of byte
{
	if(d == nil || off >= len d || count <= 0)
		return array[0] of byte;
	if(off + count > len d)
		count = len d - off;
	return d[off:off+count];
}

dirbytes(path: string): (array of byte, string)
{
	(names, dirs, e) := children(path);
	if(e != nil)
		return (nil, e);
	out: array of byte;
	for(i := 0; i < len names; i++){
		d := Sys->zerodir;
		d.name = names[i];
		d.uid = "hyper";
		d.gid = "hyper";
		d.muid = "hyper";
		d.qid = qidof(joinpath(path, names[i]), dirs[i]);
		if(dirs[i])
			d.mode = Sys->DMDIR | 8r555;
		else{
			d.mode = 8r444;
			(files, e2) := drive.files(joinpath(path, names[i]));
			if(e2 == nil)
				for(; files != nil; files = tl files)
					if((hd files).path == joinpath(path, names[i]))
						d.length = (hd files).size;
		}
		pb := styx->packdir(d);
		if(pb == nil)
			return (nil, "hyperfs: cannot pack a directory entry");
		na := array[len out + len pb] of byte;
		na[0:] = out;
		na[len out:] = pb;
		out = na;
	}
	return (out, nil);
}
