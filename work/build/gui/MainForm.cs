// UU 远程 一体化补丁 —— 界面层（无边框沉浸式 / 白底扁平）
// 依赖 UUPatch.cs 里的 Engine / StatusInfo / LogKind

using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.IO;
using System.Runtime.InteropServices;
using System.Threading;
using System.Windows.Forms;

namespace UUPatch
{
    // ---------------------------------------------------------------- 绘制工具
    internal static class Ui
    {
        public static readonly Color Page = Color.FromArgb(246, 247, 249);
        public static readonly Color Card = Color.White;
        public static readonly Color Line = Color.FromArgb(234, 234, 236);
        public static readonly Color Text = Color.FromArgb(17, 17, 17);
        public static readonly Color Sub = Color.FromArgb(136, 138, 142);
        public static readonly Color Blue = Color.FromArgb(10, 132, 255);
        public static readonly Color Green = Color.FromArgb(30, 142, 62);
        public static readonly Color Orange = Color.FromArgb(176, 96, 0);
        public static readonly Color Red = Color.FromArgb(217, 48, 37);
        public static readonly Color Gray = Color.FromArgb(154, 160, 166);
        public static readonly Color Link = Color.FromArgb(120, 124, 130);

        public static readonly Font FTitle = new Font("Microsoft YaHei UI", 19F, FontStyle.Bold);
        public static readonly Font FSub = new Font("Microsoft YaHei UI", 9F);
        public static readonly Font FCardTitle = new Font("Microsoft YaHei UI", 13F, FontStyle.Bold);
        public static readonly Font FCardDesc = new Font("Microsoft YaHei UI", 9F);
        public static readonly Font FPill = new Font("Microsoft YaHei UI", 9F);
        public static readonly Font FTiny = new Font("Microsoft YaHei UI", 8F);

        public static GraphicsPath Round(Rectangle r, int radius)
        {
            GraphicsPath p = new GraphicsPath();
            int d = radius * 2;
            if (d > r.Width)
            {
                d = r.Width;
            }
            if (d > r.Height)
            {
                d = r.Height;
            }
            if (d <= 0)
            {
                p.AddRectangle(r);
                return p;
            }
            p.AddArc(r.X, r.Y, d, d, 180, 90);
            p.AddArc(r.Right - d, r.Y, d, d, 270, 90);
            p.AddArc(r.Right - d, r.Bottom - d, d, d, 0, 90);
            p.AddArc(r.X, r.Bottom - d, d, d, 90, 90);
            p.CloseFigure();
            return p;
        }

        public static void Shadow(Graphics g, Rectangle r, int radius)
        {
            for (int i = 3; i >= 1; i--)
            {
                Rectangle s = new Rectangle(r.X + 1, r.Y + i, r.Width - 2, r.Height - 2);
                using (GraphicsPath p = Round(s, radius))
                using (SolidBrush b = new SolidBrush(Color.FromArgb(7, 0, 0, 0)))
                {
                    g.FillPath(b, p);
                }
            }
        }

        public static void Surface(Graphics g, Rectangle r, int radius)
        {
            using (GraphicsPath p = Round(r, radius))
            {
                using (SolidBrush b = new SolidBrush(Card))
                {
                    g.FillPath(b, p);
                }
                using (Pen pen = new Pen(Line, 1f))
                {
                    g.DrawPath(pen, p);
                }
            }
        }

        public static void TextLeft(Graphics g, string text, Font f, Color c, int x, int y)
        {
            TextRenderer.DrawText(g, text, f, new Point(x, y), c, TextFormatFlags.NoPadding);
        }

        public static void TextMid(Graphics g, string text, Font f, Color c, int x, int w, int y)
        {
            TextRenderer.DrawText(g, text, f, new Rectangle(x, y, w, f.Height + 6), c,
                TextFormatFlags.NoPadding | TextFormatFlags.VerticalCenter);
        }
    }

    // ---------------------------------------------------------------- 大操作卡
    public class ActionCard : Panel
    {
        public string TitleText = "";
        public string DescText = "";
        public Color Accent = Color.FromArgb(10, 132, 255);
        public bool IsOn = true;

        bool hover;

        public ActionCard()
        {
            SetStyle(ControlStyles.AllPaintingInWmPaint | ControlStyles.OptimizedDoubleBuffer
                     | ControlStyles.UserPaint | ControlStyles.ResizeRedraw, true);
            Cursor = Cursors.Hand;
            BackColor = Color.Transparent;
            MouseEnter += new EventHandler(delegate { if (IsOn) { hover = true; Invalidate(); } });
            MouseLeave += new EventHandler(delegate { hover = false; Invalidate(); });
        }

        protected override void OnPaintBackground(PaintEventArgs e)
        {
            e.Graphics.Clear(Ui.Page);
        }

        protected override void OnPaint(PaintEventArgs e)
        {
            Graphics g = e.Graphics;
            g.SmoothingMode = SmoothingMode.AntiAlias;

            Rectangle r = new Rectangle(0, 0, Width - 2, Height - 4);
            Color accent = IsOn ? Accent : Color.FromArgb(205, 205, 205);
            Color titleC = IsOn ? Ui.Text : Color.FromArgb(175, 175, 175);
            Color descC = IsOn ? Ui.Sub : Color.FromArgb(200, 200, 200);

            Ui.Shadow(g, r, 14);
            using (GraphicsPath p = Ui.Round(r, 14))
            {
                using (SolidBrush b = new SolidBrush(hover && IsOn ? Color.FromArgb(252, 252, 253) : Ui.Card))
                {
                    g.FillPath(b, p);
                }
                if (hover && IsOn)
                {
                    using (Pen pen = new Pen(Accent, 1.4f))
                    {
                        g.DrawPath(pen, p);
                    }
                }
            }

            int top = (Height - 50) / 2;
            Rectangle ir = new Rectangle(26, top - 6, 40, 40);
            using (GraphicsPath p = Ui.Round(ir, 11))
            using (SolidBrush b = new SolidBrush(Color.FromArgb(IsOn ? 26 : 12, accent)))
            {
                g.FillPath(b, p);
            }
            using (SolidBrush b = new SolidBrush(accent))
            {
                g.FillRectangle(b, ir.X + 12, ir.Y + 12, 16, 3);
                g.FillRectangle(b, ir.X + 12, ir.Y + 19, 10, 3);
                g.FillRectangle(b, ir.X + 12, ir.Y + 26, 16, 3);
            }

            Ui.TextLeft(g, TitleText, Ui.FCardTitle, titleC, 80, top - 1);
            Ui.TextLeft(g, DescText, Ui.FCardDesc, descC, 82, top + 30);
        }
    }

    // ---------------------------------------------------------------- 状态胶囊
    public class Pill : Panel
    {
        public string Caption = "";
        public bool On;

        public Pill()
        {
            SetStyle(ControlStyles.AllPaintingInWmPaint | ControlStyles.OptimizedDoubleBuffer
                     | ControlStyles.UserPaint | ControlStyles.ResizeRedraw, true);
            BackColor = Color.Transparent;
            Height = 30;
        }

        protected override void OnPaintBackground(PaintEventArgs e)
        {
            e.Graphics.Clear(Ui.Page);
        }

        protected override void OnPaint(PaintEventArgs e)
        {
            Graphics g = e.Graphics;
            g.SmoothingMode = SmoothingMode.AntiAlias;
            Rectangle r = new Rectangle(0, 0, Width - 1, Height - 1);
            using (GraphicsPath p = Ui.Round(r, 8))
            {
                using (SolidBrush b = new SolidBrush(Color.White))
                {
                    g.FillPath(b, p);
                }
                using (Pen pen = new Pen(Color.FromArgb(228, 229, 233), 1f))
                {
                    g.DrawPath(pen, p);
                }
            }
            using (SolidBrush b = new SolidBrush(On ? Ui.Green : Color.FromArgb(212, 212, 212)))
            {
                g.FillEllipse(b, 12, Height / 2 - 3, 6, 6);
            }
            int ty = (Height - Ui.FPill.Height - 6) / 2;
            Ui.TextMid(g, Caption, Ui.FPill, On ? Color.FromArgb(58, 58, 60) : Color.FromArgb(132, 132, 136), 24, Width - 30, ty);
        }

        public void Fit()
        {
            Size s = TextRenderer.MeasureText(Caption, Ui.FPill, new Size(int.MaxValue, 28), TextFormatFlags.NoPadding);
            Width = 24 + s.Width + 14;
            Height = 30;
        }
    }

    // ---------------------------------------------------------------- 日志卡
    public class LogCard : Panel
    {
        public int Pct;

        public LogCard()
        {
            SetStyle(ControlStyles.AllPaintingInWmPaint | ControlStyles.OptimizedDoubleBuffer
                     | ControlStyles.UserPaint | ControlStyles.ResizeRedraw, true);
            BackColor = Color.Transparent;
        }

        protected override void OnPaintBackground(PaintEventArgs e)
        {
            e.Graphics.Clear(Ui.Page);
        }

        protected override void OnPaint(PaintEventArgs e)
        {
            Graphics g = e.Graphics;
            g.SmoothingMode = SmoothingMode.AntiAlias;
            Rectangle r = new Rectangle(0, 0, Width - 2, Height - 4);
            Ui.Shadow(g, r, 14);
            Ui.Surface(g, r, 14);

            if (Pct > 0)
            {
                int w = r.Width - 2;
                int fw = (int)(w * Math.Min(100, Pct) / 100.0);
                Rectangle br = new Rectangle(1, r.Height - 2, Math.Max(4, fw), 2);
                using (GraphicsPath clip = Ui.Round(r, 14))
                {
                    Region old = g.Clip;
                    g.SetClip(clip);
                    using (SolidBrush b = new SolidBrush(Ui.Blue))
                    {
                        g.FillRectangle(b, br);
                    }
                    g.Clip = old;
                }
            }
        }
    }

    // ---------------------------------------------------------------- 窗口按钮
    public class Glyph : Control
    {
        public int Kind; // 0 = 最小化, 1 = 关闭, 2 = 最大化/还原
        public bool Restore; // Kind 2 时：true 表示窗口已最大化，画“还原”图标
        bool hover;

        public Glyph(int kind)
        {
            Kind = kind;
            SetStyle(ControlStyles.AllPaintingInWmPaint | ControlStyles.OptimizedDoubleBuffer
                     | ControlStyles.UserPaint | ControlStyles.ResizeRedraw, true);
            BackColor = Ui.Page;
            Cursor = Cursors.Hand;
            Size = new Size(40, 28);
            MouseEnter += new EventHandler(delegate { hover = true; Invalidate(); });
            MouseLeave += new EventHandler(delegate { hover = false; Invalidate(); });
        }

        protected override void OnPaintBackground(PaintEventArgs e)
        {
            e.Graphics.Clear(Ui.Page);
        }

        protected override void OnPaint(PaintEventArgs e)
        {
            Graphics g = e.Graphics;
            g.SmoothingMode = SmoothingMode.AntiAlias;

            if (hover)
            {
                Color bg = Kind == 1 ? Color.FromArgb(232, 17, 35) : Color.FromArgb(229, 231, 235);
                using (GraphicsPath p = Ui.Round(new Rectangle(0, 1, Width - 1, Height - 3), 7))
                using (SolidBrush b = new SolidBrush(bg))
                {
                    g.FillPath(b, p);
                }
            }

            Color c = Kind == 1 && hover ? Color.White : Color.FromArgb(92, 94, 98);
            using (Pen pen = new Pen(c, 1.2f))
            {
                int cx = Width / 2;
                int cy = Height / 2;
                if (Kind == 0)
                {
                    g.DrawLine(pen, cx - 5, cy, cx + 5, cy);
                }
                else if (Kind == 2)
                {
                    if (Restore)
                    {
                        g.DrawRectangle(pen, cx - 5, cy - 4, 8, 7);
                        g.DrawLine(pen, cx - 2, cy - 4, cx - 2, cy - 6);
                        g.DrawLine(pen, cx - 2, cy - 6, cx + 5, cy - 6);
                        g.DrawLine(pen, cx + 5, cy - 6, cx + 5, cy + 2);
                        g.DrawLine(pen, cx + 5, cy + 2, cx + 3, cy + 2);
                    }
                    else
                    {
                        g.DrawRectangle(pen, cx - 5, cy - 5, 9, 9);
                    }
                }
                else
                {
                    g.DrawLine(pen, cx - 5, cy - 5, cx + 5, cy + 5);
                    g.DrawLine(pen, cx + 5, cy - 5, cx - 5, cy + 5);
                }
            }
        }
    }

    // ---------------------------------------------------------------- 输入框（圆角描边，与卡片同风格）
    public class SoftInput : Panel
    {
        public TextBox Box;
        bool focus;
        bool hover;

        public SoftInput(string text, int w, int h)
        {
            SetStyle(ControlStyles.AllPaintingInWmPaint | ControlStyles.OptimizedDoubleBuffer
                     | ControlStyles.UserPaint | ControlStyles.ResizeRedraw, true);
            BackColor = Color.White;
            Size = new Size(w, h);
            Cursor = Cursors.IBeam;

            Box = new TextBox();
            Box.Text = text;
            Box.BorderStyle = BorderStyle.None;
            Box.BackColor = Color.White;
            Box.ForeColor = Ui.Text;
            Box.Font = Ui.FSub;
            Box.Width = w - 22;
            Box.Location = new Point(11, (h - Box.PreferredHeight) / 2);
            Box.GotFocus += new EventHandler(delegate { focus = true; Invalidate(); });
            Box.LostFocus += new EventHandler(delegate { focus = false; Invalidate(); });
            Box.TextChanged += new EventHandler(delegate { Invalidate(); });
            Controls.Add(Box);

            MouseEnter += new EventHandler(delegate { hover = true; Invalidate(); });
            MouseLeave += new EventHandler(delegate { hover = false; Invalidate(); });
            Click += new EventHandler(delegate { Box.Focus(); });
        }

        public override string Text
        {
            get { return Box == null ? base.Text : Box.Text; }
            set
            {
                if (Box == null)
                {
                    base.Text = value;
                }
                else
                {
                    Box.Text = value;
                }
            }
        }

        public int TextLength
        {
            get { return Box == null ? 0 : Box.TextLength; }
        }

        public int SelectionStart
        {
            get { return Box == null ? 0 : Box.SelectionStart; }
            set { if (Box != null) { Box.SelectionStart = value; } }
        }

        public int SelectionLength
        {
            get { return Box == null ? 0 : Box.SelectionLength; }
            set { if (Box != null) { Box.SelectionLength = value; } }
        }

        protected override void OnEnabledChanged(EventArgs e)
        {
            base.OnEnabledChanged(e);
            if (Box != null)
            {
                Box.ForeColor = Enabled ? Ui.Text : Ui.Sub;
            }
            Invalidate();
        }

        protected override void OnPaintBackground(PaintEventArgs e)
        {
            e.Graphics.Clear(Parent != null ? Parent.BackColor : Ui.Page);
        }

        protected override void OnPaint(PaintEventArgs e)
        {
            Graphics g = e.Graphics;
            g.SmoothingMode = SmoothingMode.AntiAlias;
            Rectangle r = new Rectangle(0, 0, Width - 1, Height - 1);
            using (GraphicsPath p = Ui.Round(r, 8))
            {
                using (SolidBrush b = new SolidBrush(Color.White))
                {
                    g.FillPath(b, p);
                }
                Color c = Color.FromArgb(228, 229, 233);
                float w = 1f;
                if (!Enabled)
                {
                    c = Color.FromArgb(238, 239, 242);
                }
                else if (focus)
                {
                    c = Ui.Blue;
                    w = 1.6f;
                }
                else if (hover)
                {
                    c = Color.FromArgb(203, 205, 210);
                }
                using (Pen pen = new Pen(c, w))
                {
                    g.DrawPath(pen, p);
                }
            }
        }
    }

    // ---------------------------------------------------------------- 顶部链接（矩形框）
    public class LinkText : Control
    {
        public string Url = "";
        bool hover;

        public LinkText(string text, string url)
        {
            Text = text;
            Url = url;
            SetStyle(ControlStyles.AllPaintingInWmPaint | ControlStyles.OptimizedDoubleBuffer
                     | ControlStyles.UserPaint | ControlStyles.ResizeRedraw, true);
            BackColor = Ui.Page;
            Cursor = Cursors.Hand;
            Font = Ui.FTiny;
            Size sz = TextRenderer.MeasureText(Text, Ui.FTiny, new Size(int.MaxValue, 20), TextFormatFlags.NoPadding);
            Size = new Size(sz.Width + 24, 26);
            MouseEnter += new EventHandler(delegate { hover = true; Invalidate(); });
            MouseLeave += new EventHandler(delegate { hover = false; Invalidate(); });
            Click += new EventHandler(delegate { Open(); });
        }

        protected override void OnPaintBackground(PaintEventArgs e)
        {
            e.Graphics.Clear(Ui.Page);
        }

        protected override void OnPaint(PaintEventArgs e)
        {
            Graphics g = e.Graphics;
            g.SmoothingMode = SmoothingMode.AntiAlias;
            Rectangle r = new Rectangle(0, 0, Width - 1, Height - 1);
            using (GraphicsPath p = Ui.Round(r, 8))
            {
                using (SolidBrush b = new SolidBrush(hover ? Color.FromArgb(250, 251, 255) : Color.White))
                {
                    g.FillPath(b, p);
                }
                using (Pen pen = new Pen(hover ? Ui.Blue : Ui.Line, 1f))
                {
                    g.DrawPath(pen, p);
                }
            }
            int y = (Height - Ui.FTiny.Height) / 2 - 1;
            Ui.TextLeft(g, Text, Ui.FTiny, hover ? Ui.Blue : Ui.Link, 12, y);
        }

        void Open()
        {
            try
            {
                Process.Start(Url);
            }
            catch
            {
            }
        }
    }

    // ---------------------------------------------------------------- 次级操作矩形块
    public class ActionTile : Control
    {
        public bool IsOn = true;
        bool hover;

        public ActionTile(string text)
        {
            Text = text;
            SetStyle(ControlStyles.AllPaintingInWmPaint | ControlStyles.OptimizedDoubleBuffer
                     | ControlStyles.UserPaint | ControlStyles.ResizeRedraw, true);
            BackColor = Ui.Page;
            Cursor = Cursors.Hand;
            Font = new Font("Microsoft YaHei UI", 10F);
            MouseEnter += new EventHandler(delegate { if (IsOn) { hover = true; Invalidate(); } });
            MouseLeave += new EventHandler(delegate { hover = false; Invalidate(); });
        }

        protected override void OnPaintBackground(PaintEventArgs e)
        {
            e.Graphics.Clear(Ui.Page);
        }

        protected override void OnPaint(PaintEventArgs e)
        {
            Graphics g = e.Graphics;
            g.SmoothingMode = SmoothingMode.AntiAlias;
            Rectangle r = new Rectangle(0, 0, Width - 2, Height - 3);
            Color border = hover && IsOn ? Ui.Blue : Ui.Line;
            Color fill = hover && IsOn ? Color.FromArgb(250, 252, 255) : Color.White;
            Color tc = !IsOn ? Color.FromArgb(186, 188, 192) : (hover ? Ui.Blue : Color.FromArgb(60, 62, 66));

            using (GraphicsPath p = Ui.Round(r, 12))
            {
                using (SolidBrush b = new SolidBrush(fill))
                {
                    g.FillPath(b, p);
                }
                using (Pen pen = new Pen(border, hover && IsOn ? 1.4f : 1f))
                {
                    g.DrawPath(pen, p);
                }
            }
            TextRenderer.DrawText(g, Text, Font, r, tc,
                TextFormatFlags.HorizontalCenter | TextFormatFlags.VerticalCenter | TextFormatFlags.NoPadding);
        }
    }

    // ---------------------------------------------------------------- 主窗体
    public class MainForm : Form
    {
        const string RepoUrl = "https://github.com/Mazeaaa/uu-remote-patch";
        const string SiteUrl = "https://uuyc.163.com/download/";

        [DllImport("dwmapi.dll")]
        static extern int DwmSetWindowAttribute(IntPtr hwnd, int attr, ref int value, int size);

        [DllImport("user32.dll")]
        static extern bool ReleaseCapture();

        [DllImport("user32.dll")]
        static extern IntPtr SendMessage(IntPtr hWnd, int msg, IntPtr wParam, IntPtr lParam);

        [StructLayout(LayoutKind.Sequential)]
        struct RECT
        {
            public int Left, Top, Right, Bottom;
        }

        [StructLayout(LayoutKind.Sequential)]
        struct MONITORINFO
        {
            public int cbSize;
            public RECT rcMonitor;
            public RECT rcWork;
            public int dwFlags;
        }

        [DllImport("user32.dll")]
        static extern IntPtr MonitorFromWindow(IntPtr hwnd, int flags);

        [DllImport("user32.dll")]
        static extern bool GetMonitorInfo(IntPtr hMonitor, ref MONITORINFO mi);

        ActionCard cardPatch;
        ActionCard cardRevert;
        Pill[] pills = new Pill[4];
        ActionTile[] tiles = new ActionTile[4];
        SoftInput txtTarget;
        Label lbVerCap;
        Label lbState;
        Label lbSub;
        RichTextBox logBox;
        Label logHint;
        LogCard logCard;
        Panel strip;
        Panel bottomPanel;
        Panel statusPanel;
        Glyph gMax;

        bool busy;
        bool scanVerbose;
        Engine engine;

        protected override CreateParams CreateParams
        {
            get
            {
                CreateParams cp = base.CreateParams;
                cp.ClassStyle |= 0x00020000;   // CS_DROPSHADOW
                cp.Style |= 0x00010000;        // WS_MINIMIZEBOX
                cp.Style |= 0x00020000;        // WS_MAXIMIZEBOX（让双击标题栏 / Aero Snap 生效）
                return cp;
            }
        }

        public MainForm(string initDir)
        {
            Text = "UU 远程 一体化补丁";
            FormBorderStyle = FormBorderStyle.None;
            ClientSize = new Size(1040, 800);
            MinimumSize = new Size(940, 720);
            StartPosition = FormStartPosition.CenterScreen;
            BackColor = Ui.Page;
            Font = Ui.FSub;
            DoubleBuffered = true;

            if (!string.IsNullOrEmpty(initDir))
            {
                engine = new Engine();
                engine.Root = initDir;
            }

            TableLayoutPanel root = new TableLayoutPanel();
            root.Dock = DockStyle.Fill;
            root.ColumnCount = 1;
            root.RowCount = 7;
            root.BackColor = Ui.Page;
            root.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 100F));
            root.RowStyles.Add(new RowStyle(SizeType.Absolute, 46F));
            root.RowStyles.Add(new RowStyle(SizeType.Absolute, 98F));
            root.RowStyles.Add(new RowStyle(SizeType.Absolute, 172F));
            root.RowStyles.Add(new RowStyle(SizeType.Absolute, 78F));
            root.RowStyles.Add(new RowStyle(SizeType.Absolute, 70F));
            root.RowStyles.Add(new RowStyle(SizeType.Percent, 100F));
            root.RowStyles.Add(new RowStyle(SizeType.Absolute, 44F));
            Controls.Add(root);

            // ---------------- 顶部拖动条（沉浸式：只有链接和窗口按钮）
            strip = new Panel();
            strip.Dock = DockStyle.Fill;
            strip.Margin = new Padding(0);
            strip.BackColor = Ui.Page;
            strip.MouseDown += new MouseEventHandler(delegate(object s, MouseEventArgs e) { DragWindow(); });
            root.Controls.Add(strip, 0, 0);

            LinkText lkRepo = new LinkText("GitHub：Mazeaaa / uu-remote-patch", RepoUrl);
            lkRepo.Location = new Point(30, 10);
            strip.Controls.Add(lkRepo);

            LinkText lkSite = new LinkText("网易 UU 远程：uuyc.163.com/download", SiteUrl);
            lkSite.Location = new Point(30 + lkRepo.Width + 10, 10);
            strip.Controls.Add(lkSite);

            Glyph gClose = new Glyph(1);
            gClose.Location = new Point(ClientSize.Width - 50, 8);
            gClose.Anchor = AnchorStyles.Top | AnchorStyles.Right;
            gClose.Click += new EventHandler(delegate { Close(); });
            strip.Controls.Add(gClose);

            gMax = new Glyph(2);
            gMax.Location = new Point(ClientSize.Width - 94, 8);
            gMax.Anchor = AnchorStyles.Top | AnchorStyles.Right;
            gMax.Click += new EventHandler(delegate { ToggleMax(); });
            strip.Controls.Add(gMax);

            Glyph gMin = new Glyph(0);
            gMin.Location = new Point(ClientSize.Width - 138, 8);
            gMin.Anchor = AnchorStyles.Top | AnchorStyles.Right;
            gMin.Click += new EventHandler(delegate { WindowState = FormWindowState.Minimized; });
            strip.Controls.Add(gMin);

            // ---------------- 标题
            Panel head = new Panel();
            head.Dock = DockStyle.Fill;
            head.Margin = new Padding(0);
            head.BackColor = Ui.Page;
            head.MouseDown += new MouseEventHandler(delegate(object s, MouseEventArgs e) { DragWindow(); });
            root.Controls.Add(head, 0, 1);

            // 左下角品牌图标（取自 exe 自身内嵌的 UU 远程 图标）
            Image logo = LoadLogo();
            if (logo != null)
            {
                PictureBox pbLogo = new PictureBox();
                pbLogo.Size = new Size(40, 40);
                pbLogo.Location = new Point(28, 2);
                pbLogo.BackColor = Ui.Page;
                pbLogo.SizeMode = PictureBoxSizeMode.Zoom;
                pbLogo.Image = logo;
                pbLogo.Cursor = Cursors.Default;
                pbLogo.MouseDown += new MouseEventHandler(delegate(object s, MouseEventArgs e) { DragWindow(); });
                head.Controls.Add(pbLogo);
            }

            Label title = new Label();
            title.Text = "UU 远程 一体化补丁";
            title.ForeColor = Ui.Text;
            title.Font = Ui.FTitle;
            title.AutoSize = true;
            title.BackColor = Ui.Page;
            title.Location = new Point(logo != null ? 80 : 30, 2);
            head.Controls.Add(title);

            int textX = logo != null ? 81 : 32;

            lbSub = new Label();
            lbSub.Text = "正在检测安装目录…";
            lbSub.ForeColor = Ui.Sub;
            lbSub.AutoSize = true;
            lbSub.BackColor = Ui.Page;
            lbSub.Location = new Point(textX, 50);
            head.Controls.Add(lbSub);

            Label lbRange = new Label();
            lbRange.Text = "适配 4.45 – 4.48";
            lbRange.ForeColor = Color.FromArgb(162, 165, 170);
            lbRange.AutoSize = true;
            lbRange.BackColor = Ui.Page;
            lbRange.Font = Ui.FTiny;
            lbRange.Location = new Point(textX + 1, 74);
            head.Controls.Add(lbRange);

            title.MouseDown += new MouseEventHandler(delegate(object s, MouseEventArgs e) { DragWindow(); });
            lbSub.MouseDown += new MouseEventHandler(delegate(object s, MouseEventArgs e) { DragWindow(); });
            lbRange.MouseDown += new MouseEventHandler(delegate(object s, MouseEventArgs e) { DragWindow(); });

            // ---------------- 两块大卡片
            TableLayoutPanel cards = new TableLayoutPanel();
            cards.Dock = DockStyle.Fill;
            cards.Margin = new Padding(0);
            cards.BackColor = Ui.Page;
            cards.ColumnCount = 2;
            cards.RowCount = 1;
            cards.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 50F));
            cards.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 50F));
            cards.Padding = new Padding(26, 0, 26, 12);
            root.Controls.Add(cards, 0, 2);

            cardPatch = new ActionCard();
            cardPatch.TitleText = "打补丁";
            cardPatch.DescText = "拦截强制更新与静默升级，并伪装版本号";
            cardPatch.Accent = Ui.Blue;
            cardPatch.Dock = DockStyle.Fill;
            cardPatch.Margin = new Padding(2, 2, 8, 2);
            cardPatch.Click += new EventHandler(delegate { Run(false); });
            cards.Controls.Add(cardPatch, 0, 0);

            cardRevert = new ActionCard();
            cardRevert.TitleText = "去除补丁";
            cardRevert.DescText = "从 .bak-orig 还原官方原始文件与目录权限";
            cardRevert.Accent = Ui.Gray;
            cardRevert.Dock = DockStyle.Fill;
            cardRevert.Margin = new Padding(8, 2, 2, 2);
            cardRevert.Click += new EventHandler(delegate { Run(true); });
            cards.Controls.Add(cardRevert, 1, 0);

            // ---------------- 4 个次级操作矩形块（紧贴大卡片下方）
            TableLayoutPanel acts = new TableLayoutPanel();
            acts.Dock = DockStyle.Fill;
            acts.Margin = new Padding(0);
            acts.BackColor = Ui.Page;
            acts.ColumnCount = 4;
            acts.RowCount = 1;
            acts.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 25F));
            acts.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 25F));
            acts.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 25F));
            acts.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 25F));
            acts.Padding = new Padding(23, 0, 23, 12);
            root.Controls.Add(acts, 0, 3);

            string[] tileNames = new string[] { "自动扫描", "运行安装包", "一键卸载", "启动客户端" };
            for (int i = 0; i < 4; i++)
            {
                tiles[i] = new ActionTile(tileNames[i]);
                tiles[i].Dock = DockStyle.Fill;
                tiles[i].Margin = new Padding(5, 0, 5, 0);
                acts.Controls.Add(tiles[i], i, 0);
            }
            tiles[0].Click += new EventHandler(delegate { AutoScan(true); });
            tiles[1].Click += new EventHandler(delegate { RunSetup(); });
            tiles[2].Click += new EventHandler(delegate { Uninstall(); });
            tiles[3].Click += new EventHandler(delegate { LaunchClient(); });

            // ---------------- 状态胶囊
            statusPanel = new Panel();
            statusPanel.Dock = DockStyle.Fill;
            statusPanel.Margin = new Padding(0);
            statusPanel.BackColor = Ui.Page;
            root.Controls.Add(statusPanel, 0, 4);

            string[] names = new string[] { "强制更新", "静默升级", "升级器", "目录权限" };
            for (int i = 0; i < 4; i++)
            {
                pills[i] = new Pill();
                pills[i].Caption = names[i] + "  —";
                pills[i].Fit();
                pills[i].Location = new Point(0, 20);
                statusPanel.Controls.Add(pills[i]);
            }

            lbVerCap = new Label();
            lbVerCap.Text = "伪装版本";
            lbVerCap.ForeColor = Ui.Sub;
            lbVerCap.AutoSize = true;
            lbVerCap.BackColor = Ui.Page;
            lbVerCap.Location = new Point(0, 25);
            statusPanel.Controls.Add(lbVerCap);

            txtTarget = new SoftInput("4.49.0.6162", 124, 30);
            txtTarget.Location = new Point(0, 20);
            statusPanel.Controls.Add(txtTarget);

            statusPanel.Resize += new EventHandler(delegate { LayStatus(); });

            // ---------------- 日志卡片
            logCard = new LogCard();
            logCard.Dock = DockStyle.Fill;
            logCard.Margin = new Padding(28, 0, 28, 2);
            logCard.Padding = new Padding(20, 14, 10, 12);
            root.Controls.Add(logCard, 0, 5);

            logBox = new RichTextBox();
            logBox.Dock = DockStyle.Fill;
            logBox.BackColor = Color.White;
            logBox.ForeColor = Color.FromArgb(70, 70, 70);
            logBox.BorderStyle = BorderStyle.None;
            logBox.ReadOnly = true;
            logBox.WordWrap = false;
            logBox.Font = new Font("Consolas", 9F);
            logBox.DetectUrls = false;
            logBox.HideSelection = false;
            logCard.Controls.Add(logBox);

            logHint = new Label();
            logHint.Text = "执行日志会显示在这里";
            logHint.ForeColor = Color.FromArgb(184, 186, 190);
            logHint.BackColor = Color.White;
            logHint.TextAlign = ContentAlignment.MiddleCenter;
            logHint.Font = Ui.FSub;
            logHint.Dock = DockStyle.Fill;
            logCard.Controls.Add(logHint);

            // ---------------- 底部状态
            bottomPanel = new Panel();
            bottomPanel.Dock = DockStyle.Fill;
            bottomPanel.Margin = new Padding(0);
            bottomPanel.BackColor = Ui.Page;
            root.Controls.Add(bottomPanel, 0, 6);

            lbState = new Label();
            lbState.Text = "就绪";
            lbState.ForeColor = Ui.Sub;
            lbState.AutoSize = true;
            lbState.BackColor = Ui.Page;
            lbState.Location = new Point(32, 10);
            bottomPanel.Controls.Add(lbState);

            Load += new EventHandler(delegate
            {
                ApplyRegion();
                ApplyDwm();
                RefreshStatus(true);
                txtTarget.SelectionStart = txtTarget.TextLength;
                txtTarget.SelectionLength = 0;
                ActiveControl = null;

                // 启动时没认出来就安静地在后台再深扫一次
                if (engine == null || string.IsNullOrEmpty(engine.Root))
                {
                    BeginInvoke(new MethodInvoker(delegate { AutoScan(false); }));
                }
            });
            Resize += new EventHandler(delegate { ApplyRegion(); });
            LayStatus();
        }

        // ---------------------------------------------------------------- 外观
        // 从自身 exe 里取出内嵌图标（/win32icon 写入的就是 UU 远程 的图标）
        Image LoadLogo()
        {
            try
            {
                Icon big = new Icon(Application.ExecutablePath, 64, 64);
                return big.ToBitmap();
            }
            catch
            {
            }
            try
            {
                Icon small = Icon.ExtractAssociatedIcon(Application.ExecutablePath);
                if (small != null)
                {
                    return small.ToBitmap();
                }
            }
            catch
            {
            }
            return null;
        }

        void ApplyRegion()
        {
            try
            {
                if (WindowState == FormWindowState.Maximized)
                {
                    Region oldMax = Region;
                    Region = null;
                    if (oldMax != null)
                    {
                        oldMax.Dispose();
                    }
                    if (gMax != null)
                    {
                        gMax.Restore = true;
                        gMax.Invalidate();
                    }
                    return;
                }

                if (gMax != null)
                {
                    gMax.Restore = false;
                    gMax.Invalidate();
                }

                using (GraphicsPath p = Ui.Round(new Rectangle(0, 0, Width, Height), 10))
                {
                    Region old = Region;
                    Region = new Region(p);
                    if (old != null)
                    {
                        old.Dispose();
                    }
                }
            }
            catch
            {
            }
        }

        void ApplyDwm()
        {
            try
            {
                IntPtr h = Handle;
                int dark = 0;
                DwmSetWindowAttribute(h, 20, ref dark, 4);
            }
            catch
            {
            }
        }

        void DragWindow()
        {
            ReleaseCapture();
            SendMessage(Handle, 0x00A1, (IntPtr)2, IntPtr.Zero); // WM_NCLBUTTONDOWN + HTCAPTION
        }

        void ToggleMax()
        {
            WindowState = WindowState == FormWindowState.Maximized
                ? FormWindowState.Normal
                : FormWindowState.Maximized;
        }

        protected override void WndProc(ref Message m)
        {
            if (m.Msg == 0x0084)
            {
                base.WndProc(ref m);
                if (WindowState == FormWindowState.Maximized)
                {
                    return;
                }
                try
                {
                    long lp = m.LParam.ToInt64();
                    int sx = (short)(lp & 0xFFFF);
                    int sy = (short)((lp >> 16) & 0xFFFF);
                    Point p = PointToClient(new Point(sx, sy));
                    int edge = 7;
                    bool left = p.X <= edge;
                    bool right = p.X >= ClientSize.Width - edge;
                    bool top = p.Y <= edge;
                    bool bottom = p.Y >= ClientSize.Height - edge;
                    if (top && left) { m.Result = (IntPtr)13; return; }
                    if (top && right) { m.Result = (IntPtr)14; return; }
                    if (bottom && left) { m.Result = (IntPtr)16; return; }
                    if (bottom && right) { m.Result = (IntPtr)17; return; }
                    if (left) { m.Result = (IntPtr)10; return; }
                    if (right) { m.Result = (IntPtr)11; return; }
                    if (top) { m.Result = (IntPtr)12; return; }
                    if (bottom) { m.Result = (IntPtr)15; return; }
                }
                catch
                {
                }
                return;
            }

            // 无边框窗口最大化时默认会盖住任务栏 / 超出工作区，这里按显示器工作区夹紧
            if (m.Msg == 0x0024)
            {
                base.WndProc(ref m);
                try
                {
                    IntPtr mon = MonitorFromWindow(Handle, 2); // MONITOR_DEFAULTTONEAREST
                    MONITORINFO mi = new MONITORINFO();
                    mi.cbSize = Marshal.SizeOf(typeof(MONITORINFO));
                    if (mon != IntPtr.Zero && GetMonitorInfo(mon, ref mi))
                    {
                        int w = mi.rcWork.Right - mi.rcWork.Left;
                        int h = mi.rcWork.Bottom - mi.rcWork.Top;
                        int x = mi.rcWork.Left - mi.rcMonitor.Left;
                        int y = mi.rcWork.Top - mi.rcMonitor.Top;
                        IntPtr lp = m.LParam;
                        Marshal.WriteInt32(lp, 8, w);    // ptMaxSize.x
                        Marshal.WriteInt32(lp, 12, h);   // ptMaxSize.y
                        Marshal.WriteInt32(lp, 16, x);   // ptMaxPosition.x
                        Marshal.WriteInt32(lp, 20, y);   // ptMaxPosition.y
                        Marshal.WriteInt32(lp, 32, w);   // ptMaxTrackSize.x
                        Marshal.WriteInt32(lp, 36, h);   // ptMaxTrackSize.y
                    }
                }
                catch
                {
                }
                return;
            }

            base.WndProc(ref m);
        }

        protected override void OnPaint(PaintEventArgs e)
        {
            base.OnPaint(e);
            if (WindowState == FormWindowState.Maximized)
            {
                return;
            }
            try
            {
                e.Graphics.SmoothingMode = SmoothingMode.AntiAlias;
                using (GraphicsPath p = Ui.Round(new Rectangle(0, 0, Width - 1, Height - 1), 10))
                using (Pen pen = new Pen(Color.FromArgb(226, 227, 230), 1f))
                {
                    e.Graphics.DrawPath(pen, p);
                }
            }
            catch
            {
            }
        }

        // ---------------------------------------------------------------- 布局
        void LayStatus()
        {
            if (statusPanel == null || txtTarget == null)
            {
                return;
            }
            int x = 30;
            for (int i = 0; i < 4; i++)
            {
                if (pills[i] == null)
                {
                    continue;
                }
                pills[i].Location = new Point(x, 20);
                x += pills[i].Width + 10;
            }
            int right = statusPanel.ClientSize.Width - 30;
            txtTarget.Location = new Point(right - txtTarget.Width, 20);
            if (lbVerCap != null)
            {
                lbVerCap.Location = new Point(right - txtTarget.Width - lbVerCap.Width - 10, 27);
            }
        }

        void MakeLinkUnused()
        {
        }

        // ---------------------------------------------------------------- 日志
        void AppendLog(string msg, LogKind k)
        {
            if (logBox == null || logBox.IsDisposed)
            {
                return;
            }
            Color c = Color.FromArgb(70, 70, 70);
            if (k == LogKind.Ok)
            {
                c = Ui.Green;
            }
            else if (k == LogKind.Warn)
            {
                c = Ui.Orange;
            }
            else if (k == LogKind.Err)
            {
                c = Ui.Red;
            }
            else if (k == LogKind.Step)
            {
                c = Ui.Blue;
            }
            else if (k == LogKind.Dim)
            {
                c = Ui.Gray;
            }
            logBox.SelectionStart = logBox.TextLength;
            logBox.SelectionLength = 0;
            logBox.SelectionColor = c;
            logBox.AppendText(msg + Environment.NewLine);
            logBox.SelectionStart = logBox.TextLength;
            logBox.ScrollToCaret();
            if (logHint != null && logHint.Visible)
            {
                logHint.Visible = false;
            }
        }

        void LogSafe(string msg, LogKind k)
        {
            if (InvokeRequired)
            {
                try
                {
                    BeginInvoke(new Action<string, LogKind>(AppendLog), new object[] { msg, k });
                }
                catch
                {
                }
                return;
            }
            AppendLog(msg, k);
        }

        void StepSafe(int n, int total, string label)
        {
            if (InvokeRequired)
            {
                try
                {
                    BeginInvoke(new Action<int, int, string>(StepUi), new object[] { n, total, label });
                }
                catch
                {
                }
                return;
            }
            StepUi(n, total, label);
        }

        void StepUi(int n, int total, string label)
        {
            if (logBox.TextLength > 0)
            {
                AppendLog("", LogKind.Info);
            }
            AppendLog("[" + n + "/" + total + "] " + label, LogKind.Step);
            int pct = total > 0 ? (int)(100.0 * n / total) : 0;
            SetProgress(pct);
            lbState.Text = label;
        }

        void SetProgress(int pct)
        {
            if (logCard == null)
            {
                return;
            }
            logCard.Pct = Math.Min(100, Math.Max(0, pct));
            logCard.Invalidate();
        }

        // ---------------------------------------------------------------- 界面自检
        public void DemoBusy()
        {
            SetBusy(true);
            SetProgress(67);
            lbState.Text = "写入补丁";
            AppendLog("打补丁    " + (engine != null ? engine.Root : ""), LogKind.Info);
            AppendLog("[1/6] 关闭客户端", LogKind.Step);
            AppendLog("          客户端已完全退出", LogKind.Ok);
            AppendLog("[2/6] 读取组件", LogKind.Step);
            AppendLog("          A 强制更新：@21470D（精确特征）", LogKind.Dim);
            AppendLog("          B 静默升级：@81DCD8（精确特征）", LogKind.Dim);
            AppendLog("[5/6] 写入补丁", LogKind.Step);
            AppendLog("          Client 已写入，版本 3 处，A/B 各 1 字节", LogKind.Ok);
            AppendLog("          [!]  文件仍被占用：请彻底退出 UU 远程后重试。", LogKind.Warn);
        }

        // ---------------------------------------------------------------- 状态
        void SetBusy(bool b)
        {
            busy = b;
            cardPatch.IsOn = !b;
            cardRevert.IsOn = !b;
            cardPatch.Invalidate();
            cardRevert.Invalidate();
            for (int i = 0; i < 4; i++)
            {
                if (tiles[i] != null)
                {
                    tiles[i].IsOn = !b;
                    tiles[i].Invalidate();
                }
            }
            txtTarget.Enabled = !b;
            Cursor = b ? Cursors.WaitCursor : Cursors.Default;
        }

        // ---------------------------------------------------------------- 扫描安装目录
        void AutoScan(bool verbose)
        {
            if (busy)
            {
                return;
            }
            SetBusy(true);
            lbState.Text = "扫描中…";
            lbSub.Text = "正在扫描 UU 远程 安装目录…";
            if (verbose)
            {
                AppendLog("扫描安装目录…", LogKind.Info);
            }

            bool v = verbose;
            scanVerbose = verbose;
            Thread th = new Thread(new ThreadStart(delegate
            {
                List<string> found = null;
                try
                {
                    found = Engine.ScanInstalls(true, new Action<string>(delegate(string step)
                    {
                        if (v)
                        {
                            LogSafe("          " + step, LogKind.Dim);
                        }
                    }));
                }
                catch
                {
                }
                if (found == null)
                {
                    found = new List<string>();
                }
                try
                {
                    BeginInvoke(new Action<List<string>>(OnScanDone), new object[] { found });
                }
                catch
                {
                }
            }));
            th.IsBackground = true;
            th.Start();
        }

        void OnScanDone(List<string> found)
        {
            if (IsDisposed)
            {
                return;
            }
            SetBusy(false);
            SetProgress(0);

            if (found.Count == 0)
            {
                lbState.Text = "未找到安装目录";
                lbSub.Text = "未找到安装目录 · 点「自动扫描」重扫，或手工指定";
                AppendLog("没扫描到 UU 远程，请手工指定安装目录。", LogKind.Warn);
                if (scanVerbose)
                {
                    PickDir();
                }
                return;
            }

            string pick = found[0];
            if (found.Count > 1)
            {
                string sel = PickCandidate(found);
                if (sel == null)
                {
                    AppendLog("已取消选择。", LogKind.Dim);
                    lbState.Text = "就绪";
                    RefreshStatus(true);
                    return;
                }
                pick = sel;
            }

            if (engine == null)
            {
                engine = new Engine();
            }
            engine.Root = pick;
            AppendLog("安装目录：" + pick, LogKind.Ok);
            for (int i = 0; i < found.Count; i++)
            {
                if (!string.Equals(found[i], pick, StringComparison.OrdinalIgnoreCase))
                {
                    AppendLog("          其他候选：" + found[i], LogKind.Dim);
                }
            }
            lbState.Text = "就绪";
            RefreshStatus(true);
        }

        // 多个候选时让用户挑一个（无边框，风格与主界面一致）
        string PickCandidate(List<string> dirs)
        {
            using (PickForm f = new PickForm(dirs))
            {
                f.ShowDialog(this);
                return f.Result;
            }
        }

        void PickDir()
        {
            FolderBrowserDialog d = new FolderBrowserDialog();
            d.Description = "手动指定 UU 远程安装目录（含 bin\\GameViewer.exe 的那一层）";
            if (engine != null && !string.IsNullOrEmpty(engine.Root) && Directory.Exists(engine.Root))
            {
                d.SelectedPath = engine.Root;
            }
            if (d.ShowDialog(this) == DialogResult.OK)
            {
                if (engine == null)
                {
                    engine = new Engine();
                }
                engine.Root = d.SelectedPath;
                AppendLog("安装目录已切换：" + d.SelectedPath, LogKind.Info);
                RefreshStatus(true);
            }
        }

        void RefreshStatus(bool quiet)
        {
            if (busy)
            {
                return;
            }
            string dir = engine != null ? engine.Root : null;
            try
            {
                string root = Engine.ResolveRoot(dir);
                if (engine == null)
                {
                    engine = new Engine();
                }
                engine.Root = root;
            }
            catch (Exception ex)
            {
                if (!quiet)
                {
                    AppendLog(ex.Message, LogKind.Err);
                }
                lbSub.Text = "未找到安装目录 · 点「自动扫描」重扫，或手工指定";
                SetChips(null);
                lbState.Text = "未找到安装目录";
                return;
            }

            Engine e = new Engine();
            e.Root = engine.Root;
            StatusInfo st = e.GetStatus(engine.Root);
            SetChips(st);
            lbSub.Text = "当前版本 " + (st.Version.Length == 0 ? "--" : st.Version) + "    ·    " + st.Root;
            lbState.Text = "就绪";
        }

        void SetChips(StatusInfo st)
        {
            string[] names = new string[] { "强制更新", "静默升级", "升级器", "目录权限" };
            string[] good = new string[] { "已拦截", "已拦截", "已禁用", "已锁定" };
            string[] bad = new string[] { "未打", "未打", "正常", "可写" };

            bool[] ok = new bool[4];
            if (st != null)
            {
                ok[0] = st.SpotA;
                ok[1] = st.SpotB;
                ok[2] = st.UpgradeDisabled;
                ok[3] = st.DownloadLocked;
            }
            for (int i = 0; i < 4; i++)
            {
                pills[i].Caption = names[i] + "  " + (st == null ? "—" : (ok[i] ? good[i] : bad[i]));
                pills[i].On = st != null && ok[i];
                pills[i].Fit();
                pills[i].Invalidate();
            }
            LayStatus();
        }

        // ---------------------------------------------------------------- 次要操作
        void LaunchClient()
        {
            if (engine == null || string.IsNullOrEmpty(engine.Root))
            {
                return;
            }
            string boot = Path.Combine(engine.Root, "GameViewer.exe");
            if (!File.Exists(boot))
            {
                AppendLog("根目录引导器不存在：" + boot, LogKind.Err);
                return;
            }
            try
            {
                Process.Start(boot);
                AppendLog("已启动客户端", LogKind.Ok);
            }
            catch (Exception ex)
            {
                AppendLog("启动失败：" + ex.Message, LogKind.Err);
            }
        }

        void RunSetup()
        {
            string dir = Application.StartupPath;
            string pick = null;
            string pref = Path.Combine(dir, "UURemote_Setup_4.48.2.5754.exe");
            if (File.Exists(pref))
            {
                pick = pref;
            }
            else
            {
                try
                {
                    string[] files = Directory.GetFiles(dir, "UURemote_Setup_*.exe");
                    if (files.Length > 0)
                    {
                        Array.Sort(files, StringComparer.OrdinalIgnoreCase);
                        pick = files[files.Length - 1];
                    }
                }
                catch
                {
                }
            }

            if (pick == null)
            {
                AppendLog("当前目录没有找到 UURemote_Setup_*.exe：" + dir, LogKind.Err);
                try
                {
                    Process.Start("explorer.exe", "\"" + dir + "\"");
                }
                catch
                {
                }
                return;
            }

            if (MessageBox.Show(this,
                "即将运行安装包：\r\n\r\n" + Path.GetFileName(pick) + "\r\n" + dir + "\r\n\r\n安装过程由官方安装程序接管，是否继续？",
                "运行安装包", MessageBoxButtons.OKCancel, MessageBoxIcon.Question) != DialogResult.OK)
            {
                return;
            }
            try
            {
                Process.Start(pick);
                AppendLog("已启动安装包：" + Path.GetFileName(pick), LogKind.Ok);
            }
            catch (Exception ex)
            {
                AppendLog("启动安装包失败：" + ex.Message, LogKind.Err);
            }
        }

        void Uninstall()
        {
            if (busy)
            {
                return;
            }
            string us = Engine.FindUninstallString();
            if (string.IsNullOrEmpty(us))
            {
                AppendLog("注册表里没找到卸载程序，请在「设置 → 应用」里卸载。", LogKind.Err);
                return;
            }

            if (MessageBox.Show(this,
                "将调用官方卸载程序卸载 UU 远程：\r\n\r\n" + us + "\r\n\r\n卸载后补丁也会一并消失，是否继续？",
                "一键卸载", MessageBoxButtons.OKCancel, MessageBoxIcon.Warning) != DialogResult.OK)
            {
                return;
            }

            SetBusy(true);
            lbState.Text = "卸载中…";
            AppendLog("调用卸载程序：" + us, LogKind.Info);

            Thread th = new Thread(new ThreadStart(delegate
            {
                try
                {
                    for (int i = 0; i < Engine.ProcNames.Length; i++)
                    {
                        Process[] ps = Process.GetProcessesByName(Engine.ProcNames[i]);
                        for (int j = 0; j < ps.Length; j++)
                        {
                            try
                            {
                                ps[j].Kill();
                            }
                            catch
                            {
                            }
                        }
                    }
                    Thread.Sleep(800);

                    // 只有经典 NSIS 卸载器（uninst.exe）才追加 /S 静默参数，其余走官方界面
                    bool silent = us.IndexOf("uninst.exe", StringComparison.OrdinalIgnoreCase) >= 0;
                    string cmd = us.Trim();
                    if (silent && cmd.IndexOf("/S", StringComparison.OrdinalIgnoreCase) < 0)
                    {
                        cmd = cmd + " /S";
                    }
                    LogSafe("启动：" + cmd, LogKind.Dim);

                    Process p = new Process();
                    p.StartInfo.FileName = "cmd.exe";
                    p.StartInfo.Arguments = "/c \"" + cmd + "\"";
                    p.StartInfo.UseShellExecute = false;
                    p.StartInfo.CreateNoWindow = true;
                    p.Start();
                    p.WaitForExit(180000);

                    LogSafe("卸载程序已退出", LogKind.Ok);
                    Thread.Sleep(1200);
                }
                catch (Exception ex)
                {
                    LogSafe("卸载失败：" + ex.Message, LogKind.Err);
                }
                try
                {
                    BeginInvoke(new Action(AfterUninstall));
                }
                catch
                {
                }
            }));
            th.IsBackground = true;
            th.Start();
        }

        void AfterUninstall()
        {
            SetBusy(false);
            if (engine != null)
            {
                engine.Root = null;
            }
            RefreshStatus(true);
            if (lbState.Text == "就绪")
            {
                AppendLog("若列表仍在，说明卸载被取消或需要重启。", LogKind.Dim);
            }
        }

        // ---------------------------------------------------------------- 执行
        void Run(bool revert)
        {
            if (busy)
            {
                return;
            }
            if (engine == null || string.IsNullOrEmpty(engine.Root))
            {
                AppendLog("先确定安装目录（点「自动扫描」）", LogKind.Err);
                return;
            }
            string target = txtTarget.Text.Trim();
            if (!revert && (target.Length != 11 || target.Split('.').Length != 4))
            {
                AppendLog("伪装版本必须是 11 个字符、四段，例如 4.49.0.6162", LogKind.Err);
                return;
            }
            if (!Engine.IsAdmin())
            {
                AppendLog("需要管理员权限，请右键「以管理员身份运行」本程序。", LogKind.Err);
                return;
            }

            logBox.Clear();
            if (logHint != null)
            {
                logHint.Visible = true;
            }
            SetProgress(0);
            SetBusy(true);
            lbState.Text = "执行中…";

            Engine e = new Engine();
            e.Root = engine.Root;
            e.TargetVersion = target;
            e.OnLog = new Action<string, LogKind>(LogSafe);
            e.OnStep = new Action<int, int, string>(StepSafe);
            bool rev = revert;

            AppendLog((revert ? "去除补丁" : "打补丁") + "    " + engine.Root, LogKind.Info);

            Thread th = new Thread(new ThreadStart(delegate
            {
                bool ok = false;
                string err = "";
                try
                {
                    ok = rev ? e.Revert() : e.Apply();
                }
                catch (Exception ex)
                {
                    err = ex.Message;
                }
                Finish(ok, err);
            }));
            th.IsBackground = true;
            th.Start();
        }

        void Finish(bool ok, string err)
        {
            if (InvokeRequired)
            {
                try
                {
                    BeginInvoke(new Action<bool, string>(Finish), new object[] { ok, err });
                }
                catch
                {
                }
                return;
            }
            if (err.Length > 0)
            {
                AppendLog("异常：" + err, LogKind.Err);
            }
            if (ok)
            {
                SetProgress(100);
            }
            lbState.Text = ok ? "完成" : "未完成，见日志";
            SetBusy(false);
            RefreshStatus(true);
        }
    }

    // ---------------------------------------------------------------- 多候选选择窗
    public class PickForm : Form
    {
        public string Result = null;

        [DllImport("user32.dll")]
        static extern bool ReleaseCapture();

        [DllImport("user32.dll")]
        static extern IntPtr SendMessage(IntPtr hWnd, int msg, IntPtr wParam, IntPtr lParam);

        public PickForm(List<string> dirs)
        {
            Text = "选择安装目录";
            FormBorderStyle = FormBorderStyle.None;
            StartPosition = FormStartPosition.CenterParent;
            BackColor = Color.White;
            ShowInTaskbar = false;
            Font = Ui.FSub;
            KeyPreview = true;

            int rowH = 42;
            ClientSize = new Size(660, 76 + rowH * dirs.Count + 36);

            Label head = new Label();
            head.Text = "找到 " + dirs.Count + " 个 UU 远程";
            head.Font = Ui.FCardTitle;
            head.ForeColor = Ui.Text;
            head.AutoSize = true;
            head.BackColor = Color.White;
            head.Location = new Point(26, 20);
            Controls.Add(head);

            Label sub = new Label();
            sub.Text = "选一个继续（单击即选中）";
            sub.ForeColor = Ui.Sub;
            sub.AutoSize = true;
            sub.BackColor = Color.White;
            sub.Location = new Point(28, 48);
            Controls.Add(sub);

            ListBox lb = new ListBox();
            lb.BorderStyle = BorderStyle.None;
            lb.DrawMode = DrawMode.OwnerDrawFixed;
            lb.ItemHeight = rowH;
            lb.BackColor = Color.White;
            lb.ForeColor = Ui.Text;
            lb.Font = Ui.FSub;
            lb.Location = new Point(22, 74);
            lb.Size = new Size(ClientSize.Width - 44, rowH * dirs.Count);
            for (int i = 0; i < dirs.Count; i++)
            {
                lb.Items.Add(dirs[i]);
            }
            lb.DrawItem += new DrawItemEventHandler(delegate(object s, DrawItemEventArgs e)
            {
                if (e.Index < 0)
                {
                    return;
                }
                bool sel = (e.State & DrawItemState.Selected) == DrawItemState.Selected;
                Rectangle r = new Rectangle(e.Bounds.X + 4, e.Bounds.Y + 3, e.Bounds.Width - 8, e.Bounds.Height - 6);
                Graphics g = e.Graphics;
                g.SmoothingMode = SmoothingMode.AntiAlias;
                using (GraphicsPath p = Ui.Round(r, 8))
                {
                    using (SolidBrush b = new SolidBrush(sel ? Color.FromArgb(240, 247, 255) : Color.White))
                    {
                        g.FillPath(b, p);
                    }
                    using (Pen pen = new Pen(sel ? Ui.Blue : Color.FromArgb(236, 237, 240), sel ? 1.4f : 1f))
                    {
                        g.DrawPath(pen, p);
                    }
                }
                TextRenderer.DrawText(g, Convert.ToString(lb.Items[e.Index]), Ui.FSub,
                    new Rectangle(r.X + 12, r.Y, r.Width - 24, r.Height),
                    sel ? Ui.Blue : Ui.Text,
                    TextFormatFlags.VerticalCenter | TextFormatFlags.EndEllipsis | TextFormatFlags.NoPrefix);
            });
            lb.MouseClick += new MouseEventHandler(delegate(object s, MouseEventArgs e)
            {
                int idx = lb.IndexFromPoint(e.Location);
                if (idx >= 0)
                {
                    Result = Convert.ToString(lb.Items[idx]);
                    Close();
                }
            });
            lb.KeyDown += new KeyEventHandler(delegate(object s, KeyEventArgs e)
            {
                if (e.KeyCode == Keys.Enter && lb.SelectedIndex >= 0)
                {
                    Result = Convert.ToString(lb.Items[lb.SelectedIndex]);
                    Close();
                }
            });
            Controls.Add(lb);

            Label tip = new Label();
            tip.Text = "Esc 取消";
            tip.ForeColor = Color.FromArgb(172, 174, 178);
            tip.Font = Ui.FTiny;
            tip.AutoSize = true;
            tip.BackColor = Color.White;
            tip.Location = new Point(28, ClientSize.Height - 28);
            Controls.Add(tip);

            KeyDown += new KeyEventHandler(delegate(object s, KeyEventArgs e)
            {
                if (e.KeyCode == Keys.Escape)
                {
                    Close();
                }
            });
            Shown += new EventHandler(delegate
            {
                if (lb.Items.Count > 0)
                {
                    lb.SelectedIndex = 0;
                }
                lb.Focus();
            });
            head.MouseDown += new MouseEventHandler(delegate(object s, MouseEventArgs e)
            {
                ReleaseCapture();
                SendMessage(Handle, 0x00A1, (IntPtr)2, IntPtr.Zero);
            });
            sub.MouseDown += new MouseEventHandler(delegate(object s, MouseEventArgs e)
            {
                ReleaseCapture();
                SendMessage(Handle, 0x00A1, (IntPtr)2, IntPtr.Zero);
            });
        }

        protected override void OnPaint(PaintEventArgs e)
        {
            base.OnPaint(e);
            try
            {
                e.Graphics.SmoothingMode = SmoothingMode.AntiAlias;
                using (GraphicsPath p = Ui.Round(new Rectangle(0, 0, Width - 1, Height - 1), 10))
                using (Pen pen = new Pen(Color.FromArgb(222, 224, 228), 1f))
                {
                    e.Graphics.DrawPath(pen, p);
                }
            }
            catch
            {
            }
        }

        protected override void OnResize(EventArgs e)
        {
            base.OnResize(e);
            try
            {
                using (GraphicsPath p = Ui.Round(new Rectangle(0, 0, Width, Height), 10))
                {
                    Region old = Region;
                    Region = new Region(p);
                    if (old != null)
                    {
                        old.Dispose();
                    }
                }
            }
            catch
            {
            }
        }
    }
}
