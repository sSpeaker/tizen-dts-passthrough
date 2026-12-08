// edidtool: read/write EDID through V4L2 VIDIOC_G_EDID / VIDIOC_S_EDID on Tizen TV (armv7, 32-bit).
using System;
using System.IO;
using System.Runtime.InteropServices;

unsafe class Program
{
    [StructLayout(LayoutKind.Sequential)]
    struct V4l2Edid { public uint Pad, StartBlock, Blocks, R0, R1, R2, R3, R4; public IntPtr Edid; }

    [DllImport("libc", SetLastError = true)] static extern int open(string path, int flags);
    [DllImport("libc", SetLastError = true)] static extern int close(int fd);
    [DllImport("libc", SetLastError = true)] static extern int ioctl(int fd, uint req, V4l2Edid* arg);
    [StructLayout(LayoutKind.Sequential)] struct V4l2Control { public uint Id; public int Value; }
    [DllImport("libc", EntryPoint = "ioctl", SetLastError = true)] static extern int ioctlc(int fd, uint req, V4l2Control* arg);

    static uint Req(uint nr) => (3u << 30) | ((uint)sizeof(V4l2Edid) << 16) | ((uint)'V' << 8) | nr;

    static int Main(string[] a)
    {
        if (a.Length>0 && a[0]=="diag"){ Console.WriteLine("label="+System.IO.File.ReadAllText("/proc/self/attr/current")); return 0; }
        if (a.Length>0 && (a[0]=="memscan"||a[0]=="peek"||a[0]=="poke")) return Mem.Run(a);
        if (a.Length>0 && (a[0]=="vpeek"||a[0]=="vpoke")) return VMem.Run(a);
        if (a.Length < 3) { Console.Error.WriteLine("usage: get <dev> <pad> [blocks] <outfile> | set <dev> <pad> <infile>"); return 2; }
        int fd = open(a[1], 2 /*O_RDWR*/);
        if (fd < 0) { Console.Error.WriteLine($"open failed errno={Marshal.GetLastWin32Error()}"); return 1; }
        try
        {
            uint pad = a[0] == "ctrl" ? 0 : uint.Parse(a[2]);
            if (a[0] == "get")
            {
                uint blocks = a.Length > 4 ? uint.Parse(a[3]) : 4;
                string outf = a[a.Length - 1];
                var buf = new byte[128 * blocks];
                fixed (byte* p = buf)
                {
                    var e = new V4l2Edid { Pad = pad, Blocks = blocks, Edid = (IntPtr)p };
                    int r = ioctl(fd, Req(40), &e);
                    if (r < 0) { Console.Error.WriteLine($"G_EDID errno={Marshal.GetLastWin32Error()} blocks={e.Blocks} req=0x{Req(40):X}"); return 1; }
                    Console.Error.WriteLine($"ok blocks={e.Blocks}");
                    File.WriteAllBytes(outf, buf.AsSpan(0, (int)(128 * e.Blocks)).ToArray());
                }
            }
            else if (a[0] == "ctrl")
            {
                // ctrl <dev> <id-hex> <value>  -> VIDIOC_S_CTRL
                var c = new V4l2Control { Id = Convert.ToUInt32(a[2], 16), Value = int.Parse(a[3]) };
                uint req = (3u << 30) | (8u << 16) | ((uint)'V' << 8) | 28u;
                int r = ioctlc(fd, req, &c);
                Console.Error.WriteLine(r < 0 ? $"S_CTRL failed errno={Marshal.GetLastWin32Error()}" : $"S_CTRL ok id=0x{c.Id:X8} value={c.Value}");
                return r < 0 ? 1 : 0;
            }
            else if (a[0] == "set")
            {
                var data = File.ReadAllBytes(a[3]);
                if (data.Length == 0 || data.Length % 128 != 0) { Console.Error.WriteLine("bad file size"); return 1; }
                fixed (byte* p = data)
                {
                    var e = new V4l2Edid { Pad = pad, Blocks = (uint)(data.Length / 128), Edid = (IntPtr)p };
                    int r = ioctl(fd, Req(41), &e);
                    if (r < 0) { Console.Error.WriteLine($"S_EDID errno={Marshal.GetLastWin32Error()} blocks={e.Blocks}"); return 1; }
                    Console.Error.WriteLine($"written blocks={e.Blocks}");
                }
            }
        }
        finally { close(fd); }
        return 0;
    }
}
