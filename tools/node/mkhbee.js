#!/usr/bin/env node
// mkhbee.js - make a Hyperbee with known entries and dump its feed the
// way the Limbo side reads it, plus the list the bee itself answers.
const Hypercore = require('hypercore')
const Hyperbee = require('hyperbee')
const crypto = require('hypercore-crypto')
const b4a = require('b4a')
const fs = require('fs')

async function main () {
  const dir = '/tmp/opencode/hbee'
  fs.rmSync(dir, { recursive: true, force: true })
  const kp = crypto.keyPair(b4a.alloc(32, 9))
  const core = new Hypercore(dir + '/core', { keyPair: kp })
  await core.ready()
  const bee = new Hyperbee(core, { keyEncoding: 'utf-8', valueEncoding: 'utf-8' })
  await bee.ready()

  const entries = [
    ['b', 'bee-two'], ['a', 'bee-one'], ['c', 'bee-three'],
    ['f', 'bee-six'], ['d', 'bee-four'], ['e', 'bee-five'],
    ['g', 'gone'], ['h', 'bee-eight']
  ]
  for (const [k, v] of entries) await bee.put(k, v)
  await bee.del('g')

  const ordered = []
  for await (const { key, value } of bee.createReadStream()) ordered.push([key, value])

  // Decode each block to show the shape (only for our own eyes).
  const blocks = []
  for (let i = 0; i < core.length; i++) blocks.push(await core.get(i))

  const lines = []
  lines.push('key ' + b4a.toString(core.key, 'hex'))
  lines.push('length ' + core.length)
  for (let i = 0; i < blocks.length; i++) lines.push('block ' + i + ' ' + b4a.toString(blocks[i], 'hex'))
  for (const [k, v] of ordered) lines.push('expect ' + b4a.toString(b4a.from(k)) + ' ' + b4a.toString(b4a.from(v)))
  fs.writeFileSync('/tmp/opencode/hbee.txt', lines.join('\n') + '\n')

  console.log('blocks', core.length)
  for (const [k, v] of ordered) console.log('expect', JSON.stringify(k), JSON.stringify(v))
  await bee.close()
  await core.close()
}
main().catch((e) => { console.error(e); process.exit(1) })
