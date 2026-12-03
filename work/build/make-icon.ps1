#requires -version 3.0
<#
  从已安装的 UU 远程客户端提取图标，合成为多尺寸 .ico
  用法: powershell -ExecutionPolicy Bypass -File make-icon.ps1 [-Source <exe>] [-Out <ico>]
#>
param(
    [string]$Source = "",
    [string]$Out = ""
)

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing

if ([string]::IsNullOrEmpty($Out)) {
    $Out = Join-Path $PSScriptRoot 'gui\uu.ico'
}

if ([string]::IsNullOrEmpty($Source)) {
    $cands = @(
        'D:\Program Files\Netease\GameViewer\GameViewer.exe',
        "$env:LOCALAPPDATA\Programs\Netease\GameViewer\GameViewer.exe",
        'C:\Program Files\Netease\GameViewer\GameViewer.exe',
        'D:\Program Files\Netease\GameViewer\bin\GameViewerLauncher.exe'
    )
    foreach ($c in $cands) { if (Test-Path -LiteralPath $c) { $Source = $c; break } }
}
if ([string]::IsNullOrEmpty($Source) -or -not (Test-Path -LiteralPath $Source)) {
    throw "找不到来源 exe，请用 -Source 指定"
}

$sig = @'
using System;
using System.Drawing;
using System.Drawing.Imaging;
using System.IO;
using System.Runtime.InteropServices;

public static class IconTool
{
    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    static extern uint PrivateExtractIcons(string szFileName, int nIconIndex, int cxIcon, int cyIcon,
                                           IntPtr[] phicon, uint[] piconid, uint nIcons, uint flags);
    [DllImport("user32.dll")]
    static extern bool DestroyIcon(IntPtr hIcon);

    public static Bitmap Load(string path, int size)
    {
        IntPtr[] h = new IntPtr[1];
        uint[] id = new uint[1];
        uint got = PrivateExtractIcons(path, 0, size, size, h, id, 1, 0);
        if (got == 0 || h[0] == IntPtr.Zero) return null;
        try
        {
            using (Icon ic = Icon.FromHandle(h[0]))
                return ic.ToBitmap();
        }
        finally { DestroyIcon(h[0]); }
    }

    // 生成 ICO 中单个 DIB 条目（32bpp BGRA + AND mask）
    static byte[] DibEntry(Bitmap bmp)
    {
        int w = bmp.Width, h = bmp.Height;
        BitmapData bd = bmp.LockBits(new Rectangle(0, 0, w, h), ImageLockMode.ReadOnly, PixelFormat.Format32bppArgb);
        byte[] px = new byte[w * h * 4];
        try
        {
            for (int y = 0; y < h; y++)
                Marshal.Copy(new IntPtr(bd.Scan0.ToInt64() + (long)y * bd.Stride), px, y * w * 4, w * 4);
        }
        finally { bmp.UnlockBits(bd); }

        int maskStride = ((w + 31) / 32) * 4;
        int imgSize = 40 + w * h * 4 + maskStride * h;
        byte[] outBuf = new byte[imgSize];
        using (MemoryStream ms = new MemoryStream(outBuf))
        using (BinaryWriter bw = new BinaryWriter(ms))
        {
            bw.Write((uint)40);
            bw.Write(w);
            bw.Write(h * 2);          // 含 AND 掩码的高度
            bw.Write((ushort)1);
            bw.Write((ushort)32);
            bw.Write((uint)0);        // BI_RGB
            bw.Write((uint)(w * h * 4 + maskStride * h));
            bw.Write(0); bw.Write(0); bw.Write(0); bw.Write(0);
            // 像素自下而上
            for (int y = h - 1; y >= 0; y--)
                bw.Write(px, y * w * 4, w * 4);
            // AND 掩码：alpha == 0 视为透明（1）
            byte[] row = new byte[maskStride];
            for (int y = h - 1; y >= 0; y--)
            {
                Array.Clear(row, 0, row.Length);
                for (int x = 0; x < w; x++)
                {
                    if (px[(y * w + x) * 4 + 3] == 0)
                        row[x >> 3] |= (byte)(0x80 >> (x & 7));
                }
                bw.Write(row, 0, maskStride);
            }
        }
        return outBuf;
    }

    static byte[] PngEntry(Bitmap bmp)
    {
        using (MemoryStream ms = new MemoryStream())
        {
            bmp.Save(ms, ImageFormat.Png);
            return ms.ToArray();
        }
    }

    public static void Build(string src, string dst, int[] sizes)
    {
        var entries = new System.Collections.Generic.List<byte[]>();
        var dims = new System.Collections.Generic.List<int>();
        foreach (int s in sizes)
        {
            using (Bitmap b = Load(src, s))
            {
                if (b == null) continue;
                entries.Add(s >= 128 ? PngEntry(b) : DibEntry(b));
                dims.Add(s);
            }
        }
        if (entries.Count == 0) throw new Exception("未能从该文件提取任何图标");

        using (FileStream fs = new FileStream(dst, FileMode.Create, FileAccess.Write))
        using (BinaryWriter bw = new BinaryWriter(fs))
        {
            bw.Write((ushort)0); bw.Write((ushort)1); bw.Write((ushort)entries.Count);
            int off = 6 + 16 * entries.Count;
            for (int i = 0; i < entries.Count; i++)
            {
                int s = dims[i];
                bw.Write((byte)(s >= 256 ? 0 : s));
                bw.Write((byte)(s >= 256 ? 0 : s));
                bw.Write((byte)0); bw.Write((byte)0);
                bw.Write((ushort)1); bw.Write((ushort)32);
                bw.Write((uint)entries[i].Length);
                bw.Write((uint)off);
                off += entries[i].Length;
            }
            foreach (byte[] e in entries) bw.Write(e);
        }
    }

    public static void Dump(string src, string dir, int size)
    {
        Directory.CreateDirectory(dir);
        using (Bitmap b = Load(src, size))
        {
            if (b == null) return;
            string p = Path.Combine(dir, "icon-" + size + ".png");
            b.Save(p, ImageFormat.Png);
            Console.WriteLine(p + "  " + b.Width + "x" + b.Height);
        }
    }
}
'@

if (-not ('IconTool' -as [type])) { Add-Type -TypeDefinition $sig -ReferencedAssemblies System.Drawing }

Write-Host "来源: $Source"
Write-Host "输出: $Out"

$sizes = @(16, 20, 24, 32, 40, 48, 64, 128, 256)
[IconTool]::Build($Source, $Out, [int[]]$sizes)

$fi = Get-Item -LiteralPath $Out
Write-Host ("生成成功: {0} ({1:N0} 字节)" -f $fi.FullName, $fi.Length)
