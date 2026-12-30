using System;
using System.Collections.Generic;
using System.Linq;
using System.Text;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Interop;
using System.Windows.Threading;
using static DeskGlow.Native;

namespace DeskGlow
{
    /// The panel that opens from the icon near the clock.
    class Panel : Window
    {
        readonly Model model;
        readonly StackPanel body = new StackPanel { Margin = new Thickness(14) };
        readonly HashSet<string> open = new HashSet<string>();

        public Panel(Model m)
        {
            model = m;
            Title = "DeskGlow"; Width = 400; SizeToContent = SizeToContent.Height; WindowStyle = WindowStyle.None; ResizeMode = ResizeMode.NoResize;
            ShowInTaskbar = false; Topmost = true; Background = Ui.Back; BorderBrush = Ui.Line; BorderThickness = new Thickness(1);
            FontFamily = new System.Windows.Media.FontFamily("Segoe UI");
            Content = new ScrollViewer { Content = body, VerticalScrollBarVisibility = ScrollBarVisibility.Auto };
            Deactivated += (_, _) => { if (!OwnedMenuOpen) Hide(); };
            KeyDown += (_, e) => { if (e.Key == Key.Escape) Hide(); };
            SizeChanged += (_, _) => Place();
            model.Changed += () => { if (IsVisible) Fill(); };
        }

        bool OwnedMenuOpen;

        public void Open() { Fill(); Show(); Place(); Activate(); }

        void Place()
        {
            var a = SystemParameters.WorkArea;
            MaxHeight = a.Height - 24;
            Left = a.Right - ActualWidth - 12; Top = a.Bottom - ActualHeight - 12;
        }

        Button Menu(string text, Func<ContextMenu> make) => Ui.Menu(text, () => { var m = make(); OwnedMenuOpen = true; m.Closed += (_, _) => { OwnedMenuOpen = false; if (IsVisible) Activate(); }; return m; });

        void Fill()
        {
            body.Children.Clear();
            if (model.Message != null) body.Children.Add(Ui.Box(new StackPanel { Children = { Ui.Label(model.Message), Ui.Button("Dismiss", () => model.Say(null)) } }));
            if (model.Screens.Count == 0) body.Children.Add(Ui.Label(model.Scanning ? "Looking for screens…" : "No screens found.", soft: true));
            foreach (var s in model.Screens) body.Children.Add(Ui.Box(Card(s)));
            foreach (var o in model.TurnedOff.ToList()) body.Children.Add(Ui.Box(Ui.Row(Ui.Button("Turn on " + o.Value.Name, () => model.TurnOn(o.Key)))));
            if (model.Screens.Count > 0) body.Children.Add(Ui.Row(model.Settings.Presets.Take(4).Select(p => (UIElement)Ui.Button(p.Name, () => model.Apply(p))).ToArray()));
            body.Children.Add(Ui.Row(Ui.Button("Settings", () => { Hide(); model.ShowSettings(); }), Menu("Picture in picture", Pip.Choose), Ui.Button("Quit", () => Application.Current.Shutdown())));
        }

        UIElement Card(Screen s)
        {
            var p = new StackPanel();
            p.Children.Add(Ui.Label(s.Name, 15, bold: true));
            string mode = Screens.Current(s.Device) is DEVMODE now ? Screens.Title(now) : "";
            p.Children.Add(Ui.Label(string.Join(" · ", new[] { s.Connection, mode }.Where(x => x != "")), 12, soft: true));
            Func<double, string> whole = v => Math.Round(v).ToString(), pct = v => Math.Round(v * 100) + "%";
            if (s.Brightness != null) p.Children.Add(Ui.SliderRow("Brightness", s.Brightness.Percent, 0, 100, whole, v => model.SetBrightness(s, v)));
            if (s.Contrast != null) p.Children.Add(Ui.SliderRow("Contrast", s.Contrast.Percent, 0, 100, whole, v => model.SetContrast(s, v)));
            if (s.Volume != null) p.Children.Add(Ui.SliderRow("Volume", s.Volume.Percent, 0, 100, whole, v => model.SetVolume(s, v)));
            var l = model.LookOf(s);
            p.Children.Add(Ui.SliderRow(s.Brightness == null ? "Dimming" : "Extra dimming", l.Dimming, 0, 1, pct, v => model.SetLook(s, x => x.Dimming = v)));
            p.Children.Add(Ui.SliderRow("Warmth", l.Kelvin, 3500, 9000, v => Math.Round(v) + "K", v => model.SetLook(s, x => x.Kelvin = v)));
            if (!s.Answers && !s.BuiltIn)
                p.Children.Add(Ui.Label("This monitor doesn't answer commands from the PC. If its menu has a DDC/CI option, turn it on and check again in Settings.", 12, soft: true));

            var color = new StackPanel { Visibility = open.Contains(s.Key) ? Visibility.Visible : Visibility.Collapsed };
            color.Children.Add(Ui.SliderRow("Gamma", l.Gamma, 0.7, 1.4, v => v.ToString("0.00"), v => model.SetLook(s, x => x.Gamma = v)));
            color.Children.Add(Ui.SliderRow("Red", l.Red, 0.6, 1, pct, v => model.SetLook(s, x => x.Red = v)));
            color.Children.Add(Ui.SliderRow("Green", l.Green, 0.6, 1, pct, v => model.SetLook(s, x => x.Green = v)));
            color.Children.Add(Ui.SliderRow("Blue", l.Blue, 0.6, 1, pct, v => model.SetLook(s, x => x.Blue = v)));
            color.Children.Add(Ui.Row(Ui.Button("Reset color and dimming", model.ResetLook)));
            p.Children.Add(color);

            var row = Ui.Row(
                Ui.Button("Color", () => { if (!open.Remove(s.Key)) open.Add(s.Key); color.Visibility = open.Contains(s.Key) ? Visibility.Visible : Visibility.Collapsed; }),
                Menu("Resolution", () =>
                {
                    var m = new ContextMenu();
                    foreach (var x in Screens.Modes(s.Device)) m.Item(Screens.Title(x), () => model.SetMode(s, x), Screens.Title(x) == mode);
                    if (m.Items.Count == 0) m.Item("None available", () => { });
                    return m;
                }));
            row.Margin = new Thickness(0, 8, 0, 0);
            if (s.Input != null)
                row.Children.Add(Menu("Input", () =>
                {
                    var m = new ContextMenu();
                    var list = s.Inputs.Count > 0 ? s.Inputs : new List<int> { 0x01, 0x03, 0x11, 0x12, 0x0F };
                    foreach (int c in list) m.Item(Inputs.Name(c), () => model.SwitchInput(s, c), c == (s.Input.Current & 0xFF));
                    return m;
                }));
            if (s.AutoAdjust) row.Children.Add(Ui.Button("Auto-adjust picture", () => Screens.Send(s, 0x1E, 1)));
            if (s.HdrSupported) row.Children.Add(Ui.Button(s.HdrOn ? "Turn HDR off" : "Turn HDR on", () => model.SetHdr(s, !s.HdrOn)));
            if (model.CanTurnOff(s)) row.Children.Add(Ui.Button("Turn off screen", () => model.TurnOff(s)));
            p.Children.Add(row);
            return p;
        }
    }

    /// Asks whether to keep a change. Undoes it after 15 seconds, so a blank screen always comes back.
    static class Keep
    {
        public static bool Ask(string title)
        {
            int left = 15; bool keep = false;
            var text = Ui.Label("");
            var w = new Window { Title = "DeskGlow", Width = 360, SizeToContent = SizeToContent.Height, ResizeMode = ResizeMode.NoResize, WindowStartupLocation = WindowStartupLocation.CenterScreen, Topmost = true, Background = Ui.Back };
            void Show() => text.Text = $"Undoes itself in {left} seconds.";
            Show();
            var row = Ui.Row(Ui.Button("Undo", () => w.Close()), Ui.Button("Keep", () => { keep = true; w.Close(); }));
            row.Margin = new Thickness(0, 12, 0, 0);
            w.Content = new StackPanel { Margin = new Thickness(18), Children = { Ui.Label(title, 16, bold: true), text, row } };
            var t = new DispatcherTimer { Interval = TimeSpan.FromSeconds(1) };
            t.Tick += (_, _) => { if (--left <= 0) w.Close(); else Show(); };
            t.Start(); w.ShowDialog(); t.Stop();
            return keep;
        }
    }

    /// A small always-on-top live copy of another window.
    class Pip : Window
    {
        readonly IntPtr source; IntPtr thumb;

        public static ContextMenu Choose()
        {
            var m = new ContextMenu();
            uint me = (uint)System.Diagnostics.Process.GetCurrentProcess().Id;
            EnumWindows((h, _) =>
            {
                if (!IsWindowVisible(h)) return true;
                GetWindowThreadProcessId(h, out uint pid);
                DwmGetWindowAttribute(h, 14, out int cloaked, 4); // hidden store apps
                var t = new StringBuilder(200); GetWindowText(h, t, 200);
                string title = t.ToString();
                if (pid != me && cloaked == 0 && title != "" && title != "Program Manager") m.Item(title.Length > 60 ? title.Substring(0, 60) + "…" : title, () => new Pip(h, title).Show());
                return true;
            }, IntPtr.Zero);
            if (m.Items.Count == 0) m.Item("No windows are open", () => { });
            return m;
        }

        Pip(IntPtr h, string title)
        {
            source = h; Title = title; Width = 480; Height = 300; Topmost = true; Background = System.Windows.Media.Brushes.Black; WindowStyle = WindowStyle.ToolWindow;
            SourceInitialized += (_, _) =>
            {
                if (DwmRegisterThumbnail(new WindowInteropHelper(this).Handle, source, out thumb) != 0) Content = new TextBlock { Text = "This window can't be shown.", Foreground = System.Windows.Media.Brushes.White, Margin = new Thickness(16) };
            };
            ContentRendered += (_, _) => Fit(); SizeChanged += (_, _) => Fit();
            Closed += (_, _) => { if (thumb != IntPtr.Zero) DwmUnregisterThumbnail(thumb); };
        }

        void Fit()
        {
            if (thumb == IntPtr.Zero || PresentationSource.FromVisual(this)?.CompositionTarget is not { } target) return;
            if (DwmQueryThumbnailSourceSize(thumb, out var s) != 0 || s.W == 0 || s.H == 0) return;
            var root = (FrameworkElement)System.Windows.Media.VisualTreeHelper.GetChild(this, 0);
            double w = root.ActualWidth * target.TransformToDevice.M11, h = root.ActualHeight * target.TransformToDevice.M22, k = Math.Min(w / s.W, h / s.H);
            int x = (int)((w - s.W * k) / 2), y = (int)((h - s.H * k) / 2);
            var p = new THUMB { Flags = 1 | 4 | 8, Opacity = 255, Visible = 1, Dest = new RECT { Left = x, Top = y, Right = x + (int)(s.W * k), Bottom = y + (int)(s.H * k) } };
            DwmUpdateThumbnailProperties(thumb, ref p);
        }
    }

    class SettingsWindow : Window
    {
        readonly Model model;
        readonly StackPanel body = new StackPanel { Margin = new Thickness(18) };

        public SettingsWindow(Model m)
        {
            model = m;
            Title = "DeskGlow Settings"; Width = 560; Height = 680; Background = Ui.Back; WindowStartupLocation = WindowStartupLocation.CenterScreen;
            FontFamily = new System.Windows.Media.FontFamily("Segoe UI");
            Content = new ScrollViewer { Content = body, VerticalScrollBarVisibility = ScrollBarVisibility.Auto };
            model.Changed += Fill; Closed += (_, _) => model.Changed -= Fill;
            Fill();
        }

        void Section(string title, params UIElement[] items)
        {
            var p = new StackPanel(); var h = Ui.Label(title, 15, bold: true); h.Margin = new Thickness(0, 0, 0, 6); p.Children.Add(h);
            foreach (var i in items) p.Children.Add(i);
            body.Children.Add(Ui.Box(p));
        }

        void Fill()
        {
            var s = model.Settings;
            body.Children.Clear();
            Section("General",
                Ui.Check("Start with Windows", model.StartsWithWindows, model.SetStartsWithWindows),
                Ui.Check("Restore monitor settings at start and after sleep", s.Restore, v => { s.Restore = v; model.SaveSoon(); }),
                Ui.Check("Move all screens together", s.Together, v => { s.Together = v; model.SaveSoon(); }));

            var presets = s.Presets.Select(p =>
            {
                var name = new TextBox { Text = p.Name, Width = 130, Margin = new Thickness(0, 0, 6, 6) };
                System.Windows.Automation.AutomationProperties.SetName(name, "Preset name");
                name.LostFocus += (_, _) =>
                {
                    string n = name.Text.Trim();
                    if (n == p.Name) return;
                    if (n == "" || s.Presets.Any(x => x != p && x.Name == n)) { name.Text = p.Name; return; }
                    foreach (var i in s.Schedule.Where(i => i.Preset == p.Name)) i.Preset = n;
                    p.Name = n; model.SaveSoon();
                };
                return (UIElement)Ui.Row(name, Ui.Button("Apply", () => model.Apply(p)), Ui.Button("Save current look", () => SaveInto(p)),
                    Ui.Button("Delete", () => { s.Presets.Remove(p); s.Schedule.RemoveAll(i => i.Preset == p.Name); Done(); }));
            }).ToList();
            presets.Add(Ui.Row(Ui.Button("Add preset", () => { int n = 1; while (s.Presets.Any(x => x.Name == "Preset " + n)) n++; var p = new Preset { Name = "Preset " + n }; s.Presets.Add(p); SaveInto(p); })));
            Section("Presets", presets.ToArray());

            var times = new List<UIElement> { Ui.Check("Change presets by time", s.ScheduleOn, v => { s.ScheduleOn = v; model.SaveSoon(); model.CheckSchedule(); }) };
            foreach (var i in s.Schedule.OrderBy(x => x.Minute).ToList())
            {
                var time = new TextBox { Text = $"{i.Minute / 60:00}:{i.Minute % 60:00}", Width = 70, Margin = new Thickness(0, 0, 6, 6) };
                System.Windows.Automation.AutomationProperties.SetName(time, "Time, 24-hour");
                time.LostFocus += (_, _) =>
                {
                    if (TimeSpan.TryParseExact(time.Text.Trim(), new[] { @"h\:mm", @"hh\:mm" }, null, out var t)) { i.Minute = (int)t.TotalMinutes; model.SaveSoon(); }
                    time.Text = $"{i.Minute / 60:00}:{i.Minute % 60:00}";
                };
                times.Add(Ui.Row(time, Ui.Menu(i.Preset, () => { var m = new ContextMenu(); foreach (var p in s.Presets) m.Item(p.Name, () => { i.Preset = p.Name; Done(); }, p.Name == i.Preset); return m; }),
                    Ui.Button("Delete", () => { s.Schedule.Remove(i); Done(); })));
            }
            if (s.Presets.Count > 0) times.Add(Ui.Row(Ui.Button("Add time", () => { s.Schedule.Add(new ScheduleItem { Minute = 1200, Preset = s.Presets[Math.Min(1, s.Presets.Count - 1)].Name }); Done(); })));
            Section("Schedule", times.ToArray());

            Section("Shortcuts (Ctrl+Alt plus)", Ui.Label("Page Up, Page Down: brightness\nHome, End: monitor volume\n1 to 4: presets\n0: reset color and dimming, if a screen gets too dark"));

            var report = new TextBox { Text = model.Scanning ? "Checking…" : model.Report(), IsReadOnly = true, TextWrapping = TextWrapping.Wrap, FontFamily = new System.Windows.Media.FontFamily("Consolas"), Margin = new Thickness(0, 0, 0, 8) };
            Section("Monitor check", report, Ui.Row(Ui.Button("Check again", () => model.Scan(false)), Ui.Button("Copy", () => { try { Clipboard.SetText(model.Report()); } catch (System.Runtime.InteropServices.ExternalException) { } })));
        }

        void Done() { model.SaveSoon(); Dispatcher.BeginInvoke(new Action(Fill)); }

        void SaveInto(Preset p)
        {
            var s = model.Screens.FirstOrDefault(x => x.Primary) ?? model.Screens.FirstOrDefault();
            if (s != null)
            {
                if (s.Brightness != null) p.Brightness = s.Brightness.Percent;
                if (s.Contrast != null) p.Contrast = s.Contrast.Percent;
                p.Look = model.LookOf(s).Copy();
            }
            Done();
        }
    }
}
