using System;
using System.Collections.Concurrent;
using System.Collections.Generic;
using System.Linq;
using System.Management;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;
using static DeskGlow.Native;

namespace DeskGlow
{
    public class Control { public int Current, Max; public double Percent => Max > 0 ? Math.Min(100, 100.0 * Current / Max) : 0; }

    /// One screen, with only the controls it answered to.
    public class Screen
    {
        public string Key = "", Device = "", Name = "", Connection = "";
        internal IntPtr Handle;
        internal RECT Bounds;
        internal LUID Adapter; internal uint TargetId;
        public bool Primary, BuiltIn, HdrSupported, HdrOn;
        public Control? Brightness, Contrast, Volume, Input;
        public bool AutoAdjust;
        public List<int> Inputs = new List<int>();
        internal PHYSICAL_MONITOR[] Physical = new PHYSICAL_MONITOR[0];
        public bool Answers => Brightness != null || Contrast != null || Volume != null || Input != null;
    }

    static class Screens
    {
        // Monitor traffic is slow, so it all runs on one background thread. Only the newest value per control is sent.
        static readonly BlockingCollection<Action> Work = new BlockingCollection<Action>();
        static readonly ConcurrentDictionary<string, uint> Pending = new ConcurrentDictionary<string, uint>();

        static Screens()
        {
            new Thread(() => { foreach (var a in Work.GetConsumingEnumerable()) try { a(); } catch (Exception) { } }) { IsBackground = true }.Start();
        }

        public static void Run(Action a) => Work.Add(a);

        /// Finds screens and what each supports. Runs on the monitor thread; can take a few seconds.
        public static List<Screen> Scan(List<Screen> old)
        {
            foreach (var p in old.SelectMany(s => s.Physical)) DestroyPhysicalMonitor(p.Handle);
            var list = new List<Screen>();
            EnumDisplayMonitors(IntPtr.Zero, IntPtr.Zero, (m, dc, r, d) =>
            {
                var info = new MONITORINFOEX { Size = Marshal.SizeOf(typeof(MONITORINFOEX)) };
                if (GetMonitorInfo(m, ref info))
                    list.Add(new Screen { Handle = m, Device = info.Device, Key = info.Device, Name = "Display " + (list.Count + 1), Bounds = info.Monitor, Primary = (info.Flags & 1) != 0 });
                return true;
            }, IntPtr.Zero);
            try { AddNames(list); } catch (Exception) { } // names are a nicety
            foreach (var s in list) Probe(s);
            return list;
        }

        static void AddNames(List<Screen> list)
        {
            if (GetDisplayConfigBufferSizes(2, out uint np, out uint nm) != 0) return;
            var paths = new PATH[np]; var modes = new MODE[nm];
            if (QueryDisplayConfig(2, ref np, paths, ref nm, modes, IntPtr.Zero) != 0) return;
            foreach (var p in paths.Take((int)np))
            {
                var src = new SOURCENAME { H = Header(1, typeof(SOURCENAME), p.SourceAdapter, p.SourceId) };
                var dst = new TARGETNAME { H = Header(2, typeof(TARGETNAME), p.TargetAdapter, p.TargetId) };
                if (DisplayConfigGetDeviceInfo(ref src) != 0 || DisplayConfigGetDeviceInfo(ref dst) != 0) continue;
                var s = list.FirstOrDefault(x => x.Device == src.Device);
                if (s == null) continue;
                if (!string.IsNullOrWhiteSpace(dst.Name)) s.Name = dst.Name;
                if (!string.IsNullOrEmpty(dst.Path)) s.Key = dst.Path;
                s.Adapter = p.TargetAdapter; s.TargetId = p.TargetId;
                s.BuiltIn = dst.Technology == 0x80000000 || dst.Technology == 6 || dst.Technology == 11;
                s.Connection = s.BuiltIn ? "Built-in" : dst.Technology switch { 0 => "VGA", 4 => "DVI", 5 => "HDMI", 10 => "DisplayPort", _ => "" };
                if (s.BuiltIn && string.IsNullOrWhiteSpace(dst.Name)) s.Name = "Built-in screen";
                var hdr = new COLORINFO { H = Header(9, typeof(COLORINFO), p.TargetAdapter, p.TargetId) };
                if (DisplayConfigGetDeviceInfo(ref hdr) == 0) { s.HdrSupported = (hdr.Value & 1) != 0; s.HdrOn = (hdr.Value & 2) != 0; }
            }
        }

        static void Probe(Screen s)
        {
            if (s.BuiltIn) { s.Brightness = PanelRead(); if (s.Brightness != null) return; }
            if (!GetNumberOfPhysicalMonitorsFromHMONITOR(s.Handle, out uint n) || n == 0) return;
            var phys = new PHYSICAL_MONITOR[n];
            if (!GetPhysicalMonitorsFromHMONITOR(s.Handle, n, phys)) return;
            s.Physical = phys;
            s.Brightness = Read(s, 0x10);
            s.Contrast = Read(s, 0x12);
            s.Volume = Read(s, 0x62);
            s.Input = Read(s, 0x60);
            if (!s.Answers) return;
            string caps = Capabilities(s);
            s.Inputs = DeskGlow.Inputs.Parse(caps);
            s.AutoAdjust = s.Connection == "VGA" && Read(s, 0x1E) != null;
        }

        static Control? Read(Screen s, byte code)
        {
            foreach (var p in s.Physical)
                for (int attempt = 0; attempt < 3; attempt++)
                {
                    if (GetVCPFeatureAndVCPFeatureReply(p.Handle, code, IntPtr.Zero, out uint now, out uint max))
                        return max > 0 || code == 0x60 || code == 0x1E ? new Control { Current = (int)(now & 0xFFFF), Max = (int)(max & 0xFFFF) } : null;
                    Thread.Sleep(60);
                }
            return null;
        }

        static string Capabilities(Screen s)
        {
            foreach (var p in s.Physical)
                if (GetCapabilitiesStringLength(p.Handle, out uint len) && len > 0 && len < 65536)
                {
                    var text = new StringBuilder((int)len + 1);
                    if (CapabilitiesRequestAndCapabilitiesReply(p.Handle, text, len)) return text.ToString();
                }
            return "";
        }

        public static void Set(Screen s, byte code, Control c, double percent)
        {
            c.Current = (int)Math.Round(Math.Max(0, Math.Min(100, percent)) / 100 * c.Max);
            Send(s, code, (uint)c.Current);
        }

        public static void Send(Screen s, byte code, uint value)
        {
            string key = s.Device + code;
            Pending[key] = value;
            Run(() =>
            {
                if (!Pending.TryRemove(key, out uint newest)) return; // a newer value already went
                if (s.BuiltIn && s.Physical.Length == 0) { PanelWrite(newest); return; }
                foreach (var p in s.Physical) SetVCPFeature(p.Handle, code, newest);
                Thread.Sleep(50);
            });
        }

        static Control? PanelRead()
        {
            try
            {
                using var q = new ManagementObjectSearcher("root\\WMI", "SELECT CurrentBrightness FROM WmiMonitorBrightness WHERE Active=TRUE");
                foreach (ManagementObject o in q.Get()) return new Control { Current = Convert.ToInt32(o["CurrentBrightness"]), Max = 100 };
            }
            catch (Exception) { }
            return null;
        }

        static void PanelWrite(uint percent)
        {
            using var q = new ManagementObjectSearcher("root\\WMI", "SELECT * FROM WmiMonitorBrightnessMethods WHERE Active=TRUE");
            foreach (ManagementObject o in q.Get()) o.InvokeMethod("WmiSetBrightness", new object[] { 0u, (byte)percent });
        }

        /// False when Windows or the graphics driver refuses the color change.
        public static bool ApplyColor(Screen s, Look l)
        {
            var dc = CreateDC(null, s.Device, null, IntPtr.Zero);
            if (dc == IntPtr.Zero) return false;
            try { return SetDeviceGammaRamp(dc, ColorMath.Ramp(l)); } finally { DeleteDC(dc); }
        }

        public static bool SetHdr(Screen s, bool on)
        {
            var set = new COLORSET { H = Header(10, typeof(COLORSET), s.Adapter, s.TargetId), Value = on ? 1u : 0 };
            return DisplayConfigSetDeviceInfo(ref set) == 0;
        }

        // Resolution

        public static DEVMODE? Current(string device)
        {
            var m = DEVMODE.New();
            return EnumDisplaySettings(device, -1, ref m) ? m : (DEVMODE?)null;
        }

        public static List<DEVMODE> Modes(string device)
        {
            var list = new List<DEVMODE>();
            var m = DEVMODE.New();
            for (int i = 0; EnumDisplaySettings(device, i, ref m); i++) { if (m.BitsPerPel == 32) list.Add(m); m = DEVMODE.New(); }
            return list.GroupBy(x => (x.Width, x.Height, x.Frequency)).Select(g => g.First())
                .OrderByDescending(x => x.Width).ThenByDescending(x => x.Height).ThenByDescending(x => x.Frequency).ToList();
        }

        public static string Title(DEVMODE m) => $"{m.Width} × {m.Height}" + (m.Frequency > 1 ? $", {m.Frequency} Hz" : "");

        /// Not saved until `keep`, so signing out also undoes a bad mode.
        public static bool SetMode(string device, DEVMODE m, bool keep)
        {
            m.Fields = 0x80000 | 0x100000 | 0x400000; // width, height, frequency
            if (ChangeDisplaySettingsEx(device, ref m, IntPtr.Zero, 2, IntPtr.Zero) != 0) return false; // test first
            return ChangeDisplaySettingsEx(device, ref m, IntPtr.Zero, keep ? 1u : 0, IntPtr.Zero) == 0;
        }

        // Turning a second screen off. The change is not saved, so signing out brings it back.

        public static bool TurnOff(string device)
        {
            var m = DEVMODE.New();
            m.Fields = 0x20 | 0x80000 | 0x100000; // position, width, height all zero means detached
            return ChangeDisplaySettingsEx(device, ref m, IntPtr.Zero, 0, IntPtr.Zero) == 0;
        }

        public static bool TurnOn(string device, DEVMODE m)
        {
            m.Fields = 0x20 | 0x40000 | 0x80000 | 0x100000 | 0x400000;
            return ChangeDisplaySettingsEx(device, ref m, IntPtr.Zero, 0, IntPtr.Zero) == 0;
        }
    }
}
