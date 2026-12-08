# usage: kdis.py <ko> <func-or-start> [end] [section]
import sys,struct,subprocess,re
from elftools.elf.elffile import ELFFile
ko=sys.argv[1]; f=ELFFile(open(ko,'rb'))
secs=list(f.iter_sections()); syms=list(f.get_section_by_name('.symtab').iter_symbols())
sec=sys.argv[4] if len(sys.argv)>4 else '.text'
secidx=[i for i,s in enumerate(secs) if s.name==sec][0]
a=sys.argv[2]
funcs={s.name:s for s in syms if s['st_info']['type']=='STT_FUNC' and s['st_shndx']==secidx}
if a in funcs: start=funcs[a]['st_value']; end=start+funcs[a]['st_size']
else:
    start=int(a,16); end=int(sys.argv[3],16)
td=secs[secidx].data(); rel={}
rs=f.get_section_by_name('.rel'+sec)
for r in rs.iter_relocations():
    o=r['r_offset']
    if not(start<=o<end): continue
    s=syms[r['r_info_sym']]; t=r['r_info_type']; ins=struct.unpack_from('<I',td,o)[0]
    add=((ins>>4)&0xf000)|(ins&0xfff) if t==43 else (ins if t==2 else 0)
    if t==44: continue
    shn=s['st_shndx']; sn=secs[shn].name if isinstance(shn,int) and shn>0 else ''
    v=s['st_value']+add; txt=''
    if sn.startswith('.rodata.str'):
        d=secs[shn].data(); txt=repr(d[v:d.find(b'\0',v)].decode('latin1')[:100])
    rel[o]='%s %s+%x %s'%(s.name,sn,v,txt)
out=subprocess.run(['arm-linux-gnueabihf-objdump','-d','-m','armv7','-j',sec,'--start-address=%#x'%start,'--stop-address=%#x'%end,ko],capture_output=True,text=True).stdout
for l in out.splitlines():
    m=re.match(r'\s*([0-9a-f]+):\s+([0-9a-f]{8})\s+(.*)',l)
    if not m:
        if '>:' in l: print(l)
        continue
    o=int(m.group(1),16); print('%x: %s%s'%(o,m.group(3),('   ; '+rel[o]) if o in rel else ''))
