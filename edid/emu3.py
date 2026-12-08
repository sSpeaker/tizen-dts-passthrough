import sys
from unicorn import *; from unicorn.arm_const import *
cur=bytes(int(x,16) for x in open(sys.argv[1]).read().split())
b=bytearray(cur)
# reconstruct original block1 (undo handler2)
blk=bytearray(b[0x80:0x100]); 
o=b[0x80:0xb4]+b[0xb7:0xfe]+bytes(5)
o=bytearray(o); o[0x24]=0x2f; o[0x28]=0x09; o[0x2a]=0x07; o[0x02]=0x69
orig=bytearray(b[:0x80])+o; orig[0xff]=(-sum(orig[0x80:0xff]))&0xff
code=open(sys.argv[2],'rb').read()
mu=Uc(UC_ARCH_ARM,UC_MODE_ARM); mu.mem_map(0x10000,0x10000)
mu.mem_write(0x10000,code); mu.mem_write(0x18000,bytes(orig))
mu.reg_write(UC_ARM_REG_R7,0x18000); mu.reg_write(UC_ARM_REG_R4,0x1234); mu.reg_write(UC_ARM_REG_LR,0x1f000)
mu.emu_start(0x10000,0x1f000,count=100000)
out=mu.mem_read(0x18000,256)
assert mu.reg_read(UC_ARM_REG_R2)==0x1234
open(sys.argv[3],'wb').write(out)
for i in range(0x80,0x100,16): print('%02x: '%i+' '.join('%02x'%x for x in out[i:i+16]))
print('cksum ok' if sum(out[0x80:0x100])&0xff==0 else 'CKSUM BAD')
