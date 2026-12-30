using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Text;
using System.Threading;
using System.Windows;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Threading;
using System.Xml.Serialization;
using Microsoft.Win32;
using Forms = System.Windows.Forms;
using static DeskGlow.Native;

namespace DeskGlow
{
    static class Program
    {
        [STAThread]
        static void Main(string[] args)
        {
            using var one = new Mutex(true, "DeskGlow.SingleInstance", out bool first);
            if (!first) { MessageBox.Show("DeskGlow is already running. Look for its icon near the clock.", "DeskGlow"); return; }
            var app = new Application { ShutdownMode = ShutdownMode.OnExplicitShutdown };
            var model = new Model(args.Contains("--demo"));
            app.Startup += (_, _) => model.Start(args.Contains("--show") || args.Contains("--demo"));
            app.Exit += (_, _) => model.Stop();
            app.SessionEnding += (_, _) => model.Stop();
            app.Run();
        }
    }

    class Model
    {
        public Settings Settings = new Settings();
        public List<Screen> Screens = new List<Screen>();
        public readonly Dictionary<string, (string Name, DEVMODE Mode)> TurnedOff = new Dictionary<string, (string, DEVMODE)>();
        public bool Scanning = true;
        public string? Message;
        public event Action? Changed;

        readonly bool demo;
        readonly Dictionary<string, Window> shades = new Dictionary<string, Window>();
        readonly HashSet<string> colored = new HashSet<string>();
        readonly DispatcherTimer rescan = new DispatcherTimer { Interval = TimeSpan.FromSeconds(2) };
        readonly DispatcherTimer saver = new DispatcherTimer { Interval = TimeSpan.FromSeconds(1) };
        readonly DispatcherTimer clock = new DispatcherTimer { Interval = TimeSpan.FromSeconds(20) };
        Forms.NotifyIcon? tray;
        HwndSource? keys;
        Panel? panel;
        ScheduleItem? inForce;
        bool stopped;

        static string Folder => Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "DeskGlow");
        static string FilePath => Path.Combine(Folder, "settings.xml");

        public Model(bool demo) { this.demo = demo; }

        public void Start(bool show)
        {
            Load();
            Ui.LoadTheme();
            rescan.Tick += (_, _) => { rescan.Stop(); Scan(); };
            saver.Tick += (_, _) => { saver.Stop(); Save(); };
            clock.Tick += (_, _) => CheckSchedule();
            clock.Start();
            SystemEvents.DisplaySettingsChanged += (_, _) => ScanSoon();
            SystemEvents.PowerModeChanged += (_, e) => { if (e.Mode == PowerModes.Resume) ScanSoon(); };

            tray = new Forms.NotifyIcon { Text = "DeskGlow", Icon = MakeIcon(), Visible = true, ContextMenuStrip = new Forms.ContextMenuStrip() };
            tray.ContextMenuStrip.Items.Add("Open", null, (_, _) => ShowPanel());
            tray.ContextMenuStrip.Items.Add("Settings", null, (_, _) => ShowSettings());
            tray.ContextMenuStrip.Items.Add("Quit", null, (_, _) => Application.Current.Shutdown());
            tray.MouseClick += (_, e) => { if (e.Button == Forms.MouseButtons.Left) ShowPanel(); };

            InstallKeys();
            Scan();
            if (show) ShowPanel();
        }

        public void Stop()
        {
            if (stopped) return;
            stopped = true;
            Save();
            foreach (var s in Screens.Where(s => colored.Contains(s.Device))) DeskGlow.Screens.ApplyColor(s, new Look());
            foreach (var o in TurnedOff.ToList()) DeskGlow.Screens.TurnOn(o.Key, o.Value.Mode);
            if (tray != null) { tray.Visible = false; tray.Dispose(); }
        }

        static System.Drawing.Icon MakeIcon()
        {
            using var b = new System.Drawing.Bitmap(32, 32);
            using (var g = System.Drawing.Graphics.FromImage(b))
            {
                g.SmoothingMode = System.Drawing.Drawing2D.SmoothingMode.AntiAlias;
                using var pen = new System.Drawing.Pen(System.Drawing.Color.FromArgb(255, 176, 32), 3);
                g.FillEllipse(pen.Brush, 9, 9, 14, 14);
                for (int i = 0; i < 8; i++) { double a = i * Math.PI / 4; g.DrawLine(pen, 16 + (float)Math.Cos(a) * 11, 16 + (float)Math.Sin(a) * 11, 16 + (float)Math.Cos(a) * 15, 16 + (float)Math.Sin(a) * 15); }
            }
            return System.Drawing.Icon.FromHandle(b.GetHicon());
        }

        // Settings file

        void Load()
        {
            try
            {
                if (File.Exists(FilePath)) using (var f = File.OpenRead(FilePath)) Settings = (Settings)new XmlSerializer(typeof(Settings)).Deserialize(f)!;
            }
            catch (Exception)
            {
                try { File.Copy(FilePath, Path.Combine(Folder, "settings-unreadable.xml"), true); } catch (Exception) { }
                Message = "Saved settings could not be read, so DeskGlow started fresh. The old file was kept.";
            }
            if (Settings.Presets.Count == 0) Settings.Presets = Preset.Defaults();
        }

        void Save()
        {
            if (demo) return;
            try
            {
                Directory.CreateDirectory(Folder);
                string temp = FilePath + ".new";
                using (var f = File.Create(temp)) new XmlSerializer(typeof(Settings)).Serialize(f, Settings);
                if (File.Exists(FilePath)) File.Replace(temp, FilePath, null); else File.Move(temp, FilePath);
            }
            catch (Exception e) when (e is IOException || e is UnauthorizedAccessException) { }
        }

        public void SaveSoon() { saver.Stop(); saver.Start(); }
        public void Say(string? text) { Message = text; Changed?.Invoke(); }

        // Finding screens

        void ScanSoon() { rescan.Stop(); rescan.Start(); }

        public void Scan(bool restore = true)
        {
            Scanning = true; Changed?.Invoke();
            var old = Screens;
            DeskGlow.Screens.Run(() =>
            {
                List<Screen> found;
                try { found = demo ? Demo() : DeskGlow.Screens.Scan(old); } catch (Exception) { found = new List<Screen>(); }
                Application.Current?.Dispatcher.BeginInvoke(new Action(() => Found(found, restore)));
            });
        }

        static List<Screen> Demo() => new List<Screen>
        {
            new Screen { Key = "demo1", Device = "demo1", Name = "HDMI monitor (demo)", Connection = "HDMI", Primary = true, Brightness = new Control { Current = 60, Max = 100 }, Contrast = new Control { Current = 70, Max = 100 }, Volume = new Control { Current = 30, Max = 100 }, Input = new Control { Current = 0x11, Max = 18 }, Inputs = new List<int> { 1, 0x11, 0x12 }, Bounds = new RECT { Right = 800, Bottom = 600 } },
            new Screen { Key = "demo2", Device = "demo2", Name = "Older VGA monitor (demo)", Connection = "VGA" },
        };

        void Found(List<Screen> found, bool restore)
        {
            Screens = found; Scanning = false;
            foreach (var s in Screens)
            {
                var saved = Settings.For(s.Key);
                if (restore && Settings.Restore)
                {
                    if (s.Brightness != null && saved.Brightness is double b) DeskGlow.Screens.Set(s, 0x10, s.Brightness, b);
                    if (s.Contrast != null && saved.Contrast is double c) DeskGlow.Screens.Set(s, 0x12, s.Contrast, c);
                    if (s.Volume != null && saved.Volume is double v) DeskGlow.Screens.Set(s, 0x62, s.Volume, v);
                }
                ApplyLook(s);
            }
            foreach (var gone in shades.Keys.Where(k => Screens.All(s => s.Device != k)).ToList()) { shades[gone].Close(); shades.Remove(gone); }
            Changed?.Invoke();
        }

        // Changing things

        IEnumerable<Screen> Targets(Screen s) => Settings.Together ? Screens : new List<Screen> { s };

        public void SetBrightness(Screen s, double v) { foreach (var t in Targets(s)) if (t.Brightness != null) { DeskGlow.Screens.Set(t, 0x10, t.Brightness, v); Settings.For(t.Key).Brightness = v; } SaveSoon(); }
        public void SetContrast(Screen s, double v) { foreach (var t in Targets(s)) if (t.Contrast != null) { DeskGlow.Screens.Set(t, 0x12, t.Contrast, v); Settings.For(t.Key).Contrast = v; } SaveSoon(); }
        public void SetVolume(Screen s, double v) { foreach (var t in Targets(s)) if (t.Volume != null) { DeskGlow.Screens.Set(t, 0x62, t.Volume, v); Settings.For(t.Key).Volume = v; } SaveSoon(); }
        public Look LookOf(Screen s) => Settings.For(s.Key).Look;
        public void SetLook(Screen s, Action<Look> change) { foreach (var t in Targets(s)) { change(LookOf(t)); ApplyLook(t); } SaveSoon(); }

        void ApplyLook(Screen s)
        {
            var l = LookOf(s);
            if (demo) return;
            if (!l.IsNeutralColor || colored.Contains(s.Device))
            {
                colored.Add(s.Device);
                if (!DeskGlow.Screens.ApplyColor(s, l) && !l.IsNeutralColor) Message = "Windows refused that color change. Try a milder warmth or gamma.";
            }
            Shade(s, l.Dimming);
        }

        /// Dims with a dark see-through layer. This works on every screen, whatever the cable or monitor.
        void Shade(Screen s, double amount)
        {
            shades.TryGetValue(s.Device, out var w);
            if (amount <= 0) { w?.Hide(); return; }
            if (w == null)
            {
                w = new Window { WindowStyle = WindowStyle.None, AllowsTransparency = true, Background = Brushes.Black, ShowInTaskbar = false, ShowActivated = false, Topmost = true, IsHitTestVisible = false, ResizeMode = ResizeMode.NoResize, Title = "DeskGlow dimming" };
                shades[s.Device] = w;
                var h = new WindowInteropHelper(w).EnsureHandle();
                SetWindowLong(h, -20, GetWindowLong(h, -20) | 0x20 | 0x80 | 0x08000000); // click-through, no Alt-Tab entry, never focused
            }
            w.Opacity = Math.Min(0.85, amount * 0.85); // never fully black
            w.Show();
            SetWindowPos(new WindowInteropHelper(w).Handle, new IntPtr(-1), s.Bounds.Left, s.Bounds.Top, s.Bounds.Right - s.Bounds.Left, s.Bounds.Bottom - s.Bounds.Top, 0x10);
        }

        public void ResetLook()
        {
            foreach (var s in Screens) { Settings.For(s.Key).Look = new Look(); ApplyLook(s); }
            SaveSoon(); Changed?.Invoke();
        }

        public void Apply(Preset p, Screen? only = null)
        {
            foreach (var s in only != null ? new List<Screen> { only } : Screens)
            {
                var saved = Settings.For(s.Key);
                if (s.Brightness != null) { DeskGlow.Screens.Set(s, 0x10, s.Brightness, p.Brightness); saved.Brightness = p.Brightness; }
                if (s.Contrast != null) { DeskGlow.Screens.Set(s, 0x12, s.Contrast, p.Contrast); saved.Contrast = p.Contrast; }
                saved.Look = p.Look.Copy();
                // A screen without its own brightness control still gets darker or lighter.
                if (s.Brightness == null) saved.Look.Dimming = Math.Max(p.Look.Dimming, Math.Max(0, (60 - p.Brightness) / 100));
                ApplyLook(s);
            }
            SaveSoon(); Changed?.Invoke();
        }

        public void CheckSchedule()
        {
            if (!Settings.ScheduleOn) { inForce = null; return; }
            if (Screens.Count == 0) return;
            var now = ScheduleItem.Active(Settings.Schedule, (int)DateTime.Now.TimeOfDay.TotalMinutes);
            if (now == inForce) return;
            inForce = now;
            var p = now == null ? null : Settings.Presets.FirstOrDefault(x => x.Name == now.Preset);
            if (p != null) Apply(p);
        }

        public void SwitchInput(Screen s, int code)
        {
            if (MessageBox.Show($"Switch {s.Name} to {Inputs.Name(code)}?\n\nThis PC's picture will leave that screen. Use the monitor's own buttons to come back.", "DeskGlow", MessageBoxButton.OKCancel) == MessageBoxResult.OK)
                DeskGlow.Screens.Send(s, 0x60, (uint)code);
        }

        public void SetMode(Screen s, DEVMODE m)
        {
            if (!(DeskGlow.Screens.Current(s.Device) is DEVMODE old)) return;
            if (!DeskGlow.Screens.SetMode(s.Device, m, false)) { Say("Windows refused that resolution."); return; }
            if (Keep.Ask("Keep " + DeskGlow.Screens.Title(m) + "?")) DeskGlow.Screens.SetMode(s.Device, m, true);
            else DeskGlow.Screens.SetMode(s.Device, old, false);
        }

        public void SetHdr(Screen s, bool on)
        {
            if (!DeskGlow.Screens.SetHdr(s, on)) { Say("Windows did not change HDR."); return; }
            if (!Keep.Ask(on ? "Keep HDR on?" : "Keep HDR off?")) DeskGlow.Screens.SetHdr(s, !on);
            ScanSoon();
        }

        public bool CanTurnOff(Screen s) => !s.Primary && Screens.Count > 1;

        public void TurnOff(Screen s)
        {
            if (!CanTurnOff(s) || !(DeskGlow.Screens.Current(s.Device) is DEVMODE m)) return;
            if (DeskGlow.Screens.TurnOff(s.Device)) { TurnedOff[s.Device] = (s.Name, m); ScanSoon(); } else Say("Windows did not turn that screen off.");
        }

        public void TurnOn(string device)
        {
            if (DeskGlow.Screens.TurnOn(device, TurnedOff[device].Mode)) { TurnedOff.Remove(device); ScanSoon(); } else Say("Windows did not turn it back on. Press Windows+P and choose Extend.");
        }

        // Shortcuts

        void InstallKeys()
        {
            keys = new HwndSource(new HwndSourceParameters("DeskGlow keys") { Width = 0, Height = 0, WindowStyle = 0 });
            keys.AddHook((IntPtr h, int msg, IntPtr w, IntPtr l, ref bool handled) => { if (msg == 0x312) { handled = true; Key(w.ToInt32()); } return IntPtr.Zero; });
            uint[] codes = { 0x21, 0x22, 0x24, 0x23, 0x30, 0x31, 0x32, 0x33, 0x34 }; // PgUp PgDn Home End 0 1 2 3 4
            for (int i = 0; i < codes.Length; i++) RegisterHotKey(keys.Handle, i, 0x1 | 0x2, codes[i]);
        }

        void Key(int id)
        {
            if (id <= 1)
                foreach (var s in Screens)
                {
                    double by = id == 0 ? 5 : -5;
                    var look = LookOf(s);
                    // The monitor's own brightness first, then dimming once that reaches zero.
                    if (s.Brightness != null && (by > 0 ? look.Dimming <= 0 : s.Brightness.Percent > 0))
                    { double v = Math.Max(0, Math.Min(100, s.Brightness.Percent + by)); DeskGlow.Screens.Set(s, 0x10, s.Brightness, v); Settings.For(s.Key).Brightness = v; }
                    else { look.Dimming = Math.Max(0, Math.Min(1, look.Dimming - by / 100)); ApplyLook(s); }
                }
            else if (id <= 3)
                foreach (var s in Screens.Where(s => s.Volume != null))
                { double v = Math.Max(0, Math.Min(100, s.Volume!.Percent + (id == 2 ? 5 : -5))); DeskGlow.Screens.Set(s, 0x62, s.Volume, v); Settings.For(s.Key).Volume = v; }
            else if (id == 4) ResetLook();
            else if (id - 5 < Settings.Presets.Count) Apply(Settings.Presets[id - 5]);
            SaveSoon(); Changed?.Invoke();
        }

        // Start with Windows

        const string RunKey = @"Software\Microsoft\Windows\CurrentVersion\Run";
        static string Exe => System.Diagnostics.Process.GetCurrentProcess().MainModule!.FileName!;
        public bool StartsWithWindows { get { using var k = Registry.CurrentUser.OpenSubKey(RunKey); return k?.GetValue("DeskGlow") as string == "\"" + Exe + "\""; } }
        public void SetStartsWithWindows(bool on)
        {
            using var k = Registry.CurrentUser.CreateSubKey(RunKey);
            if (on) k!.SetValue("DeskGlow", "\"" + Exe + "\""); else k!.DeleteValue("DeskGlow", false);
        }

        // Windows

        void ShowPanel() { panel ??= new Panel(this); panel.Open(); }
        SettingsWindow? settingsWindow;
        public void ShowSettings()
        {
            if (settingsWindow == null) { settingsWindow = new SettingsWindow(this); settingsWindow.Closed += (_, _) => settingsWindow = null; }
            settingsWindow.Show(); settingsWindow.Activate();
        }

        public string Report()
        {
            var t = new StringBuilder("DeskGlow monitor check\r\n" + Environment.OSVersion.VersionString + "\r\n");
            foreach (var s in Screens)
            {
                string mode = DeskGlow.Screens.Current(s.Device) is DEVMODE m ? DeskGlow.Screens.Title(m) : "";
                t.Append($"\r\n{s.Name} ({(s.Connection == "" ? "connection unknown" : s.Connection)}) {mode}\r\n");
                foreach (var (n, c) in new[] { ("Brightness", s.Brightness), ("Contrast", s.Contrast), ("Volume", s.Volume) }) t.Append($"  {n}: {(c == null ? "no answer" : c.Current + " of " + c.Max)}\r\n");
                t.Append($"  Input: {(s.Input == null ? "no answer" : Inputs.Name(s.Input.Current & 0xFF))}; listed: {(s.Inputs.Count == 0 ? "none" : string.Join(", ", s.Inputs.Select(Inputs.Name)))}\r\n");
                t.Append($"  HDR: {(s.HdrSupported ? "available" : "not available")}\r\n");
            }
            return t.ToString();
        }
    }
}
