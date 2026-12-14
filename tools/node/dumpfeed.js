#!/usr/bin/env node
// dumpfeed.js - write one core of a fetched drive in the native layout
// the Limbo side reads (key, manifest, head, data frames), so a large
// blob core need not go through 80 MB of hex.
//
//   node dumpfeed.js <store-dir> <keyhex> <outdir>
const fs = require('fs')
const Corestore = require('corestore')
const Hypercore = require('hypercore')
const b4a = require('b4a')
const { encodeManifest } = require('hypercore/lib/verifier')

const storeDir = process.argv[2]
const keyHex = process.argv[3]
const outdir = process.argv[4]

function varint (n) {
  const out = []
  let v = BigInt(n)
  for (;;) {
    let c = Number(v & 0x7fn)
    v >>= 7n
    if (v !== 0n) c |= 0x80
    out.push(c)
    if (v === 0n) break
  }
  return Buffer.from(out)
}

async function main () {
  const store = new Corestore(storeDir)
  const core = store.get({ key: b4a.from(keyHex, 'hex') })
  await core.ready()
  const st = core.state
  fs.mkdirSync(outdir, { recursive: true })
  fs.writeFileSync(outdir + '/key', core.key)
  fs.writeFileSync(outdir + '/manifest', encodeManifest(core.core.manifest))
  const head = Buffer.alloc(16 + st.signature.length)
  head.writeBigUInt64LE(BigInt(st.length), 0)
  head.writeBigUInt64LE(BigInt(st.fork), 8)
  st.signature.copy(head, 16)
  fs.writeFileSync(outdir + '/head', head)
  const fd = fs.openSync(outdir + '/data', 'w')
  for (let i = 0; i < st.length; i++) {
    const b = await core.get(i)
    if (b === null) throw new Error('block ' + i + ' missing')
    fs.writeSync(fd, varint(b.length))
    fs.writeSync(fd, b)
  }
  fs.closeSync(fd)
  console.log(outdir, 'blocks', st.length, 'bytes', st.byteLength)
  await core.close()
}
main().catch((e) => { console.error('DUMP FAILED:', e.message); process.exit(1) })
