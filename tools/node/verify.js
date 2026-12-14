#!/usr/bin/env node
// verify.js - verify a feed dump written by the Limbo side, the way a
// peer would: recompute every leaf and parent, the tree hash, and the
// head signature, then check the secret key belongs to the public key.
//
//   node verify.js <dump.txt>
const fs = require('fs')
const b4a = require('b4a')
const crypto = require('hypercore-crypto')
const sodium = require('sodium-universal')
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
  else if (k === 'length') f.length = Number(v)
  else if (k === 'fork') f.fork = Number(v)
  else if (k === 'signature') f.signature = b4a.from(v, 'hex')
  else if (k === 'treehash') f.treehash = b4a.from(v, 'hex')
  else if (k === 'block') f.blocks.push(b4a.from(v.slice(v.indexOf(' ') + 1), 'hex'))
}

function fail (msg) { console.error('FAIL ' + msg); process.exit(1) }

if (!f.key || f.key.length !== 32) fail('key')
if (!f.secret || f.secret.length !== 64) fail('secret')
if (f.blocks.length !== f.length) fail('length ' + f.length + ' but ' + f.blocks.length + ' blocks')

// the secret key is seed || public key, as sodium keeps it
const pk = b4a.alloc(32)
sodium.crypto_sign_ed25519_sk_to_pk(pk, f.secret)
if (!b4a.equals(pk, f.key)) fail('public key does not belong to the secret key')

// rebuild the tree
const roots = []
for (let i = 0; i < f.blocks.length; i++) {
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

const tree = crypto.namespace('hypercore', 6)[0]
const msg = b4a.alloc(80)
tree.copy(msg, 0)
treeHash.copy(msg, 32)
msg.writeBigUInt64LE(BigInt(f.length), 64)
msg.writeBigUInt64LE(BigInt(f.fork), 72)

if (!sodium.crypto_sign_verify_detached(f.signature, msg, f.key)) fail('head signature')

console.log('ok   ' + f.length + ' blocks, tree hash ' + b4a.toString(treeHash, 'hex') +
  ', signature verifies with hypercore-crypto')
