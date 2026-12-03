#!/usr/bin/env python3
from test_game import CPU, SYMS

def call(c,label):
    c.push(0x402d)
    c.pc=SYMS[label]
    c.run(maxsteps=c.steps+2000000)
    assert c.sp==0xf000

def put(c,label,value):
    c.mem[SYMS[label]]=value

# Adaptive tempo is bounded and resets to the opening pace on a new wave.
for rate, expected in [(5,[5,4,3,3,2]), (6,[6,5,4,3,2])]:
    c=CPU(break_at=None)
    put(c,'musicrate',rate)
    for depth in range(256):
        put(c,'ay',depth)
        call(c,'music_interval')
        assert c.r[7]==expected[max(0,min(4,depth-2))]
    for depth in (6,2):
        put(c,'ay',depth)
        call(c,'music_interval')
        assert c.r[7]==expected[depth-2]
    print('PASS adaptive tempo at',rate*5,'Hz')
