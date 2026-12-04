#!/usr/bin/env python3
"""Target-selection regression checks against assembled Z80 code."""
from test_game import CPU,SYMS
def check(px, ufo, flags, expected, blocked=(), shot=0, held=0):
    c=CPU(break_at=None)
    for k,v in dict(px=px,ufox=ufo,ax=5,shoty=shot,fireheld=held).items():
        c.mem[SYMS[k]]=v
    c.mem[SYMS['shield']:SYMS['shield']+128]=bytes([32])*128
    for col in blocked:
        c.mem[SYMS['shield']+col]=191
    for idx in flags:
        c.mem[SYMS['aliens']+idx]=1
    c.push(0x402d);c.pc=SYMS['demo_keys'];c.run(maxsteps=200000)
    assert c.sp==0xf000 and c.r[7]==expected,(px,ufo,flags,c.r[7],expected)
# UFO ahead of or behind the player, at intercept, too late, active shot
check(20,20,[28],64)
check(40,10,[34],32)
check(33,20,[28],128)
check(33,20,[28],0,shot=5)
check(33,20,[28],0,held=1)
check(50,48,[28],0)
# Lower row wins over closer high row; nearest live alien within lowest row.
check(19,0,[2,34],64)
check(33,0,[28,32,34],128)
check(32,0,[14,21],32)
check(5,0,[],0)
# Within target hitbox, choose clear lane over blocked nearest lane.
check(5,0,[28],32,blocked=[6])
print('PASS target selection, intercept, blocker preference and fire latch')
