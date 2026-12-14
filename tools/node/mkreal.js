#!/usr/bin/env node
// mkreal.js - a feed made by hypercore itself, dumped for the Limbo side.
//
// hypercore 11 makes every writable core a v1 manifest feed: the feed
// key is the manifest hash, a declared Ed25519 signer signs
// TREE || manifestHash || treeHash || length || fork, and the
// signature is a multisig envelope.  This is the "typical" feed the
// Limbo reader must verify, not the older compat form.
//
//   node mkreal.js <out.txt> [blocks] [seedhex]
const fs = require('fs')
const Hypercore = require('hypercore')
const crypto = require('hypercore-crypto')
const b4a = require('b4a')
const { encodeManifest } = require('hypercore/lib/verifier')

const out = process.argv[2] || 'real.txt'
const nblocks = Number(process.argv[3] || 12)
const seedHex = process.argv[4] || '11'.repeat(32)

async function main () {
  const dir = '/tmp/opencode/hyp/real-' + process.pid
  fs.rmSync(dir, { recursive: true, force: true })
  const kp = crypto.keyPair(b4a.from(seedHex, 'hex'))
  const feed = new Hypercore(dir, { keyPair: kp })
  await feed.ready()

  const sizes = [0, 1, 2, 3, 5, 8, 13, 21, 34, 55, 89, 0, 1024, 4097]
  const blocks = []
  for (let i = 0; i < nblocks; i++) {
    const size = sizes[i % sizes.length]
    const b = b4a.alloc(size)
    for (let k = 0; k < size; k++) b[k] = (i * 31 + k * 7 + 3) % 251
    blocks.push(b)
    await feed.append(b)
  }
  // a fork: cut it back and append again, so fork is not zero
  if (nblocks >= 6) {
    await feed.truncate(nblocks - 2)
    await feed.append(b4a.from('after a truncation'))
    blocks.length = nblocks - 2
    blocks.push(b4a.from('after a truncation'))
  }

  const st = feed.state
  const lines = []
  lines.push('key ' + b4a.toString(feed.key, 'hex'))
  lines.push('manifest ' + b4a.toString(encodeManifest(feed.core.manifest), 'hex'))
  lines.push('signature ' + b4a.toString(st.signature, 'hex'))
  lines.push('length ' + st.length)
  lines.push('fork ' + st.fork)
  lines.push('treehash ' + b4a.toString(crypto.tree(st.roots), 'hex'))
  lines.push('discovery ' + b4a.toString(crypto.discoveryKey(feed.key), 'hex'))
  for (let i = 0; i < st.length; i++) {
    const b = await feed.get(i)
    lines.push('block ' + i + ' ' + b4a.toString(b, 'hex'))
  }
  fs.writeFileSync(out, lines.join('\n') + '\n')
  console.log('feed', b4a.toString(feed.key, 'hex'))
  console.log('length', st.length, 'fork', st.fork, 'siglen', st.signature.length)
  await feed.close()
}

main().catch((e) => { console.error(e); process.exit(1) })
