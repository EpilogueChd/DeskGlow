using System;
using System.Runtime.InteropServices;
using System.Text;

namespace DeskGlow
{
    static class Native
    {
        [StructLayout(LayoutKind.Sequential)] public struct RECT { public int Left, Top, Right, Bottom; }
        [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
        public struct MONITORINFOEX { public int Size; public RECT Monitor, Work; public uint Flags; [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string Device; }
        [StructLayout(LayoutKind.Sequential, Pack = 1, CharSet = CharSet.Unicode)]
        public struct PHYSICAL_MONITOR { public IntPtr Handle; [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string Description; }

        [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
        public struct DEVMODE
        {
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string DeviceName;
            public ushort SpecVersion, DriverVersion, Size, DriverExtra;
            public uint Fields;
            public int PositionX, PositionY;
            public uint Orientation, FixedOutput;
            public short Color, Duplex, YResolution, TTOption, Collate;
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string FormName;
            public ushort LogPixels;
            public uint BitsPerPel, Width, Height, DisplayFlags, Frequency;
            public uint ICMMethod, ICMIntent, MediaType, DitherType, Reserved1, Reserved2, PanningWidth, PanningHeight;
            public static DEVMODE New() => new DEVMODE { DeviceName = "", FormName = "", Size = (ushort)Marshal.SizeOf(typeof(DEVMODE)) };
        }

        public delegate bool MonitorProc(IntPtr monitor, IntPtr dc, IntPtr rect, IntPtr data);
        public delegate bool WindowProc(IntPtr window, IntPtr data);

        [DllImport("user32")] public static extern bool EnumDisplayMonitors(IntPtr dc, IntPtr clip, MonitorProc proc, IntPtr data);
        [DllImport("user32", CharSet = CharSet.Unicode)] public static extern bool GetMonitorInfo(IntPtr monitor, ref MONITORINFOEX info);
        [DllImport("user32", CharSet = CharSet.Unicode)] public static extern bool EnumDisplaySettings(string device, int mode, ref DEVMODE dm);
        [DllImport("user32", CharSet = CharSet.Unicode)] public static extern int ChangeDisplaySettingsEx(string? device, ref DEVMODE dm, IntPtr hwnd, uint flags, IntPtr param);
        [DllImport("user32", CharSet = CharSet.Unicode, EntryPoint = "ChangeDisplaySettingsEx")] public static extern int ApplyDisplaySettings(string? device, IntPtr dm, IntPtr hwnd, uint flags, IntPtr param);
        [DllImport("user32")] public static extern bool SetWindowPos(IntPtr hwnd, IntPtr after, int x, int y, int w, int h, uint flags);
        [DllImport("user32")] public static extern int GetWindowLong(IntPtr hwnd, int index);
        [DllImport("user32")] public static extern int SetWindowLong(IntPtr hwnd, int index, int value);
        [DllImport("user32")] public static extern bool SetForegroundWindow(IntPtr hwnd);
        [DllImport("user32", SetLastError = true)] public static extern bool RegisterHotKey(IntPtr hwnd, int id, uint modifiers, uint key);
        [DllImport("user32")] public static extern bool EnumWindows(WindowProc proc, IntPtr data);
        [DllImport("user32")] public static extern bool IsWindowVisible(IntPtr hwnd);
        [DllImport("user32", CharSet = CharSet.Unicode)] public static extern int GetWindowText(IntPtr hwnd, StringBuilder text, int max);
        [DllImport("user32")] public static extern uint GetWindowThreadProcessId(IntPtr hwnd, out uint pid);

        [DllImport("gdi32", CharSet = CharSet.Unicode)] public static extern IntPtr CreateDC(string? driver, string device, string? output, IntPtr data);
        [DllImport("gdi32")] public static extern bool DeleteDC(IntPtr dc);
        [DllImport("gdi32")] public static extern bool SetDeviceGammaRamp(IntPtr dc, [In] ushort[] ramp);

        [DllImport("dxva2", SetLastError = true)] public static extern bool GetNumberOfPhysicalMonitorsFromHMONITOR(IntPtr monitor, out uint count);
        [DllImport("dxva2", SetLastError = true)] public static extern bool GetPhysicalMonitorsFromHMONITOR(IntPtr monitor, uint count, [Out] PHYSICAL_MONITOR[] list);
        [DllImport("dxva2")] public static extern bool DestroyPhysicalMonitor(IntPtr handle);
        [DllImport("dxva2", SetLastError = true)] public static extern bool GetVCPFeatureAndVCPFeatureReply(IntPtr handle, byte code, IntPtr type, out uint current, out uint max);
        [DllImport("dxva2", SetLastError = true)] public static extern bool SetVCPFeature(IntPtr handle, byte code, uint value);
        [DllImport("dxva2")] public static extern bool GetCapabilitiesStringLength(IntPtr handle, out uint length);
        [DllImport("dxva2", CharSet = CharSet.Ansi)] public static extern bool CapabilitiesRequestAndCapabilitiesReply(IntPtr handle, StringBuilder text, uint length);

        // Names, connection types and HDR
        [StructLayout(LayoutKind.Sequential)] public struct LUID { public uint Low; public int High; }
        [StructLayout(LayoutKind.Sequential)]
        public struct PATH
        {
            public LUID SourceAdapter; public uint SourceId, SourceMode, SourceStatus;
            public LUID TargetAdapter; public uint TargetId, TargetMode, Technology, Rotation, Scaling, RateTop, RateBottom, ScanLine; public int Available; public uint TargetStatus;
            public uint Flags;
        }
        [StructLayout(LayoutKind.Sequential, Size = 64)] public struct MODE { public uint Type; }
        [StructLayout(LayoutKind.Sequential)] public struct HEADER { public uint Type, Size; public LUID Adapter; public uint Id; }
        [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)] public struct SOURCENAME { public HEADER H; [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string Device; }
        [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
        public struct TARGETNAME { public HEADER H; public uint Flags, Technology; public ushort Maker, Product; public uint Connector; [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 64)] public string Name; [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string Path; }
        [StructLayout(LayoutKind.Sequential)] public struct COLORINFO { public HEADER H; public uint Value, Encoding, Bits; }
        [StructLayout(LayoutKind.Sequential)] public struct COLORSET { public HEADER H; public uint Value; }
        [DllImport("user32")] public static extern int GetDisplayConfigBufferSizes(uint flags, out uint paths, out uint modes);
        [DllImport("user32")] public static extern int QueryDisplayConfig(uint flags, ref uint pathCount, [Out] PATH[] paths, ref uint modeCount, [Out] MODE[] modes, IntPtr topology);
        [DllImport("user32")] public static extern int DisplayConfigGetDeviceInfo(ref SOURCENAME info);
        [DllImport("user32")] public static extern int DisplayConfigGetDeviceInfo(ref TARGETNAME info);
        [DllImport("user32")] public static extern int DisplayConfigGetDeviceInfo(ref COLORINFO info);
        [DllImport("user32")] public static extern int DisplayConfigSetDeviceInfo(ref COLORSET info);
        public static HEADER Header(uint type, Type t, LUID adapter, uint id) => new HEADER { Type = type, Size = (uint)Marshal.SizeOf(t), Adapter = adapter, Id = id };

        // Live window previews
        [StructLayout(LayoutKind.Sequential)] public struct SIZE { public int W, H; }
        [StructLayout(LayoutKind.Sequential)] public struct THUMB { public uint Flags; public RECT Dest, Source; public byte Opacity; public int Visible, ClientOnly; }
        [DllImport("dwmapi")] public static extern int DwmRegisterThumbnail(IntPtr dest, IntPtr source, out IntPtr thumb);
        [DllImport("dwmapi")] public static extern int DwmUnregisterThumbnail(IntPtr thumb);
        [DllImport("dwmapi")] public static extern int DwmQueryThumbnailSourceSize(IntPtr thumb, out SIZE size);
        [DllImport("dwmapi")] public static extern int DwmUpdateThumbnailProperties(IntPtr thumb, ref THUMB p);
        [DllImport("dwmapi")] public static extern int DwmGetWindowAttribute(IntPtr hwnd, int attribute, out int value, int size);
    }
}
