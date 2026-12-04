#!/usr/bin/env python3
"""Focused GM effect scripts, note-off cleanup and UFO modulation tests."""
from test_game import CPU, SYMS, decode

def call(c,label):
    c.push(0x402d); c.pc=SYMS[label]
    c.run(maxsteps=c.steps+2000000)
    assert c.sp==0xf000

def put(c,k,v): c.mem[SYMS[k]]=v
def get(c,k): return c.mem[SYMS[k]]
def drain(c):
    call(c,'intro_flush')
    assert not get(c,'qcount')
def capture(c): return bytes(v for _,v in c.uart)

for effect,required in [(1,{5}),(2,{6,10}),(3,{6,8,10}),(4,{6,8,10}),(5,{8}),(6,{8})]:
    c=CPU(break_at=None)
    put(c,'effect',effect)
    for _ in range(80):
        call(c,'fx_service'); drain(c)
        if not get(c,'effect') and not get(c,'fxactive'): break
    else: raise AssertionError('effect did not terminate')
    raw=capture(c)
    assert not any(p==255 for p,v in c.ports)
    sessions,channels,kinds=decode(b'\x58'+raw+b'\xf4')
    assert sessions==1 and required<=channels
    if effect==1: assert 14 in kinds
    if effect==5: assert bytes.fromhex('C7 3E') in raw and bytes.fromhex('C7 37') in raw
    print('PASS GM effect',effect,len(raw),'bytes')

c=CPU(break_at=None)
put(c,'ufox',20)
for _ in range(12):
    call(c,'ufo_service'); drain(c)
put(c,'ufox',0); call(c,'ufo_service'); drain(c)
sessions,channels,kinds=decode(b'\x58'+capture(c)+b'\xf4')
assert channels=={7} and 14 in kinds
print('PASS UFO modulation and note off')

c=CPU(break_at=None)
put(c,'ufox',20);put(c,'shotx',21);put(c,'shoty',1)
call(c,'render_ufo')
assert get(c,'effect')==4 and not get(c,'ufox') and not get(c,'shoty')
assert bytes(c.mem[SYMS['score']:SYMS['score']+4])==b'0500'
print('PASS UFO hit and scoring')
