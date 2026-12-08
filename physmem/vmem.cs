using System;
using System.Runtime.InteropServices;
// Allowed physical-memory R/W on the TV: /dev/video40 mmap handler takes vm_pgoff as a PHYSICAL page number.
// Must use raw mmap2 (syscall 192) on 32-bit ARM; glibc mmap with 64-bit off_t returns a bogus mapping.
static class VMem
{
    [DllImport("libc", SetLastError=true)] static extern int open(string p, int flags);
    [DllImport("libc", SetLastError=true)] static extern int close(int fd);
    [DllImport("libc", SetLastError=true, EntryPoint="syscall")]
    static extern IntPtr syscall6(IntPtr n, IntPtr a1, IntPtr a2, IntPtr a3, IntPtr a4, IntPtr a5, IntPtr a6);
    [DllImport("libc", SetLastError=true)] static extern int munmap(IntPtr addr, IntPtr len);

    const int PAGE=4096; const long MMAP2=192;
    static byte[] Hex(string s){ var b=new byte[s.Length/2]; for(int i=0;i<b.Length;i++) b[i]=Convert.ToByte(s.Substring(i*2,2),16); return b; }
    static string Hx(byte[] b,int n)=>BitConverter.ToString(b,0,n).Replace("-"," ");

    // map pages covering [phys, phys+len); returns base map ptr and sets off = phys-pagebase
    static IntPtr Map(int fd, long phys, int len, out int off, out IntPtr mlen){
        long pbase = phys & ~((long)PAGE-1);
        off = (int)(phys - pbase);
        int span = ((off+len) + PAGE-1) & ~(PAGE-1);
        mlen = (IntPtr)span;
        // mmap2(addr=0, len=span, prot=RW(3), flags=MAP_SHARED(1), fd, pgoff=pbase>>12)
        IntPtr m = syscall6((IntPtr)MMAP2,(IntPtr)0,(IntPtr)span,(IntPtr)3,(IntPtr)1,(IntPtr)fd,(IntPtr)(pbase>>12));
        return m;
    }

    public static int Run(string[] a){
        // vpeek <physhex> <len> | vpoke <physhex> <expecthex> <newhex>
        int fd=open("/dev/video40",2);
        if(fd<0){ Console.Error.WriteLine($"open /dev/video40 errno={Marshal.GetLastWin32Error()}"); return 1; }
        try{
            if(a[0]=="vpeek"){
                long phys=Convert.ToInt64(a[1],16); int len=int.Parse(a[2]);
                IntPtr m=Map(fd,phys,len,out int off,out IntPtr mlen);
                if((long)m==-1){ Console.Error.WriteLine($"mmap2 errno={Marshal.GetLastWin32Error()}"); return 1; }
                var o=new byte[len]; Marshal.Copy(m+off,o,0,len); munmap(m,mlen);
                Console.WriteLine(Hx(o,len)); return 0;
            }
            if(a[0]=="vpoke"){
                long phys=Convert.ToInt64(a[1],16); var exp=Hex(a[2]); var neu=Hex(a[3]);
                if(exp.Length!=neu.Length){ Console.Error.WriteLine("expect/new length differ"); return 2; }
                int len=exp.Length;
                IntPtr m=Map(fd,phys,len,out int off,out IntPtr mlen);
                if((long)m==-1){ Console.Error.WriteLine($"mmap2 errno={Marshal.GetLastWin32Error()}"); return 1; }
                try{
                    var cur=new byte[len]; Marshal.Copy(m+off,cur,0,len);
                    for(int i=0;i<len;i++) if(cur[i]!=exp[i]){
                        Console.WriteLine("MISMATCH cur "+Hx(cur,len)+" exp "+Hx(exp,len)); return 3; }
                    Marshal.Copy(neu,0,m+off,len);
                    var chk=new byte[len]; Marshal.Copy(m+off,chk,0,len);
                    Console.WriteLine("OK wrote "+Hx(neu,len)+" readback "+Hx(chk,len));
                } finally { munmap(m,mlen); }
                return 0;
            }
            Console.Error.WriteLine("usage: vpeek <physhex> <len> | vpoke <physhex> <expecthex> <newhex>"); return 2;
        } finally { close(fd); }
    }
}
