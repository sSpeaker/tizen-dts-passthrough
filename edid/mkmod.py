# Build a kernel module by hollowing donor cmac.ko, injecting init.text + relocations
# assembled from an .S file. Handles arbitrary external symbols.
import sys, struct, subprocess, os
donor, srcS, out = sys.argv[1], sys.argv[2], sys.argv[3]

# assemble
obj = srcS+'.o'
subprocess.check_call(['arm-linux-gnueabihf-as','-march=armv7-a','-o',obj,srcS])
from elftools.elf.elffile import ELFFile
from elftools.elf.relocation import RelocationSection
po=ELFFile(open(obj,'rb'))
text=po.get_section_by_name('.init.text') or po.get_section_by_name('.text')
newtext=text.data()
tname=text.name
# gather relocations against that text section
relsec=None
for s in po.iter_sections():
    if isinstance(s,RelocationSection) and s.name in ('.rel'+tname,):
        relsec=s
symtab_o=po.get_section_by_name('.symtab')
myrels=[]  # (offset, type, symname)
if relsec:
    for rel in relsec.iter_relocations():
        si=rel['r_info_sym']; sym=symtab_o.get_symbol(si)
        myrels.append((rel['r_offset'], rel['r_info_type'], sym.name))
print("text=%db relocs=%s"%(len(newtext),[(hex(o),t,n) for o,t,n in myrels]))

# ---- load donor raw ----
raw=bytearray(open(donor,'rb').read())
e_shoff=struct.unpack_from('<I',raw,0x20)[0]
e_shentsize=struct.unpack_from('<H',raw,0x2e)[0]
e_shnum=struct.unpack_from('<H',raw,0x30)[0]
e_shstrndx=struct.unpack_from('<H',raw,0x32)[0]
def gethdr(i):
    o=e_shoff+i*e_shentsize
    return dict(zip(['name','type','flags','addr','offset','size','link','info','align','entsize'],struct.unpack_from('<IIIIIIIIII',raw,o)))
H=[gethdr(i) for i in range(e_shnum)]
sst=H[e_shstrndx]
def secname(i):
    no=H[i]['name']; end=raw.index(b'\0',sst['offset']+no); return raw[sst['offset']+no:end].decode()
NAME=[secname(i) for i in range(e_shnum)]
DATA=[bytearray(raw[H[i]['offset']:H[i]['offset']+H[i]['size']]) if H[i]['type'] not in (0,8) else bytearray() for i in range(e_shnum)]
def idx(n): return NAME.index(n)

symtab_idx=idx('.symtab'); strtab_idx=idx('.strtab')
esz=H[symtab_idx]['entsize']; nsyms=len(DATA[symtab_idx])//esz
# existing symbol names -> index
def symname(k):
    o=k*esz; nm=struct.unpack_from('<I',DATA[symtab_idx],o)[0]
    end=DATA[strtab_idx].index(b'\0',nm); return DATA[strtab_idx][nm:end].decode()
existing={symname(k):k for k in range(nsyms)}
def add_undef(name):
    if name in existing: return existing[name]
    stn=len(DATA[strtab_idx]); DATA[strtab_idx]+=name.encode()+b'\x00'
    DATA[symtab_idx]+=struct.pack('<IIIBBH',stn,0,0,0x10,0,0)
    k=len(DATA[symtab_idx])//esz-1; existing[name]=k; return k

it=idx('.init.text'); DATA[it]=bytearray(newtext); H[it]['size']=len(newtext)
# build rel.init.text
ent=b''
for off,typ,name in myrels:
    si=add_undef(name); ent+=struct.pack('<II',off,(si<<8)|typ)
r=idx('.rel.init.text'); DATA[r]=bytearray(ent); H[r]['size']=len(ent); H[r]['link']=symtab_idx; H[r]['info']=it

tm=idx('.gnu.linkonce.this_module')
if bytes(DATA[tm][0xc:0x10])==b'cmac': DATA[tm][0xc:0x10]=b'dtsp'
mi=idx('.modinfo'); j=bytes(DATA[mi]).find(b'name=cmac')
if j>=0: DATA[mi][j:j+9]=b'name=dtsp'

out_buf=bytearray(raw[:52]); cur=52; offs=[0]*e_shnum
for i in range(e_shnum):
    t=H[i]['type']
    if t==0: offs[i]=0; continue
    if t==8: offs[i]=cur; continue
    al=H[i]['align'] or 1
    if cur%al: cur+=al-(cur%al)
    while len(out_buf)<cur: out_buf.append(0)
    offs[i]=cur; out_buf+=DATA[i]; cur=len(out_buf)
if cur%4: cur+=4-(cur%4)
while len(out_buf)<cur: out_buf.append(0)
shoff=cur
for i in range(e_shnum):
    h=H[i]; sz=0 if h['type']==0 else (h['size'] if h['type']==8 else len(DATA[i]))
    out_buf+=struct.pack('<IIIIIIIIII',h['name'],h['type'],h['flags'],h['addr'],offs[i],sz,h['link'],h['info'],h['align'],h['entsize'])
struct.pack_into('<I',out_buf,0x20,shoff)
open(out,'wb').write(out_buf)
print("wrote %s %db"%(out,len(out_buf)))
