# The bridge: hyper as a 9P file server

`tools/node/hyper9p.js` serves a set of `hyper://` links as a 9P2000
file tree, so a Plan 9 or Inferno machine can mount the hyper world as
a directory:

```
# on the host
node tools/node/hyper9p.js --listen 127.0.0.1:5699 \
    --store /path/to/corestore \
    --mount site=hyper://<key>[@version]

# in the guest
mkdir -p /n/hyper
srv -nqm tcp!10.0.2.2!5699 hyper /n/hyper
ls /n/hyper
cat /n/hyper/site/@tabertron/index.html
```

The root holds one directory per mount plus `ctl`.  `ctl` is the only
writable file: write `mount <name> <hyper://key>` or
`unmount <name>` and the tree changes under the mount.

## The experiment on halatha's guest

Run against the host's cached copy of
`hyper://5f8f2d5ccde0eaced5020a53118997d838edf3927eb6e6d29b3eb5039343b462/`
(the tabertron site: 78 files, 40 MB), inside the 9front VM that
halatha boots:

```
term% mkdir -p /n/hyper
term% srv -nqm tcp!10.0.2.2!5699 hyper /n/hyper
term% ls /n/hyper
/n/hyper/ctl
/n/hyper/site
term% cat /n/hyper/ctl
site	5f8f2d5ccde0eaced5020a53118997d838edf3927eb6e6d29b3eb5039343b462	/	-
term% ls /n/hyper/site
/n/hyper/site/@tabertron
/n/hyper/site/avatar
/n/hyper/site/blob
/n/hyper/site/index.html
/n/hyper/site/static
term% cat /n/hyper/site/@tabertron/post/1788801043886/index.html > /tmp/post.html
term% wc -c /tmp/post.html
45316 /tmp/post.html
term% sha1sum /tmp/post.html
bbcd76dc17c27bdd7d0c5f7045d1773f4d131cde	/tmp/post.html
```

The host's copy, written by `hyperdrive` itself, hashes the same:

```
$ sha1sum /tmp/opencode/live2/files/@tabertron/post/1788801043886/index.html
bbcd76dc17c27bdd7d0c5f7045d1773f4d131cde
```

Attaching a second link at run time, from inside the guest:

```
term% echo 'mount site2 hyper://5f8f2d5ccde0eaced5020a53118997d838edf3927eb6e6d29b3eb5039343b462' > /n/hyper/ctl
term% ls /n/hyper
/n/hyper/ctl
/n/hyper/site
/n/hyper/site2
```

So: a 9P mount in the guest, whose files come from a hyperdrive, with
links attached at mount time and at run time.  The hyper side is
`hyperdrive` over a `corestore` (peers via the swarm when a block is
not local); the Plan 9 side is `srv -nqm`, the same idiom the halatha
draw tests use.

## Where it fits

- **halatha, QEMU path.** The guest has user-mode networking, so
  `10.0.2.2` reaches the host's loopback: this is the experiment above.
- **halatha, browser path.** A v86 guest has no NIC.  There the server
  must appear in the wanix host namespace (`fs/hyperfs` in Go) and reach
  the guest over the virtio-9p bridge (`/n/host`).  That is the next
  step; the 9P server logic is the same, only the transport changes.
- **Inferno.** `mount` from an emu can mount the same endpoint, so a
  Limbo machine sees a hyper drive as a directory with no hyper code in
  the kernel.

## Limits

- Read-only except `ctl`; no create, remove or wstat.
- A file is read whole on open (the 9P read then slices it); range
  reads through hyperblobs would be the next improvement for large
  media.
- No versioned directories yet: `@version` is accepted on a mount and
  uses `drive.checkout`, but there is no `/site/@12/...` path.
- The server speaks 9P over plain TCP.  Running it over a
  secret-stream channel (protomux) would make the mount possible
  across the swarm without a public port.
