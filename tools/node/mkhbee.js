#!/usr/bin/env node
// mkhbee.js - a Hyperbee deep enough to split (hundreds of keys, with
// deletions), dumped the way the Limbo side reads it: the feed (key,
// manifest, signature, blocks) plus the ordered list hyperbee answers.
const fs = require('fs')
const Hypercore = require('hypercore')
const Hyperbee = require('hyperbee')
const crypto = require('hypercore-crypto')
const b4a = require('b4a')
const { encodeManifest } = require('hypercore/lib/verifier')

const KEYS = Number(process.env.KEYS || 300)

async function main () {
  const dir = '/tmp/opencode/hbbig'
  fs.rmSync(dir, { recursive: true, force: true })
  const kp = crypto.keyPair(b4a.alloc(32, 9))
  const core = new Hypercore(dir + '/core', { keyPair: kp })
  await core.ready()
  const bee = new Hyperbee(core, { keyEncoding: 'utf-8', valueEncoding: 'utf-8' })
  await bee.ready()

  // keys k000..k299, inserted in a shuffled order so the tree splits
  const names = []
  for (let i = 0; i < KEYS; i++) names.push('k' + String(i).padStart(3, '0'))
  let seed = 12345
  const rand = () => (seed = (seed * 1103515245 + 12345) & 0x7fffffff) / 0x7fffffff
  const order = names.slice()
  for (let i = order.length - 1; i > 0; i--) {
    const j = Math.floor(rand() * (i + 1))
    ;[order[i], order[j]] = [order[j], order[i]]
  }
  for (const k of order) await bee.put(k, 'value for ' + k)
  // delete every 17th key, so tombstones are in the walk
  for (let i = 0; i < KEYS; i += 17) await bee.del(names[i])

  const ordered = []
  for await (const { key, value } of bee.createReadStream()) ordered.push([key, value])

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
  for (const [k, v] of ordered) lines.push('expect ' + k + ' ' + v)
  fs.writeFileSync('/tmp/opencode/hbee.txt', lines.join('\n') + '\n')
  console.log('blocks', st.length, 'entries', ordered.length)
  await bee.close()
  await core.close()
}
main().catch((e) => { console.error(e); process.exit(1) })
