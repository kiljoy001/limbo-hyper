implement Hyperbee;

#
# hyperbee: read a Hyperbee out of a Hypercore feed.
#

include "sys.m";
	sys: Sys;

include "hypercore.m";
	hc: Hypercore;
	Feed: import hc;

include "hyperbee.m";

init(): string
{
	sys = load Sys Sys->PATH;
	hc = load Hypercore Hypercore->PATH;
	if(hc == nil)
		return "hyperbee: cannot load Hypercore";
	return hc->init();
}

# --- protobuf bits ------------------------------------------------

rdu(b: array of byte, off: int): (big, int, string)
{
	v := big 0;
	sh := 0;
	for(i := off; i < len b; i++){
		c := int b[i];
		v |= big (c & 16r7F) << sh;
		if((c & 16r80) == 0)
			return (v, i+1, nil);
		sh += 7;
		if(sh > 63)
			return (big 0, off, "varint overflows");
	}
	return (big 0, off, "varint truncated");
}

# fields returns the fields of a protobuf message as (tag, bytes)
# pairs; only length-delimited fields appear, which is all a bee has.
Fields: adt {
	tags:	array of int;
	vals:	array of array of byte;
};

parse(b: array of byte): (ref Fields, string)
{
	f := ref Fields(nil, nil);
	off := 0;
	while(off < len b){
		(key, off2, e) := rdu(b, off);
		if(e != nil)
			return (nil, e);
		off = off2;
		tag := int (key >> 3);
		wire := int (key & big 7);
		case wire {
		0 =>
			(v, off3, e2) := rdu(b, off);
			if(e2 != nil)
				return (nil, e2);
			off = off3;
			;	# a varint field: not part of a bee's messages
		2 =>
			(l, off3, e3) := rdu(b, off);
			if(e3 != nil)
				return (nil, e3);
			off = off3;
			end := off + int l;
			if(end > len b || l < big 0)
				return (nil, "hyperbee: field runs past end");
			f.tags = appendint(f.tags, tag);
			f.vals = appendbytes(f.vals, b[off:end]);
			off = end;
		* =>
			return (nil, "hyperbee: wire type " + string wire);
		}
	}
	return (f, nil);
}

appendint(a: array of int, v: int): array of int
{
	n := array[len a + 1] of int;
	n[0:] = a;
	n[len a] = v;
	return n;
}

appendbytes(a: array of array of byte, v: array of byte): array of array of byte
{
	n := array[len a + 1] of array of byte;
	n[0:] = a;
	n[len a] = v;
	return n;
}

# first returns the first field with tag, or nil.
first(f: ref Fields, tag: int): array of byte
{
	for(i := 0; i < len f.tags; i++)
		if(f.tags[i] == tag)
			return f.vals[i];
	return nil;
}

# --- the messages -------------------------------------------------

Header: adt {
	protocol:	string;
	content:	array of byte;
};

header(b: array of byte): (ref Header, string)
{
	(f, e) := parse(b);
	if(e != nil)
		return (nil, e);
	p := first(f, 1);
	if(p == nil)
		return (nil, "hyperbee: header has no protocol");
	h := ref Header(string p, nil);
	md := first(f, 2);
	if(md != nil){
		(m, e2) := parse(md);
		if(e2 == nil)
			h.content = first(m, 1);
	}
	return (h, nil);
}

NodeMsg: adt {
	index:	array of byte;
	key:	array of byte;
	value:	array of byte;
	hasval:	int;
};

node(b: array of byte): (ref NodeMsg, string)
{
	(f, e) := parse(b);
	if(e != nil)
		return (nil, e);
	n := ref NodeMsg(first(f, 1), first(f, 2), first(f, 3), 0);
	if(n.key == nil)
		return (nil, "hyperbee: node has no key");
	if(n.value != nil)
		n.hasval = 1;
	return (n, nil);
}

Level: adt {
	keys:		array of big;
	children:	array of (big, int);
};

# levels returns the tree nodes a block carries, in offset order.
levels(index: array of byte): (array of ref Level, string)
{
	if(index == nil)
		return (nil, nil);
	(f, e) := parse(index);
	if(e != nil)
		return (nil, e);
	out := array[len f.vals] of ref Level;
	for(i := 0; i < len f.vals; i++){
		if(f.tags[i] != 1)
			continue;
		(lv, e2) := level(f.vals[i]);
		if(e2 != nil)
			return (nil, e2);
		out[i] = lv;
	}
	return (out, nil);
}

level(b: array of byte): (ref Level, string)
{
	(f, e) := parse(b);
	if(e != nil)
		return (nil, e);
	lv := ref Level(nil, nil);
	kv := first(f, 1);
	if(kv != nil){
		off := 0;
		while(off < len kv){
			(v, o2, e2) := rdu(kv, off);
			if(e2 != nil)
				return (nil, e2);
			lv.keys = appendbig(lv.keys, v);
			off = o2;
		}
	}
	cv := first(f, 2);
	if(cv != nil){
		vals: array of big;
		off := 0;
		while(off < len cv){
			(v, o2, e2) := rdu(cv, off);
			if(e2 != nil)
				return (nil, e2);
			vals = appendbig(vals, v);
			off = o2;
		}
		for(i := 0; i + 1 < len vals; i += 2)
			lv.children = appendchild(lv.children, (vals[i], int vals[i+1]));
	}
	return (lv, nil);
}

appendbig(a: array of big, v: big): array of big
{
	n := array[len a + 1] of big;
	n[0:] = a;
	n[len a] = v;
	return n;
}

appendchild(a: array of (big, int), v: (big, int)): array of (big, int)
{
	n := array[len a + 1] of (big, int);
	n[0:] = a;
	n[len a] = v;
	return n;
}

# --- reading the bee ----------------------------------------------

open(feed: ref Feed): (ref Bee, string)
{
	if(feed.length < big 2)
		return (nil, "hyperbee: feed is too short to be a bee");
	(hb, e) := feed.get(big 0);
	if(e != nil)
		return (nil, e);
	(h, e2) := header(hb);
	if(e2 != nil)
		return (nil, e2);
	if(h.protocol != "hyperbee")
		return (nil, "hyperbee: protocol is " + h.protocol);
	return (ref Bee(feed, h.content), nil);
}

Bee.all(b: self ref Bee): (list of ref Entry, string)
{
	(rev, e) := walk(b, b.feed.length - big 1, 0, nil, 0);
	if(e != nil)
		return (nil, e);
	# the walk prepends, so the list comes back in key order
	out: list of ref Entry;
	for(; rev != nil; rev = tl rev)
		out = hd rev :: out;
	return (out, nil);
}

# walk reads one tree node and everything below it, in key order.
walk(b: ref Bee, seq: big, offset: int, out: list of ref Entry, depth: int): (list of ref Entry, string)
{
	if(depth > 64)
		return (nil, "hyperbee: tree is too deep");
	(blk, e) := b.feed.get(seq);
	if(e != nil)
		return (nil, e);
	(n, e2) := node(blk);
	if(e2 != nil)
		return (nil, e2);
	(lvs, e3) := levels(n.index);
	if(e3 != nil)
		return (nil, e3);
	if(offset >= len lvs || lvs[offset] == nil)
		return (nil, "hyperbee: no tree node at offset " + string offset);
	lv := lvs[offset];
	for(i := 0; i <= len lv.keys; i++){
		if(i < len lv.children){
			(cs, co) := lv.children[i];
			(out, e) = walk(b, cs, co, out, depth+1);
			if(e != nil)
				return (nil, e);
		}
		if(i < len lv.keys){
			(kb, e4) := b.feed.get(lv.keys[i]);
			if(e4 != nil)
				return (nil, e4);
			(kn, e5) := node(kb);
			if(e5 != nil)
				return (nil, e5);
			if(kn.hasval)
				out = ref Entry(kn.key, kn.value) :: out;
		}
	}
	return (out, nil);
}

Bee.get(b: self ref Bee, key: array of byte): (array of byte, string)
{
	(ents, e) := b.all();
	if(e != nil)
		return (nil, e);
	for(; ents != nil; ents = tl ents)
		if(eq((hd ents).key, key))
			return ((hd ents).value, nil);
	return (nil, "hyperbee: no such key");
}

Bee.has(b: self ref Bee, key: array of byte): int
{
	(v, e) := b.get(key);
	return e == nil && v != nil;
}

eq(a, b: array of byte): int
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
