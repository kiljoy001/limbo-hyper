implement Hypercore;

#
# hypercore: hypercore-crypto's hashes and the feed that uses them.
#

include "sys.m";
	sys: Sys;

include "keyring.m";
	keyring: Keyring;

include "blake2b.m";
	blake2b: Blake2b;
	State: import blake2b;

include "hypercore.m";

init(): string
{
	sys = load Sys Sys->PATH;
	keyring = load Keyring Keyring->PATH;
	if(keyring == nil)
		return "hypercore: cannot load Keyring";
	blake2b = load Blake2b Blake2b->PATH;
	if(blake2b == nil)
		return "hypercore: cannot load Blake2b";
	return nil;
}

# --- bytes ---------------------------------------------------------

u64le(v: big): array of byte
{
	b := array[8] of byte;
	for(i := 0; i < 8; i++)
		b[i] = byte ((v >> (8*i)) & big 16rFF);
	return b;
}

le64(b: array of byte, off: int): big
{
	v := big 0;
	for(i := 7; i >= 0; i--)
		v = (v << 8) | big int b[off+i];
	return v;
}

cat(parts: list of array of byte): array of byte
{
	n := 0;
	for(l := parts; l != nil; l = tl l)
		n += len hd l;
	out := array[n] of byte;
	o := 0;
	for(l = parts; l != nil; l = tl l){
		out[o:] = hd l;
		o += len hd l;
	}
	return out;
}

hex(b: array of byte): string
{
	d := "0123456789abcdef";
	out := array[len b * 2] of byte;
	for(i := 0; i < len b; i++){
		out[2*i] = byte d[int b[i] >> 4];
		out[2*i+1] = byte d[int b[i] & 16rF];
	}
	return string out;
}

unhex(s: string): array of byte
{
	if(len s % 2 != 0)
		return nil;
	out := array[len s / 2] of byte;
	for(i := 0; i < len out; i++){
		hi := hexval(int s[2*i]);
		lo := hexval(int s[2*i+1]);
		if(hi < 0 || lo < 0)
			return nil;
		out[i] = byte ((hi << 4) | lo);
	}
	return out;
}

hexval(c: int): int
{
	if(c >= '0' && c <= '9')
		return c - '0';
	if(c >= 'a' && c <= 'f')
		return c - 'a' + 10;
	if(c >= 'A' && c <= 'F')
		return c - 'A' + 10;
	return -1;
}

trim(s: string): string
{
	for(; len s > 0 && (s[len s-1] == '\n' || s[len s-1] == ' ' || s[len s-1] == '\t');)
		s = s[0:len s-1];
	return s;
}

field(line, name: string): string
{
	if(len line < len name || line[0:len name] != name)
		return nil;
	return trim(line[len name:]);
}

# dec parses a decimal count.
dec(s: string): big
{
	v := big 0;
	for(i := 0; i < len s; i++){
		c := int s[i];
		if(c < '0' || c > '9')
			break;
		v = v * big 10 + big (c - '0');
	}
	return v;
}

# --- crypto --------------------------------------------------------

genkeypair(): (ref KeyPair, string)
{
	sk := keyring->genSK("ed25519", "hypercore", 256);
	if(sk == nil)
		return (nil, "hypercore: cannot generate a key");
	attrs := keyring->sktoattr(sk);
	seed := attrhex(attrs, "seed=");
	pk := attrhex(attrs, "pk=");
	if(seed == nil || pk == nil || len seed != 32 || len pk != 32)
		return (nil, "hypercore: key attributes unreadable");
	return (keypairfromseed(seed, pk));
}

attrhex(attrs, name: string): array of byte
{
	i := strstr(attrs, name);
	if(i < 0)
		return nil;
	rest := attrs[i+len name:];
	j := 0;
	while(j < len rest && rest[j] != ' ' && rest[j] != '\n')
		j++;
	return unhex(rest[0:j]);
}

strstr(s, sub: string): int
{
	for(i := 0; i + len sub <= len s; i++)
		if(s[i:i+len sub] == sub)
			return i;
	return -1;
}

keypairfromseed(seed, public: array of byte): (ref KeyPair, string)
{
	if(seed == nil || len seed != 32)
		return (nil, "hypercore: seed must be 32 bytes");
	if(public == nil || len public != 32)
		return (nil, "hypercore: public key must be 32 bytes");
	sec := array[64] of byte;
	sec[0:] = seed;
	sec[32:] = public;
	return (ref KeyPair(public, sec), nil);
}

discoverykey(key: array of byte): array of byte
{
	if(key == nil || len key != 32)
		return nil;
	return blake2b->sumkey(key, array of byte "hypercore", 32);
}

namespace(name: string, count: int): array of array of byte
{
	ns := blake2b->sum(array of byte name, 32);
	out := array[count] of array of byte;
	buf := array[33] of byte;
	buf[0:] = ns;
	for(i := 0; i < count; i++){
		buf[32] = byte i;
		out[i] = blake2b->sum(buf, 32);
	}
	return out;
}

treens(): array of byte
{
	return namespace("hypercore", 6)[0];
}

datahash(d: array of byte): array of byte
{
	s := blake2b->init(32);
	one := array[1] of byte;
	one[0] = byte 0;
	s.update(one);
	s.update(u64le(big len d));
	s.update(d);
	return s.final();
}

parenthash(a: ref Node, b: ref Node): array of byte
{
	left := a;
	right := b;
	if(left.index > right.index){
		left = b;
		right = a;
	}
	s := blake2b->init(32);
	one := array[1] of byte;
	one[0] = byte 1;
	s.update(one);
	s.update(u64le(left.size + right.size));
	s.update(left.hash);
	s.update(right.hash);
	return s.final();
}

treehash(roots: list of ref Node): array of byte
{
	# hypercore hashes the roots in ascending index order
	a: array of ref Node;
	n := 0;
	for(l := roots; l != nil; l = tl l)
		n++;
	a = array[n] of ref Node;
	i := 0;
	for(l = roots; l != nil; l = tl l)
		a[i++] = hd l;
	for(i = 1; i < n; i++){
		x := a[i];
		j := i - 1;
		while(j >= 0 && a[j].index > x.index){
			a[j+1] = a[j];
			j--;
		}
		a[j+1] = x;
	}
	s := blake2b->init(32);
	one := array[1] of byte;
	one[0] = byte 2;
	s.update(one);
	for(k := 0; k < n; k++){
		s.update(a[k].hash);
		s.update(u64le(a[k].index));
		s.update(u64le(a[k].size));
	}
	return s.final();
}

treesignable(th: array of byte, length, fork: big): array of byte
{
	return cat(treens() :: th :: u64le(length) :: u64le(fork) :: nil);
}

sign(seed: array of byte, msg: array of byte): (array of byte, string)
{
	if(seed == nil || len seed != 32)
		return (nil, "hypercore: sign needs a 32-byte seed");
	sig := keyring->ed25519_sign(seed, msg);
	if(sig == nil || len sig != 64)
		return (nil, "hypercore: signing failed");
	return (sig, nil);
}

verify(pk: array of byte, msg: array of byte, sig: array of byte): int
{
	if(pk == nil || len pk != 32 || sig == nil || len sig != 64)
		return 0;
	return keyring->ed25519_verify(pk, msg, sig);
}

MANIFEST_FLAG_PATCH: con 1;
MANIFEST_FLAG_PROLOGUE: con 2;
MANIFEST_FLAG_LINKED: con 4;
MANIFEST_FLAG_USERDATA: con 8;

# manifesthash hashes the namespace and the manifest exactly as it was
# received, so the bytes need not be re-encoded.
manifesthash(raw: array of byte): array of byte
{
	ns := namespace("hypercore", 6)[3];
	s := blake2b->init(32);
	s.update(ns);
	s.update(raw);
	return s.final();
}

# defaultmanifest is the manifest hypercore 11 writes for a writable
# core: version 1, BLAKE2b, quorum 1, one ed25519 signer with the
# default namespace.
defaultmanifest(pk: array of byte): array of byte
{
	ns := namespace("hypercore", 6)[4];
	raw := array[70] of byte;
	raw[0] = byte 1;		# version
	raw[1] = byte 0;		# flags
	raw[2] = byte 0;		# hash: blake2b
	raw[3] = byte 1;		# quorum
	raw[4] = byte 1;		# one signer
	raw[5] = byte 0;		# signature: ed25519
	raw[6:] = ns;
	raw[38:] = pk;
	return raw;
}

manifestparse(raw: array of byte): (ref Manifest, string)
{
	m := ref Manifest(0, 0, 0, nil);
	off := 0;
	(version, o1, e) := rdu(raw, off);
	if(e != nil)
		return (nil, "hypercore: manifest: " + e);
	if(int version != 1 && int version != 2 && int version != 3)
		return (nil, "hypercore: manifest version " + string version);
	m.version = int version;
	off = o1;
	(flags, o2, e2) := rdu(raw, off);
	if(e2 != nil)
		return (nil, "hypercore: manifest flags: " + e2);
	off = o2;
	m.allowpatch = (int flags & MANIFEST_FLAG_PATCH) != 0;
	(hashcode, o3, e3) := rdu(raw, off);
	if(e3 != nil)
		return (nil, "hypercore: manifest hash: " + e3);
	if(hashcode != big 0)
		return (nil, "hypercore: manifest hash is not blake2b");
	off = o3;
	(quorum, o4, e4) := rdu(raw, off);
	if(e4 != nil)
		return (nil, "hypercore: manifest quorum: " + e4);
	m.quorum = int quorum;
	off = o4;
	(nsign, o5, e5) := rdu(raw, off);
	if(e5 != nil)
		return (nil, "hypercore: manifest signers: " + e5);
	off = o5;
	rev: list of ref Signer;
	for(i := 0; i < int nsign; i++){
		(sigcode, a, ea) := rdu(raw, off);
		if(ea != nil)
			return (nil, "hypercore: manifest signer: " + ea);
		if(sigcode != big 0)
			return (nil, "hypercore: signer signature is not ed25519");
		off = a;
		if(off + 32 > len raw)
			return (nil, "hypercore: manifest signer namespace runs past end");
		ns := raw[off:off+32];
		off += 32;
		if(off + 32 > len raw)
			return (nil, "hypercore: manifest signer key runs past end");
		pk := raw[off:off+32];
		off += 32;
		rev = ref Signer(ns, pk) :: rev;
	}
	signers: list of ref Signer;
	for(; rev != nil; rev = tl rev)
		signers = hd rev :: signers;
	m.signers = signers;
	return (m, nil);
}

# unwrap reads the multisig envelope hypercore 11 writes: an array of
# proofs, each a signer index, a 64-byte ed25519 signature and a patch
# length; then the patch nodes.
unwrap(sig: array of byte): (int, array of byte, string)
{
	if(sig == nil)
		return (-1, nil, "hypercore: no signature");
	if(len sig == 64)
		return (0, sig, nil);		# a bare compat signature
	off := 0;
	(n, o1, e) := rdu(sig, off);
	if(e != nil)
		return (-1, nil, "hypercore: signature: " + e);
	if(n < big 1)
		return (-1, nil, "hypercore: signature has no proofs");
	off = o1;
	(signer, o2, e2) := rdu(sig, off);
	if(e2 != nil)
		return (-1, nil, "hypercore: signature: " + e2);
	off = o2;
	if(off + 64 > len sig)
		return (-1, nil, "hypercore: signature runs past end");
	return (int signer, sig[off:off+64], nil);
}

# --- flat tree geometry --------------------------------------------

pow2(n: int): big
{
	return big 1 << n;
}

depth(index: big): int
{
	d := 0;
	x := index + big 1;
	while((x & big 1) == big 0){
		d++;
		x = x >> 1;
	}
	return d;
}

offsetof(index: big, d: int): big
{
	if((index & big 1) == big 0)
		return index / big 2;
	return (((index + big 1) / pow2(d)) - big 1) / big 2;
}

indexof(d: int, o: big): big
{
	return (big 1 + big 2*o) * pow2(d) - big 1;
}

sibling(index: big): big
{
	d := depth(index);
	o := offsetof(index, d);
	if((o & big 1) != big 0)
		return indexof(d, o - big 1);
	return indexof(d, o + big 1);
}

parent(index: big): big
{
	d := depth(index);
	o := offsetof(index, d);
	return indexof(d + 1, o / big 2);
}

span(index: big): big
{
	return pow2(depth(index));
}

# children returns the two nodes below index; index must not be a leaf.
children(index: big): (big, big)
{
	d := depth(index);
	o := offsetof(index, d);
	return (indexof(d - 1, big 2*o), indexof(d - 1, big 2*o + big 1));
}

fullroots(length: big): array of big
{
	head := big 2*length - big 2;
	if(length <= big 0)
		return array[0] of big;
	# roots of the forest covering leaves 0 .. head
	out := array[64] of big;
	n := 0;
	idx := head / big 2;
	offset := big 0;
	factor := big 1;
	while(idx > big 0){
		while(factor*big 2 <= idx)
			factor = factor * big 2;
		if(n < len out)
			out[n++] = offset + factor - big 1;
		offset += big 2*factor;
		idx -= factor;
		factor = big 1;
	}
	return out[0:n];
}

# --- feed storage --------------------------------------------------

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

mkdir(path: string): string
{
	(ok, nil) := sys->stat(path);
	if(ok >= 0)
		return nil;
	fd := sys->create(path, Sys->OREAD, Sys->DMDIR | 8r777);
	if(fd == nil)
		return sys->sprint("%s: %r", path);
	fd = nil;
	return nil;
}

varint(v: big): array of byte
{
	b := array[10] of byte;
	n := 0;
	for(;;){
		c := int (v & big 16r7F);
		v = v >> 7;
		if(v != big 0)
			c |= 16r80;
		b[n++] = byte c;
		if(v == big 0)
			break;
	}
	return b[0:n];
}

# --- feed ----------------------------------------------------------

create(dir: string, kp: ref KeyPair): (ref Feed, string)
{
	if((e0 := mkdir(dir)) != nil)
		return (nil, e0);
	man := defaultmanifest(kp.public);
	fkey := manifesthash(man);
	if((e := writefile(dir + "/key", fkey)) != nil)
		return (nil, e);
	if((e1 := writefile(dir + "/manifest", man)) != nil)
		return (nil, e1);
	if((e2 := writefile(dir + "/secret", kp.secret)) != nil)
		return (nil, e2);
	if((e3 := writefile(dir + "/data", array[0] of byte)) != nil)
		return (nil, e3);
	f := ref Feed(dir, fkey, kp.secret, man, big 0, big 0, big 0, big 0, big 0, nil,
		nil, array[0] of ref Node, array[0] of big);
	if((e5 := f.signhead()) != nil)
		return (nil, e5);
	return (f, nil);
}

open(dir: string): (ref Feed, string)
{
	(key, e) := readfile(dir + "/key");
	if(e != nil)
		return (nil, e);
	(sec, e2) := readfile(dir + "/secret");
	if(e2 != nil)
		sec = nil;
	# a feed we only read may have no head: its blocks still form a
	# tree, just not a signed one.
	(head, e3) := readfile(dir + "/head");
	sig: array of byte;
	length := big -1;
	fork := big 0;
	if(e3 == nil){
		if(len head < 80)
			return (nil, "hypercore: short head");
		length = le64(head, 0);
		fork = le64(head, 8);
		sig = head[16:];
	}
	(man, e5) := readfile(dir + "/manifest");
	if(e5 != nil)
		man = nil;
	first := big 0;
	base := big 0;
	(fb, e6) := readfile(dir + "/first");
	if(e6 == nil && len fb >= 8)
		first = le64(fb, 0);
	(bb, e7) := readfile(dir + "/base");
	if(e7 == nil && len bb >= 8)
		base = le64(bb, 0);
	fd := sys->open(dir + "/data", Sys->OREAD);
	if(fd == nil)
		return (nil, sys->sprint("%s/data: %r", dir));
	f := ref Feed(dir, key, sec, man, first, base, big 0, fork, big 0, sig,
		nil, array[0] of ref Node, array[0] of big);
	f.length = first;
	# stream the frames: a 40 MB core is opened without holding it all
	framestart := big 0;
	for(;;){
		(n, sz, er) := readvarint(fd);
		if(er != nil){
			fd = nil;
			return (nil, "hypercore: data: " + er);
		}
		if(n < big 0)
			break;			# end of file
		if(n > big MaxBlock){
			fd = nil;
			return (nil, "hypercore: block too large");
		}
		buf := array[int n] of byte;
		if(len buf > 0 && readn(fd, buf, len buf) != len buf){
			fd = nil;
			return (nil, "hypercore: data: short block");
		}
		if(length >= big 0 && f.length >= length){
			fd = nil;
			return (nil, "hypercore: more blocks than the head says");
		}
		if((er = remember(f, buf, framestart)) != nil){
			fd = nil;
			return (nil, er);
		}
		framestart += big (sz + len buf);
	}
	fd = nil;
	if(length >= big 0 && first == big 0 && f.length != length)
		return (nil, "hypercore: fewer blocks than the head says");
	return (f, nil);
}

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

# readvarint reads an unterminated LEB128 from a file; -1 at EOF.
readvarint(fd: ref Sys->FD): (big, int, string)
{
	v := big 0;
	sh := 0;
	b := array[1] of byte;
	used := 0;
	for(;;){
		n := sys->read(fd, b, 1);
		if(n < 0)
			return (big 0, 0, sys->sprint("%r"));
		if(n == 0){
			if(used == 0)
				return (big -1, 0, nil);
			return (big 0, 0, "truncated varint");
		}
		used++;
		c := int b[0];
		v |= big (c & 16r7F) << sh;
		if((c & 16r80) == 0)
			return (v, used, nil);
		sh += 7;
		if(sh > 63)
			return (big 0, 0, "varint overflows");
	}
}

readn(fd: ref Sys->FD, buf: array of byte, n: int): int
{
	got := 0;
	while(got < n){
		k := sys->read(fd, buf[got:], n-got);
		if(k < 0)
			return -1;
		if(k == 0)
			break;
		got += k;
	}
	return got;
}

# remember adds one block to the tree in memory (no file writes).
remember(f: ref Feed, d: array of byte, offset: big): string
{
	if(len d > MaxBlock)
		return "hypercore: block too large";
	stored := f.length - f.first;
	idx := big 2 * f.length;
	n := ref Node(idx, datahash(d), big len d);
	putnode(f, n);
	growoff(f, stored, offset);
	f.length++;
	f.byteLength += big (len d + len varint(big len d));
	f.roots = n :: f.roots;
	while(f.roots != nil && (tl f.roots) != nil){
		a := hd f.roots;
		b := hd tl f.roots;
		if(sibling(a.index) != b.index)
			break;
		p := ref Node(parent(a.index), parenthash(b, a), a.size + b.size);
		putnode(f, p);
		f.roots = p :: tl tl f.roots;
	}
	return nil;
}

putnode(f: ref Feed, n: ref Node)
{
	i := int n.index;
	if(i >= len f.nodes){
		na := array[i + 16] of ref Node;
		na[0:] = f.nodes;
		f.nodes = na;
	}
	f.nodes[i] = n;
}

growoff(f: ref Feed, i, off: big)
{
	k := int i;
	if(k >= len f.offsets){
		na := array[k + 16] of big;
		na[0:] = f.offsets;
		f.offsets = na;
	}
	f.offsets[k] = off;
}

Feed.append(f: self ref Feed, d: array of byte): (big, string)
{
	if(f.secret == nil)
		return (big 0, "hypercore: feed is not writable");
	if(len d > MaxBlock)
		return (big 0, "hypercore: block too large");
	fd := sys->open(f.dir + "/data", Sys->OWRITE);
	if(fd == nil)
		return (big 0, sys->sprint("%s/data: %r", f.dir));
	if(sys->seek(fd, f.byteLength, Sys->SEEKSTART) < big 0)
		return (big 0, sys->sprint("seek: %r"));
	frame := cat(varint(big len d) :: d :: nil);
	if(sys->write(fd, frame, len frame) != len frame)
		return (big 0, sys->sprint("write: %r"));
	fd = nil;
	idx := f.length;
	if((eb := remember(f, d, f.byteLength)) != nil)
		return (big 0, eb);
	if((es := f.signhead()) != nil)
		return (big 0, es);
	return (idx, nil);
}

Feed.get(f: self ref Feed, i: big): (array of byte, string)
{
	if(i < f.first || i >= f.length)
		return (nil, "hypercore: no such block");
	if(f.first > big 0 && i >= f.first + big len f.offsets)
		return (nil, "hypercore: block is not in this replica");
	fd := sys->open(f.dir + "/data", Sys->OREAD);
	if(fd == nil)
		return (nil, sys->sprint("%s/data: %r", f.dir));
	if(sys->seek(fd, f.offsets[int (i - f.first)], Sys->SEEKSTART) < big 0)
		return (nil, sys->sprint("seek: %r"));
	hdr := array[10] of byte;
	got := 0;
	n := big 0;
	sh := 0;
	for(;;){
		if(got >= len hdr)
			return (nil, "hypercore: bad block frame");
		if(sys->read(fd, hdr[got:got+1], 1) != 1)
			return (nil, "hypercore: short block frame");
		c := int hdr[got];
		got++;
		n |= big (c & 16r7F) << sh;
		if((c & 16r80) == 0)
			break;
		sh += 7;
	}
	buf := array[int n] of byte;
	if(len buf > 0 && sys->read(fd, buf, len buf) != len buf)
		return (nil, "hypercore: short block");
	fd = nil;
	return (buf, nil);
}

Feed.signhead(f: self ref Feed): string
{
	if(f.secret == nil)
		return "hypercore: feed is not writable";
	th := treehash(f.roots);
	if(f.manifest != nil){
		# a v1 manifest feed: TREE || manifestHash || tree || len || fork,
		# wrapped in the multisig envelope hypercore writes.
		mh := manifesthash(f.manifest);
		msg := array[112] of byte;
		msg[0:] = treens();
		msg[32:] = mh;
		msg[64:] = th;
		msg[96:] = u64le(f.length);
		msg[104:] = u64le(f.fork);
		(inner, e) := sign(f.secret[0:32], msg);
		if(e != nil)
			return e;
		env := array[68] of byte;
		env[0] = byte 1;		# one proof
		env[1] = byte 0;		# signer 0
		env[2:] = inner;
		env[66] = byte 0;		# no patch
		env[67] = byte 0;		# no patch nodes
		f.signature = env;
	}else{
		(sig, e2) := sign(f.secret[0:32], treesignable(th, f.length, f.fork));
		if(e2 != nil)
			return e2;
		f.signature = sig;
	}
	head := cat(u64le(f.length) :: u64le(f.fork) :: f.signature :: nil);
	return writefile(f.dir + "/head", head);
}

Feed.headok(f: self ref Feed): string
{
	if(f.first > big 0)
		return "hypercore: a partial replica has no whole tree to check";
	if(f.signature == nil)
		return "hypercore: no signature";
	th := treehash(f.roots);
	if(f.manifest != nil){
		# a v1 manifest feed: the key is the manifest hash and a
		# declared signer signs TREE || manifestHash || tree || …
		(m, e) := manifestparse(f.manifest);
		if(e != nil)
			return e;
		if(m.quorum != 1 || m.signers == nil || tl m.signers != nil)
			return "hypercore: only single-signer manifests are checked";
		mh := manifesthash(f.manifest);
		if(!eq(mh, f.key))
			return "hypercore: manifest hash is not the feed key";
		(idx, inner, e2) := unwrap(f.signature);
		if(e2 != nil)
			return e2;
		if(idx != 0)
			return "hypercore: the signature is by signer " + string idx;
		msg := array[112] of byte;
		msg[0:] = treens();
		msg[32:] = mh;
		msg[64:] = th;
		msg[96:] = u64le(f.length);
		msg[104:] = u64le(f.fork);
		if(verify((hd m.signers).publickey, msg, inner))
			return nil;
		return "hypercore: head signature does not verify";
	}
	if(verify(f.key, treesignable(th, f.length, f.fork), f.signature))
		return nil;
	return "hypercore: head signature does not verify";
}

Feed.verify(f: self ref Feed): string
{
	if(f.first > big 0)
		return "hypercore: a partial replica cannot verify the whole tree";
	# every leaf and parent against the blocks
	for(i := big 0; i < f.length; i++){
		(d, e) := f.get(i);
		if(e != nil)
			return e;
		ln := f.nodes[int (big 2*i)];
		if(ln == nil)
			return "hypercore: leaf missing from the tree";
		h := datahash(d);
		if(!eq(h, ln.hash))
			return "hypercore: block " + string i + " does not hash to its leaf";
		if(ln.size != big len d)
			return "hypercore: block " + string i + " has the wrong size";
	}
	for(k := 0; k < len f.nodes; k++){
		n := f.nodes[k];
		if(n == nil || (n.index & big 1) == big 0)
			continue;
		(ai, bi) := children(n.index);
		a := f.nodes[int ai];
		b := f.nodes[int bi];
		if(a == nil || b == nil)
			return "hypercore: parent without children";
		h := parenthash(a, b);
		if(!eq(h, n.hash))
			return "hypercore: parent " + string n.index + " hashes wrong";
		if(n.size != a.size + b.size)
			return "hypercore: parent " + string n.index + " has the wrong size";
	}
	roots := fullroots(f.length);
	for(r := 0; r < len roots; r++){
		n := f.nodes[int roots[r]];
		if(n == nil)
			return "hypercore: a root is missing";
	}
	# the roots must cover every leaf exactly
	covered := big 0;
	for(l := f.roots; l != nil; l = tl l)
		covered += span((hd l).index);
	if(covered != f.length)
		return "hypercore: roots do not cover the leaves";
	return f.headok();
}

isroot(f: ref Feed, index: big): int
{
	for(l := f.roots; l != nil; l = tl l)
		if((hd l).index == index)
			return 1;
	return 0;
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

# proof returns the siblings from the block's leaf up to its root,
# deepest first.
Feed.proof(f: self ref Feed, i: big): (list of ref Node, string)
{
	if(i < big 0 || i >= f.length)
		return (nil, "hypercore: no such block");
	out: list of ref Node;
	idx := big 2*i;
	for(;;){
		if(isroot(f, idx))
			break;
		s := f.nodes[int sibling(idx)];
		if(s == nil)
			return (nil, "hypercore: the tree has no sibling");
		out = s :: out;
		idx = parent(idx);
	}
	# prepending walked up, so the list is shallowest first; proofs
	# are read from the leaf up
	rev: list of ref Node;
	for(; out != nil; out = tl out)
		rev = hd out :: rev;
	return (rev, nil);
}

Feed.verifyblock(f: self ref Feed, i: big, d: array of byte, proof: list of ref Node): string
{
	if(i < big 0 || i >= f.length)
		return "hypercore: block out of range";
	cur := ref Node(big 2*i, datahash(d), big len d);
	for(l := proof; l != nil; l = tl l)
		cur = ref Node(parent(cur.index), parenthash(cur, hd l), cur.size + (hd l).size);
	# the root it reached must be one of the feed's roots
	found := 0;
	for(r := f.roots; r != nil; r = tl r)
		if((hd r).index == cur.index && eq((hd r).hash, cur.hash))
			found = 1;
	if(!found)
		return "hypercore: proof does not reach a root";
	return f.headok();
}

Feed.truncate(f: self ref Feed, n: big): string
{
	if(f.first > big 0)
		return "hypercore: cannot truncate a partial replica";
	if(n < big 0 || n > f.length)
		return "hypercore: cannot truncate to " + string n;
	blocks := array[int n] of array of byte;
	for(i := big 0; i < n; i++){
		(d, e) := f.get(i);
		if(e != nil)
			return e;
		blocks[int i] = d;
	}
	f.length = big 0;
	f.byteLength = big 0;
	f.roots = nil;
	f.nodes = array[0] of ref Node;
	f.offsets = array[0] of big;
	if((e := writefile(f.dir + "/data", array[0] of byte)) != nil)
		return e;
	for(i = big 0; i < n; i++){
		(idx, e) := f.append(blocks[int i]);
		if(e != nil)
			return e;
	}
	f.fork++;
	return f.signhead();
}

Feed.close(f: self ref Feed)
{
	;
}

# --- the interop text form -----------------------------------------

savetext(f: ref Feed, path: string): string
{
	body := "key " + hex(f.key) + "\n";
	if(f.secret != nil)
		body += "secret " + hex(f.secret) + "\n";
	if(f.manifest != nil)
		body += "manifest " + hex(f.manifest) + "\n";
	body += "length " + string f.length + "\n";
	body += "fork " + string f.fork + "\n";
	if(f.first > big 0){
		body += "first " + string f.first + "\n";
		body += "base " + string f.base + "\n";
	}
	if(f.signature != nil)
		body += "signature " + hex(f.signature) + "\n";
	for(i := big 0; i < f.length; i++){
		(d, e) := f.get(i);
		if(e != nil)
			return e;
		body += "block " + string i + " " + hex(d) + "\n";
	}
	return writefile(path, array of byte body);
}

loadtext(dir: string, path: string): (ref Feed, string)
{
	(txt, e) := readfile(path);
	if(e != nil)
		return (nil, e);
	key: array of byte;
	sec: array of byte;
	man: array of byte;
	sig: array of byte;
	fork := big 0;
	first := big 0;
	base := big 0;
	blocks: array of array of byte;
	n := 0;
	s := string txt;
	while(len s > 0){
		i := 0;
		while(i < len s && s[i] != '\n')
			i++;
		line := s[0:i];
		if(i < len s)
			s = s[i+1:];
		else
			s = "";
		if(len line == 0)
			continue;
		v: string;
		if((v = field(line, "key ")) != nil)
			key = unhex(v);
		else if((v = field(line, "secret ")) != nil)
			sec = unhex(v);
		else if((v = field(line, "fork ")) != nil)
			fork = dec(v);
		else if((v = field(line, "first ")) != nil)
			first = dec(v);
		else if((v = field(line, "base ")) != nil)
			base = dec(v);
		else if((v = field(line, "signature ")) != nil)
			sig = unhex(v);
		else if((v = field(line, "manifest ")) != nil)
			man = unhex(v);
		else if((v = field(line, "block ")) != nil){
			j := 0;
			while(j < len v && v[j] != ' ')
				j++;
			d: array of byte;
			if(j >= len v)
				d = array[0] of byte;		# an empty block
			else
				d = unhex(v[j+1:]);
			if(d == nil)
				return (nil, "hypercore: bad block line");
			na := array[n + 1] of array of byte;
			na[0:] = blocks;
			na[n++] = d;
			blocks = na;
		}
	}
	if(key == nil || len key != 32)
		return (nil, "hypercore: no key in the dump");
	if((e = mkdir(dir)) != nil)
		return (nil, e);
	if((e = writefile(dir + "/key", key)) != nil)
		return (nil, e);
	if(sec != nil && (e = writefile(dir + "/secret", sec)) != nil)
		return (nil, e);
	if(man != nil && (e = writefile(dir + "/manifest", man)) != nil)
		return (nil, e);
	if(first > big 0){
		if((e = writefile(dir + "/first", u64le(first))) != nil)
			return (nil, e);
		if((e = writefile(dir + "/base", u64le(base))) != nil)
			return (nil, e);
	}
	# the data file is frames of varint(length) || block
	frames: list of array of byte;
	for(i := 0; i < len blocks; i++)
		frames = cat(varint(big len blocks[i]) :: blocks[i] :: nil) :: frames;
	ordered: list of array of byte;
	for(; frames != nil; frames = tl frames)
		ordered = hd frames :: ordered;
	data := cat(ordered);
	if((e = writefile(dir + "/data", data)) != nil)
		return (nil, e);
	f := ref Feed(dir, key, sec, man, first, base, big 0, fork, big 0, sig, nil,
		array[0] of ref Node, array[0] of big);
	f.length = first;
	off := 0;
	for(m := 0; m < len blocks; m++){
		if((e = remember(f, blocks[m], big off)) != nil)
			return (nil, e);
		off += len varint(big len blocks[m]) + len blocks[m];
	}
	if(sec != nil){
		if((e = f.signhead()) != nil)
			return (nil, e);
	}
	else if(sig != nil){
		head := cat(u64le(f.length) :: u64le(f.fork) :: sig :: nil);
		if((e = writefile(dir + "/head", head)) != nil)
			return (nil, e);
	}
	return (f, nil);
}
