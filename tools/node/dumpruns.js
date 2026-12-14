const fs = require('fs')
const Corestore = require('corestore')
const Hyperdrive = require('hyperdrive')
const Hyperbee = require('hyperbee')
const b4a = require('b4a')
const { encodeManifest } = require('hypercore/lib/verifier')

function varint (n) { const o=[]; let v=BigInt(n); for(;;){let c=Number(v&0x7fn); v>>=7n; if(v)c|=0x80; o.push(c); if(!v)break} return Buffer.from(o) }

async function main () {
  const store = new Corestore('/tmp/opencode/live2/store')
  const drive = new Hyperdrive(store, b4a.from(process.argv[2], 'hex'))
  await drive.ready()
  const out = process.argv[3]
  const c = drive.blobs.core
  const n = Number(c.length)

  const present = []
  for (let i = 0; i < n; i++) present.push(await c.has(i))
  const runs = []
  for (let i = 0; i < n; i++) {
    if (!present[i]) continue
    let j = i
    while (j + 1 < n && present[j + 1]) j++
    runs.push([i, j])
    i = j
  }
  console.log('runs', JSON.stringify(runs))

  // entries and their blob ranges
  const bee = new Hyperbee(drive.core, { keyEncoding: 'utf-8', valueEncoding: 'utf-8' })
  await bee.ready()
  const entries = []
  for await (const { key, value } of bee.createReadStream()) {
    const e = JSON.parse(value)
    entries.push({ key, blob: e.blob })
  }

  fs.mkdirSync(out, { recursive: true })
  for (const [a, b] of runs) {
    const dir = out + '/run-' + a + '-' + b
    fs.mkdirSync(dir, { recursive: true })
    fs.writeFileSync(dir + '/key', c.key)
    fs.writeFileSync(dir + '/manifest', encodeManifest(c.core.manifest))
    const head = Buffer.alloc(16 + c.state.signature.length)
    head.writeBigUInt64LE(BigInt(c.state.length), 0)
    head.writeBigUInt64LE(BigInt(c.state.fork), 8)
    c.state.signature.copy(head, 16)
    fs.writeFileSync(dir + '/head', head)

    // place the run: find an entry in it, seek its byteOffset
    let base = null
    for (const e of entries) {
      if (!e.blob || e.blob.blockLength === 0) continue
      if (e.blob.blockOffset < a || e.blob.blockOffset > b) continue
      const [idx, off] = await c.seek(e.blob.byteOffset)
      let start = e.blob.byteOffset - off // global start of block idx
      for (let k = idx - 1; k >= a; k--) {
        const blk = await c.get(k, { wait: false })
        if (!blk) throw new Error('unexpected missing ' + k)
        start -= blk.length
      }
      base = start
      break
    }
    if (base === null) continue
    const fb = Buffer.alloc(8); fb.writeBigUInt64LE(BigInt(a), 0)
    fs.writeFileSync(dir + '/first', fb)
    const bb = Buffer.alloc(8); bb.writeBigUInt64LE(BigInt(base), 0)
    fs.writeFileSync(dir + '/base', bb)
    const fd = fs.openSync(dir + '/data', 'w')
    let bytes = 0
    for (let i = a; i <= b; i++) {
      const blk = await c.get(i)
      if (!blk) throw new Error('block ' + i + ' missing')
      fs.writeSync(fd, varint(blk.length)); fs.writeSync(fd, blk); bytes += blk.length
    }
    fs.closeSync(fd)
    const files = entries.filter((e) => {
      const bl = e.blob
      if (!bl) return false
      if (bl.byteLength === 0) return false
      return bl.blockOffset >= a && bl.blockOffset + Math.max(bl.blockLength, 1) - 1 <= b
    }).map((e) => e.key.slice(6))
    // the bee keys are "files\0/path"; the drive's paths are the part after
    fs.writeFileSync(dir + '/files.txt', files.join('\n') + '\n')
    console.log(dir, 'blocks', b - a + 1, 'bytes', bytes, 'base', base.toString(), 'files', files.length)
  }
  await drive.close()
  process.exit(0)
}
main().catch((e) => { console.error('FAILED:', e.message); process.exit(1) })
