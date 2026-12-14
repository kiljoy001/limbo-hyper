#!/usr/bin/env node
// mkhdrive.js - a Hyperdrive with a directory, a small file, a file
// that crosses a blob block, and an empty file; dump both cores in the
// text form the Limbo side reads.
const Hyperdrive = require('hyperdrive')
const Corestore = require('corestore')
const crypto = require('hypercore-crypto')
const b4a = require('b4a')
const fs = require('fs')

async function main () {
  const dir = '/tmp/opencode/hdrive'
  fs.rmSync(dir, { recursive: true, force: true })
  const kp = crypto.keyPair(b4a.alloc(32, 11))
  const store = new Corestore(dir)
  const drive = new Hyperdrive(store, kp)
  await drive.ready()

  await drive.put('/hello.txt', b4a.from('hello from a hyperdrive\n'))
  await drive.put('/dir/a.txt', b4a.from('a\n'))
  await drive.put('/dir/b.txt', b4a.from('b\n'))
  await drive.put('/empty', b4a.from(''))
  const big = b4a.alloc(100 * 1024, 0)
  for (let i = 0; i < big.length; i++) big[i] = (i * 7 + 3) % 251
  await drive.put('/big.bin', big)

  const list = []
  for await (const e of drive.list('/')) list.push(e.key)
  list.sort()

  async function dump (name, core) {
    const lines = []
    lines.push('key ' + b4a.toString(core.key, 'hex'))
    lines.push('length ' + core.length)
    for (let i = 0; i < core.length; i++) {
      const blk = await core.get(i)
      lines.push('block ' + i + ' ' + b4a.toString(blk, 'hex'))
    }
    fs.writeFileSync(name, lines.join('\n') + '\n')
  }
  await dump('/tmp/opencode/hdrive-meta.txt', drive.core)
  await dump('/tmp/opencode/hdrive-blobs.txt', drive.blobs.core)
  fs.writeFileSync('/tmp/opencode/hdrive-expect.txt', list.join('\n') + '\n')
  // also the files themselves, for a byte comparison
  const outdir = '/tmp/opencode/hdrive-files'
  fs.rmSync(outdir, { recursive: true, force: true })
  for (const key of list) {
    const data = await drive.get(key)
    const name = outdir + key
    fs.mkdirSync(require('path').dirname(name), { recursive: true })
    fs.writeFileSync(name, data)
  }
  console.log('meta blocks', drive.core.length, 'blob blocks', drive.blobs.core.length)
  console.log('entries', JSON.stringify(list))
  await drive.close()
}
main().catch((e) => { console.error(e); process.exit(1) })
