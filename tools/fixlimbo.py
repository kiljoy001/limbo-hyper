#!/usr/bin/env python3
"""Rewrite Limbo tuple declarations/returns to the parenthesised form."""
import re, sys

def depth0comma(s):
    d = 0
    for c in s:
        if c in '([': d += 1
        elif c in ')]': d -= 1
        elif c == ',' and d == 0: return True
    return False

def fix(path):
    lines = open(path).read().split('\n')
    out = []
    for line in lines:
        m = re.match(r'^(\s*)return (.*);(\s*)$', line)
        if m and depth0comma(m.group(2)) and not m.group(2).startswith('('):
            line = f"{m.group(1)}return ({m.group(2)});{m.group(3)}"
        else:
            m2 = re.match(r'^(\s*)([A-Za-z_]\w*(?:, [A-Za-z_]\w*)+) := (.*)$', line)
            if m2:
                line = f"{m2.group(1)}({m2.group(2)}) := {m2.group(3)}"
        out.append(line)
    open(path, 'w').write('\n'.join(out))

for p in sys.argv[1:]:
    fix(p)
