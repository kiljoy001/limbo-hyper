#!/usr/bin/env node
// mkhdrive.js - a Hyperdrive with real shape: several directories,
// files of assorted sizes (including empty and one that spans blob
// blocks), dumped as two feeds the Limbo side can verify, plus the
// files themselves for a byte comparison.
const fs = require('fs')
const path = require('path')
const Hyperdrive = require('hyperdrive')
const Corestore = require('corestore')
const crypto = require('hypercore-crypto')
const b4a = require('b4a')
const { encodeManifest } = require('hypercore/lib/verifier')

const FILES = 24

async function main () {
  const dir = '/tmp/opencode/hdrive'
  fs.rmSync(dir, { recursive: true, force: true })
  const kp = crypto.keyPair(b4a.alloc(32, 11))
  const store = new Corestore(dir)
  const drive = new Hyperdrive(store, kp)
  await drive.ready()

  const paths = []
  for (let i = 0; i < FILES; i++) {
    const d = 'dir' + (i % 4)
    const sub = i % 5 === 0 ? '/nested/deeper' : ''
    paths.push('/' + d + sub + '/file' + String(i).padStart(2, '0') + '.bin')
  }
  const sizes = [0, 1, 2, 100, 4096, 65535, 65536, 65537, 200 * 1024]
  const contents = new Map()
  for (let i = 0; i < paths.length; i++) {
    const size = sizes[i % sizes.length]
    const b = b4a.alloc(size)
    for (let k = 0; k < size; k++) b[k] = (i * 37 + k * 11 + 5) % 251
    contents.set(paths[i], b)
    await drive.put(paths[i], b)
  }
  // a nested empty directory and a symlink, which a reader may meet
  await drive.put('/empty-dir/.keep', b4a.from(''))
  await drive.symlink('/link-to-hello', '/dir0/file00.bin')

  const list = []
  for await (const e of drive.list('/')) list.push(e.key)
  list.sort()

  async function dump (name, core) {
    const st = core.state
    const lines = []
    lines.push('key ' + b4a.toString(core.key, 'hex'))
    lines.push('manifest ' + b4a.toString(encodeManifest(core.core.manifest), 'hex'))
    lines.push('signature ' + b4a.toString(st.signature, 'hex'))
    lines.push('length ' + st.length)
    lines.push('fork ' + st.fork)
    lines.push('treehash ' + b4a.toString(crypto.tree(st.roots), 'hex'))
    for (let i = 0; i < st.length; i++) {
      const blk = await core.get(i)
      lines.push('block ' + i + ' ' + b4a.toString(blk, 'hex'))
    }
    fs.writeFileSync(name, lines.join('\n') + '\n')
    return st
  }
  const mst = await dump('/tmp/opencode/hdrive-meta.txt', drive.core)
  const bst = await dump('/tmp/opencode/hdrive-blobs.txt', drive.blobs.core)

  fs.writeFileSync('/tmp/opencode/hdrive-expect.txt', list.join('\n') + '\n')

  const outdir = '/tmp/opencode/hdrive-files'
  fs.rmSync(outdir, { recursive: true, force: true })
  for (const key of list) {
    const data = await drive.get(key)
    if (data === null) continue
    const name = outdir + key
    fs.mkdirSync(path.dirname(name), { recursive: true })
    fs.writeFileSync(name, data)
  }
  console.log('meta blocks', mst.length, 'blob blocks', bst.length, 'entries', list.length)
  await drive.close()
}
main().catch((e) => { console.error(e); process.exit(1) })
