"""Generate bare-metal images and an independent sequential retirement oracle."""
from pathlib import Path
import random, sys

out = Path(sys.argv[1])
out.mkdir(parents=True, exist_ok=True)
MASK = 0xffffffff
def signed(x):
    return x - (1 << 32) if x & (1 << 31) else x
def i(op, rs, rt, k):
    return op << 26 | rs << 21 | rt << 16 | (k & 65535)
def r(fn, rd, rs, rt, shift=0):
    return rs << 21 | rt << 16 | rd << 11 | shift << 6 | fn

def build():
    code, labels, fixes = [], {}, []
    emit = code.append
    def label(name): labels[name] = len(code)
    def branch(op, a, b, name):
        fixes.append((len(code), name, False))
        emit(i(op,a,b,0))
    def jump(op,name):
        fixes.append((len(code),name,True))
        emit(op << 26)
    emit(i(15,0,1,1))       # r1 = data base 0x10000
    emit(i(9,0,2,0))
    emit(i(9,0,3,2))
    emit(i(9,0,4,0))
    label("demo")
    emit(i(35,1,20,0))
    emit(r(33,21,20,3))      # RAW waits for the outstanding load
    emit(i(9,0,22,7))        # independent and eligible to pass the ADDU
    emit(i(9,1,1,4))
    emit(i(9,4,4,1))
    branch(5,4,3,"demo")
    emit(0)
    emit(i(15,0,1,1)); emit(i(9,0,4,0))
    label("loop")
    emit(i(35,1,5,0))       # second iteration reads 1 and redirects
    branch(5,5,0,"after")
    emit(i(9,2,2,1))        # delay slot survives both outcomes
    emit(i(9,2,2,10))
    emit(i(9,2,2,20))
    emit(i(43,1,2,32))      # wrong-path store on iteration two
    label("after")
    emit(i(9,1,1,4))
    emit(i(9,4,4,1))
    branch(5,4,3,"loop")
    emit(0)
    jump(3,"sub")
    emit(i(9,31,12,0))      # delay slot depends on new link
    jump(2,"main")
    emit(0)
    label("sub")
    emit(r(8,0,31,0))
    emit(i(9,0,13,53))
    label("main")
    emit(i(15,0,1,1))
    emit(i(15,0,7,0x89ab)); emit(i(13,7,7,0xcdef))
    emit(i(43,1,7,64)); emit(i(35,1,9,64)); emit(i(40,1,7,65))
    emit(i(41,1,7,66)); emit(i(32,1,10,65)); emit(i(36,1,11,65))
    emit(i(33,1,14,66)); emit(i(37,1,15,66)); emit(i(35,1,16,64))
    emit(i(35,1,17,4160)); emit(i(35,1,18,64))  # same cache index, different tag
    def load_u32(reg, value):
        emit(i(15,0,reg,value >> 16))
        emit(i(13,reg,reg,value & 0xffff))
    for dividend, divisor in [
        (0xffffffff, 1),
        (0xffffffff, 0xffffffff),
        (0x12345678, 0x10001),
        (65535, 10),
        (0x87654321, 0),
    ]:
        load_u32(25, dividend)
        load_u32(26, divisor)
        emit(r(27, 27, 25, 26))
        emit(r(26, 28, 25, 26))
    rng=random.Random(23)
    for _ in range(180):
        d,a,b=[rng.randrange(2,29) for _ in range(3)]
        form=rng.randrange(3)
        if form==0: emit(i(rng.choice([9,10,11,12,13,14]),a,d,rng.randrange(65536)))
        elif form==1: emit(r(rng.choice([33,35,36,37,38,39,42,43,4,6,7]),d,a,b))
        else: emit(r(rng.choice([0,2,3]),d,0,b,rng.randrange(32)))
    # Force both directions for every simple sign branch.
    for op,rt in [(1,0),(1,1),(6,0),(7,0),(1,16),(1,17)]:
        for v in [-1,1]:
            emit(i(9,0,4,v)); emit(i(op,4,rt,2)); emit(i(9,10,10,1)); emit(i(9,10,10,3))
    # Repeated hits and misses align load returns with both ALU lanes.
    emit(i(9,0,4,0))
    emit(i(9,0,3,5))
    label("writeback")
    for group in range(12):
        if group % 2: emit(0)
        emit(i(35,1,6,4*(group % 4)))
        for reg in range(19,25):
            emit(0 if group in (2, 5, 8, 11) and reg % 2 == 0 else i(9,reg,reg,group+1))
    emit(i(9,4,4,1))
    branch(5,4,3,"writeback")
    emit(0)
    pos=len(code)
    emit(i(9,0,6,(pos+4)*4)); emit(r(9,7,6,0)); emit(i(9,7,8,0))
    emit(0xffffffff); emit(i(43,1,8,128)); emit(0xffffffff)
    for pos,name,absolute in fixes:
        code[pos] |= labels[name] if absolute else (labels[name]-pos-1)&65535
    return code

def build_divdual():
    return [
        i(9,0,25,100),
        i(9,0,26,3),
        r(27,27,25,26),
        r(26,28,25,26),
        0xffffffff,
    ]

def generate(name, code):
    mem={0x10000:0,0x10004:1,0x11040:0x11223344}
    mem.update({j*4:v for j,v in enumerate(code)})
    path=out/name
    path.mkdir(exist_ok=True)
    image = dict(mem)
    for addr, instruction in mem.items():
        if instruction == 0xffffffff:
            image[addr] = (2 << 26) | (addr >> 2)
            image.setdefault(addr+4, 0)
    (path/'image').write_text(''.join(f'{a:x} {v:x}\n' for a,v in image.items()))
    regs=[0]*32
    pc=0; pending=None; trace=[]; stores=[]; mmio_reads=[]
    for _ in range(10000):
        ins=mem.get(pc,0xffffffff)
        op=ins>>26; rs=(ins>>21)&31; rt=(ins>>16)&31; rd=(ins>>11)&31
        sh=(ins>>6)&31; fn=ins&63; u=ins&65535; s=u-65536 if u&32768 else u
        a,b=regs[rs],regs[rt]; dest=0; val=0; jump=None
        if ins==0xffffffff: break
        if op==0 and fn in (8,9):
            jump=a
            if fn==9: dest,val=rd,pc+8
        elif op==0:
            dest=rd
            vals={0:b<<sh,2:b>>sh,3:signed(b)>>sh,4:b<<(a&31),6:b>>(a&31),
                  7:signed(b)>>(a&31),32:a+b,33:a+b,34:a-b,35:a-b,36:a&b,37:a|b,
                  38:a^b,39:~(a|b),42:int(signed(a)<signed(b)),43:int(a<b),
                  26:a%b if b else 0,27:a//b if b else 0}
            val=vals[fn]
            if fn in (32,34) and not -(1<<31)<=(signed(a)+(signed(b) if fn==32 else -signed(b)))<(1<<31): break
        elif op in (2,3):
            jump=((pc+4)&0xf0000000)|((ins&0x3ffffff)<<2)
            if op==3: dest,val=31,pc+8
        elif op in (1,4,5,6,7):
            taken={1:(signed(a)>=0 if rt&1 else signed(a)<0),4:a==b,5:a!=b,
                   6:signed(a)<=0,7:signed(a)>0}[op]
            if op==1 and rt&16: dest,val=31,pc+8
            jump=pc+4+s*4 if taken else pc+8
        elif op in (8,9,10,11,12,13,14,15):
            dest=rt
            val={8:a+s,9:a+s,10:int(signed(a)<s),11:int(a<(s&MASK)),12:a&u,13:a|u,14:a^u,15:u<<16}[op]
            if op==8 and not -(1<<31)<=signed(a)+s<(1<<31): break
        else:
            ea=(a+s)&MASK; size={32:1,36:1,40:1,33:2,37:2,41:2,35:4,43:4}[op]
            if ea>=1<<22 or ea%size: break
            w=mem.get(ea&~3,0); shift=8*(ea&3); mask=(1<<(size*8))-1
            if op in (40,41,43):
                strobes=((1<<size)-1)<<(ea&3)
                mem[ea&~3]=(w&~(mask<<shift))|((b&mask)<<shift)
                stores.append((ea&~3,strobes,(b&mask)<<shift))
            else:
                if ea >= 0x3ff000: mmio_reads.append((ea & ~3,))
                dest=rt; val=(w>>shift)&mask
                if op in (32,33) and val&(1<<(size*8-1)): val-=1<<(size*8)
        val &= MASK
        if dest: regs[dest]=val
        trace.append((pc,dest,val if dest else 0))
        pc,pending=(pc+4 if pending is None else pending),jump
    else: raise AssertionError('oracle did not halt')
    for file,rows in [('trace',trace),('stores',stores),('mmio_reads',mmio_reads)]:
        (path/file).write_text(''.join(' '.join(f'{x:x}' for x in row)+'\n' for row in rows))

generate('main',build())
generate('divdual',build_divdual())

# Repeat the block on a warm I-cache. A head MMIO load holds retirement
# while the following independent writers occupy the rest of the window.
capacity = [i(15,0,28,0x3f), i(13,28,28,0xf000), i(9,0,29,8)]
loop = len(capacity)
capacity.append(i(35,28,1,0))
for reg in range(2, 26):
    capacity.append(i(9,reg,reg,reg))
capacity.append(i(9,29,29,-1))
capacity.append(i(5,29,0,loop-len(capacity)-1))
capacity.extend([0, i(43,28,25,4), 0xffffffff])
generate('capacity',capacity)

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'scripts'))
from assemble_mips import encode, parse
instructions, labels = parse(Path(__file__).with_name('recovery.s'))
generate('recovery', [encode(line, pc, labels) for pc, (_, line) in enumerate(instructions)]
         + [0xffffffff])
