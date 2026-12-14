#!/usr/bin/env node
// dumpdrive.js - open a fetched drive and write both of its cores in
// the native layout the Limbo side reads.  Opening through the drive
// matters: the blob core is a manifest core derived from the drive's
// own manifest, so a bare session by key cannot read its blocks.
//
//   node dumpdrive.js <store-dir> <metakey-hex> <outdir>
const fs = require('fs')
const Corestore = require('corestore')
const Hyperdrive = require('hyperdrive')
const b4a = require('b4a')
const { encodeManifest } = require('hypercore/lib/verifier')

const storeDir = process.argv[2]
const metaKey = process.argv[3]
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

async function dump (core, dir) {
  await core.ready()
  const st = core.state
  fs.mkdirSync(dir, { recursive: true })
  fs.writeFileSync(dir + '/key', core.key)
  fs.writeFileSync(dir + '/manifest', encodeManifest(core.core.manifest))
  const head = Buffer.alloc(16 + st.signature.length)
  head.writeBigUInt64LE(BigInt(st.length), 0)
  head.writeBigUInt64LE(BigInt(st.fork), 8)
  st.signature.copy(head, 16)
  fs.writeFileSync(dir + '/head', head)
  const fd = fs.openSync(dir + '/data', 'w')
  let bytes = 0
  for (let i = 0; i < st.length; i++) {
    if (i % 100 === 0) console.log(dir, 'at', i)
    const b = await core.get(i)
    if (b === null) throw new Error('block ' + i + ' of ' + dir + ' missing')
    fs.writeSync(fd, varint(b.length))
    fs.writeSync(fd, b)
    bytes += b.length
  }
  fs.closeSync(fd)
  console.log(dir, 'blocks', st.length, 'bytes', bytes)
}

async function main () {
  const store = new Corestore(storeDir)
  const drive = new Hyperdrive(store, b4a.from(metaKey, 'hex'))
  await drive.ready()
  await dump(drive.core, outdir + '/meta')
  await dump(drive.blobs.core, outdir + '/blobs')
  await drive.close()
  process.exit(0)
}
main().catch((e) => { console.error('DUMP FAILED:', e.message); process.exit(1) })
