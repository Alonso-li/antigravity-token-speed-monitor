using System;
using System.Collections;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Imaging;
using System.Drawing.Text;
using System.IO;
using System.Net;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;
using System.Web.Script.Serialization;
using System.Windows.Automation;
using System.Windows.Forms;

internal static class Win32Native
{
    public const int WS_EX_LAYERED = 0x00080000;
    public const int WS_EX_TOOLWINDOW = 0x00000080;
    public const int WS_EX_NOACTIVATE = 0x08000000;
    public const int WM_MOUSEACTIVATE = 0x0021;
    public const int MA_NOACTIVATE = 3;

    public static readonly IntPtr HWND_TOPMOST = new IntPtr(-1);
    public static readonly IntPtr HWND_NOTOPMOST = new IntPtr(-2);

    public const uint SWP_NOSIZE = 0x0001;
    public const uint SWP_NOMOVE = 0x0002;
    public const uint SWP_NOACTIVATE = 0x0010;
    public const uint SWP_SHOWWINDOW = 0x0040;
    public const uint ULW_ALPHA = 0x00000002;
    public const byte AC_SRC_OVER = 0x00;
    public const byte AC_SRC_ALPHA = 0x01;

    [StructLayout(LayoutKind.Sequential)]
    public struct POINT { public int X; public int Y; }

    [StructLayout(LayoutKind.Sequential)]
    public struct SIZE { public int cx; public int cy; }

    [StructLayout(LayoutKind.Sequential)]
    public struct RECT { public int Left; public int Top; public int Right; public int Bottom; }

    [StructLayout(LayoutKind.Sequential, Pack = 1)]
    public struct BLENDFUNCTION
    {
        public byte BlendOp;
        public byte BlendFlags;
        public byte SourceConstantAlpha;
        public byte AlphaFormat;
    }

    public delegate bool EnumWindowsProc(IntPtr hWnd, IntPtr lParam);

    [DllImport("user32.dll")]
    public static extern bool SetProcessDPIAware();

    [DllImport("shcore.dll")]
    public static extern int SetProcessDpiAwareness(int awareness);

    [DllImport("user32.dll")]
    public static extern bool SetProcessDpiAwarenessContext(IntPtr dpiFlag);

    [DllImport("user32.dll", ExactSpelling = true, SetLastError = true)]
    public static extern bool UpdateLayeredWindow(
        IntPtr hwnd, IntPtr hdcDst, ref POINT pptDst, ref SIZE psize,
        IntPtr hdcSrc, ref POINT pptSrc, int crKey, ref BLENDFUNCTION pblend, uint dwFlags);

    [DllImport("user32.dll", ExactSpelling = true)]
    public static extern IntPtr GetDC(IntPtr hWnd);

    [DllImport("user32.dll", ExactSpelling = true)]
    public static extern int ReleaseDC(IntPtr hWnd, IntPtr hDC);

    [DllImport("gdi32.dll", ExactSpelling = true, SetLastError = true)]
    public static extern IntPtr CreateCompatibleDC(IntPtr hDC);

    [DllImport("gdi32.dll", ExactSpelling = true, SetLastError = true)]
    public static extern bool DeleteDC(IntPtr hdc);

    [DllImport("gdi32.dll", ExactSpelling = true)]
    public static extern IntPtr SelectObject(IntPtr hDC, IntPtr hObject);

    [DllImport("gdi32.dll", ExactSpelling = true, SetLastError = true)]
    public static extern bool DeleteObject(IntPtr hObject);

    [DllImport("user32.dll")]
    public static extern IntPtr GetForegroundWindow();

    [DllImport("user32.dll")]
    public static extern bool EnumWindows(EnumWindowsProc lpEnumFunc, IntPtr lParam);

    [DllImport("user32.dll")]
    public static extern bool IsWindowVisible(IntPtr hWnd);

    [DllImport("user32.dll")]
    public static extern bool IsIconic(IntPtr hWnd);

    [DllImport("user32.dll")]
    public static extern bool GetWindowRect(IntPtr hWnd, out RECT lpRect);

    [DllImport("user32.dll")]
    public static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint lpdwProcessId);

    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    public static extern int GetWindowText(IntPtr hWnd, StringBuilder lpString, int nMaxCount);

    [DllImport("user32.dll")]
    public static extern bool SetWindowPos(IntPtr hWnd, IntPtr hWndInsertAfter, int X, int Y, int cx, int cy, uint uFlags);

    [DllImport("user32.dll")]
    public static extern uint GetDpiForWindow(IntPtr hwnd);

    [DllImport("user32.dll")]
    public static extern bool PrintWindow(IntPtr hwnd, IntPtr hdcBlt, uint nFlags);

    public static void EnableHighDpi()
    {
        try { SetProcessDpiAwarenessContext(new IntPtr(-4)); return; } catch { }
        try { SetProcessDpiAwareness(2); return; } catch { }
        try { SetProcessDPIAware(); } catch { }
    }
}

internal sealed class HudOverlayForm : Form
{
    private const float PadX = 2f;
    private const float PadY = 2f;

    private readonly int _port;
    private readonly int _parentPid;
    private readonly string _configPath;
    private readonly JavaScriptSerializer _json = new JavaScriptSerializer();

    // User config & drag state
    private float _offsetX = 0f;
    private float _offsetY = 0f;
    private float _rawDragX = 0f;
    private float _rawDragY = 0f;
    private float _dragAnchorX = 0f;
    private float _dragAnchorY = 0f;
    private bool _isDragging = false;
    private Point _lastMouseScreen;
    private bool _isHovered = false;

    private bool _hudEnabled = true;
    private string _themeMode = "auto";
    private string _hostTheme = "";
    private string _hudStyle = "pro";
    private string _surfaceStyle = "card";
    private string _sizeMode = "medium";
    private string _anchorPreset = "above_input";
    private int _lastResetSeq = -1;
    private float _auxPaneWidth = 0f;
    private float _availContainerWidth = 0f;

    // Telemetry state
    private bool _isRunning = false;
    private bool _waitingFirstStep = false;
    private double _startedAtMs = 0;
    private double _serverOffsetMs = 0;
    private string _shortModel = "Gemini";
    private string _lastToolName = "";
    private double _latestTps = 0;
    private double _turnAvgTps = 0;
    private double _prevTurnTps = 0;
    private int _turnSteps = 0;
    private int _displaySteps = 0;
    private double _turnOutTokens = 0;
    private int _turnCachePct = 0;
    private double _turnDurationMs = 0;
    private double _contextTokens = 0;
    private int _contextPct = 0;
    private double _sessionAvgTps = 0;
    private double _sessionPeakTps = 0;
    private double _todayOutTokens = 0;
    private List<double> _recentTps = new List<double>();
    private bool _hasData = false;
    private double _pulsePhase = 0;

    // Window & UIA live composer tracking state
    private readonly object _uiaLock = new object();
    private IntPtr _targetAgyHwnd = IntPtr.Zero;
    private Rectangle _targetAgyWinRect = Rectangle.Empty;
    private Rectangle _uiaComposerRect = Rectangle.Empty;
    private bool _hasUiaComposer = false;
    private AutomationElement _cachedInputElem = null;
    private AutomationElement _cachedCardElem = null;
    private IntPtr _cachedUiaHwnd = IntPtr.Zero;
    private long _lastUiaScanTick = 0;
    private bool _uiaBusy = false;

    private bool _pollBusy = false;
    private bool _hudShown = false;
    private bool _currentlyTopmost = false;
    private float _dpiScale = 1.0f;

    private readonly System.Windows.Forms.Timer _winTimer;
    private readonly System.Windows.Forms.Timer _pollTimer;
    private readonly System.Windows.Forms.Timer _animTimer;
    private readonly ContextMenuStrip _menu;
    private readonly Dictionary<uint, bool> _pidIsAgyCache = new Dictionary<uint, bool>();

    public HudOverlayForm(int port, int parentPid, string configPath)
    {
        _port = port;
        _parentPid = parentPid;
        _configPath = configPath ?? "";

        FormBorderStyle = FormBorderStyle.None;
        ShowInTaskbar = false;
        StartPosition = FormStartPosition.Manual;
        Bounds = new Rectangle(200, 200, 680, 36);

        LoadLocalConfig();
        _menu = BuildContextMenu();

        MouseEnter += delegate { _isHovered = true; Cursor = Cursors.Hand; RedrawLayered(); };
        MouseLeave += delegate { _isHovered = false; Cursor = Cursors.Default; RedrawLayered(); };
        MouseDown += OnCanvasMouseDown;
        MouseMove += OnCanvasMouseMove;
        MouseUp += OnCanvasMouseUp;
        MouseDoubleClick += delegate { ResetPosition(); };

        _winTimer = new System.Windows.Forms.Timer { Interval = 100 };
        _winTimer.Tick += delegate { OnWindowTick(); };

        _pollTimer = new System.Windows.Forms.Timer { Interval = 380 };
        _pollTimer.Tick += delegate { OnPollTick(); };

        _animTimer = new System.Windows.Forms.Timer { Interval = 120 };
        _animTimer.Tick += delegate
        {
            if (_hudShown && _isRunning && _startedAtMs > 0)
            {
                _pulsePhase += 0.30;
                RedrawLayered();
            }
        };

        Shown += delegate
        {
            UpdateDpiScale(Handle);
            RedrawLayered();
            _winTimer.Start();
            _pollTimer.Start();
            _animTimer.Start();
            OnWindowTick();
            OnPollTick();
        };
    }

    protected override bool ShowWithoutActivation { get { return true; } }

    protected override CreateParams CreateParams
    {
        get
        {
            CreateParams cp = base.CreateParams;
            cp.ExStyle |= Win32Native.WS_EX_LAYERED | Win32Native.WS_EX_TOOLWINDOW | Win32Native.WS_EX_NOACTIVATE;
            return cp;
        }
    }

    protected override void WndProc(ref Message m)
    {
        if (m.Msg == Win32Native.WM_MOUSEACTIVATE)
        {
            m.Result = new IntPtr(Win32Native.MA_NOACTIVATE);
            return;
        }
        base.WndProc(ref m);
    }

    private void UpdateDpiScale(IntPtr hwnd)
    {
        try
        {
            uint dpi = Win32Native.GetDpiForWindow(hwnd);
            if (dpi >= 72) { _dpiScale = dpi / 96.0f; return; }
        }
        catch { }
        using (Graphics g = Graphics.FromHwnd(IntPtr.Zero))
        {
            _dpiScale = g.DpiX > 0 ? g.DpiX / 96.0f : 1.0f;
        }
    }

    private float UiScale()
    {
        float modeScale = 1.0f;
        if (_sizeMode == "large") modeScale = 1.14f;
        else if (_sizeMode == "small") modeScale = 0.88f;
        return _dpiScale * modeScale;
    }

    private bool EffectiveDark()
    {
        if (_themeMode == "dark") return true;
        if (_themeMode == "light") return false;
        if (_hostTheme == "dark") return true;
        if (_hostTheme == "light") return false;
        return true;
    }

    private int DetailLevelForStyle()
    {
        if (_hudStyle == "minimal") return 0;
        if (_hudStyle == "standard") return 1;
        return 2;
    }

    private void LoadLocalConfig()
    {
        try
        {
            if (string.IsNullOrEmpty(_configPath) || !File.Exists(_configPath)) return;
            string raw = File.ReadAllText(_configPath, Encoding.UTF8);
            Dictionary<string, object> d = _json.Deserialize<Dictionary<string, object>>(raw);
            if (d == null) return;
            _offsetX = GetFloat(d, "offsetX", _offsetX);
            _offsetY = GetFloat(d, "offsetY", _offsetY);
            _hudEnabled = GetBool(d, "hudEnabled", _hudEnabled);
            _themeMode = GetStr(d, "themeMode", _themeMode);
            _hostTheme = GetStr(d, "hostTheme", _hostTheme);
            _hudStyle = GetStr(d, "hudStyle", _hudStyle);
            _surfaceStyle = GetStr(d, "surfaceStyle", _surfaceStyle);
            _sizeMode = GetStr(d, "sizeMode", _sizeMode);
            _anchorPreset = GetStr(d, "anchorPreset", _anchorPreset);
            _lastResetSeq = GetInt(d, "resetSeq", _lastResetSeq);
        }
        catch { }
    }

    private void SaveConfigPatch(Dictionary<string, object> patch)
    {
        try
        {
            if (string.IsNullOrEmpty(_configPath)) return;
            Dictionary<string, object> d = new Dictionary<string, object>();
            if (File.Exists(_configPath))
            {
                try
                {
                    Dictionary<string, object> cur = _json.Deserialize<Dictionary<string, object>>(File.ReadAllText(_configPath, Encoding.UTF8));
                    if (cur != null) foreach (KeyValuePair<string, object> kv in cur) d[kv.Key] = kv.Value;
                }
                catch { }
            }
            foreach (KeyValuePair<string, object> kv in patch) d[kv.Key] = kv.Value;
            string dir = Path.GetDirectoryName(_configPath);
            if (!string.IsNullOrEmpty(dir) && !Directory.Exists(dir)) Directory.CreateDirectory(dir);
            File.WriteAllText(_configPath, _json.Serialize(d), Encoding.UTF8);
        }
        catch { }
    }

    private ContextMenuStrip BuildContextMenu()
    {
        ContextMenuStrip m = new ContextMenuStrip();
        m.Opening += delegate
        {
            m.Items.Clear();
            ToolStripMenuItem uiaOk = new ToolStripMenuItem("✓ 左右側欄與分屏磁吸跟隨：已啟用 (Windows UIA)");
            uiaOk.Enabled = false;
            m.Items.Add(uiaOk);
            m.Items.Add(new ToolStripSeparator());

            AddCheckItem(m, "資訊：全量專業版（速度+峰值+上下文進度條+緩存+今日+模型）", _hudStyle == "pro", delegate { SetStyle("pro"); });
            AddCheckItem(m, "資訊：標準精簡版（速度+曲線+本輪用量+模型）", _hudStyle == "standard", delegate { SetStyle("standard"); });
            AddCheckItem(m, "資訊：極簡版（僅 tok/s + 曲線）", _hudStyle == "minimal", delegate { SetStyle("minimal"); });
            m.Items.Add(new ToolStripSeparator());

            AddCheckItem(m, "字號：醒目大號 (15.5pt)", _sizeMode == "large", delegate { SetSizeMode("large"); });
            AddCheckItem(m, "字號：清晰標準 (13.5pt)", _sizeMode == "medium", delegate { SetSizeMode("medium"); });
            AddCheckItem(m, "字號：緊湊小號 (12pt)", _sizeMode == "small", delegate { SetSizeMode("small"); });
            m.Items.Add(new ToolStripSeparator());

            bool nearZero = Math.Abs(_offsetX) < 2f && Math.Abs(_offsetY) < 2f;
            AddCheckItem(m, "位置：貼齊輸入框上沿（磁吸對齊）", _anchorPreset == "above_input" && nearZero, delegate { SetAnchor("above_input"); });
            AddCheckItem(m, "位置：貼齊輸入框下沿", _anchorPreset == "center" && nearZero, delegate { SetAnchor("center"); });
            AddCheckItem(m, "位置：右下角", _anchorPreset == "right" && nearZero, delegate { SetAnchor("right"); });
            m.Items.Add(new ToolStripSeparator());

            AddCheckItem(m, "外觀：輸入框同款頂部標籤條", _surfaceStyle == "card", delegate { _surfaceStyle = "card"; SaveConfigPatch(Dict("surfaceStyle", "card")); RedrawLayered(); });
            AddCheckItem(m, "外觀：無邊框透明融入", _surfaceStyle == "seamless", delegate { _surfaceStyle = "seamless"; SaveConfigPatch(Dict("surfaceStyle", "seamless")); RedrawLayered(); });
            m.Items.Add(new ToolStripSeparator());

            ToolStripMenuItem hideItem = new ToolStripMenuItem("隱藏速度條");
            hideItem.Click += delegate { _hudEnabled = false; SaveConfigPatch(Dict("hudEnabled", false)); RepositionAndOrder(); };
            m.Items.Add(hideItem);
        };
        return m;
    }

    private static void AddCheckItem(ContextMenuStrip m, string title, bool isChecked, EventHandler onClick)
    {
        ToolStripMenuItem it = new ToolStripMenuItem(title);
        it.Checked = isChecked;
        it.Click += onClick;
        m.Items.Add(it);
    }

    private static Dictionary<string, object> Dict(string k, object v)
    {
        Dictionary<string, object> d = new Dictionary<string, object>();
        d[k] = v;
        return d;
    }

    private void SetStyle(string st) { _hudStyle = st; SaveConfigPatch(Dict("hudStyle", st)); RedrawLayered(); RepositionAndOrder(); }
    private void SetSizeMode(string sz) { _sizeMode = sz; SaveConfigPatch(Dict("sizeMode", sz)); RedrawLayered(); RepositionAndOrder(); }
    private void SetAnchor(string a)
    {
        _anchorPreset = a;
        _offsetX = 0f;
        _offsetY = 0f;
        Dictionary<string, object> p = new Dictionary<string, object>();
        p["anchorPreset"] = a; p["offsetX"] = 0; p["offsetY"] = 0;
        SaveConfigPatch(p);
        RedrawLayered();
        RepositionAndOrder();
    }

    private void ResetPosition()
    {
        _offsetX = 0f;
        _offsetY = 0f;
        Dictionary<string, object> p = new Dictionary<string, object>();
        p["offsetX"] = 0; p["offsetY"] = 0;
        SaveConfigPatch(p);
        RepositionAndOrder();
    }

    private void OnCanvasMouseDown(object sender, MouseEventArgs e)
    {
        if (e.Button == MouseButtons.Right)
        {
            _menu.Show(Cursor.Position);
            return;
        }
        if (e.Button == MouseButtons.Left)
        {
            _lastMouseScreen = Cursor.Position;
            _rawDragX = _offsetX;
            _rawDragY = _offsetY;
            _isDragging = false;
        }
    }

    private void OnCanvasMouseMove(object sender, MouseEventArgs e)
    {
        if ((Control.MouseButtons & MouseButtons.Left) == MouseButtons.Left)
        {
            Point cur = Cursor.Position;
            int dx = cur.X - _lastMouseScreen.X;
            int dy = cur.Y - _lastMouseScreen.Y;
            if (Math.Abs(dx) > 0 || Math.Abs(dy) > 0)
            {
                _isDragging = true;
                _lastMouseScreen = cur;
                _rawDragX += dx;
                _rawDragY -= dy; // Match bottom-up offsetY convention (+up, -down)

                float snapTolX = 22f * _dpiScale;
                float snapTolY = 16f * _dpiScale;
                if (Math.Abs(_rawDragX) <= snapTolX && Math.Abs(_rawDragY) <= snapTolY)
                {
                    _offsetX = 0f;
                    _offsetY = 0f;
                }
                else if (Math.Abs(_rawDragY) <= 12f * _dpiScale)
                {
                    _offsetX = _rawDragX;
                    _offsetY = 0f;
                }
                else
                {
                    _offsetX = _rawDragX;
                    _offsetY = _rawDragY;
                }

                int nx = (int)Math.Round(_dragAnchorX + _offsetX);
                int ny = (int)Math.Round(_dragAnchorY - _offsetY);
                Location = new Point(nx, ny);
            }
        }
    }

    private void OnCanvasMouseUp(object sender, MouseEventArgs e)
    {
        if (_isDragging)
        {
            _isDragging = false;
            Dictionary<string, object> p = new Dictionary<string, object>();
            p["offsetX"] = (int)Math.Round(_offsetX);
            p["offsetY"] = (int)Math.Round(_offsetY);
            SaveConfigPatch(p);
            RepositionAndOrder();
        }
    }

    // --- Antigravity Window Z-Order & UIA Input-Box Discovery ---
    private bool IsAntigravityProcess(uint pid, IntPtr hWnd)
    {
        bool cached;
        if (_pidIsAgyCache.TryGetValue(pid, out cached)) return cached;
        bool match = false;
        try
        {
            Process proc = Process.GetProcessById((int)pid);
            string pname = (proc.ProcessName ?? "").ToLowerInvariant();
            if (pname.Contains("antigravity")) match = true;
        }
        catch { }
        if (!match)
        {
            StringBuilder sb = new StringBuilder(256);
            if (Win32Native.GetWindowText(hWnd, sb, sb.Capacity) > 0)
            {
                string title = sb.ToString().ToLowerInvariant();
                if (title.EndsWith("antigravity") || title.Contains("- antigravity")) match = true;
            }
        }
        if (_pidIsAgyCache.Count > 256) _pidIsAgyCache.Clear();
        _pidIsAgyCache[pid] = match;
        return match;
    }

    private bool FindTargetAntigravityWindow(out IntPtr agyHwnd, out Rectangle agyRect, out IntPtr hwndAboveAgy, out List<Rectangle> frontRects)
    {
        IntPtr foundHwnd = IntPtr.Zero;
        Rectangle foundRect = Rectangle.Empty;
        IntPtr prevVisibleHwnd = IntPtr.Zero;
        IntPtr aboveHwnd = IntPtr.Zero;
        List<Rectangle> fronts = new List<Rectangle>();
        IntPtr selfHandle = Handle;

        Win32Native.EnumWindows(delegate(IntPtr h, IntPtr lParam)
        {
            if (h == selfHandle || !Win32Native.IsWindowVisible(h) || Win32Native.IsIconic(h)) return true;
            Win32Native.RECT wr;
            if (!Win32Native.GetWindowRect(h, out wr)) return true;
            int w = wr.Right - wr.Left;
            int ht = wr.Bottom - wr.Top;
            if (w < 80 || ht < 50) return true;

            uint pid;
            Win32Native.GetWindowThreadProcessId(h, out pid);
            if (w >= 460 && ht >= 300 && IsAntigravityProcess(pid, h))
            {
                foundHwnd = h;
                foundRect = new Rectangle(wr.Left, wr.Top, w, ht);
                aboveHwnd = prevVisibleHwnd;
                return false; // Stop at topmost on-screen Antigravity window!
            }

            fronts.Add(new Rectangle(wr.Left, wr.Top, w, ht));
            prevVisibleHwnd = h;
            return true;
        }, IntPtr.Zero);

        agyHwnd = foundHwnd;
        agyRect = foundRect;
        hwndAboveAgy = aboveHwnd;
        frontRects = fronts;
        return foundHwnd != IntPtr.Zero;
    }

    private static bool TryGetUiaRect(AutomationElement el, out Rectangle rect)
    {
        rect = Rectangle.Empty;
        if (el == null) return false;
        try
        {
            System.Windows.Rect r = el.Current.BoundingRectangle;
            if (r.IsEmpty || double.IsInfinity(r.Width) || double.IsNaN(r.Width) || r.Width <= 1 || r.Height <= 1) return false;
            rect = new Rectangle((int)Math.Round(r.Left), (int)Math.Round(r.Top), (int)Math.Round(r.Width), (int)Math.Round(r.Height));
            return true;
        }
        catch { return false; }
    }

    private static Rectangle ExpandToComposerCard(AutomationElement inputElem, Rectangle inputR, Rectangle winR, out AutomationElement bestCardElem)
    {
        Rectangle baseR = inputR;
        Rectangle best = inputR;
        bestCardElem = inputElem;
        AutomationElement cur = inputElem;
        int maxCardH = Math.Min((int)(420 * 1.5), (int)(winR.Height * 0.46));
        TreeWalker walker = TreeWalker.ControlViewWalker;

        for (int step = 0; step < 6; step++)
        {
            AutomationElement parent = null;
            try { parent = walker.GetParent(cur); } catch { break; }
            if (parent == null) break;
            cur = parent;
            Rectangle pr;
            if (!TryGetUiaRect(cur, out pr)) continue;
            if (pr.Width < 12 || pr.Height < 12) continue;

            if (baseR.Width < 160)
            {
                if (pr.Width >= 180 && pr.Width <= winR.Width - 16 && pr.Height >= 24 && pr.Height <= maxCardH)
                {
                    baseR = pr;
                    best = pr;
                    bestCardElem = cur;
                }
                continue;
            }

            if (pr.Height > maxCardH || pr.Height > baseR.Height + 180) break;
            bool hasToolbar = best.Height >= baseR.Height + 28;
            int widthJump = pr.Width - best.Width;
            int topJump = best.Top - pr.Top;
            if (hasToolbar && (widthJump > 42 || topJump > 26)) break;

            if (pr.Width >= best.Width - 4 &&
                pr.Width <= baseR.Width + 150 &&
                pr.Width <= winR.Width - 14 &&
                pr.Height >= 36 &&
                pr.Bottom <= winR.Bottom + 8)
            {
                best = pr;
                bestCardElem = cur;
            }
        }
        return best;
    }

    private static bool IsValidComposerRect(Rectangle r, Rectangle winR)
    {
        int distBottom = winR.Bottom - r.Bottom;
        return r.Width >= 180 &&
               r.Width <= winR.Width - 12 &&
               r.Height >= 24 &&
               r.Height <= (int)(winR.Height * 0.48) &&
               r.Left >= winR.Left - 4 &&
               r.Right <= winR.Right + 6 &&
               distBottom >= -8 &&
               distBottom <= (int)(winR.Height * 0.32);
    }

    private static void SearchUiaComposerDFS(
        AutomationElement node, Rectangle winR, int depth, int docDepth,
        ref int visited, int maxVisited, ref AutomationElement bestEl, ref double bestScore)
    {
        if (node == null || depth > 22 || visited >= maxVisited) return;
        visited++;

        ControlType ct = null;
        try { ct = node.Current.ControlType; } catch { return; }
        if (ct == ControlType.Document) docDepth++;

        if (ct == ControlType.Edit || ct == ControlType.Document || ct == ControlType.ComboBox)
        {
            Rectangle rawR;
            if (TryGetUiaRect(node, out rawR))
            {
                AutomationElement dummy;
                Rectangle r = (rawR.Width < 160 && rawR.Top >= winR.Top + (int)(winR.Height * 0.42))
                    ? ExpandToComposerCard(node, rawR, winR, out dummy)
                    : rawR;
                int distBottom = winR.Bottom - r.Bottom;
                if (r.Width >= 180 && r.Width <= winR.Width - 14 &&
                    r.Height >= 16 && r.Height <= (int)(winR.Height * 0.44) &&
                    r.Top >= winR.Top + (int)(winR.Height * 0.42) &&
                    distBottom >= -8 && distBottom <= (int)(winR.Height * 0.30))
                {
                    double score = 1000.0 - Math.Abs(distBottom - 54.0) * 1.8;
                    if (ct == ControlType.Edit) score += 220.0;
                    if (docDepth <= 1) score += 240.0;

                    string hint = "";
                    try { hint = ((node.Current.Name ?? "") + " " + (node.Current.HelpText ?? "")).ToLowerInvariant(); } catch { }
                    if (hint.Contains("ask") || hint.Contains("message") || hint.Contains("prompt") ||
                        hint.Contains("chat") || hint.Contains("anything") || hint.Contains("follow") ||
                        hint.Contains("agent") || hint.Contains("输入") || hint.Contains("輸入") ||
                        hint.Contains("提问") || hint.Contains("对话") || hint.Contains("對話"))
                    {
                        score += 450.0;
                    }
                    if (hint.Contains("terminal") || hint.Contains("xterm") || hint.Contains("search") ||
                        hint.Contains("find") || hint.Contains("filter"))
                    {
                        score -= 350.0;
                    }
                    if (score > bestScore)
                    {
                        bestScore = score;
                        bestEl = node;
                    }
                }
            }
        }

        if (depth >= 2 && depth <= 10)
        {
            Rectangle sub;
            if (TryGetUiaRect(node, out sub) && sub.Width > 8 && sub.Height > 8)
            {
                if (sub.Bottom < winR.Top + (int)(winR.Height * 0.48) || sub.Width < 165) return;
            }
        }

        TreeWalker walker = TreeWalker.ControlViewWalker;
        List<AutomationElement> children = new List<AutomationElement>();
        try
        {
            AutomationElement ch = walker.GetLastChild(node);
            while (ch != null && children.Count < 48)
            {
                children.Add(ch);
                ch = walker.GetPreviousSibling(ch);
            }
        }
        catch { }

        for (int i = 0; i < children.Count; i++)
        {
            if (visited >= maxVisited) break;
            int cap = maxVisited;
            if (docDepth >= 2) cap = Math.Min(maxVisited, visited + 200);
            else if (depth <= 5 && children.Count >= 2) cap = Math.Min(maxVisited, visited + 550);
            SearchUiaComposerDFS(children[i], winR, depth + 1, docDepth, ref visited, cap, ref bestEl, ref bestScore);
        }
    }

    private void RefreshUiaAsync(IntPtr hwnd, Rectangle winRect)
    {
        if (_uiaBusy || hwnd == IntPtr.Zero) return;
        _uiaBusy = true;
        ThreadPool.QueueUserWorkItem(delegate
        {
            try
            {
                if (_cachedUiaHwnd != hwnd)
                {
                    _cachedUiaHwnd = hwnd;
                    _cachedInputElem = null;
                    _cachedCardElem = null;
                    _lastUiaScanTick = 0;
                }

                long nowTick = Environment.TickCount & int.MaxValue;
                if (_cachedInputElem != null && (nowTick - _lastUiaScanTick < 6000))
                {
                    Rectangle curR;
                    if (TryGetUiaRect(_cachedInputElem, out curR))
                    {
                        AutomationElement cardEl;
                        Rectangle cardR = ExpandToComposerCard(_cachedInputElem, curR, winRect, out cardEl);
                        if (IsValidComposerRect(cardR, winRect))
                        {
                            _cachedCardElem = cardEl;
                            lock (_uiaLock) { _uiaComposerRect = cardR; _hasUiaComposer = true; }
                            return;
                        }
                    }
                    _cachedInputElem = null;
                }

                if (nowTick - _lastUiaScanTick < 300)
                {
                    Rectangle backupR;
                    if (_cachedCardElem != null && TryGetUiaRect(_cachedCardElem, out backupR) && IsValidComposerRect(backupR, winRect))
                    {
                        lock (_uiaLock) { _uiaComposerRect = backupR; _hasUiaComposer = true; }
                    }
                    return;
                }
                _lastUiaScanTick = nowTick;

                AutomationElement root = AutomationElement.FromHandle(hwnd);
                AutomationElement best = null;
                double bestScore = -1e9;
                int visited = 0;
                SearchUiaComposerDFS(root, winRect, 0, 0, ref visited, 2000, ref best, ref bestScore);
                if (best != null)
                {
                    _cachedInputElem = best;
                    Rectangle curR;
                    if (TryGetUiaRect(best, out curR))
                    {
                        AutomationElement cardEl;
                        Rectangle cardR = ExpandToComposerCard(best, curR, winRect, out cardEl);
                        if (IsValidComposerRect(cardR, winRect))
                        {
                            _cachedCardElem = cardEl;
                            lock (_uiaLock) { _uiaComposerRect = cardR; _hasUiaComposer = true; }
                            return;
                        }
                    }
                }
                // Fallback when Electron disables renderer UIA: zero-permission GDI 4-side Composer Card pixel edge scan!
                Rectangle bmpCardR;
                if (FindComposerViaWindowBitmap(hwnd, winRect, out bmpCardR) && IsValidComposerRect(bmpCardR, winRect))
                {
                    lock (_uiaLock) { _uiaComposerRect = bmpCardR; _hasUiaComposer = true; }
                    return;
                }
                lock (_uiaLock) { _hasUiaComposer = false; }
            }
            catch { }
            finally { _uiaBusy = false; }
        });
    }

    private static int RgbDiff(byte[] buf, int idxA, int idxB)
    {
        return Math.Abs(buf[idxA] - buf[idxB]) + Math.Abs(buf[idxA + 1] - buf[idxB + 1]) + Math.Abs(buf[idxA + 2] - buf[idxB + 2]);
    }

    private bool FindComposerViaWindowBitmap(IntPtr hwnd, Rectangle winRect, out Rectangle outScreenCard)
    {
        outScreenCard = Rectangle.Empty;
        int W = winRect.Width;
        int stripH = Math.Min((int)Math.Round(280 * _dpiScale), (int)Math.Round(winRect.Height * 0.36));
        if (W < 400 || stripH < 80) return false;

        try
        {
            // Render window via PW_RENDERFULLCONTENT (2) so even occluded windows or hidden HUD don't interfere!
            using (Bitmap fullBmp = new Bitmap(W, winRect.Height, PixelFormat.Format32bppRgb))
            {
                using (Graphics gWin = Graphics.FromImage(fullBmp))
                {
                    IntPtr hdc = gWin.GetHdc();
                    bool ok = Win32Native.PrintWindow(hwnd, hdc, 2);
                    gWin.ReleaseHdc(hdc);
                    if (!ok) return false;
                }

                Rectangle crop = new Rectangle(0, winRect.Height - stripH, W, stripH);
                BitmapData bd = fullBmp.LockBits(crop, ImageLockMode.ReadOnly, PixelFormat.Format32bppRgb);
                try
                {
                    int stride = bd.Stride;
                    byte[] buf = new byte[stride * stripH];
                    Marshal.Copy(bd.Scan0, buf, 0, buf.Length);

                    int maxSearchX = W - 8;
                    if (_auxPaneWidth > 80f && _auxPaneWidth * _dpiScale < W - 300 * _dpiScale)
                        maxSearchX = Math.Min(maxSearchX, (int)Math.Round(W - _auxPaneWidth * _dpiScale + 4));

                    int minCardW = (int)Math.Round(220 * _dpiScale);
                    int maxCardW = (int)Math.Round(960 * _dpiScale);
                    int minCardH = (int)Math.Round(42 * _dpiScale);
                    int padCorner = (int)Math.Round(16 * _dpiScale);
                    int d2 = Math.Max(2, (int)Math.Round(2 * _dpiScale));
                    int d3 = Math.Max(3, (int)Math.Round(3 * _dpiScale));

                    double bestScore = -1e9;
                    Rectangle bestPx = Rectangle.Empty;

                    for (int y = d2 + 2; y < stripH - minCardH - d2; y++)
                    {
                        if (bestScore > 0 && Math.Abs(y - bestPx.Y) <= 2) continue;
                        int runStart = -1, gap = 0;
                        for (int x = 8; x <= maxSearchX; x += 4)
                        {
                            int cur = y * stride + x * 4;
                            int abv = (y - d2) * stride + x * 4;
                            int blw = (y + d2) * stride + x * 4;
                            bool isEdge = RgbDiff(buf, cur, abv) >= 12 || RgbDiff(buf, blw, abv) >= 14;
                            if (isEdge) { if (runStart < 0) runStart = x; gap = 0; }
                            else if (runStart >= 0)
                            {
                                gap += 4;
                                if (gap > (int)Math.Round(8 * _dpiScale) || x + 4 > maxSearchX)
                                {
                                    int runEnd = x - gap;
                                    int runW = runEnd - runStart;
                                    if (runW >= minCardW - padCorner * 2 && runW <= maxCardW)
                                    {
                                        int sy1 = y + (int)Math.Round(12 * _dpiScale);
                                        int sy2 = Math.Min(stripH - 6, y + (int)Math.Round(40 * _dpiScale));
                                        if (sy2 > sy1 + 8)
                                        {
                                            int bestXL = -1, bestLH = 0;
                                            for (int cx = Math.Max(d3 + 2, runStart - padCorner - 4); cx <= Math.Min(maxSearchX - 20, runStart + 8); cx++)
                                            {
                                                int h = 0;
                                                for (int sy = sy1; sy <= sy2; sy += 2)
                                                {
                                                    int pc = sy * stride + cx * 4, pl = sy * stride + (cx - d3) * 4, pr = sy * stride + (cx + d3) * 4;
                                                    if (RgbDiff(buf, pc, pl) >= 12 || RgbDiff(buf, pr, pl) >= 14) h++;
                                                }
                                                if (h > bestLH) { bestLH = h; bestXL = cx; }
                                            }
                                            int bestXR = -1, bestRH = 0;
                                            for (int cx = Math.Min(maxSearchX - d3 - 1, runEnd + padCorner + 4); cx >= Math.Max(bestXL + minCardW, runEnd - 8); cx--)
                                            {
                                                int h = 0;
                                                for (int sy = sy1; sy <= sy2; sy += 2)
                                                {
                                                    int pc = sy * stride + cx * 4, pr = sy * stride + (cx + d3) * 4, pl = sy * stride + (cx - d3) * 4;
                                                    if (RgbDiff(buf, pc, pr) >= 12 || RgbDiff(buf, pl, pr) >= 14) h++;
                                                }
                                                if (h > bestRH) { bestRH = h; bestXR = cx; }
                                            }
                                            int sideSamples = (sy2 - sy1) / 2 + 1;
                                            if (bestXL > 0 && bestXR > bestXL + minCardW && (bestXR - bestXL) <= maxCardW &&
                                                bestLH >= (int)(sideSamples * 0.65) && bestRH >= (int)(sideSamples * 0.65))
                                            {
                                                int bestYB = -1; double bestBR = 0;
                                                int bx1 = bestXL + padCorner, bx2 = bestXR - padCorner;
                                                int bSamples = (bx2 - bx1) / 6 + 1;
                                                if (bSamples >= 10)
                                                {
                                                    for (int by = stripH - d2 - 2; by >= y + minCardH; by--)
                                                    {
                                                        int bh = 0;
                                                        for (int bx = bx1; bx <= bx2; bx += 6)
                                                        {
                                                            int pb = by * stride + bx * 4, po = (by + d2) * stride + bx * 4, pi = (by - d2) * stride + bx * 4;
                                                            if (RgbDiff(buf, pb, po) >= 12 || RgbDiff(buf, pi, po) >= 14) bh++;
                                                        }
                                                        double r = (double)bh / bSamples;
                                                        if (r >= 0.72 && r > bestBR) { bestBR = r; bestYB = by; if (r >= 0.90) break; }
                                                    }
                                                }
                                                if (bestYB > 0)
                                                {
                                                    int midY = (y + bestYB) / 2;
                                                    int mDiff = RgbDiff(buf, midY * stride + Math.Max(1, bestXL - d3 - 2) * 4, midY * stride + Math.Min(W - 2, bestXR + d3 + 2) * 4);
                                                    double distBot = (stripH - bestYB) / _dpiScale;
                                                    if (mDiff <= 28 && distBot >= 4.0 && distBot <= 72.0)
                                                    {
                                                        double sc = 1000.0 + bestBR * 200.0 - Math.Abs(distBot - 20.0) * 3.0 + Math.Min(220.0, ((bestXR - bestXL) / _dpiScale) * 0.25) - mDiff * 2.0;
                                                        if (sc > bestScore) { bestScore = sc; bestPx = new Rectangle(bestXL, y, bestXR - bestXL, bestYB - y); }
                                                    }
                                                }
                                            }
                                        }
                                    }
                                    runStart = -1; gap = 0;
                                }
                            }
                        }
                    }
                    if (bestScore > 0)
                    {
                        outScreenCard = new Rectangle(winRect.Left + bestPx.X, winRect.Bottom - stripH + bestPx.Y, bestPx.Width, bestPx.Height);
                        return true;
                    }
                }
                finally { fullBmp.UnlockBits(bd); }
            }
        }
        catch { }
        return false;
    }

    private void OnWindowTick()
    {
        if (_parentPid > 1)
        {
            try { Process p = Process.GetProcessById(_parentPid); if (p.HasExited) { Application.Exit(); return; } }
            catch { Application.Exit(); return; }
        }
        RepositionAndOrder();
    }

    private void RepositionAndOrder()
    {
        if (!_hudEnabled)
        {
            if (_hudShown) { Hide(); _hudShown = false; }
            return;
        }

        IntPtr agyHwnd;
        Rectangle winRect;
        IntPtr hwndAboveAgy;
        List<Rectangle> frontRects;
        if (!FindTargetAntigravityWindow(out agyHwnd, out winRect, out hwndAboveAgy, out frontRects))
        {
            if (_hudShown) { Hide(); _hudShown = false; }
            return;
        }

        UpdateDpiScale(agyHwnd);
        _targetAgyHwnd = agyHwnd;
        _targetAgyWinRect = winRect;
        RefreshUiaAsync(agyHwnd, winRect);

        Rectangle compRect;
        bool hasComp;
        lock (_uiaLock)
        {
            compRect = _uiaComposerRect;
            hasComp = _hasUiaComposer && IsValidComposerRect(compRect, winRect);
        }

        float leftEst = winRect.Width >= (int)(1100 * _dpiScale) ? 250f * _dpiScale : 0f;
        float rightAux = (_auxPaneWidth > 80f && _auxPaneWidth * _dpiScale < winRect.Width - 320f * _dpiScale) ? _auxPaneWidth * _dpiScale : 0f;
        float chatLeft = winRect.Left + leftEst;
        float chatRight = winRect.Right - rightAux;
        float chatW = Math.Max(260f * _dpiScale, chatRight - chatLeft);

        float newAvailW = (_anchorPreset == "right")
            ? (winRect.Width - 28f * _dpiScale)
            : (hasComp ? compRect.Width : Math.Min(780f * _dpiScale, chatW - 28f * _dpiScale));

        if (Math.Abs(newAvailW - _availContainerWidth) >= 6f)
        {
            _availContainerWidth = newAvailW;
            RedrawLayered();
        }

        if (!_isDragging)
        {
            int pw = Width;
            int ph = Height;
            float defX;
            float defY;
            float clampMinX;
            float clampMaxX;

            if (hasComp && (_anchorPreset == "above_input" || _anchorPreset == "center"))
            {
                defX = compRect.Left + (compRect.Width - pw) * 0.5f;
                defY = (_anchorPreset == "above_input")
                    ? (compRect.Top - ph + PadY * _dpiScale)
                    : Math.Min(winRect.Bottom - ph - 2f, compRect.Bottom - PadY * _dpiScale);
                clampMinX = compRect.Left - 12f * _dpiScale;
                clampMaxX = compRect.Right - pw + 12f * _dpiScale;
            }
            else if (_anchorPreset == "right")
            {
                defX = winRect.Right - pw - 14f * _dpiScale;
                defY = winRect.Bottom - ph - 8f * _dpiScale;
                clampMinX = winRect.Left + 4f;
                clampMaxX = winRect.Right - pw - 4f;
            }
            else
            {
                defX = chatLeft + (chatW - pw) * 0.5f;
                defY = (_anchorPreset == "center")
                    ? (winRect.Bottom - ph - 3f)
                    : (winRect.Bottom - ph - 108f * _dpiScale);
                clampMinX = chatLeft + 4f;
                clampMaxX = chatRight - pw - 4f;
            }

            _dragAnchorX = defX;
            _dragAnchorY = defY;

            // Clamp stale manual offset back into the active composer/chat column when window resizes or splits!
            float tx = defX + _offsetX;
            float ty = defY - _offsetY;
            if (clampMaxX >= clampMinX)
            {
                float clampedX = Math.Max(clampMinX, Math.Min(clampMaxX, tx));
                if (Math.Abs(clampedX - tx) >= 2f)
                {
                    tx = clampedX;
                    _offsetX = tx - defX;
                }
            }
            tx = Math.Max(winRect.Left + 4f, Math.Min(winRect.Right - pw - 4f, tx));
            ty = Math.Max(winRect.Top + 4f, Math.Min(winRect.Bottom - ph, ty));

            int ix = (int)Math.Round(tx);
            int iy = (int)Math.Round(ty);
            Rectangle hudScreenRect = new Rectangle(ix, iy, pw, ph);

            bool occludedByFront = false;
            for (int i = 0; i < frontRects.Count; i++)
            {
                if (frontRects[i].IntersectsWith(hudScreenRect)) { occludedByFront = true; break; }
            }

            IntPtr fg = Win32Native.GetForegroundWindow();
            bool agyFocused = (fg == agyHwnd);

            if (!_hudShown)
            {
                Show();
                _hudShown = true;
                RedrawLayered();
            }

            if (agyFocused && !occludedByFront)
            {
                Win32Native.SetWindowPos(Handle, Win32Native.HWND_TOPMOST, ix, iy, pw, ph, Win32Native.SWP_NOACTIVATE | Win32Native.SWP_SHOWWINDOW);
                _currentlyTopmost = true;
            }
            else
            {
                if (_currentlyTopmost)
                {
                    Win32Native.SetWindowPos(Handle, Win32Native.HWND_NOTOPMOST, ix, iy, pw, ph, Win32Native.SWP_NOACTIVATE);
                    _currentlyTopmost = false;
                }
                IntPtr insertAfter = hwndAboveAgy != IntPtr.Zero ? hwndAboveAgy : Win32Native.HWND_NOTOPMOST;
                Win32Native.SetWindowPos(Handle, insertAfter, ix, iy, pw, ph, Win32Native.SWP_NOACTIVATE | Win32Native.SWP_SHOWWINDOW);
            }
        }
    }

    // --- Rendering via 32bpp UpdateLayeredWindow ---
    private static GraphicsPath BuildBarPath(RectangleF r, float tr, float br)
    {
        GraphicsPath p = new GraphicsPath();
        float dTop = tr * 2f;
        float dBot = br * 2f;
        if (tr > 0.5f) p.AddArc(r.Left, r.Top, dTop, dTop, 180, 90);
        else p.AddLine(r.Left, r.Top, r.Left, r.Top);
        if (tr > 0.5f) p.AddArc(r.Right - dTop, r.Top, dTop, dTop, 270, 90);
        else p.AddLine(r.Right, r.Top, r.Right, r.Top);
        if (br > 0.5f) p.AddArc(r.Right - dBot, r.Bottom - dBot, dBot, dBot, 0, 90);
        else p.AddLine(r.Right, r.Bottom, r.Right, r.Bottom);
        if (br > 0.5f) p.AddArc(r.Left, r.Bottom - dBot, dBot, dBot, 90, 90);
        else p.AddLine(r.Left, r.Bottom, r.Left, r.Bottom);
        p.CloseFigure();
        return p;
    }

    private static string FmtTokens(double n)
    {
        if (n >= 1000000.0) return (n / 1000000.0).ToString("0.00") + "M";
        if (n >= 10000.0) return (n / 1000.0).ToString("0.0") + "k";
        if (n >= 1000.0) return (n / 1000.0).ToString("0.00") + "k";
        return Math.Round(n).ToString("0");
    }

    private static string FmtSpeed(double tps)
    {
        if (tps <= 0.05) return "—";
        return tps >= 100.0 ? Math.Round(tps).ToString("0") : tps.ToString("0.0");
    }

    private static string FmtDurMs(double ms)
    {
        if (ms <= 0) return "0.0s";
        double s = ms / 1000.0;
        if (s < 60.0) return s.ToString("0.0") + "s";
        int m = (int)(s / 60.0);
        int rem = (int)s % 60;
        return string.Format("{0}m{1:00}s", m, rem);
    }

    private void RedrawLayered()
    {
        if (!IsHandleCreated) return;
        float s = UiScale();
        bool dark = EffectiveDark();
        bool running = _isRunning && _startedAtMs > 0;
        int targetDetail = DetailLevelForStyle();

        string timerStr = "";
        string stepActStr = "";
        string heroNum = "—";
        string peakStr = "";
        string outStr = "";
        string turnMeta = "";
        double showTps = 0;

        if (running)
        {
            double nowMs = (DateTime.UtcNow - new DateTime(1970, 1, 1, 0, 0, 0, DateTimeKind.Utc)).TotalMilliseconds + _serverOffsetMs;
            double elSec = Math.Max(0.0, (nowMs - _startedAtMs) / 1000.0);
            timerStr = elSec < 60.0 ? elSec.ToString("0.0") + "s" : FmtDurMs(elSec * 1000.0);
            if (_waitingFirstStep || _turnSteps == 0)
            {
                showTps = _prevTurnTps > 0 ? _prevTurnTps : _sessionAvgTps;
                stepActStr = !string.IsNullOrEmpty(_lastToolName) ? _lastToolName : "思考中";
                heroNum = showTps > 0 ? FmtSpeed(showTps) : "—";
            }
            else
            {
                showTps = _turnAvgTps > 0 ? _turnAvgTps : _latestTps;
                stepActStr = !string.IsNullOrEmpty(_lastToolName)
                    ? string.Format("第{0}步 · {1}", _turnSteps + 1, _lastToolName)
                    : string.Format("第{0}步", _turnSteps + 1);
                heroNum = FmtSpeed(showTps);
                outStr = _turnOutTokens > 0 ? FmtTokens(_turnOutTokens) : "";
            }
        }
        else
        {
            showTps = (_displaySteps > 1 && _turnAvgTps > 0) ? _turnAvgTps : (_latestTps > 0 ? _latestTps : _sessionAvgTps);
            if (_hasData && showTps > 0)
            {
                heroNum = FmtSpeed(showTps);
                peakStr = _sessionPeakTps > 0 ? string.Format("(峰{0})", FmtSpeed(_sessionPeakTps)) : "";
                outStr = _turnOutTokens > 0 ? FmtTokens(_turnOutTokens) : "";
                if (_displaySteps > 1 && _turnDurationMs > 0) turnMeta = string.Format("{0}步 · {1}", _displaySteps, FmtDurMs(_turnDurationMs));
                else if (_turnDurationMs > 0) turnMeta = FmtDurMs(_turnDurationMs);
            }
        }

        string ctxStr = _contextTokens > 0 ? string.Format("{0} ({1}%)", FmtTokens(_contextTokens), _contextPct) : "";
        string cacheStr = _turnCachePct > 0 ? string.Format("緩存 {0}%", _turnCachePct) : "";
        string todayStr = _todayOutTokens > 0 ? string.Format("今日 ↑{0}", FmtTokens(_todayOutTokens)) : "";
        string modelStr = !string.IsNullOrEmpty(_shortModel) ? _shortModel : "Gemini";
        bool showSpark = !running && _recentTps.Count >= 3;

        using (Font fHero = new Font("Consolas", 10.5f * (s / _dpiScale), FontStyle.Bold))
        using (Font fMeta = new Font("Microsoft YaHei UI", 9.0f * (s / _dpiScale), FontStyle.Bold))
        using (Font fUnit = new Font("Microsoft YaHei UI", 8.6f * (s / _dpiScale), FontStyle.Regular))
        {
            int detail = targetDetail;
            int barH = (int)Math.Round(30f * s);
            int padPxX = (int)Math.Round(PadX * s);
            int padPxY = (int)Math.Round(PadY * s);
            int winW = MeasureTotalWidth(detail, s, running, timerStr, stepActStr, heroNum, peakStr, showSpark, ctxStr, cacheStr, outStr, turnMeta, todayStr, modelStr, fHero, fMeta, fUnit) + padPxX * 2;

            if (_availContainerWidth > 180f)
            {
                while (detail > 0 && winW > _availContainerWidth + 6f)
                {
                    detail--;
                    winW = MeasureTotalWidth(detail, s, running, timerStr, stepActStr, heroNum, peakStr, showSpark, ctxStr, cacheStr, outStr, turnMeta, todayStr, modelStr, fHero, fMeta, fUnit) + padPxX * 2;
                }
            }

            int winH = barH + padPxY * 2;
            if (Width != winW || Height != winH)
            {
                int cx = Left + Width / 2;
                Size = new Size(winW, winH);
                Left = cx - winW / 2;
            }

            using (Bitmap bmp = new Bitmap(winW, winH, PixelFormat.Format32bppPArgb))
            using (Graphics g = Graphics.FromImage(bmp))
            {
                g.SmoothingMode = SmoothingMode.AntiAlias;
                g.TextRenderingHint = TextRenderingHint.AntiAliasGridFit;
                g.Clear(Color.Transparent);

                RectangleF barR = new RectangleF(padPxX, padPxY, winW - padPxX * 2, barH);
                float topR = 9f * s;
                float botR = (_anchorPreset == "above_input") ? 4f * s : topR;

                Color fgHero = dark ? Color.FromArgb(255, 250, 252, 255) : Color.FromArgb(255, 10, 15, 26);
                Color fgMeta = dark ? Color.FromArgb(255, 219, 227, 240) : Color.FromArgb(255, 33, 43, 59);
                Color fgSub = dark ? Color.FromArgb(255, 163, 176, 194) : Color.FromArgb(255, 82, 94, 115);
                Color sepCol = dark ? Color.FromArgb(46, 255, 255, 255) : Color.FromArgb(46, 20, 30, 46);
                Color green = dark ? Color.FromArgb(255, 56, 219, 138) : Color.FromArgb(255, 10, 143, 87);
                Color amber = dark ? Color.FromArgb(255, 250, 191, 46) : Color.FromArgb(255, 214, 122, 10);
                Color danger = dark ? Color.FromArgb(255, 247, 112, 112) : Color.FromArgb(255, 214, 51, 51);
                Color ctxCol = _contextPct >= 80 ? danger : (_contextPct >= 55 ? amber : green);

                using (GraphicsPath bp = BuildBarPath(barR, topR, botR))
                {
                    if (_surfaceStyle != "seamless")
                    {
                        Color bg = dark ? Color.FromArgb(255, 28, 32, 39) : Color.FromArgb(255, 255, 255, 255);
                        using (SolidBrush br = new SolidBrush(bg)) g.FillPath(br, bp);
                        Color borderC = running
                            ? Color.FromArgb(dark ? 140 : 115, green)
                            : (dark ? Color.FromArgb(_isHovered ? 242 : 204, 61, 69, 84) : Color.FromArgb(_isHovered ? 255 : 230, 204, 212, 222));
                        using (Pen pen = new Pen(borderC, 1f)) g.DrawPath(pen, bp);
                    }
                    else if (_isHovered)
                    {
                        using (SolidBrush br = new SolidBrush(dark ? Color.FromArgb(22, 255, 255, 255) : Color.FromArgb(16, 0, 0, 0))) g.FillPath(br, bp);
                    }
                }

                float x = barR.Left + 11f * s;
                float midY = barR.Top + barH * 0.5f;

                // Status dot
                float dotD = 7.5f * s;
                Color dotC = (running || showTps > 0) ? green : fgSub;
                if (running)
                {
                    float pulse = (float)(0.5 + 0.5 * Math.Sin(_pulsePhase));
                    float haloR = dotD * 0.5f + 1.5f + pulse * 2.4f;
                    using (SolidBrush hb = new SolidBrush(Color.FromArgb((int)((0.30f - pulse * 0.16f) * 255), dotC)))
                        g.FillEllipse(hb, x + dotD * 0.5f - haloR, midY - haloR, haloR * 2f, haloR * 2f);
                }
                using (SolidBrush db = new SolidBrush(dotC)) g.FillEllipse(db, x, midY - dotD * 0.5f, dotD, dotD);
                x += 15f * s;

                if (running)
                {
                    x += DrawStr(g, timerStr, fHero, green, x, midY);
                    x += DrawDot(g, sepCol, x, midY, s);
                    if (!string.IsNullOrEmpty(stepActStr) && detail >= 1)
                    {
                        x += DrawStr(g, stepActStr, fMeta, fgMeta, x, midY);
                        x += DrawDot(g, sepCol, x, midY, s);
                    }
                }

                x += DrawStr(g, heroNum, fHero, fgHero, x, midY) + 3f * s;
                x += DrawStr(g, "tok/s", fUnit, fgSub, x, midY);

                if (!running && detail >= 2 && !string.IsNullOrEmpty(peakStr))
                {
                    x += 5f * s;
                    x += DrawStr(g, peakStr, fUnit, fgSub, x, midY);
                }
                if (showSpark)
                {
                    x += 7f * s;
                    DrawSparkline(g, x, midY, 32f * s, 11f * s, green, s);
                    x += 32f * s;
                }

                if (detail >= 2)
                {
                    if (!string.IsNullOrEmpty(ctxStr))
                    {
                        x += DrawDiv(g, sepCol, x, midY, s);
                        x += DrawStr(g, "上下文", fUnit, fgSub, x, midY) + 5f * s;
                        float bw = 30f * s, bh = 5.5f * s;
                        using (SolidBrush tb = new SolidBrush(dark ? Color.FromArgb(34, 255, 255, 255) : Color.FromArgb(28, 20, 30, 46)))
                            g.FillRectangle(tb, x, midY - bh * 0.5f, bw, bh);
                        float frac = Math.Max(0.06f, Math.Min(1f, _contextPct / 100f));
                        using (SolidBrush fb = new SolidBrush(ctxCol))
                            g.FillRectangle(fb, x, midY - bh * 0.5f, bw * frac, bh);
                        x += bw + 5f * s;
                        x += DrawStr(g, ctxStr, fMeta, fgMeta, x, midY);
                    }
                    if (!string.IsNullOrEmpty(cacheStr))
                    {
                        x += DrawDot(g, sepCol, x, midY, s);
                        x += DrawStr(g, cacheStr, fMeta, _turnCachePct >= 80 ? green : fgMeta, x, midY);
                    }
                    if (!string.IsNullOrEmpty(outStr) || !string.IsNullOrEmpty(turnMeta) || !string.IsNullOrEmpty(todayStr))
                    {
                        x += DrawDiv(g, sepCol, x, midY, s);
                        bool first = true;
                        if (!string.IsNullOrEmpty(outStr))
                        {
                            x += DrawStr(g, "↑" + outStr, fMeta, fgMeta, x, midY);
                            first = false;
                        }
                        if (!string.IsNullOrEmpty(turnMeta))
                        {
                            if (!first) x += DrawDot(g, sepCol, x, midY, s);
                            x += DrawStr(g, turnMeta, fUnit, fgSub, x, midY);
                            first = false;
                        }
                        if (!string.IsNullOrEmpty(todayStr))
                        {
                            if (!first) x += DrawDiv(g, sepCol, x, midY, s);
                            x += DrawStr(g, todayStr, fMeta, fgMeta, x, midY);
                        }
                    }
                    if (!string.IsNullOrEmpty(modelStr))
                    {
                        x += DrawDiv(g, sepCol, x, midY, s);
                        float mw = MeasureStr(g, modelStr, fMeta) + 12f * s;
                        float mh = 19f * s;
                        using (SolidBrush pb = new SolidBrush(dark ? Color.FromArgb(22, 255, 255, 255) : Color.FromArgb(15, 15, 25, 46)))
                            g.FillRectangle(pb, x, midY - mh * 0.5f, mw, mh);
                        DrawStr(g, modelStr, fMeta, fgMeta, x + 6f * s, midY);
                    }
                }
                else if (detail == 1)
                {
                    if (!string.IsNullOrEmpty(outStr) || !string.IsNullOrEmpty(cacheStr) || !string.IsNullOrEmpty(turnMeta) || !string.IsNullOrEmpty(modelStr))
                    {
                        x += DrawDiv(g, sepCol, x, midY, s);
                        bool first = true;
                        if (!string.IsNullOrEmpty(outStr)) { x += DrawStr(g, "↑" + outStr, fMeta, fgMeta, x, midY); first = false; }
                        if (!string.IsNullOrEmpty(cacheStr)) { if (!first) x += DrawDot(g, sepCol, x, midY, s); x += DrawStr(g, cacheStr, fMeta, _turnCachePct >= 80 ? green : fgMeta, x, midY); first = false; }
                        if (!string.IsNullOrEmpty(turnMeta)) { if (!first) x += DrawDot(g, sepCol, x, midY, s); x += DrawStr(g, turnMeta, fUnit, fgSub, x, midY); first = false; }
                        if (!string.IsNullOrEmpty(modelStr)) { if (!first) x += DrawDot(g, sepCol, x, midY, s); x += DrawStr(g, modelStr, fMeta, fgMeta, x, midY); }
                    }
                }

                // Right drag grip
                using (SolidBrush gb = new SolidBrush(Color.FromArgb(_isHovered ? 165 : 72, fgSub)))
                {
                    float gx = barR.Right - 8f * s - 5.5f;
                    for (int r = -1; r <= 1; r++)
                        for (int c = 0; c <= 1; c++)
                            g.FillEllipse(gb, gx + c * 3.5f, midY + r * 3.5f - 0.8f, 1.6f, 1.6f);
                }

                ApplyLayeredBitmap(bmp);
            }
        }
    }

    private int MeasureTotalWidth(int detail, float s, bool running, string timerStr, string stepActStr,
        string heroNum, string peakStr, bool showSpark, string ctxStr, string cacheStr,
        string outStr, string turnMeta, string todayStr, string modelStr, Font fHero, Font fMeta, Font fUnit)
    {
        using (Bitmap tmp = new Bitmap(1, 1))
        using (Graphics g = Graphics.FromImage(tmp))
        {
            float w = 11f * s + 15f * s;
            float dotAdv = 11f * s;
            float divAdv = 16f * s + 1f;

            if (running)
            {
                w += MeasureStr(g, string.IsNullOrEmpty(timerStr) ? "9.9s" : timerStr, fHero) + dotAdv;
                if (!string.IsNullOrEmpty(stepActStr) && detail >= 1) w += MeasureStr(g, stepActStr, fMeta) + dotAdv;
            }
            w += MeasureStr(g, heroNum, fHero) + 3f * s + MeasureStr(g, "tok/s", fUnit);
            if (!running && detail >= 2 && !string.IsNullOrEmpty(peakStr)) w += 5f * s + MeasureStr(g, peakStr, fUnit);
            if (showSpark) w += 39f * s;

            if (detail >= 2)
            {
                if (!string.IsNullOrEmpty(ctxStr)) w += divAdv + MeasureStr(g, "上下文", fUnit) + 40f * s + MeasureStr(g, ctxStr, fMeta);
                if (!string.IsNullOrEmpty(cacheStr)) w += dotAdv + MeasureStr(g, cacheStr, fMeta);
                if (!string.IsNullOrEmpty(outStr) || !string.IsNullOrEmpty(turnMeta) || !string.IsNullOrEmpty(todayStr))
                {
                    w += divAdv;
                    bool first = true;
                    if (!string.IsNullOrEmpty(outStr)) { w += MeasureStr(g, "↑" + outStr, fMeta); first = false; }
                    if (!string.IsNullOrEmpty(turnMeta)) { if (!first) w += dotAdv; w += MeasureStr(g, turnMeta, fUnit); first = false; }
                    if (!string.IsNullOrEmpty(todayStr)) { if (!first) w += divAdv; w += MeasureStr(g, todayStr, fMeta); }
                }
                if (!string.IsNullOrEmpty(modelStr)) w += divAdv + MeasureStr(g, modelStr, fMeta) + 12f * s;
            }
            else if (detail == 1)
            {
                if (!string.IsNullOrEmpty(outStr) || !string.IsNullOrEmpty(cacheStr) || !string.IsNullOrEmpty(turnMeta) || !string.IsNullOrEmpty(modelStr))
                {
                    w += divAdv;
                    bool first = true;
                    if (!string.IsNullOrEmpty(outStr)) { w += MeasureStr(g, "↑" + outStr, fMeta); first = false; }
                    if (!string.IsNullOrEmpty(cacheStr)) { if (!first) w += dotAdv; w += MeasureStr(g, cacheStr, fMeta); first = false; }
                    if (!string.IsNullOrEmpty(turnMeta)) { if (!first) w += dotAdv; w += MeasureStr(g, turnMeta, fUnit); first = false; }
                    if (!string.IsNullOrEmpty(modelStr)) { if (!first) w += dotAdv; w += MeasureStr(g, modelStr, fMeta); }
                }
            }
            w += 17f * s + 8f;
            return (int)Math.Ceiling(w);
        }
    }

    private static float MeasureStr(Graphics g, string s, Font f)
    {
        if (string.IsNullOrEmpty(s)) return 0f;
        SizeF sz = g.MeasureString(s, f, 2000, StringFormat.GenericTypographic);
        return (float)Math.Ceiling(sz.Width) + 2f;
    }

    private static float DrawStr(Graphics g, string s, Font f, Color c, float x, float midY)
    {
        if (string.IsNullOrEmpty(s)) return 0f;
        SizeF sz = g.MeasureString(s, f, 2000, StringFormat.GenericTypographic);
        using (SolidBrush b = new SolidBrush(c))
            g.DrawString(s, f, b, x, midY - sz.Height * 0.5f, StringFormat.GenericTypographic);
        return (float)Math.Ceiling(sz.Width) + 2f;
    }

    private static float DrawDot(Graphics g, Color c, float x, float midY, float s)
    {
        float w = 11f * s;
        using (SolidBrush b = new SolidBrush(c)) g.FillEllipse(b, x + w * 0.5f - 1.3f, midY - 1.3f, 2.6f, 2.6f);
        return w;
    }

    private static float DrawDiv(Graphics g, Color c, float x, float midY, float s)
    {
        float pad = 8f * s, h = 13f * s;
        using (SolidBrush b = new SolidBrush(c)) g.FillRectangle(b, x + pad, midY - h * 0.5f, 1f, h);
        return pad * 2f + 1f;
    }

    private void DrawSparkline(Graphics g, float x, float midY, float sw, float sh, Color green, float s)
    {
        double minV = 1e9, maxV = 0;
        for (int i = 0; i < _recentTps.Count; i++)
        {
            double v = _recentTps[i];
            if (v < minV) minV = v;
            if (v > maxV) maxV = v;
        }
        if (maxV - minV < 8.0) { minV = Math.Max(0, maxV - 10.0); maxV = minV + 14.0; }
        float sy = midY + sh * 0.5f;
        PointF[] pts = new PointF[_recentTps.Count];
        for (int i = 0; i < _recentTps.Count; i++)
        {
            float px = x + sw * i / (_recentTps.Count - 1);
            float py = sy - 1f - (float)((_recentTps[i] - minV) / (maxV - minV)) * (sh - 2f);
            pts[i] = new PointF(px, py);
        }
        using (Pen p = new Pen(green, 1.5f * s)) { g.DrawLines(p, pts); }
        PointF last = pts[pts.Length - 1];
        using (SolidBrush b = new SolidBrush(green)) g.FillEllipse(b, last.X - 1.7f, last.Y - 1.7f, 3.4f, 3.4f);
    }

    private void ApplyLayeredBitmap(Bitmap bmp)
    {
        IntPtr screenDc = Win32Native.GetDC(IntPtr.Zero);
        IntPtr memDc = Win32Native.CreateCompatibleDC(screenDc);
        IntPtr hBmp = IntPtr.Zero;
        IntPtr oldBmp = IntPtr.Zero;
        try
        {
            hBmp = bmp.GetHbitmap(Color.FromArgb(0));
            oldBmp = Win32Native.SelectObject(memDc, hBmp);
            Win32Native.SIZE sz = new Win32Native.SIZE { cx = bmp.Width, cy = bmp.Height };
            Win32Native.POINT ptSrc = new Win32Native.POINT { X = 0, Y = 0 };
            Win32Native.POINT ptDst = new Win32Native.POINT { X = Left, Y = Top };
            Win32Native.BLENDFUNCTION blend = new Win32Native.BLENDFUNCTION
            {
                BlendOp = Win32Native.AC_SRC_OVER,
                BlendFlags = 0,
                SourceConstantAlpha = 255,
                AlphaFormat = Win32Native.AC_SRC_ALPHA
            };
            Win32Native.UpdateLayeredWindow(Handle, screenDc, ref ptDst, ref sz, memDc, ref ptSrc, 0, ref blend, Win32Native.ULW_ALPHA);
        }
        finally
        {
            if (oldBmp != IntPtr.Zero) Win32Native.SelectObject(memDc, oldBmp);
            if (hBmp != IntPtr.Zero) Win32Native.DeleteObject(hBmp);
            Win32Native.DeleteDC(memDc);
            Win32Native.ReleaseDC(IntPtr.Zero, screenDc);
        }
    }

    // --- HTTP Poll ---
    private void OnPollTick()
    {
        if (_pollBusy || _port <= 0) return;
        _pollBusy = true;
        ThreadPool.QueueUserWorkItem(delegate
        {
            try
            {
                HttpWebRequest req = (HttpWebRequest)WebRequest.Create(string.Format("http://127.0.0.1:{0}/api/hud-data?axTrusted=1", _port));
                req.Timeout = 1500;
                req.ReadWriteTimeout = 1500;
                using (HttpWebResponse resp = (HttpWebResponse)req.GetResponse())
                using (Stream st = resp.GetResponseStream())
                using (StreamReader sr = new StreamReader(st, Encoding.UTF8))
                {
                    string body = sr.ReadToEnd();
                    Dictionary<string, object> d = _json.Deserialize<Dictionary<string, object>>(body);
                    if (d != null && IsHandleCreated)
                    {
                        BeginInvoke((MethodInvoker)delegate { ApplyServerPayload(d); });
                    }
                }
            }
            catch { }
            finally { _pollBusy = false; }
        });
    }

    private void ApplyServerPayload(Dictionary<string, object> d)
    {
        _hudEnabled = GetBool(d, "hudEnabled", _hudEnabled);
        _themeMode = GetStr(d, "themeMode", _themeMode);
        _hostTheme = GetStr(d, "hostTheme", _hostTheme);
        _hudStyle = GetStr(d, "hudStyle", _hudStyle);
        _surfaceStyle = GetStr(d, "surfaceStyle", _surfaceStyle);
        _sizeMode = GetStr(d, "sizeMode", _sizeMode);
        _anchorPreset = GetStr(d, "anchorPreset", _anchorPreset);
        _auxPaneWidth = GetFloat(d, "auxPaneWidth", 0f);

        int rseq = GetInt(d, "resetSeq", _lastResetSeq);
        if (_lastResetSeq >= 0 && rseq != _lastResetSeq) { _offsetX = 0f; _offsetY = 0f; }
        _lastResetSeq = rseq;

        double srvNow = GetDouble(d, "serverNow", 0);
        if (srvNow > 0)
        {
            double locNow = (DateTime.UtcNow - new DateTime(1970, 1, 1, 0, 0, 0, DateTimeKind.Utc)).TotalMilliseconds;
            _serverOffsetMs = srvNow - locNow;
        }

        _isRunning = GetStr(d, "status", "idle") == "running";
        _waitingFirstStep = GetBool(d, "waitingFirstStep", false);
        _startedAtMs = GetDouble(d, "startedAt", 0);
        _shortModel = GetStr(d, "shortModel", "Gemini");
        _lastToolName = GetStr(d, "lastToolName", "");
        _latestTps = GetDouble(d, "latestTps", 0);
        _turnAvgTps = GetDouble(d, "turnAvgTps", 0);
        _prevTurnTps = GetDouble(d, "prevTurnTps", 0);
        _turnSteps = GetInt(d, "turnStepCount", 0);
        _displaySteps = GetInt(d, "displayStepCount", 0);
        _turnOutTokens = GetDouble(d, "turnOutputTokens", 0);
        _turnCachePct = GetInt(d, "turnCachePct", 0);
        _turnDurationMs = GetDouble(d, "turnDurationMs", 0);
        _contextTokens = GetDouble(d, "contextTokens", 0);
        _contextPct = GetInt(d, "contextPct", 0);
        _sessionAvgTps = GetDouble(d, "sessionAvgTps", 0);
        _sessionPeakTps = GetDouble(d, "sessionPeakTps", 0);
        _todayOutTokens = GetDouble(d, "todayOutputTokens", 0);
        _hasData = GetBool(d, "hasData", false);

        _recentTps.Clear();
        object arrObj;
        if (d.TryGetValue("recentTps", out arrObj) && arrObj is IEnumerable && !(arrObj is string))
        {
            foreach (object item in (IEnumerable)arrObj)
            {
                try { _recentTps.Add(Convert.ToDouble(item)); } catch { }
            }
        }

        RedrawLayered();
        RepositionAndOrder();
    }

    private static string GetStr(Dictionary<string, object> d, string k, string defVal)
    {
        object v; return (d.TryGetValue(k, out v) && v is string) ? (string)v : defVal;
    }
    private static bool GetBool(Dictionary<string, object> d, string k, bool defVal)
    {
        object v; if (!d.TryGetValue(k, out v) || v == null) return defVal;
        try { return Convert.ToBoolean(v); } catch { return defVal; }
    }
    private static int GetInt(Dictionary<string, object> d, string k, int defVal)
    {
        object v; if (!d.TryGetValue(k, out v) || v == null) return defVal;
        try { return Convert.ToInt32(v); } catch { return defVal; }
    }
    private static float GetFloat(Dictionary<string, object> d, string k, float defVal)
    {
        object v; if (!d.TryGetValue(k, out v) || v == null) return defVal;
        try { return Convert.ToSingle(v); } catch { return defVal; }
    }
    private static double GetDouble(Dictionary<string, object> d, string k, double defVal)
    {
        object v; if (!d.TryGetValue(k, out v) || v == null) return defVal;
        try { return Convert.ToDouble(v); } catch { return defVal; }
    }
}

internal static class Program
{
    [STAThread]
    private static void Main(string[] args)
    {
        Win32Native.EnableHighDpi();
        int port = 0;
        int ppid = 0;
        string cfg = "";

        for (int i = 0; i < args.Length; i++)
        {
            if (args[i] == "--port" && i + 1 < args.Length) int.TryParse(args[++i], out port);
            else if (args[i] == "--ppid" && i + 1 < args.Length) int.TryParse(args[++i], out ppid);
            else if (args[i] == "--config" && i + 1 < args.Length) cfg = args[++i];
        }

        Application.EnableVisualStyles();
        Application.SetCompatibleTextRenderingDefault(false);
        Application.Run(new HudOverlayForm(port, ppid, cfg));
    }
}
