using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;

namespace DeskGlow
{
    public class Look
    {
        public double Dimming { get; set; }            // 0 to 1
        public double Kelvin { get; set; } = 6500;     // lower is warmer
        public double Gamma { get; set; } = 1;
        public double Red { get; set; } = 1;
        public double Green { get; set; } = 1;
        public double Blue { get; set; } = 1;
        public Look Copy() => (Look)MemberwiseClone();
        public bool IsNeutralColor => Kelvin == 6500 && Gamma == 1 && Red == 1 && Green == 1 && Blue == 1;
    }

    public class Preset
    {
        public string Name { get; set; } = "";
        public double Brightness { get; set; } = 50;
        public double Contrast { get; set; } = 70;
        public Look Look { get; set; } = new Look();
        public static List<Preset> Defaults() => new List<Preset>
        {
            new Preset { Name = "Day", Brightness = 70 },
            new Preset { Name = "Night", Brightness = 15, Contrast = 65, Look = new Look { Dimming = 0.15, Kelvin = 4300 } },
            new Preset { Name = "Movie", Brightness = 45, Contrast = 75, Look = new Look { Gamma = 0.95 } },
            new Preset { Name = "Work", Brightness = 40, Look = new Look { Kelvin = 5800 } },
        };
    }

    public class ScheduleItem
    {
        public int Minute { get; set; }                // after midnight
        public string Preset { get; set; } = "";
        /// The latest time passed today, or yesterday's last one.
        public static ScheduleItem? Active(IEnumerable<ScheduleItem> all, int minute)
        {
            var sorted = all.OrderBy(s => s.Minute).ToList();
            return sorted.LastOrDefault(s => s.Minute <= minute) ?? sorted.LastOrDefault();
        }
    }

    public class SavedMonitor
    {
        public string Key { get; set; } = "";
        public double? Brightness { get; set; }
        public double? Contrast { get; set; }
        public double? Volume { get; set; }
        public Look Look { get; set; } = new Look();
    }

    public class Settings
    {
        public List<SavedMonitor> Monitors { get; set; } = new List<SavedMonitor>();
        public List<Preset> Presets { get; set; } = new List<Preset>();
        public List<ScheduleItem> Schedule { get; set; } = new List<ScheduleItem>();
        public bool ScheduleOn { get; set; }
        public bool Together { get; set; }
        public bool Restore { get; set; } = true;
        public SavedMonitor For(string key)
        {
            var m = Monitors.FirstOrDefault(x => x.Key == key);
            if (m == null) Monitors.Add(m = new SavedMonitor { Key = key });
            return m;
        }
    }

    public static class Inputs
    {
        static readonly Dictionary<int, string> Names = new Dictionary<int, string>
        {
            [0x01] = "VGA 1", [0x02] = "VGA 2", [0x03] = "DVI 1", [0x04] = "DVI 2", [0x05] = "Composite 1", [0x06] = "Composite 2",
            [0x07] = "S-Video 1", [0x08] = "S-Video 2", [0x0C] = "Component 1", [0x0F] = "DisplayPort 1", [0x10] = "DisplayPort 2",
            [0x11] = "HDMI 1", [0x12] = "HDMI 2", [0x1B] = "USB-C",
        };
        public static string Name(int code) => Names.TryGetValue(code, out var n) ? n : "Input " + code;

        /// Reads the monitor's own list from its capabilities text, e.g. "vcp(10 12 60(01 11 12) 62)".
        public static List<int> Parse(string caps)
        {
            var result = new List<int>();
            int at = caps.IndexOf("vcp", StringComparison.OrdinalIgnoreCase);
            if (at < 0 || (at = caps.IndexOf('(', at)) < 0) return result;
            int depth = 0;
            string word = "", owner = "";
            for (int i = at; i < caps.Length; i++)
            {
                char c = caps[i];
                if (Uri.IsHexDigit(c)) { word += c; continue; }
                if (word != "")
                {
                    if (depth == 1) owner = word;
                    else if (depth == 2 && owner == "60" && int.TryParse(word, NumberStyles.HexNumber, CultureInfo.InvariantCulture, out int v) && !result.Contains(v)) result.Add(v);
                    word = "";
                }
                if (c == '(') depth++;
                if (c == ')' && --depth == 0) break;
            }
            return result;
        }
    }

    public static class ColorMath
    {
        static double[] White(double kelvin)
        {
            double t = kelvin / 100;
            double r = t <= 66 ? 255 : 329.698727446 * Math.Pow(t - 60, -0.1332047592);
            double g = t <= 66 ? 99.4708025861 * Math.Log(t) - 161.1195681661 : 288.1221695283 * Math.Pow(t - 60, -0.0755148492);
            double b = t >= 66 ? 255 : t <= 19 ? 0 : 138.5177312231 * Math.Log(t - 10) - 305.0447927307;
            return new[] { r, g, b }.Select(v => Math.Max(0, Math.Min(255, v)) / 255).ToArray();
        }

        /// Three 256-entry tables, red then green then blue, as Windows expects.
        public static ushort[] Ramp(Look l)
        {
            double[] a = White(Math.Max(2000, Math.Min(9000, l.Kelvin))), n = White(6500);
            var w = a.Select((v, i) => v / n[i]).ToArray();
            double top = w.Max();
            double[] gain = { w[0] / top * l.Red, w[1] / top * l.Green, w[2] / top * l.Blue };
            var ramp = new ushort[768];
            for (int c = 0; c < 3; c++)
                for (int i = 0; i < 256; i++)
                    ramp[c * 256 + i] = (ushort)Math.Round(Math.Max(0, Math.Min(1, Math.Pow(i / 255.0, 1 / Math.Max(0.4, Math.Min(2.5, l.Gamma))) * gain[c])) * 65535);
            return ramp;
        }
    }
}
