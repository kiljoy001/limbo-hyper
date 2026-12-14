#
# limbo-hyper: build the modules, the hyper command and the tests
#
# The host side is a Limbo compiler from an Inferno/InferNode tree; the
# staged emu root under build/root is what the tests run in.
#
REFROOT ?= /tmp/opencode/infernode-run
LIMBO   ?= $(REFROOT)/limbo
EMU      = $(ROOT)/emu
ROOT    ?= build/root
MODDIR   = module

LIBS = blake2b hypercore hyperbee hyperdrive hyperfs
CMDS = hyper
TESTS = blake2b_test hcore_test bee_test drive_test fs_test

LIBDIS  = $(LIBS:%=$(ROOT)/dis/lib/%.dis)
CMDDIS  = $(CMDS:%=$(ROOT)/dis/%.dis)
TESTDIS = $(TESTS:%=$(ROOT)/t/%.dis)

all: libs cmds

$(ROOT)/dis/lib/%.dis: appl/lib/%.b module/%.m
	@mkdir -p $(ROOT)/dis/lib
	$(LIMBO) -I$(MODDIR) -gw -o $@ $<

# a later module's interface embeds the earlier one's types, so a change
# in hypercore must recompile what sits above it
$(ROOT)/dis/lib/hyperbee.dis: $(ROOT)/dis/lib/hypercore.dis
$(ROOT)/dis/lib/hyperdrive.dis: $(ROOT)/dis/lib/hyperbee.dis
$(ROOT)/dis/lib/hyperfs.dis: $(ROOT)/dis/lib/hyperdrive.dis

$(ROOT)/dis/%.dis: appl/cmd/%.b $(LIBDIS)
	@mkdir -p $(ROOT)/dis
	$(LIMBO) -I$(MODDIR) -gw -o $@ $<

$(ROOT)/t/%.dis: t/%.b $(LIBDIS)
	@mkdir -p $(ROOT)/t
	$(LIMBO) -I$(MODDIR) -gw -o $@ $<

libs: $(LIBDIS)
cmds: $(CMDDIS)

# stage copies an Inferno runtime (emu, limbo, /dis, /module, ...) into
# build/root once; make will not touch it again.
stage:
	@test -x $(REFROOT)/emu -a -x $(REFROOT)/limbo || { \
		echo "no Inferno runtime at $(REFROOT): set REFROOT=<tree>" >&2; \
		exit 1; }
	@mkdir -p $(ROOT)
	@test -x $(ROOT)/emu || cp $(REFROOT)/emu $(ROOT)/emu
	@test -x $(ROOT)/limbo || cp $(REFROOT)/limbo $(ROOT)/limbo
	@for d in dis lib module services usr mnt n; do \
		test -d $(ROOT)/$$d || cp -a $(REFROOT)/$$d $(ROOT)/$$d; \
	done
	@for m in $(LIBS); do cp $(MODDIR)/$$m.m $(ROOT)/module/$$m.m; done

# fixtures copies the Node-written test vectors the tests read.
fixtures:
	@mkdir -p $(ROOT)/tmp
	@for f in real.txt feed1.txt hbee.txt hdrive-meta.txt hdrive-blobs.txt \
		  hdrive-expect.txt; do \
		test -f /tmp/opencode/$$f && cp /tmp/opencode/$$f $(ROOT)/tmp/$$f || true; \
	done
	@chmod 666 $(ROOT)/tmp/*.txt 2>/dev/null || true

tests: stage libs cmds fixtures $(TESTDIS)
	$(EMU) -c1 -r $(ROOT) /dis/sh.dis -c '/dis/limbtest.dis /t'

sh: stage libs cmds
	$(EMU) -c1 -r $(ROOT) /dis/sh.dis

clean:
	rm -f $(LIBDIS) $(CMDDIS) $(TESTDIS)

.PHONY: all libs cmds stage fixtures tests sh clean
