implement Blake2b;

#
# blake2b: BLAKE2b over Limbo's 64-bit big, with the sign-extension of
# >> masked away in the rotations.
#

include "sys.m";
	sys: Sys;

include "blake2b.m";

sigmake(): array of array of int
{
	return array[] of {
		array[] of { 0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15 },
		array[] of { 14, 10, 4, 8, 9, 15, 13, 6, 1, 12, 0, 2, 11, 7, 5, 3 },
		array[] of { 11, 8, 12, 0, 5, 2, 15, 13, 10, 14, 3, 6, 7, 1, 9, 4 },
		array[] of { 7, 9, 3, 1, 13, 12, 11, 14, 2, 6, 5, 10, 4, 0, 15, 8 },
		array[] of { 9, 0, 5, 7, 2, 4, 10, 15, 14, 1, 11, 12, 6, 8, 3, 13 },
		array[] of { 2, 12, 6, 10, 0, 11, 8, 3, 4, 13, 7, 5, 15, 14, 1, 9 },
		array[] of { 12, 5, 1, 15, 14, 13, 4, 10, 0, 7, 6, 3, 9, 2, 8, 11 },
		array[] of { 13, 11, 7, 14, 12, 1, 3, 9, 5, 0, 15, 4, 8, 6, 2, 10 },
		array[] of { 6, 15, 14, 9, 11, 3, 0, 8, 12, 2, 13, 7, 1, 4, 10, 5 },
		array[] of { 10, 2, 8, 4, 7, 6, 1, 5, 15, 11, 9, 14, 3, 12, 13, 0 },
		array[] of { 0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15 },
		array[] of { 14, 10, 4, 8, 9, 15, 13, 6, 1, 12, 0, 2, 11, 7, 5, 3 }
	};
}

iv(): array of big
{
	return array[] of {
		big 16r6A09E667F3BCC908, big 16rBB67AE8584CAA73B,
		big 16r3C6EF372FE94F82B, big 16rA54FF53A5F1D36F1,
		big 16r510E527FADE682D1, big 16r9B05688C2B3E6C1F,
		big 16r1F83D9ABFB41BD6B, big 16r5BE0CD19137E2179
	};
}

sig: array of array of int;

init(outlen: int): ref State
{
	if(sig == nil)
		sig = sigmake();
	if(outlen <= 0 || outlen > MaxOut)
		outlen = 32;
	h := iv();
	h[0] = h[0] ^ big 16r01010000 ^ big outlen;
	return ref State(h, big 0, array[BlockSize] of byte, 0, outlen);
}

initkey(outlen: int, key: array of byte): ref State
{
	s := init(outlen);
	if(key == nil || len key == 0)
		return s;
	if(len key > 64)
		return s;
	s.h[0] = s.h[0] ^ big (len key << 8);
	# the key block is one full block, compressed before any data
	for(i := 0; i < len key; i++)
		s.buf[i] = key[i];
	s.buflen = BlockSize;
	s.t = big BlockSize;
	compress(s, 0);
	s.buflen = 0;
	return s;
}

State.update(s: self ref State, d: array of byte): int
{
	n := 0;
	while(n < len d){
		take := BlockSize - s.buflen;
		if(take > len d - n)
			take = len d - n;
		s.buf[s.buflen:] = d[n:n+take];
		s.buflen += take;
		n += take;
		# a full buffer is only compressed when more data follows:
		# the last block is the one final() sets the final flag on,
		# even when the message is an exact multiple of the block size.
		if(s.buflen == BlockSize && n < len d){
			s.t += big BlockSize;
			compress(s, 0);
			s.buflen = 0;
		}
	}
	return 0;
}

State.final(s: self ref State): array of byte
{
	s.t += big s.buflen;
	for(i := s.buflen; i < BlockSize; i++)
		s.buf[i] = byte 0;
	compress(s, 1);
	out := array[s.outlen] of byte;
	for(k := 0; k*8 < s.outlen && k < 8; k++){
		w := s.h[k];
		for(j := 0; j < 8 && k*8+j < s.outlen; j++)
			out[k*8+j] = byte ((w >> (8*j)) & big 16rFF);
	}
	return out;
}

compress(s: ref State, last: int)
{
	m := array[16] of big;
	for(i := 0; i < 16; i++){
		w := big 0;
		for(j := 7; j >= 0; j--)
			w = (w << 8) | big int s.buf[i*8+j];
		m[i] = w;
	}
	v := array[16] of big;
	for(k := 0; k < 8; k++){
		v[k] = s.h[k];
		v[k+8] = iv()[k];
	}
	v[12] = v[12] ^ s.t;
	if(last)
		v[14] = v[14] ^ big 16rFFFFFFFFFFFFFFFF;
	for(r := 0; r < 12; r++){
		row := sig[r];
		g(v, 0, 4, 8, 12, m[row[0]], m[row[1]]);
		g(v, 1, 5, 9, 13, m[row[2]], m[row[3]]);
		g(v, 2, 6, 10, 14, m[row[4]], m[row[5]]);
		g(v, 3, 7, 11, 15, m[row[6]], m[row[7]]);
		g(v, 0, 5, 10, 15, m[row[8]], m[row[9]]);
		g(v, 1, 6, 11, 12, m[row[10]], m[row[11]]);
		g(v, 2, 7, 8, 13, m[row[12]], m[row[13]]);
		g(v, 3, 4, 9, 14, m[row[14]], m[row[15]]);
	}
	for(q := 0; q < 8; q++)
		s.h[q] = s.h[q] ^ v[q] ^ v[q+8];
}

ror(x: big, n: int): big
{
	mask := (big 1 << (64-n)) - big 1;
	return ((x >> n) & mask) | (x << (64-n));
}

g(v: array of big, a, b, c, d: int, x, y: big)
{
	v[a] = v[a] + v[b] + x;
	v[d] = ror(v[d] ^ v[a], 32);
	v[c] = v[c] + v[d];
	v[b] = ror(v[b] ^ v[c], 24);
	v[a] = v[a] + v[b] + y;
	v[d] = ror(v[d] ^ v[a], 16);
	v[c] = v[c] + v[d];
	v[b] = ror(v[b] ^ v[c], 63);
}

sum(d: array of byte, outlen: int): array of byte
{
	s := init(outlen);
	s.update(d);
	return s.final();
}

sumkey(key: array of byte, d: array of byte, outlen: int): array of byte
{
	s := initkey(outlen, key);
	s.update(d);
	return s.final();
}
