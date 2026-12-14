#!/usr/bin/env node
// hyper9p.js - a 9P2000 file server whose tree is a set of hyper:// links.
//
//   node hyper9p.js --listen 127.0.0.1:5640 --store <corestore> \
//        [--mount name=hyper://<key>[/path][@version]]...
//
// The root lists one directory per mount, plus `ctl`:
//
//   cat /n/hyper/ctl                     # the mounts and their keys
//   echo 'mount site hyper://<key>' >/n/hyper/ctl
//   echo 'unmount site' >/n/hyper/ctl
//
// Everything is read-only except ctl.  Files are fetched through
// hyperdrive (peers via the swarm when the blocks are not local), so
// this is the bridge's hyper side: a Plan 9 file server that connects
// to links and is mounted by the guest.
const net = require('net')
const fs = require('fs')
const Corestore = require('corestore')
const Hyperdrive = require('hyperdrive')
const b4a = require('b4a')

const Tversion = 100, Rversion = 101
const Tauth = 102, Rauth = 103
const Tattach = 104, Rattach = 105
const Terror = 106, Rerror = 107
const Tflush = 108, Rflush = 109
const Twalk = 110, Rwalk = 111
const Topen = 112, Ropen = 113
const Tcreate = 114, Rcreate = 115
const Tread = 116, Rread = 117
const Twrite = 118, Rwrite = 119
const Tclunk = 120, Rclunk = 121
const Tremove = 122, Rremove = 123
const Tstat = 124, Rstat = 125
const Twstat = 126, Rwstat = 127

const QTDIR = 0x80
const DMDIR = 0x80000000
const OREAD = 0, OWRITE = 1, ORDWR = 2

// --- argument parsing ----------------------------------------------

function usage (why) {
  if (why) console.error(why)
  console.error('usage: hyper9p.js --listen addr --store dir [--mount name=hyper://key[/path][@ver]]...')
  process.exit(2)
}

const args = process.argv.slice(2)
const opts = { listen: '127.0.0.1:5640', store: null, mounts: [] }
for (let i = 0; i < args.length; i++) {
  const a = args[i]
  if (a === '--listen') opts.listen = args[++i]
  else if (a === '--store') opts.store = args[++i]
  else if (a === '--mount') opts.mounts.push(args[++i])
  else if (a.startsWith('hyper://')) opts.mounts.push('drive=' + a)
  else usage('unknown argument ' + a)
}
if (!opts.store) usage('no --store')

function parseUrl (s) {
  let u = s.replace(/^hyper:\/\//, '')
  let version = null
  const at = u.indexOf('@')
  if (at >= 0) { version = Number(u.slice(at + 1)); u = u.slice(0, at) }
  const q = u.indexOf('?v=')
  if (q >= 0) { version = Number(u.slice(q + 3)); u = u.slice(0, q) }
  const slash = u.indexOf('/')
  const key = slash >= 0 ? u.slice(0, slash) : u
  const root = slash >= 0 ? u.slice(slash) : '/'
  if (!/^[0-9a-f]{64}$/i.test(key)) throw new Error('not a 64-hex drive key: ' + s)
  return { key, root: root === '' ? '/' : root.replace(/\/+$/, '') || '/', version }
}

const store = new Corestore(opts.store)
const mounts = new Map()          // name -> { key, root, version, drive, ready }
let mountOrder = []

async function attachMount (name, url) {
  const { key, root, version } = parseUrl(url)
  const drive = new Hyperdrive(store, b4a.from(key, 'hex'))
  await Promise.race([drive.ready(), new Promise((r) => setTimeout(r, 10000))])
  let d = drive
  if (version !== null) {
    d = drive.checkout(version)
    if (d && d.ready) await Promise.race([d.ready(), new Promise((r) => setTimeout(r, 10000))])
  }
  let m = mounts.get(name)
  if (m) {
    mounts.delete(name)
    mountOrder = mountOrder.filter((n) => n !== name)
  }
  m = { name, key, root, version, drive: d }
  mounts.set(name, m)
  mountOrder.push(name)
  return m
}

// --- 9P encoding ---------------------------------------------------

function mk (type, tag, body) {
  const b = Buffer.alloc(7 + body.length)
  b.writeUInt32LE(b.length, 0)
  b.writeUInt8(type, 4)
  b.writeUInt16LE(tag, 5)
  body.copy(b, 7)
  return b
}

function pstr (s) {
  const d = Buffer.from(s, 'utf8')
  const b = Buffer.alloc(2 + d.length)
  b.writeUInt16LE(d.length, 0)
  d.copy(b, 2)
  return b
}

function pqid (q) {
  const b = Buffer.alloc(13)
  b.writeUInt8(q.type, 0)
  b.writeUInt32LE(q.vers, 1)
  b.writeBigUInt64LE(BigInt(q.path), 5)
  return b
}

function pdir (d) {
  const parts = [pstr(d.name), pstr(d.uid), pstr(d.gid), pstr(d.muid)]
  const body = Buffer.concat(parts)
  const fixed = 2 + 4 + 13 + 4 + 4 + 4 + 8      // type..length, after size
  const size = fixed + body.length
  const b = Buffer.alloc(2 + size)
  b.writeUInt16LE(size, 0)
  b.writeUInt16LE(d.type || 0, 2)
  b.writeUInt32LE(d.dev || 0, 4)
  pqid(d.qid).copy(b, 8)
  b.writeUInt32LE(d.mode >>> 0, 21)
  b.writeUInt32LE(d.atime || 0, 25)
  b.writeUInt32LE(d.mtime || 0, 29)
  b.writeBigUInt64LE(BigInt(d.length || 0), 33)
  body.copy(b, 41)
  return b
}

class Rd {
  constructor (b, off = 0) { this.b = b; this.o = off }
  u8 () { return this.b.readUInt8(this.o++) }
  u16 () { const v = this.b.readUInt16LE(this.o); this.o += 2; return v }
  u32 () { const v = this.b.readUInt32LE(this.o); this.o += 4; return v }
  u64 () { const v = this.b.readBigUInt64LE(this.o); this.o += 8; return v }
  str () { const n = this.u16(); const s = this.b.toString('utf8', this.o, this.o + n); this.o += n; return s }
  bytes (n) { const v = this.b.subarray(this.o, this.o + n); this.o += n; return v }
}

// --- the tree ------------------------------------------------------

function qid (path, isdir) {
  let h = 5381
  for (let i = 0; i < path.length; i++) h = ((h * 33) ^ path.charCodeAt(i)) >>> 0
  return { type: isdir ? QTDIR : 0, vers: 0, path: h }
}

function join (a, b) {
  if (!b || b === '/') return a
  if (!a || a === '/') return '/' + b
  return a.replace(/\/+$/, '') + '/' + b
}

function splitPath (p) {
  return p.split('/').filter((x) => x.length > 0)
}

// children of a drive path, as {name, isdir, size, link}
async function listDir (m, path) {
  const full = join(m.root, path)
  const out = []
  const seen = new Set()
  for await (const name of m.drive.readdir(full)) {
    if (name === '' || seen.has(name)) continue
    seen.add(name)
    const p = join(full, name)
    const e = await m.drive.entry(p).catch(() => null)
    const isdir = e === null
    const blob = e && e.value && e.value.blob
    out.push({
      name,
      isdir,
      size: blob ? blob.byteLength : 0,
      link: e && e.value ? e.value.linkname : null
    })
  }
  out.sort((a, b) => (a.name < b.name ? -1 : a.name > b.name ? 1 : 0))
  return out
}

async function isDirPath (m, path) {
  if (path === '/' || path === '') return true
  const full = join(m.root, path)
  const e = await m.drive.entry(full).catch(() => null)
  return e === null
}

function ctlText () {
  const lines = []
  for (const name of mountOrder) {
    const m = mounts.get(name)
    lines.push(`${name}\t${m.key}\t${m.root}\t${m.version === null ? '-' : m.version}`)
  }
  return lines.join('\n') + (lines.length ? '\n' : '')
}

// --- per-connection server -----------------------------------------

const MSIZE = 8192 + 24

function serve (sock) {
  const fids = new Map()
  let msize = MSIZE
  let buf = Buffer.alloc(0)

  function reply (b) {
    if (!sock.destroyed) sock.write(b)
  }
  function rerror (tag, msg) {
    reply(mk(Rerror, tag, pstr(msg)))
  }

  async function handle (b) {
    const r = new Rd(b, 0)
    const size = r.u32()
    const type = r.u8()
    const tag = r.u16()
    if (size !== b.length) return rerror(tag, 'bad message size')

    switch (type) {
    case Tversion: {
      const m = r.u32()
      const v = r.str()
      msize = Math.min(m, MSIZE)
      if (!v.startsWith('9P2000')) return rerror(tag, 'unknown protocol ' + v)
      reply(mk(Rversion, tag, Buffer.concat([u32(msize), pstr('9P2000')])))
      return
    }
    case Tauth:
      return rerror(tag, 'authentication not required')
    case Tattach: {
      const fid = r.u32()
      r.u32()                                   // afid
      r.str(); r.str()                          // uname, aname
      fids.set(fid, { mount: null, path: '/', open: false, data: null, mode: 0 })
      reply(mk(Rattach, tag, pqid(qid('/', true))))
      return
    }
    case Tflush:
      return reply(mk(Rflush, tag, Buffer.alloc(0)))
    case Twalk: {
      const fid = r.u32()
      const newfid = r.u32()
      const n = r.u16()
      const names = []
      for (let i = 0; i < n; i++) names.push(r.str())
      const f = fids.get(fid)
      if (!f) return rerror(tag, 'unknown fid')
      let cur = { mount: f.mount, path: f.path }
      const qids = []
      for (let i = 0; i < names.length; i++) {
        const name = names[i]
        let next
        try {
          next = await walkOne(cur, name)
        } catch (e) {
          if (i === 0) return rerror(tag, e.message)
          break
        }
        if (next === null) {
          if (i === 0) return rerror(tag, 'file does not exist')
          break
        }
        cur = next
        qids.push(qid(cur.mount === null ? '/' : cur.mount + '/' + cur.path,
          cur.mount === null))
      }
      if (newfid !== fid) fids.delete(newfid)
      fids.set(newfid, { mount: cur.mount, path: cur.path, open: false, data: null, mode: 0 })
      const qb = [u16(qids.length)]
      for (const q of qids) qb.push(pqid(q))
      return reply(mk(Rwalk, tag, Buffer.concat(qb)))
    }
    case Topen: {
      const fid = r.u32()
      const mode = r.u8()
      const f = fids.get(fid)
      if (!f) return rerror(tag, 'unknown fid')
      let isdir
      try { isdir = await resolveIsdir(f) } catch (e) { return rerror(tag, e.message) }
      if (isdir) {
        if ((mode & 3) !== OREAD) return rerror(tag, 'directories are read-only')
        f.data = null
        f.isdir = true
        f.open = true
        return reply(mk(Ropen, tag, Buffer.concat([pqid(qid(fidPath(f), true)), u32(msize - 24)])))
      }
      if (f.mount === null && f.path === '/ctl') {
        f.isdir = false
        f.open = true
        f.mode = mode
        f.data = Buffer.from(ctlText())
        f.ctl = true
        f.written = Buffer.alloc(0)
        return reply(mk(Ropen, tag, Buffer.concat([pqid(qid('/ctl', false)), u32(msize - 24)])))
      }
      try {
        const m = mounts.get(f.mount)
        const full = join(m.root, f.path)
        const data = await m.drive.get(full)
        if (data === null) return rerror(tag, 'file is a symlink or has no blob')
        f.data = data
        f.isdir = false
        f.open = true
        f.mode = mode
        return reply(mk(Ropen, tag, Buffer.concat([pqid(qid(fidPath(f), false)), u32(msize - 24)])))
      } catch (e) {
        return rerror(tag, e.message)
      }
    }
    case Tread: {
      const fid = r.u32()
      const off = Number(r.u64())
      const count = r.u32()
      const f = fids.get(fid)
      if (!f) return rerror(tag, 'unknown fid')
      if (!f.open) return rerror(tag, 'not open')
      try {
        if (f.isdir) {
          if (f.data === null) {
            const ents = await listDirEntries(f)
            f.data = packDir(ents)
          }
          {
            const d = slice(f.data, off, count)
            return reply(mk(Rread, tag, Buffer.concat([u32(d.length), d])))
          }
        }
        if (f.ctl && f.mode === OREAD) {
          f.data = Buffer.from(ctlText())
        }
        {
          const d = slice(f.data || Buffer.alloc(0), off, count)
          return reply(mk(Rread, tag, Buffer.concat([u32(d.length), d])))
        }
      } catch (e) {
        return rerror(tag, e.message)
      }
    }
    case Twrite: {
      const fid = r.u32()
      r.u64()                                   // offset (ctl is a stream)
      const count = r.u32()
      const data = r.bytes(count)
      const f = fids.get(fid)
      if (!f) return rerror(tag, 'unknown fid')
      if (!f.ctl) return rerror(tag, 'read-only tree')
      f.written = Buffer.concat([f.written, data])
      let done = 0
      let nl
      while ((nl = f.written.indexOf(10)) >= 0) {
        const line = f.written.subarray(0, nl).toString().trim()
        f.written = f.written.subarray(nl + 1)
        if (!line) continue
        try {
          const [verb, name, url] = line.split(/\s+/)
          if (verb === 'mount' && name && url) {
            await attachMount(name, url)
          } else if (verb === 'unmount' && name) {
            mounts.delete(name)
            mountOrder = mountOrder.filter((n) => n !== name)
          } else {
            return rerror(tag, 'ctl: mount <name> <hyper://...> | unmount <name>')
          }
          done += line.length + 1
        } catch (e) {
          return rerror(tag, 'ctl: ' + e.message)
        }
      }
      return reply(mk(Rwrite, tag, u32(count)))
    }
    case Tclunk: {
      const fid = r.u32()
      fids.delete(fid)
      return reply(mk(Rclunk, tag, Buffer.alloc(0)))
    }
    case Tstat: {
      const fid = r.u32()
      const f = fids.get(fid)
      if (!f) return rerror(tag, 'unknown fid')
      try {
        const d = await statOf(f)
        const sb = pdir(d)
        return reply(mk(Rstat, tag, Buffer.concat([u16(sb.length), sb])))
      } catch (e) {
        return rerror(tag, e.message)
      }
    }
    case Twstat:
      return rerror(tag, 'read-only tree')
    case Tcreate:
      return rerror(tag, 'read-only tree')
    case Tremove:
      return rerror(tag, 'read-only tree')
    default:
      return rerror(tag, 'unsupported message ' + type)
    }
  }

  // walk one name from cur; null if it does not exist
  async function walkOne (cur, name) {
    if (name === '.') return cur
    if (name === '..') {
      if (cur.mount === null) return cur
      const parts = splitPath(cur.path)
      parts.pop()
      return { mount: cur.mount, path: '/' + parts.join('/') }
    }
    if (cur.mount === null) {
      if (name === 'ctl') return { mount: null, path: '/ctl' }
      if (mounts.has(name)) return { mount: name, path: '/' }
      return null
    }
    const m = mounts.get(cur.mount)
    const p = join(cur.path, name)
    const ents = await listDir(m, cur.path)
    const e = ents.find((x) => x.name === name)
    if (!e) return null
    return { mount: cur.mount, path: p }
  }

  async function resolveIsdir (f) {
    if (f.mount === null) return f.path === '/'
    if (f.path === '/') return true
    const m = mounts.get(f.mount)
    return isDirPath(m, f.path)
  }

  async function listDirEntries (f) {
    if (f.mount === null) {
      const ents = []
      for (const name of mountOrder) {
        ents.push({ name, isdir: true, size: 0, link: null })
      }
      ents.push({ name: 'ctl', isdir: false, size: ctlText().length, link: null })
      return ents
    }
    const m = mounts.get(f.mount)
    return listDir(m, f.path)
  }

  function packDir (ents) {
    const bufs = []
    for (const e of ents) {
      bufs.push(pdir({
        name: e.name,
        qid: qid(fidPath({ mount: null, path: e.name }), e.isdir),
        mode: e.isdir ? DMDIR | 0o555 : 0o444,
        length: e.size,
        uid: 'hyper', gid: 'hyper', muid: 'hyper'
      }))
    }
    return Buffer.concat(bufs)
  }

  async function statOf (f) {
    if (f.mount === null && f.path === '/ctl') {
      return { name: 'ctl', qid: qid('/ctl', false), mode: 0o666, length: ctlText().length, uid: 'hyper', gid: 'hyper', muid: 'hyper' }
    }
    if (f.mount === null && f.path === '/') {
      return { name: '/', qid: qid('/', true), mode: DMDIR | 0o555, length: 0, uid: 'hyper', gid: 'hyper', muid: 'hyper' }
    }
    const isdir = await resolveIsdir(f)
    const name = splitPath(f.path).pop() || f.mount
    let size = 0
    if (!isdir) {
      const m = mounts.get(f.mount)
      const e = await m.drive.entry(join(m.root, f.path))
      if (e && e.value && e.value.blob) size = e.value.blob.byteLength
    }
    return {
      name,
      qid: qid(fidPath(f), isdir),
      mode: isdir ? DMDIR | 0o555 : 0o444,
      length: size,
      uid: 'hyper', gid: 'hyper', muid: 'hyper'
    }
  }

  sock.on('data', (d) => {
    buf = Buffer.concat([buf, d])
    for (;;) {
      if (buf.length < 4) return
      const n = buf.readUInt32LE(0)
      if (n < 7 || n > msize) { sock.destroy(); return }
      if (buf.length < n) return
      const msg = buf.subarray(0, n)
      buf = buf.subarray(n)
      handle(msg).catch((e) => {
        try { rerror(msg.readUInt16LE(5), e.message) } catch {}
      })
    }
  })
  sock.on('error', () => {})
}

function fidPath (f) { return f.mount === null ? f.path : '/' + f.mount + f.path }
function u16 (v) { const b = Buffer.alloc(2); b.writeUInt16LE(v, 0); return b }
function u32 (v) { const b = Buffer.alloc(4); b.writeUInt32LE(v >>> 0, 0); return b }
function slice (d, off, n) {
  if (!d || off >= d.length) return Buffer.alloc(0)
  return d.subarray(off, Math.min(d.length, off + n))
}

// --- main ----------------------------------------------------------

async function main () {
  for (const spec of opts.mounts) {
    const eq = spec.indexOf('=')
    if (eq < 0) usage('--mount wants name=hyper://...')
    const name = spec.slice(0, eq)
    const url = spec.slice(eq + 1)
    await attachMount(name, url)
    console.log('mounted', name, parseUrl(url).key.slice(0, 12) + '…')
  }
  const [host, port] = opts.listen.split(':')
  const srv = net.createServer(serve)
  srv.listen(Number(port), host || '127.0.0.1', () => {
    console.log(`hyper9p on ${host || '127.0.0.1'}:${port} (${mountOrder.length} mounts)`)
  })
}

main().catch((e) => { console.error('hyper9p:', e.message); process.exit(1) })
