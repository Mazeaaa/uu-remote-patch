// UU 远程 一体化补丁 —— WinForms 版本
// 编译：csc /target:winexe /win32manifest:app.manifest ...
// 目标框架 .NET Framework 4.x，代码保持 C# 5 语法（不使用字符串插值 / ?. / nameof）

using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.IO;
using System.Security.AccessControl;
using System.Security.Principal;
using System.ServiceProcess;
using System.Text;
using System.Threading;
using System.Windows.Forms;
using Microsoft.Win32;

[assembly: System.Reflection.AssemblyTitle("UU Remote Patch")]
[assembly: System.Reflection.AssemblyProduct("UU Remote Patch")]
[assembly: System.Reflection.AssemblyDescription("UU 远程 一体化补丁")]
[assembly: System.Reflection.AssemblyVersion("1.0.0.0")]
[assembly: System.Reflection.AssemblyFileVersion("1.0.0.0")]

namespace UUPatch
{
    public enum LogKind
    {
        Step,
        Info,
        Ok,
        Warn,
        Err,
        Dim
    }

    public class StatusInfo
    {
        public string Root = "";
        public string Version = "";
        public bool SpotA;
        public bool SpotB;
        public bool UpgradeDisabled;
        public bool DownloadLocked;
    }

    public class Comp
    {
        public string Rel = "";
        public string Path = "";
        public string Tag = "";
        public string HowA = "";
        public string HowB = "";
        public int OffA = -1;
        public int OffB = -1;

        public bool NeedA
        {
            get { return HowA == "exact" || HowA == "heuristic"; }
        }

        public bool NeedB
        {
            get { return HowB == "exact" || HowB == "heuristic"; }
        }
    }

    // ==================================================================== 引擎
    public class Engine
    {
        public static readonly Encoding Lat = Encoding.GetEncoding(28591);

        public static readonly string[] Targets = new string[]
        {
            @"bin\GameViewer.exe",
            @"bin\GameViewerServer.exe",
            @"bin\GameViewerHealthd.exe",
            @"bin\GameViewerLauncher.exe"
        };

        public static readonly string[] ProcNames = new string[]
        {
            "GameViewer", "GameViewerServer", "GameViewerHealthd", "GameViewerLauncher"
        };

        public const string SvcName = "GameViewerService";

        static readonly byte[] SigAOld = new byte[] { 0x40, 0x84, 0xF6, 0x74, 0x11, 0x48, 0x8B, 0x89 };
        static readonly byte[] SigANew = new byte[] { 0x40, 0x84, 0xF6, 0xEB, 0x11, 0x48, 0x8B, 0x89 };
        static readonly byte[] SigBOld = new byte[] { 0x84, 0xC0, 0x74, 0x0D, 0x48, 0x8D, 0x55, 0x70, 0x48, 0x8B, 0xCF };
        static readonly byte[] SigBNew = new byte[] { 0x84, 0xC0, 0xEB, 0x0D, 0x48, 0x8D, 0x55, 0x70, 0x48, 0x8B, 0xCF };

        static readonly byte[] UpdForce = Encoding.ASCII.GetBytes("UpdateForce");
        static readonly byte[] IdleCheck = Encoding.ASCII.GetBytes("idle_upgrade_check");

        public Action<string, LogKind> OnLog;
        public Action<int, int, string> OnStep;

        public string Root = "";
        public string TargetVersion = "4.49.0.6162";
        public bool Dry;
        public bool NoPhysical;
        public bool NoKill;
        public bool NoSpoof;
        public bool Force;

        void L(string msg, LogKind k)
        {
            Action<string, LogKind> h = OnLog;
            if (h != null)
            {
                h(msg, k);
            }
        }

        void Step(int n, int total, string label)
        {
            Action<int, int, string> h = OnStep;
            if (h != null)
            {
                h(n, total, label);
            }
        }

        // ---------------------------------------------------------------- PE / 字节
        public class Sec
        {
            public string Name = "";
            public long VAddr;
            public long VSize;
            public long Raw;
            public long RawSize;
        }

        public static List<Sec> GetSections(byte[] b)
        {
            List<Sec> list = new List<Sec>();
            if (b.Length < 0x40)
            {
                return list;
            }
            int pe = BitConverter.ToInt32(b, 0x3C);
            if (pe <= 0 || pe + 0x18 >= b.Length)
            {
                return list;
            }
            int n = BitConverter.ToUInt16(b, pe + 6);
            int opt = BitConverter.ToUInt16(b, pe + 20);
            int baseOff = pe + 24 + opt;
            for (int i = 0; i < n; i++)
            {
                int o = baseOff + i * 40;
                if (o + 40 > b.Length)
                {
                    break;
                }
                Sec s = new Sec();
                int z = 0;
                while (z < 8 && b[o + z] != 0)
                {
                    s.Name = s.Name + (char)b[o + z];
                    z++;
                }
                s.VSize = BitConverter.ToUInt32(b, o + 8);
                s.VAddr = BitConverter.ToUInt32(b, o + 12);
                s.RawSize = BitConverter.ToUInt32(b, o + 16);
                s.Raw = BitConverter.ToUInt32(b, o + 20);
                if (s.RawSize > 0)
                {
                    list.Add(s);
                }
            }
            return list;
        }

        public static long OffToRva(List<Sec> secs, long off)
        {
            for (int i = 0; i < secs.Count; i++)
            {
                Sec s = secs[i];
                if (off >= s.Raw && off < s.Raw + s.RawSize)
                {
                    return off - s.Raw + s.VAddr;
                }
            }
            return -1;
        }

        public static void TextRange(List<Sec> secs, int len, out int from, out int to)
        {
            from = 0;
            to = len;
            for (int i = 0; i < secs.Count; i++)
            {
                if (secs[i].Name == ".text")
                {
                    long f = secs[i].Raw;
                    long t = secs[i].Raw + secs[i].RawSize - 8;
                    if (t > len)
                    {
                        t = len;
                    }
                    from = (int)f;
                    to = (int)t;
                    return;
                }
            }
        }

        public static int IndexOf(byte[] hay, byte[] needle, int start, int limit)
        {
            if (needle.Length == 0 || hay.Length < needle.Length)
            {
                return -1;
            }
            int last = Math.Min(limit, hay.Length) - needle.Length;
            byte first = needle[0];
            for (int i = start; i <= last; i++)
            {
                if (hay[i] != first)
                {
                    continue;
                }
                int j = 1;
                while (j < needle.Length && hay[i + j] == needle[j])
                {
                    j++;
                }
                if (j == needle.Length)
                {
                    return i;
                }
            }
            return -1;
        }

        public static int ReplaceAll(byte[] hay, byte[] oldB, byte[] newB)
        {
            if (oldB.Length != newB.Length || oldB.Length == 0)
            {
                return 0;
            }
            int n = 0;
            int i = 0;
            while (true)
            {
                i = IndexOf(hay, oldB, i, hay.Length);
                if (i < 0)
                {
                    break;
                }
                Array.Copy(newB, 0, hay, i, newB.Length);
                n++;
                i = i + oldB.Length;
            }
            return n;
        }

        public static byte[] Utf16(string s)
        {
            byte[] r = new byte[s.Length * 2];
            for (int i = 0; i < s.Length; i++)
            {
                r[i * 2] = (byte)(s[i] & 0xFF);
                r[i * 2 + 1] = 0;
            }
            return r;
        }

        // ---------------------------------------------------------------- 版本串
        static bool IsDigit(byte c)
        {
            return c >= 0x30 && c <= 0x39;
        }

        public static string GetVersionTag(byte[] b)
        {
            HashSet<string> seen = new HashSet<string>();
            for (int i = 0; i + 11 <= b.Length; i++)
            {
                if (!IsDigit(b[i]))
                {
                    continue;
                }
                if (i > 0 && (IsDigit(b[i - 1]) || b[i - 1] == 0x2E))
                {
                    continue;
                }
                int end = i + 11;
                if (end < b.Length && (IsDigit(b[end]) || b[end] == 0x2E))
                {
                    continue;
                }
                // 四段数字，总长必须正好 11：a + 1 + c + 1 + e + 1 + g = 11
                for (int a = 1; a <= 2; a++)
                {
                    for (int c = 1; c <= 2; c++)
                    {
                        for (int e = 1; e <= 2; e++)
                        {
                            int g = 8 - (a + c + e);
                            if (g < 3 || g > 5)
                            {
                                continue;
                            }
                            if (!MatchLayout(b, i, a, c, e, g))
                            {
                                continue;
                            }
                            string cand = Lat.GetString(b, i, 11);
                            if (seen.Contains(cand))
                            {
                                break;
                            }
                            seen.Add(cand);
                            int ac = CountOf(b, Lat.GetBytes(cand));
                            int uc = CountOf(b, Utf16(cand));
                            if (ac == 1 && uc == 2)
                            {
                                return cand;
                            }
                            break;
                        }
                    }
                }
            }
            return null;
        }

        static bool AllDigits(byte[] b, int p, int n)
        {
            for (int i = 0; i < n; i++)
            {
                if (!IsDigit(b[p + i]))
                {
                    return false;
                }
            }
            return true;
        }

        static bool MatchLayout(byte[] b, int i, int a, int c, int e, int g)
        {
            int p = i;
            if (!AllDigits(b, p, a))
            {
                return false;
            }
            p = p + a;
            if (b[p] != 0x2E)
            {
                return false;
            }
            p++;
            if (!AllDigits(b, p, c))
            {
                return false;
            }
            p = p + c;
            if (b[p] != 0x2E)
            {
                return false;
            }
            p++;
            if (!AllDigits(b, p, e))
            {
                return false;
            }
            p = p + e;
            if (b[p] != 0x2E)
            {
                return false;
            }
            p++;
            return AllDigits(b, p, g);
        }

        static int CountOf(byte[] hay, byte[] needle)
        {
            int n = 0;
            int i = 0;
            while (true)
            {
                i = IndexOf(hay, needle, i, hay.Length);
                if (i < 0)
                {
                    break;
                }
                n++;
                i = i + needle.Length;
            }
            return n;
        }

        public static int SetVersionTag(byte[] b, string from, string to)
        {
            byte[] f = Lat.GetBytes(from);
            byte[] t = Lat.GetBytes(to);
            int n = ReplaceAll(b, f, t);
            n += ReplaceAll(b, Utf16(from), Utf16(to));
            return n;
        }

        // ---------------------------------------------------------------- 补丁点
        public class Spot
        {
            public int Off = -1;
            public string How = "";
        }

        static bool TestLike(byte[] b, int r)
        {
            if (r < 3)
            {
                return false;
            }
            byte a = b[r - 3];
            byte c = b[r - 2];
            byte d = b[r - 1];
            if (a == 0x40 && c == 0x84 && d == 0xF6)
            {
                return true;
            }
            if (c == 0x84 && d == 0xC0)
            {
                return true;
            }
            if (c == 0x84 && d == 0xDB)
            {
                return true;
            }
            if (c == 0x85 && d == 0xC0)
            {
                return true;
            }
            return false;
        }

        static Spot FindSpotA(byte[] b, List<Sec> secs)
        {
            int p = IndexOf(b, SigANew, 0, b.Length);
            if (p >= 0)
            {
                Spot s = new Spot();
                s.Off = p + 3;
                s.How = "already";
                return s;
            }
            p = IndexOf(b, SigAOld, 0, b.Length);
            if (p >= 0)
            {
                Spot s = new Spot();
                s.Off = p + 3;
                s.How = "exact";
                return s;
            }

            int tf;
            int tt;
            TextRange(secs, b.Length, out tf, out tt);

            int[][] lpatterns = new int[][]
            {
                new int[] { 0x48, 0x8D, 0x0D },
                new int[] { 0x48, 0x8D, 0x15 },
                new int[] { 0x4C, 0x8D, 0x0D },
                new int[] { 0x4C, 0x8D, 0x15 }
            };

            int search = 0;
            while (true)
            {
                int sp = IndexOf(b, UpdForce, search, b.Length);
                if (sp < 0)
                {
                    break;
                }
                search = sp + 1;
                long rva = OffToRva(secs, sp);
                if (rva < 0)
                {
                    continue;
                }
                for (int pi = 0; pi < lpatterns.Length; pi++)
                {
                    byte[] sig = new byte[] { (byte)lpatterns[pi][0], (byte)lpatterns[pi][1], (byte)lpatterns[pi][2] };
                    int q = tf;
                    while (q < tt)
                    {
                        q = IndexOf(b, sig, q, tt);
                        if (q < 0)
                        {
                            break;
                        }
                        if (q + 7 >= b.Length)
                        {
                            break;
                        }
                        int disp = BitConverter.ToInt32(b, q + 3);
                        long nextRva = OffToRva(secs, q + 7);
                        if (nextRva >= 0 && nextRva + disp == rva)
                        {
                            int limit = Math.Min(q + 0x300, b.Length - 8);
                            for (int r = q + 7; r < limit; r++)
                            {
                                if (b[r] != 0x74)
                                {
                                    continue;
                                }
                                if (!TestLike(b, r))
                                {
                                    continue;
                                }
                                if (r + 5 > b.Length)
                                {
                                    break;
                                }
                                bool n1 = b[r + 2] == 0x48 && b[r + 3] == 0x8B && b[r + 4] == 0x89;
                                bool n2 = b[r + 2] == 0x48 && b[r + 3] == 0x8B && b[r + 4] == 0x8B;
                                if (n1 || n2)
                                {
                                    Spot s = new Spot();
                                    s.Off = r;
                                    s.How = "heuristic";
                                    return s;
                                }
                            }
                        }
                        q++;
                    }
                }
            }
            return null;
        }

        static Spot FindSpotB(byte[] b, List<Sec> secs)
        {
            int p = IndexOf(b, SigBNew, 0, b.Length);
            if (p >= 0)
            {
                Spot s = new Spot();
                s.Off = p + 2;
                s.How = "already";
                return s;
            }
            p = IndexOf(b, SigBOld, 0, b.Length);
            if (p >= 0)
            {
                Spot s = new Spot();
                s.Off = p + 2;
                s.How = "exact";
                return s;
            }

            int k = IndexOf(b, IdleCheck, 0, b.Length);
            if (k < 0)
            {
                return null;
            }
            long krva = OffToRva(secs, k);
            if (krva < 0)
            {
                return null;
            }

            int tf;
            int tt;
            TextRange(secs, b.Length, out tf, out tt);

            int[][] lpatterns = new int[][]
            {
                new int[] { 0x48, 0x8D, 0x0D },
                new int[] { 0x48, 0x8D, 0x15 },
                new int[] { 0x4C, 0x8D, 0x0D },
                new int[] { 0x4C, 0x8D, 0x15 }
            };

            int refPos = -1;
            for (int pi = 0; pi < lpatterns.Length && refPos < 0; pi++)
            {
                byte[] sig = new byte[] { (byte)lpatterns[pi][0], (byte)lpatterns[pi][1], (byte)lpatterns[pi][2] };
                int q = tf;
                while (q < tt)
                {
                    q = IndexOf(b, sig, q, tt);
                    if (q < 0)
                    {
                        break;
                    }
                    if (q + 7 >= b.Length)
                    {
                        break;
                    }
                    int disp = BitConverter.ToInt32(b, q + 3);
                    long nextRva = OffToRva(secs, q + 7);
                    if (nextRva >= 0 && nextRva + disp == krva)
                    {
                        refPos = q;
                        break;
                    }
                    q++;
                }
            }
            if (refPos < 0)
            {
                return null;
            }

            int from = Math.Max(refPos - 0x120, 0);
            int to = Math.Min(refPos + 0x400, b.Length - 12);
            for (int r = from; r < to; r++)
            {
                if (b[r] != 0x84)
                {
                    continue;
                }
                if (b[r + 1] != 0xC0)
                {
                    continue;
                }
                if (b[r + 2] != 0x74)
                {
                    continue;
                }
                bool a1 = b[r + 3] == 0x48 && b[r + 4] == 0x8D && b[r + 5] == 0x55;
                bool a2 = b[r + 9] == 0x48 && b[r + 10] == 0x8B && b[r + 11] == 0xCF;
                if (a1 && a2)
                {
                    Spot s = new Spot();
                    s.Off = r + 2;
                    s.How = "heuristic";
                    return s;
                }
            }
            return null;
        }

        // ---------------------------------------------------------------- 文件 IO
        public static byte[] ReadShared(string path)
        {
            using (FileStream fs = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite))
            {
                int len = (int)fs.Length;
                byte[] buf = new byte[len];
                int read = 0;
                while (read < len)
                {
                    int n = fs.Read(buf, read, len - read);
                    if (n <= 0)
                    {
                        break;
                    }
                    read += n;
                }
                if (read != len)
                {
                    byte[] cut = new byte[read];
                    Array.Copy(buf, cut, read);
                    return cut;
                }
                return buf;
            }
        }

        bool WriteRetry(string path, byte[] data, int timeoutSec)
        {
            DateTime deadline = DateTime.Now.AddSeconds(timeoutSec);
            Exception last = null;
            while (true)
            {
                try
                {
                    using (FileStream fs = new FileStream(path, FileMode.Create, FileAccess.Write, FileShare.None))
                    {
                        fs.Write(data, 0, data.Length);
                        fs.Flush();
                    }
                    return true;
                }
                catch (Exception ex)
                {
                    last = ex;
                    if (DateTime.Now >= deadline)
                    {
                        break;
                    }
                    Thread.Sleep(400);
                }
            }
            L("          写入失败：" + path + " —— " + last.Message, LogKind.Err);
            if (last is UnauthorizedAccessException)
            {
                L("          权限不足：需要以管理员身份运行。", LogKind.Err);
            }
            else
            {
                L("          文件仍被占用：请彻底退出 UU 远程后重试。", LogKind.Err);
            }
            return false;
        }

        // ---------------------------------------------------------------- 进程 / 服务
        static List<Process> RemoteProcs()
        {
            List<Process> list = new List<Process>();
            for (int i = 0; i < ProcNames.Length; i++)
            {
                try
                {
                    Process[] ps = Process.GetProcessesByName(ProcNames[i]);
                    for (int j = 0; j < ps.Length; j++)
                    {
                        list.Add(ps[j]);
                    }
                }
                catch
                {
                }
            }
            return list;
        }

        static string ProcText(List<Process> ps)
        {
            StringBuilder sb = new StringBuilder();
            for (int i = 0; i < ps.Count; i++)
            {
                if (i > 0)
                {
                    sb.Append(", ");
                }
                sb.Append(ps[i].ProcessName);
                sb.Append("(");
                sb.Append(ps[i].Id);
                sb.Append(")");
            }
            return sb.ToString();
        }

        void StopService()
        {
            try
            {
                ServiceController sc = new ServiceController(SvcName);
                if (sc.Status == ServiceControllerStatus.Stopped)
                {
                    return;
                }
                L("          停止服务 " + SvcName, LogKind.Dim);
                sc.Stop();
                sc.WaitForStatus(ServiceControllerStatus.Stopped, TimeSpan.FromSeconds(15));
            }
            catch
            {
            }
        }

        void StartService()
        {
            try
            {
                ServiceController sc = new ServiceController(SvcName);
                if (sc.Status == ServiceControllerStatus.Running)
                {
                    return;
                }
                sc.Start();
            }
            catch
            {
            }
        }

        bool StopProcesses()
        {
            List<Process> ps = RemoteProcs();
            if (ps.Count == 0)
            {
                return true;
            }
            L("          UU 远程在运行：" + ProcText(ps), LogKind.Warn);
            L("          正在关闭，远程会话会断开", LogKind.Dim);
            for (int i = 0; i < ps.Count; i++)
            {
                try
                {
                    if (ps[i].MainWindowHandle != IntPtr.Zero)
                    {
                        ps[i].CloseMainWindow();
                    }
                }
                catch
                {
                }
            }
            Thread.Sleep(2000);

            List<Process> left = RemoteProcs();
            if (left.Count > 0)
            {
                L("          强制结束残留进程", LogKind.Dim);
                for (int i = 0; i < left.Count; i++)
                {
                    try
                    {
                        left[i].Kill();
                        left[i].WaitForExit(5000);
                    }
                    catch
                    {
                    }
                }
            }
            for (int i = 0; i < 20; i++)
            {
                if (RemoteProcs().Count == 0)
                {
                    L("          客户端已完全退出", LogKind.Ok);
                    return true;
                }
                Thread.Sleep(500);
            }
            List<Process> still = RemoteProcs();
            L("          仍有进程无法结束：" + ProcText(still), LogKind.Warn);
            L("          请右键托盘图标退出后重试。", LogKind.Warn);
            return false;
        }

        // ---------------------------------------------------------------- 物理层
        string Hash256(string path)
        {
            try
            {
                using (FileStream fs = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite))
                using (System.Security.Cryptography.SHA256 sha = System.Security.Cryptography.SHA256.Create())
                {
                    byte[] h = sha.ComputeHash(fs);
                    StringBuilder sb = new StringBuilder();
                    for (int i = 0; i < h.Length; i++)
                    {
                        sb.Append(h[i].ToString("X2"));
                    }
                    return sb.ToString();
                }
            }
            catch
            {
                return "";
            }
        }

        bool DisableUpgrade(string binDir)
        {
            string exe = Path.Combine(binDir, "Upgrade.exe");
            string off = exe + ".off";

            if (!File.Exists(exe))
            {
                if (File.Exists(off))
                {
                    L("          C 层：Upgrade.exe 已不存在，保留 .off 备份", LogKind.Dim);
                }
                else
                {
                    L("          C 层：bin 里没有 Upgrade.exe，跳过", LogKind.Dim);
                }
                return true;
            }

            if (File.Exists(off))
            {
                string h1 = Hash256(exe);
                string h2 = Hash256(off);
                if (h1.Length > 0 && h1 == h2)
                {
                    try
                    {
                        File.Delete(exe);
                        L("          C 层：已删除 Upgrade.exe（与 .off 内容相同）", LogKind.Ok);
                        return true;
                    }
                    catch (Exception ex)
                    {
                        L("          C 层：删除失败 —— " + ex.Message, LogKind.Warn);
                        return false;
                    }
                }
                try
                {
                    File.Delete(exe + ".off2");
                }
                catch
                {
                }
                try
                {
                    File.Move(exe, exe + ".off2");
                    L("          C 层：.off 内容不同，本次改为 .off2", LogKind.Ok);
                    return true;
                }
                catch (Exception ex)
                {
                    L("          C 层：改名失败 —— " + ex.Message, LogKind.Warn);
                    return false;
                }
            }

            try
            {
                File.Move(exe, off);
                L("          C 层：Upgrade.exe 已改名为 .off", LogKind.Ok);
                return true;
            }
            catch (Exception ex)
            {
                L("          C 层：改名失败 —— " + ex.Message, LogKind.Warn);
                return false;
            }
        }

        static SecurityIdentifier WorldSid()
        {
            return new SecurityIdentifier(WellKnownSidType.WorldSid, null);
        }

        static bool HasDeny(DirectoryInfo di)
        {
            try
            {
                DirectorySecurity sec = di.GetAccessControl();
                AuthorizationRuleCollection rules = sec.GetAccessRules(true, true, typeof(SecurityIdentifier));
                SecurityIdentifier world = WorldSid();
                for (int i = 0; i < rules.Count; i++)
                {
                    FileSystemAccessRule r = rules[i] as FileSystemAccessRule;
                    if (r == null)
                    {
                        continue;
                    }
                    if (r.AccessControlType == AccessControlType.Deny && r.IdentityReference.Value == world.Value)
                    {
                        return true;
                    }
                }
            }
            catch
            {
            }
            return false;
        }

        bool LockDownload(string dir)
        {
            if (!Directory.Exists(dir))
            {
                L("          D 层：没有 Download 目录，跳过", LogKind.Dim);
                return true;
            }
            try
            {
                DirectoryInfo di = new DirectoryInfo(dir);
                if (HasDeny(di))
                {
                    L("          D 层：Download 目录已锁定", LogKind.Dim);
                    return true;
                }
                DirectorySecurity sec = di.GetAccessControl();
                FileSystemRights rights = FileSystemRights.CreateFiles | FileSystemRights.WriteData | FileSystemRights.AppendData;
                FileSystemAccessRule rule = new FileSystemAccessRule(
                    WorldSid(), rights,
                    InheritanceFlags.ContainerInherit | InheritanceFlags.ObjectInherit,
                    PropagationFlags.None, AccessControlType.Deny);
                sec.AddAccessRule(rule);
                di.SetAccessControl(sec);
                L("          D 层：Download 目录已禁止 Everyone 写入", LogKind.Ok);
                return true;
            }
            catch (Exception ex)
            {
                L("          D 层：设置 ACL 失败 —— " + ex.Message, LogKind.Warn);
                return false;
            }
        }

        bool UnlockDownload(string dir)
        {
            if (!Directory.Exists(dir))
            {
                return true;
            }
            try
            {
                DirectoryInfo di = new DirectoryInfo(dir);
                DirectorySecurity sec = di.GetAccessControl();
                AuthorizationRuleCollection rules = sec.GetAccessRules(true, true, typeof(SecurityIdentifier));
                SecurityIdentifier world = WorldSid();
                bool any = false;
                for (int i = 0; i < rules.Count; i++)
                {
                    FileSystemAccessRule r = rules[i] as FileSystemAccessRule;
                    if (r == null)
                    {
                        continue;
                    }
                    if (r.AccessControlType == AccessControlType.Deny && r.IdentityReference.Value == world.Value)
                    {
                        sec.RemoveAccessRule(r);
                        any = true;
                    }
                }
                if (!any)
                {
                    L("          D 层：没有需要移除的拒绝规则", LogKind.Dim);
                    return true;
                }
                di.SetAccessControl(sec);
                L("          D 层：Download 写入限制已解除", LogKind.Ok);
                return true;
            }
            catch (Exception ex)
            {
                L("          D 层：移除限制失败 —— " + ex.Message, LogKind.Warn);
                return false;
            }
        }

        // ---------------------------------------------------------------- 安装目录
        static void AddRegCands(List<string> cands, RegistryKey root, string sub)
        {
            try
            {
                using (RegistryKey k = root.OpenSubKey(sub))
                {
                    if (k == null)
                    {
                        return;
                    }
                    string[] names = k.GetSubKeyNames();
                    for (int i = 0; i < names.Length; i++)
                    {
                        try
                        {
                            using (RegistryKey it = k.OpenSubKey(names[i]))
                            {
                                if (it == null)
                                {
                                    continue;
                                }
                                string dn = it.GetValue("DisplayName") as string;
                                string ico = it.GetValue("DisplayIcon") as string;
                                string loc = it.GetValue("InstallLocation") as string;
                                bool hit = false;
                                if (dn != null)
                                {
                                    if (dn.IndexOf("UU远程", StringComparison.Ordinal) >= 0)
                                    {
                                        hit = true;
                                    }
                                    if (dn.IndexOf("UU Remote", StringComparison.OrdinalIgnoreCase) >= 0)
                                    {
                                        hit = true;
                                    }
                                    if (dn.IndexOf("GameViewer", StringComparison.OrdinalIgnoreCase) >= 0)
                                    {
                                        hit = true;
                                    }
                                }
                                if (!hit && ico != null && ico.IndexOf("GameViewer", StringComparison.OrdinalIgnoreCase) >= 0)
                                {
                                    hit = true;
                                }
                                if (!hit)
                                {
                                    continue;
                                }
                                if (!string.IsNullOrEmpty(ico))
                                {
                                    string p1 = ico.Split(',')[0].Trim().Trim('"');
                                    if (p1.Length > 0)
                                    {
                                        string d1 = Path.GetDirectoryName(p1);
                                        if (!string.IsNullOrEmpty(d1))
                                        {
                                            cands.Add(d1);
                                            string d2 = Path.GetDirectoryName(d1);
                                            if (!string.IsNullOrEmpty(d2))
                                            {
                                                cands.Add(d2);
                                            }
                                        }
                                    }
                                }
                                if (!string.IsNullOrEmpty(loc))
                                {
                                    cands.Add(loc.Trim().Trim('"').TrimEnd('\\'));
                                }
                            }
                        }
                        catch
                        {
                        }
                    }
                }
            }
            catch
            {
            }
        }

        static bool LooksLikeRoot(string dir)
        {
            if (string.IsNullOrEmpty(dir))
            {
                return false;
            }
            try
            {
                return File.Exists(Path.Combine(dir, @"bin\GameViewer.exe"));
            }
            catch
            {
                return false;
            }
        }

        static string Normalize(string dir)
        {
            string p = dir.Trim().Trim('"').TrimEnd('\\');
            if (LooksLikeRoot(p))
            {
                return Path.GetFullPath(p);
            }
            if (Path.GetFileName(p).Equals("bin", StringComparison.OrdinalIgnoreCase))
            {
                string par = Path.GetDirectoryName(p);
                if (LooksLikeRoot(par))
                {
                    return Path.GetFullPath(par);
                }
            }
            return null;
        }

        // ---------------------------------------------------------------- 卸载入口
        static string ScanUninstall(RegistryKey root, string sub)
        {
            try
            {
                using (RegistryKey k = root.OpenSubKey(sub))
                {
                    if (k == null)
                    {
                        return "";
                    }
                    string[] names = k.GetSubKeyNames();
                    for (int i = 0; i < names.Length; i++)
                    {
                        try
                        {
                            using (RegistryKey it = k.OpenSubKey(names[i]))
                            {
                                if (it == null)
                                {
                                    continue;
                                }
                                string dn = it.GetValue("DisplayName") as string;
                                if (dn == null)
                                {
                                    continue;
                                }
                                bool hit = dn.IndexOf("UU远程", StringComparison.Ordinal) >= 0
                                    || dn.IndexOf("UU Remote", StringComparison.OrdinalIgnoreCase) >= 0
                                    || dn.IndexOf("GameViewer", StringComparison.OrdinalIgnoreCase) >= 0;
                                if (!hit)
                                {
                                    continue;
                                }
                                string us = it.GetValue("UninstallString") as string;
                                if (!string.IsNullOrEmpty(us))
                                {
                                    return us;
                                }
                            }
                        }
                        catch
                        {
                        }
                    }
                }
            }
            catch
            {
            }
            return "";
        }

        public static string FindUninstallString()
        {
            RegistryKey[] roots = new RegistryKey[] { Registry.LocalMachine, Registry.CurrentUser };
            string[] subs = new string[]
            {
                @"SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall",
                @"SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall"
            };
            for (int i = 0; i < roots.Length; i++)
            {
                for (int j = 0; j < subs.Length; j++)
                {
                    string r = ScanUninstall(roots[i], subs[j]);
                    if (!string.IsNullOrEmpty(r))
                    {
                        return r;
                    }
                }
            }
            return "";
        }

        // 在 dir 里找官方安装包：优先基线 4.46.0.4716（带不带 "2." 这类序号都行），
        // 否则取版本号最大的 *UURemote_Setup_*.exe —— 序号是给自己排序用的，会变。
        public static string FindSetup(string dir)
        {
            if (string.IsNullOrEmpty(dir))
            {
                return null;
            }
            string[] exact = new string[]
            {
                "2.UURemote_Setup_4.46.0.4716.exe",
                "UURemote_Setup_4.46.0.4716.exe"
            };
            for (int i = 0; i < exact.Length; i++)
            {
                string p = Path.Combine(dir, exact[i]);
                if (File.Exists(p))
                {
                    return p;
                }
            }

            string best = null;
            Version bestVer = null;
            DateTime bestTime = DateTime.MinValue;
            try
            {
                string[] files = Directory.GetFiles(dir, "*UURemote_Setup_*.exe");
                for (int i = 0; i < files.Length; i++)
                {
                    Version v = SetupVersionOf(files[i]);
                    if (v != null)
                    {
                        if (bestVer == null || v > bestVer)
                        {
                            best = files[i];
                            bestVer = v;
                        }
                    }
                    else if (bestVer == null)
                    {
                        DateTime t = File.GetLastWriteTime(files[i]);
                        if (t > bestTime)
                        {
                            best = files[i];
                            bestTime = t;
                        }
                    }
                }
            }
            catch
            {
            }
            return best;
        }

        static Version SetupVersionOf(string path)
        {
            string name = Path.GetFileName(path);
            int i = 0;
            while (i < name.Length)
            {
                if (!char.IsDigit(name[i]))
                {
                    i++;
                    continue;
                }
                int j = i;
                int dots = 0;
                while (j < name.Length && (char.IsDigit(name[j]) || name[j] == '.'))
                {
                    if (name[j] == '.')
                    {
                        dots++;
                    }
                    j++;
                }
                if (dots == 3)
                {
                    string cand = name.Substring(i, j - i).TrimEnd('.');
                    Version v;
                    if (Version.TryParse(cand, out v))
                    {
                        return v;
                    }
                }
                i = j;
            }
            return null;
        }

        public static string ResolveRoot(string given)
        {
            if (!string.IsNullOrEmpty(given))
            {
                if (!Directory.Exists(given))
                {
                    throw new Exception("路径不存在：" + given);
                }
                string r = Normalize(given);
                if (r == null)
                {
                    throw new Exception("该目录下找不到 bin\\GameViewer.exe：" + given);
                }
                return r;
            }

            List<string> found = ScanInstalls(false, null);
            if (found.Count > 0)
            {
                return found[0];
            }

            throw new Exception("没找到 UU 远程安装目录，请点「自动扫描」重新扫一遍，或用「选择目录」手工指定含 bin\\GameViewer.exe 的那一层。");
        }

        // ---------------------------------------------------------------- 扫描安装目录
        // deep=false：只查低成本高命中的来源（运行进程 / 服务 / 卸载注册表 / 常见路径）
        // deep=true ：前者都没结果时，再按关键字剪枝遍历各个磁盘
        public static List<string> ScanInstalls(bool deep, Action<string> note)
        {
            return ScanInstalls(deep, false, note);
        }

        // forceWalk：跳过“已经找到就不遍历磁盘”的短路，仅用于自检
        public static List<string> ScanInstalls(bool deep, bool forceWalk, Action<string> note)
        {
            List<string> found = new List<string>();

            if (note != null)
            {
                note("正在检查运行中的客户端进程");
            }
            try
            {
                Process[] ps = Process.GetProcesses();
                for (int i = 0; i < ps.Length; i++)
                {
                    try
                    {
                        if (ps[i].ProcessName.IndexOf("GameViewer", StringComparison.OrdinalIgnoreCase) < 0)
                        {
                            continue;
                        }
                        string path = null;
                        try
                        {
                            path = ps[i].MainModule.FileName;
                        }
                        catch
                        {
                        }
                        AddRoot(found, path);
                    }
                    catch
                    {
                    }
                    finally
                    {
                        try
                        {
                            ps[i].Dispose();
                        }
                        catch
                        {
                        }
                    }
                }
            }
            catch
            {
            }

            if (note != null)
            {
                note("正在检查客户端服务注册项");
            }
            try
            {
                using (RegistryKey svcs = Registry.LocalMachine.OpenSubKey(@"SYSTEM\CurrentControlSet\Services"))
                {
                    if (svcs != null)
                    {
                        string[] sns = svcs.GetSubKeyNames();
                        for (int i = 0; i < sns.Length; i++)
                        {
                            string nm = sns[i];
                            if (nm.IndexOf("GameViewer", StringComparison.OrdinalIgnoreCase) < 0 &&
                                nm.IndexOf("NetEase", StringComparison.OrdinalIgnoreCase) < 0 &&
                                nm.IndexOf("UURemote", StringComparison.OrdinalIgnoreCase) < 0)
                            {
                                continue;
                            }
                            try
                            {
                                using (RegistryKey s = svcs.OpenSubKey(nm))
                                {
                                    if (s != null)
                                    {
                                        AddRoot(found, s.GetValue("ImagePath") as string);
                                    }
                                }
                            }
                            catch
                            {
                            }
                        }
                    }
                }
            }
            catch
            {
            }

            if (note != null)
            {
                note("正在读取卸载注册表");
            }
            List<string> regs = new List<string>();
            AddRegCands(regs, Registry.LocalMachine, @"SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall");
            AddRegCands(regs, Registry.LocalMachine, @"SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall");
            AddRegCands(regs, Registry.CurrentUser, @"SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall");
            AddRegCands(regs, Registry.CurrentUser, @"SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall");
            for (int i = 0; i < regs.Count; i++)
            {
                AddRoot(found, regs[i]);
            }

            if (note != null)
            {
                note("正在检查常见安装位置");
            }
            string[] bases = new string[]
            {
                Environment.GetEnvironmentVariable("ProgramFiles"),
                Environment.GetEnvironmentVariable("ProgramFiles(x86)"),
                Environment.GetEnvironmentVariable("ProgramData"),
                Environment.GetEnvironmentVariable("LOCALAPPDATA"),
                Environment.GetEnvironmentVariable("APPDATA"),
                Environment.GetEnvironmentVariable("USERPROFILE")
            };
            for (int i = 0; i < bases.Length; i++)
            {
                if (string.IsNullOrEmpty(bases[i]))
                {
                    continue;
                }
                AddRoot(found, Path.Combine(bases[i], @"Netease\GameViewer"));
                AddRoot(found, Path.Combine(bases[i], @"Programs\Netease\GameViewer"));
                AddRoot(found, Path.Combine(bases[i], @"Programs\UU远程\GameViewer"));
                AddRoot(found, Path.Combine(bases[i], @"网易UU远程\GameViewer"));
            }
            string[] fixedDirs = new string[]
            {
                @"D:\Program Files\Netease\GameViewer",
                @"C:\Program Files\Netease\GameViewer",
                @"C:\Program Files (x86)\Netease\GameViewer",
                @"D:\Netease\GameViewer",
                @"C:\Netease\GameViewer",
                @"D:\UU远程\GameViewer",
                @"C:\UU远程\GameViewer",
                @"D:\Games\Netease\GameViewer",
                @"E:\Program Files\Netease\GameViewer",
                @"E:\Netease\GameViewer"
            };
            for (int i = 0; i < fixedDirs.Length; i++)
            {
                AddRoot(found, fixedDirs[i]);
            }

            if (deep && (found.Count == 0 || forceWalk))
            {
                if (note != null)
                {
                    note("正在遍历磁盘目录（可能需要几秒）");
                }
                int budget = 6000;
                try
                {
                    DriveInfo[] ds = DriveInfo.GetDrives();
                    for (int i = 0; i < ds.Length; i++)
                    {
                        bool ready = false;
                        try
                        {
                            ready = ds[i].IsReady &&
                                    (ds[i].DriveType == DriveType.Fixed || ds[i].DriveType == DriveType.Removable);
                        }
                        catch
                        {
                        }
                        if (!ready)
                        {
                            continue;
                        }
                        ScanLevel(ds[i].RootDirectory.FullName, 0, 3, ref budget, found);
                        if (budget <= 0)
                        {
                            break;
                        }
                    }
                }
                catch
                {
                }
            }

            return found;
        }

        // 只在浅两层“看全部”，更深的层只看目录名像的，避免全盘 IO 爆炸
        static void ScanLevel(string dir, int depth, int maxDepth, ref int budget, List<string> found)
        {
            if (budget <= 0)
            {
                return;
            }
            string[] subs;
            try
            {
                subs = Directory.GetDirectories(dir);
            }
            catch
            {
                return;
            }
            for (int i = 0; i < subs.Length; i++)
            {
                if (budget <= 0)
                {
                    return;
                }
                budget--;
                string s = subs[i];
                string nm = Path.GetFileName(s);
                if (SkipDir(nm))
                {
                    continue;
                }
                if (LooksLikeRoot(s))
                {
                    AddRoot(found, s);
                    continue;
                }
                if (depth + 1 >= maxDepth)
                {
                    continue;
                }
                if (depth >= 1 && !NameHint(nm))
                {
                    continue;
                }
                ScanLevel(s, depth + 1, maxDepth, ref budget, found);
            }
        }

        static bool SkipDir(string name)
        {
            string[] skip = new string[]
            {
                "Windows", "$Recycle.Bin", "System Volume Information", "$WinREAgent",
                "Config.Msi", "Recovery", "node_modules", ".git", ".svn", "WindowsApps"
            };
            for (int i = 0; i < skip.Length; i++)
            {
                if (string.Equals(name, skip[i], StringComparison.OrdinalIgnoreCase))
                {
                    return true;
                }
            }
            return false;
        }

        static bool NameHint(string name)
        {
            string[] hints = new string[]
            {
                "Netease", "NetEase", "GameViewer", "UU", "Game", "Viewer",
                "Program", "Software", "App", "Tool", "网易", "远程", "软件", "应用", "游戏"
            };
            for (int i = 0; i < hints.Length; i++)
            {
                if (name.IndexOf(hints[i], StringComparison.OrdinalIgnoreCase) >= 0)
                {
                    return true;
                }
            }
            return false;
        }

        // 把任意线索（exe 路径 / 带参数的 ImagePath / bin 目录 / 根目录）折算成合法安装根
        static void AddRoot(List<string> list, string path)
        {
            if (string.IsNullOrEmpty(path))
            {
                return;
            }
            string p = path.Trim();
            if (p.Length == 0)
            {
                return;
            }
            if (p[0] == '"')
            {
                int e = p.IndexOf('"', 1);
                if (e > 1)
                {
                    p = p.Substring(1, e - 1);
                }
            }
            else
            {
                int e = p.IndexOf(".exe", StringComparison.OrdinalIgnoreCase);
                if (e > 0)
                {
                    p = p.Substring(0, e + 4);
                }
            }
            p = p.Trim().Trim('"').TrimEnd('\\');
            if (p.Length == 0)
            {
                return;
            }
            if (p.EndsWith(".exe", StringComparison.OrdinalIgnoreCase))
            {
                try
                {
                    p = Path.GetDirectoryName(p);
                }
                catch
                {
                    return;
                }
            }
            string r = null;
            try
            {
                r = Normalize(p);
            }
            catch
            {
            }
            if (r == null)
            {
                return;
            }
            r = r.TrimEnd('\\');
            for (int i = 0; i < list.Count; i++)
            {
                if (string.Equals(list[i], r, StringComparison.OrdinalIgnoreCase))
                {
                    return;
                }
            }
            list.Add(r);
        }

        // ---------------------------------------------------------------- 状态
        public StatusInfo GetStatus(string root)
        {
            StatusInfo st = new StatusInfo();
            st.Root = root;
            string exe = Path.Combine(root, @"bin\GameViewer.exe");
            if (File.Exists(exe))
            {
                try
                {
                    byte[] b = ReadShared(exe);
                    st.SpotA = IndexOf(b, SigANew, 0, b.Length) >= 0;
                    st.SpotB = IndexOf(b, SigBNew, 0, b.Length) >= 0;
                }
                catch
                {
                }
                try
                {
                    st.Version = FileVersionInfo.GetVersionInfo(exe).FileVersion;
                }
                catch
                {
                }
            }
            string upExe = Path.Combine(root, @"bin\Upgrade.exe");
            string upOff = upExe + ".off";
            st.UpgradeDisabled = File.Exists(upOff) && !File.Exists(upExe);
            st.DownloadLocked = HasDeny(new DirectoryInfo(Path.Combine(root, "Download")));
            return st;
        }

        public static bool IsAdmin()
        {
            try
            {
                WindowsIdentity id = WindowsIdentity.GetCurrent();
                WindowsPrincipal p = new WindowsPrincipal(id);
                return p.IsInRole(WindowsBuiltInRole.Administrator);
            }
            catch
            {
                return false;
            }
        }

        // ---------------------------------------------------------------- 打补丁
        public bool Apply()
        {
            if (string.IsNullOrEmpty(Root))
            {
                L("没有安装目录", LogKind.Err);
                return false;
            }
            string binDir = Path.Combine(Root, "bin");
            string client = Path.Combine(Root, Targets[0]);
            if (!File.Exists(client))
            {
                L("找不到 bin\\GameViewer.exe：" + client, LogKind.Err);
                return false;
            }

            Step(1, 6, "关闭客户端");
            if (NoKill)
            {
                L("          已跳过（不去动进程）", LogKind.Dim);
            }
            else
            {
                StopService();
                StopProcesses();
            }

            Step(2, 6, "读取组件");
            List<Comp> comps = new List<Comp>();
            for (int i = 0; i < Targets.Length; i++)
            {
                string p = Path.Combine(Root, Targets[i]);
                if (!File.Exists(p))
                {
                    L("          缺失，跳过：" + Targets[i], LogKind.Dim);
                    continue;
                }
                Comp c = new Comp();
                c.Rel = Targets[i];
                c.Path = p;
                byte[] b = null;
                try
                {
                    b = ReadShared(p);
                }
                catch (Exception ex)
                {
                    L("          读取失败：" + Targets[i] + " —— " + ex.Message, LogKind.Err);
                    continue;
                }
                string tag = GetVersionTag(b);
                c.Tag = tag == null ? "" : tag;
                if (i == 0)
                {
                    List<Sec> secs = GetSections(b);
                    Spot sa = FindSpotA(b, secs);
                    Spot sb = FindSpotB(b, secs);
                    if (sa == null)
                    {
                        L("          A 强制更新：未找到补丁点", LogKind.Warn);
                    }
                    else
                    {
                        c.OffA = sa.Off;
                        c.HowA = sa.How;
                        L("          A 强制更新：@" + sa.Off.ToString("X") + "（" + HowText(sa.How) + "）", LogKind.Dim);
                    }
                    if (sb == null)
                    {
                        L("          B 静默升级：未找到补丁点", LogKind.Warn);
                    }
                    else
                    {
                        c.OffB = sb.Off;
                        c.HowB = sb.How;
                        L("          B 静默升级：@" + sb.Off.ToString("X") + "（" + HowText(sb.How) + "）", LogKind.Dim);
                    }
                }
                L("          " + ShortName(c.Rel) + "  版本 " + (c.Tag.Length == 0 ? "未识别" : c.Tag), LogKind.Dim);
                comps.Add(c);
            }
            if (comps.Count == 0)
            {
                L("没有可处理的组件", LogKind.Err);
                return false;
            }

            Step(3, 6, "校验版本一致性");
            List<string> tags = new List<string>();
            for (int i = 0; i < comps.Count; i++)
            {
                if (comps[i].Tag.Length > 0 && !tags.Contains(comps[i].Tag))
                {
                    tags.Add(comps[i].Tag);
                }
            }
            if (tags.Count > 1 && !Force)
            {
                L("          四个组件版本不一致：" + string.Join(" / ", tags.ToArray()), LogKind.Err);
                L("          这样打下去客户端会静默退出，已中止。", LogKind.Err);
                L("          请先让官方客户端自动升级到同一版本，或加 -Force 强行继续。", LogKind.Dim);
                return false;
            }
            if (tags.Count == 0)
            {
                L("          没有识别到版本串，本次跳过版本伪装（A/B/C/D 照常）", LogKind.Warn);
            }
            else if (tags.Count == 1)
            {
                L("          版本串 " + tags[0], LogKind.Dim);
            }

            Step(4, 6, "生成变更计划");
            int plan = 0;
            for (int i = 0; i < comps.Count; i++)
            {
                Comp c = comps[i];
                bool ver = !NoSpoof && c.Tag.Length > 0 && c.Tag != TargetVersion;
                if (ver)
                {
                    L("          版本伪装    " + ShortName(c.Rel) + "  " + c.Tag + " -> " + TargetVersion, LogKind.Info);
                    plan++;
                }
                if (i == 0)
                {
                    if (c.NeedA)
                    {
                        L("          强制更新    写入 0x74 -> 0xEB", LogKind.Info);
                        plan++;
                    }
                    if (c.NeedB)
                    {
                        L("          静默升级    写入 0x74 -> 0xEB", LogKind.Info);
                        plan++;
                    }
                    if (!c.NeedA && !c.NeedB && c.HowA == "already" && c.HowB == "already")
                    {
                        L("          主程序      已经是补丁状态", LogKind.Dim);
                    }
                }
            }
            if (!NoPhysical)
            {
                L("          物理兜底    Upgrade.exe 改名 + 锁 Download", LogKind.Info);
                plan++;
            }
            if (plan == 0)
            {
                L("          无需变更", LogKind.Dim);
            }
            if (Dry)
            {
                L("          预检模式：不写入任何字节", LogKind.Warn);
            }

            Step(5, 6, "写入补丁");
            int fail = 0;
            int changedFiles = 0;
            for (int i = 0; i < comps.Count; i++)
            {
                Comp c = comps[i];
                bool ver = !NoSpoof && c.Tag.Length > 0 && c.Tag != TargetVersion;
                bool ab = (i == 0) && (c.NeedA || c.NeedB);
                if (!ver && !ab)
                {
                    continue;
                }
                if (Dry)
                {
                    L("          将写入：" + c.Rel, LogKind.Dim);
                    continue;
                }
                byte[] orig;
                try
                {
                    orig = ReadShared(c.Path);
                }
                catch (Exception ex)
                {
                    L("          读取失败：" + c.Rel + " —— " + ex.Message, LogKind.Err);
                    fail++;
                    continue;
                }
                byte[] work = (byte[])orig.Clone();
                int nVer = 0;
                if (ver)
                {
                    nVer = SetVersionTag(work, c.Tag, TargetVersion);
                }
                if (i == 0)
                {
                    if (c.NeedA && c.OffA > 0 && c.OffA < work.Length)
                    {
                        work[c.OffA] = 0xEB;
                    }
                    if (c.NeedB && c.OffB > 0 && c.OffB < work.Length)
                    {
                        work[c.OffB] = 0xEB;
                    }
                }
                string bak = c.Path + ".bak-orig";
                if (!File.Exists(bak))
                {
                    try
                    {
                        File.WriteAllBytes(bak, orig);
                    }
                    catch (Exception ex)
                    {
                        L("          备份失败：" + c.Rel + " —— " + ex.Message, LogKind.Warn);
                    }
                }
                if (!WriteRetry(c.Path, work, 20))
                {
                    fail++;
                    continue;
                }
                changedFiles++;
                string msg = "          " + ShortName(c.Rel) + " 已写入";
                if (nVer > 0)
                {
                    msg = msg + "，版本 " + nVer + " 处";
                }
                if (i == 0 && (c.NeedA || c.NeedB))
                {
                    msg = msg + "，A/B 各 1 字节";
                }
                L(msg, LogKind.Ok);
            }

            Step(6, 6, "物理兜底与校验");
            if (!NoPhysical)
            {
                if (!Dry)
                {
                    DisableUpgrade(binDir);
                    LockDownload(Path.Combine(Root, "Download"));
                }
                else
                {
                    L("          预检：将禁用 Upgrade.exe 并锁定 Download", LogKind.Dim);
                }
            }

            if (!Dry)
            {
                StartService();
            }

            StatusInfo st = GetStatus(Root);
            L("", LogKind.Info);
            L("  ---------- 校验结果 ----------", LogKind.Dim);
            Rep("A 强制更新弹窗", st.SpotA, "已拦截", "未生效");
            Rep("B 闲时静默升级", st.SpotB, "已拦截", "未生效");
            if (NoPhysical)
            {
                L("          C/D 层：已跳过", LogKind.Dim);
            }
            else
            {
                Rep("C 升级器 Upgrade", st.UpgradeDisabled, "已禁用", "未禁用");
                Rep("D Download 目录", st.DownloadLocked, "已禁止写入", "仍可写");
            }
            L("          当前版本 " + st.Version, LogKind.Dim);

            bool coreOk = true;
            if (comps.Count > 0 && comps[0].OffA >= 0 && !st.SpotA)
            {
                coreOk = false;
            }
            if (comps.Count > 0 && comps[0].OffB >= 0 && !st.SpotB)
            {
                coreOk = false;
            }
            if (fail > 0)
            {
                coreOk = false;
            }
            if (Dry)
            {
                L("", LogKind.Info);
                L("  预检完成，未写入任何字节。", LogKind.Warn);
                return true;
            }
            if (!coreOk)
            {
                L("", LogKind.Info);
                L("  有项目没生效，通常是文件仍被占用。请彻底退出客户端后重跑。", LogKind.Err);
                return false;
            }
            L("", LogKind.Info);
            L("  全部完成：无强制更新弹窗、无闲时静默升级、版本已伪装。", LogKind.Ok);
            L("  共写入 " + changedFiles + " 个文件。", LogKind.Dim);
            return true;
        }

        static string HowText(string how)
        {
            if (how == "exact")
            {
                return "精确特征";
            }
            if (how == "heuristic")
            {
                return "启发式定位";
            }
            return "已是补丁状态";
        }

        public static string ShortName(string rel)
        {
            if (rel.IndexOf("Server", StringComparison.Ordinal) >= 0)
            {
                return "Server  ";
            }
            if (rel.IndexOf("Healthd", StringComparison.Ordinal) >= 0)
            {
                return "Healthd ";
            }
            if (rel.IndexOf("Launcher", StringComparison.Ordinal) >= 0)
            {
                return "Launcher";
            }
            return "Client  ";
        }

        void Rep(string label, bool ok, string good, string bad)
        {
            if (ok)
            {
                L("          [OK] " + label + "  " + good, LogKind.Ok);
            }
            else
            {
                L("          [!]  " + label + "  " + bad, LogKind.Warn);
            }
        }

        // ---------------------------------------------------------------- 还原
        public bool Revert()
        {
            if (string.IsNullOrEmpty(Root))
            {
                L("没有安装目录", LogKind.Err);
                return false;
            }
            string binDir = Path.Combine(Root, "bin");

            Step(1, 2, "断开客户端");
            if (NoKill)
            {
                L("          已跳过（不去动进程）", LogKind.Dim);
            }
            else
            {
                StopService();
                StopProcesses();
            }

            Step(2, 2, "还原文件与权限");
            int n = 0;
            int fail = 0;
            for (int i = 0; i < Targets.Length; i++)
            {
                string p = Path.Combine(Root, Targets[i]);
                string bak = p + ".bak-orig";
                if (!File.Exists(bak))
                {
                    if (File.Exists(p))
                    {
                        L("          没有备份，无法还原：" + Targets[i], LogKind.Warn);
                    }
                    else
                    {
                        L("          文件与备份都不存在，跳过：" + Targets[i], LogKind.Dim);
                    }
                    continue;
                }
                if (Dry)
                {
                    L("          将还原：" + Targets[i], LogKind.Dim);
                    n++;
                    continue;
                }
                try
                {
                    byte[] b = File.ReadAllBytes(bak);
                    if (!WriteRetry(p, b, 20))
                    {
                        fail++;
                        continue;
                    }
                    L("          已还原：" + Targets[i], LogKind.Ok);
                    n++;
                }
                catch (Exception ex)
                {
                    L("          还原失败：" + Targets[i] + " —— " + ex.Message, LogKind.Err);
                    fail++;
                }
            }

            string upExe = Path.Combine(binDir, "Upgrade.exe");
            string upOff = upExe + ".off";
            string upOff2 = upExe + ".off2";
            if (!File.Exists(upExe))
            {
                try
                {
                    if (File.Exists(upOff))
                    {
                        File.Move(upOff, upExe);
                        L("          Upgrade.exe 已恢复", LogKind.Ok);
                    }
                    else if (File.Exists(upOff2))
                    {
                        File.Move(upOff2, upExe);
                        L("          Upgrade.exe 已从 .off2 恢复", LogKind.Ok);
                    }
                }
                catch (Exception ex)
                {
                    L("          恢复 Upgrade.exe 失败 —— " + ex.Message, LogKind.Warn);
                }
            }

            if (!NoPhysical)
            {
                UnlockDownload(Path.Combine(Root, "Download"));
            }

            StatusInfo st = GetStatus(Root);
            L("", LogKind.Info);
            L("  ---------- 校验 ----------", LogKind.Dim);
            if (st.SpotA)
            {
                L("          [!]  A 强制更新：仍是补丁状态", LogKind.Warn);
            }
            else
            {
                L("          [OK] A 强制更新：已恢复", LogKind.Ok);
            }
            if (st.SpotB)
            {
                L("          [!]  B 闲时升级：仍是补丁状态", LogKind.Warn);
            }
            else
            {
                L("          [OK] B 闲时升级：已恢复", LogKind.Ok);
            }
            if (!NoPhysical)
            {
                if (st.UpgradeDisabled)
                {
                    L("          [!]  C 升级器：仍未恢复", LogKind.Warn);
                }
                else
                {
                    L("          [OK] C 升级器：已恢复", LogKind.Ok);
                }
                if (st.DownloadLocked)
                {
                    L("          [!]  D 目录权限：仍有拒绝规则", LogKind.Warn);
                }
                else
                {
                    L("          [OK] D 目录权限：已解除", LogKind.Ok);
                }
            }
            L("          当前版本 " + st.Version, LogKind.Dim);

            if (Dry)
            {
                L("", LogKind.Info);
                L("  预检完成，未写入任何字节。", LogKind.Warn);
                return true;
            }
            if (!NoKill)
            {
                StartService();
            }
            if (fail > 0 || st.SpotA || st.SpotB)
            {
                L("", LogKind.Info);
                L("  还原未完全成功，见上方提示。", LogKind.Err);
                return false;
            }
            L("", LogKind.Info);
            L("  已还原 " + n + " 个文件，全部完成。", LogKind.Ok);
            L("  下次启动官方客户端可能提示更新，属正常。", LogKind.Dim);
            return true;
        }
    }


    // ==================================================================== 入口
    public static class Program
    {
        [STAThread]
        public static void Main(string[] args)
        {
            // 截图自检：UURemotePatch.exe --shot out.png [安装目录]
            if (args.Length >= 2 && args[0] == "--shot")
            {
                try
                {
                    Application.EnableVisualStyles();
                    Application.SetCompatibleTextRenderingDefault(false);
                    string shotDir = null;
                    for (int i = 2; i < args.Length; i++)
                    {
                        if (!args[i].StartsWith("--"))
                        {
                            shotDir = args[i];
                            break;
                        }
                    }
                    MainForm sf = new MainForm(shotDir);
                    sf.StartPosition = FormStartPosition.Manual;
                    sf.Location = new Point(0, 0);
                    sf.Show();
                    Application.DoEvents();

                    // 可选：--size 980x760，用来验证不同尺寸下的布局
                    for (int i = 0; i < args.Length - 1; i++)
                    {
                        if (args[i] == "--size")
                        {
                            string[] wh = args[i + 1].Split('x', 'X');
                            int w, h;
                            if (wh.Length == 2 && int.TryParse(wh[0], out w) && int.TryParse(wh[1], out h))
                            {
                                sf.Size = new Size(w, h);
                                Application.DoEvents();
                            }
                        }
                    }

                    Thread.Sleep(700);
                    Application.DoEvents();
                    if (Array.IndexOf(args, "--busy") >= 0)
                    {
                        sf.DemoBusy();
                        Application.DoEvents();
                    }
                    using (Bitmap bmp = new Bitmap(sf.Width, sf.Height))
                    {
                        sf.DrawToBitmap(bmp, new Rectangle(0, 0, sf.Width, sf.Height));
                        bmp.Save(args[1], System.Drawing.Imaging.ImageFormat.Png);
                    }
                    sf.Close();
                    return;
                }
                catch (Exception ex)
                {
                    File.WriteAllText(args[1] + ".err.txt", ex.ToString(), Encoding.UTF8);
                    Environment.Exit(3);
                }
            }

            // 无界面自检：UU-Patch.exe --selftest "D:\path" [--revert] [--dry]
            if (args.Length >= 2 && args[0] == "--selftest")
            {
                RunSelfTest(args);
                return;
            }

            // 选择窗自检：UURemotePatch.exe --pickshot out.png "目录1" "目录2"
            if (args.Length >= 3 && args[0] == "--pickshot")
            {
                try
                {
                    Application.EnableVisualStyles();
                    Application.SetCompatibleTextRenderingDefault(false);
                    List<string> ds = new List<string>();
                    for (int i = 2; i < args.Length; i++)
                    {
                        ds.Add(args[i]);
                    }
                    PickForm pf = new PickForm(ds);
                    pf.StartPosition = FormStartPosition.Manual;
                    pf.Location = new Point(0, 0);
                    pf.Show();
                    Application.DoEvents();
                    Thread.Sleep(500);
                    Application.DoEvents();
                    using (Bitmap bmp = new Bitmap(pf.Width, pf.Height))
                    {
                        pf.DrawToBitmap(bmp, new Rectangle(0, 0, pf.Width, pf.Height));
                        bmp.Save(args[1], System.Drawing.Imaging.ImageFormat.Png);
                    }
                    pf.Close();
                    return;
                }
                catch (Exception ex)
                {
                    File.WriteAllText(args[1] + ".err.txt", ex.ToString(), Encoding.UTF8);
                    Environment.Exit(3);
                }
            }

            // 安装包查找自检：UURemotePatch.exe --find-setup <目录> out.txt
            if (args.Length >= 3 && args[0] == "--find-setup")
            {
                string hit = Engine.FindSetup(args[1]);
                File.WriteAllText(args[2], (hit == null ? "(not found)" : hit) + "\r\n", Encoding.UTF8);
                return;
            }

            // 扫描自检：UURemotePatch.exe --scan out.txt [--walk]
            if (args.Length >= 2 && args[0] == "--scan")
            {
                System.Diagnostics.Stopwatch sw = System.Diagnostics.Stopwatch.StartNew();
                List<string> found = Engine.ScanInstalls(true, Array.IndexOf(args, "--walk") >= 0, null);
                sw.Stop();
                StringBuilder sb = new StringBuilder();
                sb.AppendLine("elapsed=" + sw.ElapsedMilliseconds + "ms  count=" + found.Count);
                for (int i = 0; i < found.Count; i++)
                {
                    sb.AppendLine(found[i]);
                }
                File.WriteAllText(args[1], sb.ToString(), Encoding.UTF8);
                return;
            }

            Application.EnableVisualStyles();
            Application.SetCompatibleTextRenderingDefault(false);

            string dir = null;
            if (args.Length >= 1 && !args[0].StartsWith("-"))
            {
                dir = args[0];
            }
            MainForm f = new MainForm(dir);
            Application.Run(f);
        }

        static void RunSelfTest(string[] args)
        {
            StringBuilder sb = new StringBuilder();
            Action<string, LogKind> sink = delegate(string m, LogKind k)
            {
                sb.AppendLine(k.ToString().PadRight(5) + " " + m);
            };
            Action<int, int, string> step = delegate(int n, int t, string label)
            {
                sb.AppendLine("STEP  [" + n + "/" + t + "] " + label);
            };

            Engine e = new Engine();
            e.OnLog = sink;
            e.OnStep = step;
            e.Root = args[1];
            bool revert = Array.IndexOf(args, "--revert") >= 0;
            e.Dry = Array.IndexOf(args, "--dry") >= 0;
            e.Force = Array.IndexOf(args, "--force") >= 0;
            e.NoKill = true;

            bool ok = false;
            try
            {
                ok = revert ? e.Revert() : e.Apply();
            }
            catch (Exception ex)
            {
                sb.AppendLine("EXCEPTION " + ex.ToString());
            }
            string logPath = Path.Combine(Path.GetDirectoryName(
                System.Reflection.Assembly.GetExecutingAssembly().Location), "selftest.log");
            sb.AppendLine("EXIT " + (ok ? "0" : "1"));
            File.WriteAllText(logPath, sb.ToString(), Encoding.UTF8);
            Environment.Exit(ok ? 0 : 1);
        }
    }
}
