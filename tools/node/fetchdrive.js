#!/usr/bin/env node
// fetchdrive.js - fetch a drive by its hyper:// key with the Node stack
// (hyperswarm + corestore + hyperdrive), then dump it for the Limbo side:
// both cores in the text form (manifest, signature, blocks), the root
// listing, and the files themselves.
//
//   node fetchdrive.js <64-hex-key> <outdir> [seconds]
const fs = require('fs')
const path = require('path')
const Hyperswarm = require('hyperswarm')
const Corestore = require('corestore')
const Hyperdrive = require('hyperdrive')
const b4a = require('b4a')
const crypto = require('hypercore-crypto')
const { encodeManifest } = require('hypercore/lib/verifier')

const keyHex = (process.argv[2] || '').replace(/^hyper:\/\//, '').replace(/\/$/, '')
const outdir = process.argv[3] || '/tmp/opencode/live'
const secs = Number(process.argv[4] || 90)

async function main () {
  if (!/^[0-9a-f]{64}$/i.test(keyHex)) throw new Error('not a 64-hex key')
  fs.rmSync(outdir, { recursive: true, force: true })
  fs.mkdirSync(outdir, { recursive: true })
  const store = new Corestore(outdir + '/store')
  const drive = new Hyperdrive(store, b4a.from(keyHex, 'hex'))
  await drive.ready()
  console.log('key     ', b4a.toString(drive.key, 'hex'))
  console.log('discovery', b4a.toString(drive.discoveryKey, 'hex'))

  const swarm = new Hyperswarm()
  swarm.on('connection', (c) => store.replicate(c))
  swarm.join(drive.discoveryKey, { server: false, client: true })

  const deadline = Date.now() + secs * 1000
  // wait until the metadata core knows a length
  while (Date.now() < deadline) {
    try { await drive.core.update({ wait: false }) } catch {}
    if (drive.core.length > 0 && drive.core.length === drive.core.state.length) break
    await new Promise((r) => setTimeout(r, 1000))
  }
  console.log('peers   ', swarm.peers ? swarm.peers.size : '?', 'meta length', drive.core.length)
  if (drive.core.length === 0) {
    await swarm.destroy(); await drive.close()
    throw new Error('no peer answered within ' + secs + 's')
  }

  const list = []
  for await (const e of drive.list('/')) list.push(e.key)
  list.sort()
  fs.writeFileSync(outdir + '/expect.txt', list.join('\n') + '\n')
  console.log('entries ', list.length)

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
      if (blk === null) throw new Error('block ' + i + ' of ' + name + ' not available')
      lines.push('block ' + i + ' ' + b4a.toString(blk, 'hex'))
    }
    fs.writeFileSync(outdir + '/' + name + '.txt', lines.join('\n') + '\n')
    console.log(name, 'blocks', st.length, 'bytes', st.byteLength
      ? st.byteLength : '(?)')
  }

  // reading each file pulls its blob blocks; a file whose blocks were
  // pruned never answers, so a read is given a deadline and skipped
  const filesdir = outdir + '/files'
  fs.mkdirSync(filesdir, { recursive: true })
  let total = 0
  let skipped = 0
  let done = 0
  for (const key of list) {
    let data
    try {
      data = await Promise.race([
        drive.get(key),
        new Promise((resolve) => setTimeout(() => resolve(null), 20000))
      ])
    } catch (e) { data = null }
    if (data === null) {
      console.log('skip    ', key, '(no block within 20s)')
      skipped++
      continue
    }
    const name = filesdir + key
    fs.mkdirSync(path.dirname(name), { recursive: true })
    fs.writeFileSync(name, data)
    total += data.length
    if (++done % 10 === 0) console.log('read    ', done, 'files')
  }
  console.log('files   ', list.length, 'bytes', total, 'skipped', skipped)

  await dump('meta', drive.core)
  await dump('blobs', drive.blobs.core)

  await swarm.destroy()
  await drive.close()
  console.log('done')
}

main().catch((e) => { console.error('FETCH FAILED:', e.message); process.exit(1) })
