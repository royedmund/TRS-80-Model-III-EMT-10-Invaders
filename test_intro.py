#!/usr/bin/env python3
"""Validate sci-fi title score, SMF and compiled LDOS event tables."""
from pathlib import Path
from make_intro import EVENTS,make
from embed_intro import tables
from test_game import CPU,SYMS
root=Path(__file__).resolve().parent
assert make()==(root/'INTRO.MID').read_bytes()
asm=(root/'INVADERS.ASM').read_text()
assert asm.split('; BEGIN GENERATED INTRO TABLES\n')[1].split('; END GENERATED INTRO TABLES')[0]==tables()
active=set(); channels=set(); bends={}
for tick,msg in EVENTS:
    assert 0<=tick<1536 and all(0<=x<128 for x in msg[1:])
    kind,ch=msg[0]>>4,msg[0]&15
    if kind==9 and msg[2]:
        assert (ch,msg[1]) not in active
        active.add((ch,msg[1]));channels.add(ch)
    elif kind==8:
        active.remove((ch,msg[1]))
    elif kind==14:
        bends[ch]=msg[1]+128*msg[2]
assert not active and channels=={0,1,2,3,4,5,6,7,9} and bends=={6:8192}
for hz in (25,30):
    c=CPU();p=SYMS['intro'+str(hz)];decoded=[]
    while True:
        at,n=c.mem[p:p+2];p+=2
        if not n:
            assert at==8*hz
            break
        assert n<=64
        end=p+n
        while p<end:
            count=2 if c.mem[p]>>4==12 else 3
            decoded.append((at,list(c.mem[p:p+count])));p+=count
        assert p==end
    assert decoded==[((t*hz+96)//192,d) for t,d in EVENTS]
print('PASS title score, both compiled clocks, note balance and pitch centre')
