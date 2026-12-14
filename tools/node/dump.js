#!/usr/bin/env node
// dump.js - write the hypercore test vector: a feed as text, the way
// the Limbo side reads it, plus the tree nodes it should rebuild.
//
//   node dump.js <out.txt> [seedhex]
//
// The key pair comes from a fixed seed so the signature is stable.
const b4a = require('b4a')
const crypto = require('hypercore-crypto')
const flat = require('flat-tree')

const out = process.argv[2] || 'feed.txt'
const seedHex = process.argv[3] || '07'.repeat(32)
const blocks = ['hello', 'world', 'hypercore', 'in', 'limbo', '!!!'].map((s) => b4a.from(s))

function build (blocks) {
  const roots = []
  const nodes = []
  for (let i = 0; i < blocks.length; i++) {
    const leaf = { index: 2 * i, hash: crypto.data(blocks[i]), size: blocks[i].byteLength }
    nodes.push(leaf)
    roots.push(leaf)
    while (roots.length > 1) {
      const a = roots[roots.length - 1]
      const b = roots[roots.length - 2]
      if (flat.sibling(a.index) !== b.index) break
      const p = { index: flat.parent(a.index), hash: crypto.parent(b, a), size: a.size + b.size }
      nodes.push(p)
      roots.pop()
      roots.pop()
      roots.push(p)
    }
  }
  return { roots, nodes }
}

// The compat signable hypercore 11 signs: TREE || treeHash || length || fork.
function signableCompat (treeHash, length, fork) {
  const tree = crypto.namespace('hypercore', 6)[0]
  const buf = b4a.alloc(80)
  tree.copy(buf, 0)
  treeHash.copy(buf, 32)
  buf.writeBigUInt64LE(BigInt(length), 64)
  buf.writeBigUInt64LE(BigInt(fork), 72)
  return buf
}

const kp = crypto.keyPair(b4a.from(seedHex, 'hex'))
const { roots, nodes } = build(blocks)
const treeHash = crypto.tree(roots)
const sig = crypto.sign(signableCompat(treeHash, blocks.length, 0), kp.secretKey)

const lines = []
lines.push('key ' + b4a.toString(kp.publicKey, 'hex'))
lines.push('secret ' + b4a.toString(kp.secretKey, 'hex'))
lines.push('length ' + blocks.length)
lines.push('fork 0')
lines.push('signature ' + b4a.toString(sig, 'hex'))
lines.push('treehash ' + b4a.toString(treeHash, 'hex'))
lines.push('discovery ' + b4a.toString(crypto.discoveryKey(kp.publicKey), 'hex'))
for (let i = 0; i < blocks.length; i++) lines.push('block ' + i + ' ' + b4a.toString(blocks[i], 'hex'))
for (const n of nodes) lines.push('node ' + n.index + ' ' + b4a.toString(n.hash, 'hex') + ' ' + n.size)
require('fs').writeFileSync(out, lines.join('\n') + '\n')
console.log(lines.slice(0, 7).join('\n'))
