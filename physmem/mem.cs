using System;
using System.Runtime.InteropServices;
// /dev/mem via raw libc open+pread+pwrite with dd-identical flags (no O_LARGEFILE/CLOEXEC extras).
static class Mem
{
    [DllImport("libc", SetLastError=true)] static extern int open(string p, int flags);
    [DllImport("libc", SetLastError=true)] static extern int close(int fd);
    [DllImport("libc", SetLastError=true)] static extern IntPtr pread(int fd, byte[] buf, IntPtr n, long off);
    [DllImport("libc", SetLastError=true)] static extern IntPtr pwrite(int fd, byte[] buf, IntPtr n, long off);
    static string Dev => Environment.GetEnvironmentVariable("MEMDEV") ?? "/dev/mem";
    static byte[] Hex(string s){ var b=new byte[s.Length/2]; for(int i=0;i<b.Length;i++) b[i]=Convert.ToByte(s.Substring(i*2,2),16); return b; }

    public static int Run(string[] a)
    {
        int fd = open(Dev, a[0]=="poke"?2:0);
        if(fd<0){ Console.Error.WriteLine($"open {Dev} errno={Marshal.GetLastWin32Error()}"); return 1; }
        try {
            if(a[0]=="memscan"){
                var pat=Hex(a[1]); var buf=new byte[(8<<20)+16];
                for(int r=2;r+1<a.Length;r+=2){
                    ulong start=Convert.ToUInt64(a[r],16), len=Convert.ToUInt64(a[r+1],16);
                    ulong pos=0; int carry=0;
                    while(pos<len){
                        int want=(int)Math.Min((ulong)(buf.Length-carry), len-pos);
                        var tmp=new byte[want];
                        int got=(int)pread(fd,tmp,(IntPtr)want,(long)(start+pos));
                        if(got<=0) break;
                        Array.Copy(tmp,0,buf,carry,got);
                        int total=carry+got;
                        for(int i=0;i+pat.Length<=total;i++){
                            bool ok=true; for(int k=0;k<pat.Length;k++) if(buf[i+k]!=pat[k]){ok=false;break;}
                            if(ok){ ulong hit=start+pos-(ulong)carry+(ulong)i;
                                var ctx=new byte[24]; Array.Copy(buf,i,ctx,0,Math.Min(24,total-i));
                                Console.WriteLine($"HIT 0x{hit:X} {BitConverter.ToString(ctx).Replace("-"," ")}"); }
                        }
                        carry=pat.Length-1; Array.Copy(buf,total-carry,buf,0,carry); pos+=(ulong)got;
                    }
                }
            } else if(a[0]=="peek"){
                long phys=Convert.ToInt64(a[1],16); int len=int.Parse(a[2]); var o=new byte[len];
                int n=(int)pread(fd,o,(IntPtr)len,phys);
                if(n<0){ Console.Error.WriteLine($"pread errno={Marshal.GetLastWin32Error()}"); return 1; }
                Console.WriteLine(BitConverter.ToString(o,0,n).Replace("-"," "));
            } else if(a[0]=="poke"){
                long phys=Convert.ToInt64(a[1],16); var data=Hex(a[2]);
                int n=(int)pwrite(fd,data,(IntPtr)data.Length,phys);
                if(n<0){ Console.Error.WriteLine($"pwrite errno={Marshal.GetLastWin32Error()}"); return 1; }
                var chk=new byte[data.Length]; pread(fd,chk,(IntPtr)data.Length,phys);
                Console.WriteLine("wrote "+n+" now "+BitConverter.ToString(chk).Replace("-"," "));
            }
        } finally { close(fd); }
        return 0;
    }
}
