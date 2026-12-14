#!/usr/bin/env node
// verify.js - verify a feed dump written by the Limbo side with
// hypercore itself: its Verifier for the signed head, and
// hypercore-crypto for the Merkle tree.
//
//   node verify.js <dump.txt>
const fs = require('fs')
const b4a = require('b4a')
const crypto = require('hypercore-crypto')
const Verifier = require('hypercore/lib/verifier')
const { MerkleTreeBatch } = require('hypercore/lib/merkle-tree')
const flat = require('flat-tree')

const text = fs.readFileSync(process.argv[2] || 'feed.txt', 'utf8')
const f = { blocks: [] }
for (const line of text.split('\n')) {
  if (!line) continue
  const sp = line.indexOf(' ')
  const k = line.slice(0, sp)
  const v = line.slice(sp + 1)
  if (k === 'key') f.key = b4a.from(v, 'hex')
  else if (k === 'secret') f.secret = b4a.from(v, 'hex')
  else if (k === 'manifest') f.manifest = b4a.from(v, 'hex')
  else if (k === 'length') f.length = Number(v)
  else if (k === 'fork') f.fork = Number(v)
  else if (k === 'signature') f.signature = b4a.from(v, 'hex')
  else if (k === 'treehash') f.treehash = b4a.from(v, 'hex')
  else if (k === 'block') f.blocks.push(b4a.from(v.slice(v.indexOf(' ') + 1), 'hex'))
}

function fail (msg) { console.error('FAIL ' + msg); process.exit(1) }

if (!f.key || f.key.length !== 32) fail('key')
if (f.blocks.length !== f.length) fail('length mismatch')

// rebuild the tree from the blocks, as a peer would
const roots = []
let byteLength = 0
for (let i = 0; i < f.blocks.length; i++) {
  byteLength += f.blocks[i].byteLength
  let node = { index: 2 * i, hash: crypto.data(f.blocks[i]), size: f.blocks[i].byteLength }
  roots.push(node)
  while (roots.length > 1) {
    const a = roots[roots.length - 1]
    const b = roots[roots.length - 2]
    if (flat.sibling(a.index) !== b.index) break
    const p = { index: flat.parent(a.index), hash: crypto.parent(b, a), size: a.size + b.size }
    roots.pop(); roots.pop(); roots.push(p)
  }
}

const treeHash = crypto.tree(roots)
if (f.treehash && !b4a.equals(treeHash, f.treehash)) fail('tree hash')

const batch = new MerkleTreeBatch({
  fork: f.fork,
  roots,
  length: f.length,
  byteLength,
  signature: f.signature,
  storage: null
})

if (f.manifest) {
  // a v1 manifest feed: hypercore's own verifier inflates the multisig
  // envelope and checks the signer's Ed25519 signature over
  // TREE || manifestHash || treeHash || length || fork
  const manifest = Verifier.decodeManifest(f.manifest)
  const mh = Verifier.manifestHash(manifest)
  if (!b4a.equals(mh, f.key)) fail('manifest hash is not the feed key')
  const verifier = new Verifier(mh, manifest)
  if (verifier.compat) fail('manifest feed treated as compat')
  if (!verifier.verify(batch, f.signature)) fail('head signature (manifest)')
  console.log('ok   ' + f.length + ' blocks, manifest feed, head verified by hypercore/' +
    'Verifier (tree hash ' + b4a.toString(treeHash, 'hex').slice(0, 16) + '…)')
} else {
  // an older compat feed: key is the signer, bare 64-byte signature
  const manifest = Verifier.defaultSignerManifest(f.key)
  const verifier = new Verifier(f.key, manifest)
  if (!verifier.verify(batch, f.signature)) fail('head signature (compat)')
  console.log('ok   ' + f.length + ' blocks, compat feed, head verified by hypercore/' +
    'Verifier (tree hash ' + b4a.toString(treeHash, 'hex').slice(0, 16) + '…)')
}
