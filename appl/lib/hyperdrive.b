implement Hyperdrive;

#
# hyperdrive: paths from the bee, bytes from the blobs.
#

include "sys.m";
	sys: Sys;

include "bufio.m";
	bufio: Bufio;
	Iobuf: import bufio;

include "json.m";
	json: JSON;
	JValue: import json;

include "hypercore.m";
	hc: Hypercore;
	Feed: import hc;

include "hyperbee.m";
	hbee: Hyperbee;
	Bee: import hbee;
	Entry: import hbee;

include "hyperdrive.m";

# a con string is cut at a NUL by the compiler, so the prefix is a
# function returning a runtime string.
fileprefix(): string
{
	return "files\0";
}

BlockSize: con 65536;

init(): string
{
	sys = load Sys Sys->PATH;
	bufio = load Bufio Bufio->PATH;
	if(bufio == nil)
		return "hyperdrive: cannot load Bufio";
	json = load JSON JSON->PATH;
	if(json == nil)
		return "hyperdrive: cannot load JSON";
	json->init(bufio);
	hc = load Hypercore Hypercore->PATH;
	if(hc == nil)
		return "hyperdrive: cannot load Hypercore";
	if((e := hc->init()) != nil)
		return e;
	hbee = load Hyperbee Hyperbee->PATH;
	if(hbee == nil)
		return "hyperdrive: cannot load Hyperbee";
	return hbee->init();
}

open(bee: ref Bee, blobs: ref Feed): (ref Drive, string)
{
	if(blobs == nil)
		return (nil, "hyperdrive: no blob core");
	return (ref Drive(bee, blobs), nil);
}

Drive.files(d: self ref Drive, prefix: string): (list of ref File, string)
{
	(ents, e) := d.bee.all();
	if(e != nil)
		return (nil, e);
	out: list of ref File;
	fp := fileprefix();
	for(; ents != nil; ents = tl ents){
		k := (hd ents).key;
		if(!hasprefix(k, fp))
			continue;
		path := string k[len fp:];
		if(len prefix > 0 && (len path < len prefix || path[0:len prefix] != prefix))
			continue;
		(f, e2) := entryjson(path, (hd ents).value);
		if(e2 != nil)
			return (nil, e2);
		out = f :: out;
	}
	# keep the order the bee gave us
	rev: list of ref File;
	for(; out != nil; out = tl out)
		rev = hd out :: rev;
	return (rev, nil);
}

Drive.read(d: self ref Drive, path: string): (array of byte, string)
{
	key := array of byte (fileprefix() + path);
	(v, e) := d.bee.get(key);
	if(e != nil)
		return (nil, e);
	(f, e0) := entryjson(path, v);
	if(e0 != nil)
		return (nil, e0);
	if(f.link != nil)
		return (nil, "hyperdrive: " + path + " is a symlink to " + f.link);
	(vb, e2) := blobof(v);
	if(e2 != nil)
		return (nil, e2);
	return readblob(d.blobs, vb);
}

hasprefix(b: array of byte, p: string): int
{
	if(len b < len p)
		return 0;
	for(i := 0; i < len p; i++)
		if(int b[i] != int p[i])
			return 0;
	return 1;
}

# Blob: the range of the blob core a file's bytes live in.
Blob: adt {
	blockOffset:	big;
	byteOffset:	big;
	blockLength:	big;
	byteLength:	big;
};

blobof(v: array of byte): (ref Blob, string)
{
	iob := bufio->aopen(v);
	(j, e) := json->readjson(iob);
	if(e != nil)
		return (nil, "hyperdrive: entry json: " + e);
	if(j == nil || !j.isobject())
		return (nil, "hyperdrive: entry is not an object");
	bo := j.get("blob");
	if(bo == nil || !bo.isobject())
		return (nil, "hyperdrive: entry has no blob");
	return (ref Blob(num(bo, "blockOffset"), num(bo, "byteOffset"),
		num(bo, "blockLength"), num(bo, "byteLength")), nil);
}

num(o: ref JValue, name: string): big
{
	v := o.get(name);
	if(v == nil || !v.isint())
		return big 0;
	pick x := v {
	Int =>
		return x.value;
	* =>
		return big 0;
	}
}

entryjson(path: string, v: array of byte): (ref File, string)
{
	iob := bufio->aopen(v);
	(j, e) := json->readjson(iob);
	if(e != nil)
		return (nil, "hyperdrive: entry json for " + path + ": " + e);
	if(j == nil || !j.isobject())
		return (nil, "hyperdrive: entry for " + path + " is not an object");
	bo := j.get("blob");
	size := big 0;
	if(bo != nil && bo.isobject())
		size = num(bo, "byteLength");
	ex := 0;
	e2 := j.get("executable");
	if(e2 != nil && e2.istrue())
		ex = 1;
	link: string;
	ln := j.get("linkname");
	if(ln != nil && ln.isstring()){
		pick sv := ln {
		String =>
			link = sv.s;
		* =>
			link = nil;
		}
	}
	return (ref File(path, size, ex, link), nil);
}

# readblob copies a range of the blob core.  byteOffset is an offset
# into the core's whole byte stream, so blocks are walked to place it.
readblob(blobs: ref Feed, b: ref Blob): (array of byte, string)
{
	if(b.byteLength == big 0)
		return (array[0] of byte, nil);
	# a partial replica stores a suffix of the blocks; its bytes begin
	# at blobs.base in the core's stream
	nf := int (blobs.length - blobs.first);
	starts := array[nf + 1] of big;
	t := blobs.base;
	for(k := 0; k < nf; k++){
		starts[k] = t;
		(d, e) := blobs.get(blobs.first + big k);
		if(e != nil)
			return (nil, e);
		t += big len d;
	}
	starts[nf] = t;
	if(b.byteOffset < blobs.base)
		return (nil, "hyperdrive: the blob starts in a block this replica does not have");
	idx := 0;
	for(q := 0; q < nf; q++)
		if(starts[q] <= b.byteOffset)
			idx = q;
	skip := int (b.byteOffset - starts[idx]);
	# the size is known, so the file is filled in place rather than
	# regrown a block at a time
	out := array[int b.byteLength] of byte;
	got := 0;
	for(w := idx; got < len out && w < nf; w++){
		(d, e) := blobs.get(blobs.first + big w);
		if(e != nil)
			return (nil, e);
		if(skip > 0){
			if(skip >= len d){
				skip -= len d;
				continue;
			}
			d = d[skip:];
			skip = 0;
		}
		want := len out - got;
		if(len d > want)
			d = d[0:want];
		out[got:] = d;
		got += len d;
	}
	return (out, nil);
}
