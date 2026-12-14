implement Blake2bTest;

include "sys.m";
	sys: Sys;

include "draw.m";

include "testing.m";
	testing: Testing;
	T: import testing;

include "blake2b.m";
	b2: Blake2b;
	State: import b2;

Blake2bTest: module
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
	b2 = load Blake2b Blake2b->PATH;
	if(b2 == nil)
		raise "fail:cannot load blake2b";

	t := testing->newT("blake2b");

	# RFC 7693 and the BLAKE2 reference vectors
	t.assertseq(hex(b2->sum(array[0] of byte, 32)),
		"0e5751c026e543b2e8ab2eb06099daa1d1e5df47778f7787faab45cdf12fe3a8", "empty, 32 bytes");
	t.assertseq(hex(b2->sum(array of byte "abc", 32)),
		"bddd813c634239723171ef3fee98579b94964e3bb1cb3e427262c8c068d52319", "abc, 32 bytes");
	t.assertseq(hex(b2->sum(array of byte "abc", 64)),
		"ba80a53f981c4d0d6a2797b69f12f6e94c212f14685ac4b74b12bb6fdbffa2d1"+
		"7d87c5392aab792dc252d5de4533cc9518d38aa8dbf1925ab92386edd4009923", "abc, 64 bytes");

	# keyed, as libsodium's generichash: the hypercore discovery key
	key := array[32] of byte;
	for(i := 0; i < 32; i++)
		key[i] = byte 7;
	t.assertseq(hex(b2->sumkey(key, array of byte "hypercore", 32)),
		"756b62ece5e350cafb254c479876815bfa735d12e8a866d09faf87bdec6305d7",
		"keyed hypercore");
	t.assertseq(hex(b2->sumkey(key, array of byte "abc", 64)),
		"96372a00888f9df940d2be69629c8ab771965a5b0ace1bcbd30df2ae569e6125"+
		"263d78949c9c731c3556e89fafb612d4ab34ea72332a27fd86fdfaccefef398c",
		"keyed abc, 64 bytes");

	# a block boundary: 128 bytes is one compression, 129 is two
	data := array[129] of byte;
	for(i = 0; i < len data; i++)
		data[i] = byte i;
	s := b2->init(32);
	s.update(data[0:128]);
	s.update(data[128:]);
	t.assertseq(hex(s.final()), hex(b2->sum(data, 32)), "split update matches one shot");

	finish(t);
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
	raise "fail:blake2b tests failed";
}
