import sys
FMT={1:"LPCM",2:"AC-3",3:"MPEG1",4:"MP3",5:"MPEG2",6:"AAC-LC",7:"DTS",8:"ATRAC",9:"DSD",10:"E-AC3/DD+",11:"DTS-HD",12:"MLP/TrueHD",13:"DST",14:"WMA-Pro",15:"ext"}
for fn in sys.argv[1:]:
    d=open(fn,'rb').read()
    print(f"== {fn} ({len(d)}b) ==")
    if len(d)<256: print("  no CEA block"); continue
    ext=d[128:256]
    if ext[0]!=0x02: print("  block1 not CEA-861"); continue
    dtd=ext[2]  # offset to DTD / end of data blocks
    i=4; 
    while i < dtd:
        tag=ext[i]>>5; ln=ext[i]&0x1f
        body=ext[i+1:i+1+ln]
        if tag==1:  # audio data block
            print("  Audio Data Block:")
            for k in range(0,len(body),3):
                sad=body[k:k+3]
                if len(sad)<3: break
                f=(sad[0]>>3)&0xf; ch=(sad[0]&7)+1
                print(f"    fmt={f} {FMT.get(f,'?'):10} ch={ch} sr=0x{sad[1]:02x} b2=0x{sad[2]:02x}")
        i+=1+ln
