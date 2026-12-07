param([switch]$Diagnose, [switch]$EnableAutostart, [switch]$ConfigureOnly, [switch]$ValidateOnly)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

Add-Type -ReferencedAssemblies System.Windows.Forms,System.Drawing -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Drawing;
using System.Runtime.InteropServices;
using System.Windows.Forms;
using Microsoft.Win32;

public static class TraySettings {
    const string RunKey="Software\\Microsoft\\Windows\\CurrentVersion\\Run";
    const string RunName="ViewSonicBrightnessTray";
    public static string StartupCommand;
    public static void Configure(string scriptPath) {
        string powershell=System.IO.Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.System), "WindowsPowerShell\\v1.0\\powershell.exe");
        string launcher=System.IO.Path.Combine(System.IO.Path.GetDirectoryName(scriptPath), "MonitorBrightness.exe");
        if (System.IO.File.Exists(launcher)) StartupCommand="\"" + launcher + "\"";
        else StartupCommand="\"" + powershell + "\" -NoProfile -STA -WindowStyle Hidden -ExecutionPolicy Bypass -File \"" + scriptPath + "\"";
    }
    public static bool AutostartEnabled {
        get {
            using (RegistryKey key=Registry.CurrentUser.OpenSubKey(RunKey)) {
                return key != null && String.Equals(key.GetValue(RunName) as string, StartupCommand, StringComparison.OrdinalIgnoreCase);
            }
        }
    }
    public static void SetAutostart(bool enabled) {
        using (RegistryKey key=Registry.CurrentUser.CreateSubKey(RunKey)) {
            if (enabled) key.SetValue(RunName, StartupCommand, RegistryValueKind.String);
            else key.DeleteValue(RunName, false);
        }
    }
    [DllImport("user32.dll")] static extern bool DestroyIcon(IntPtr icon);
    public static Icon CreateMonitorIcon() {
        using (Bitmap bitmap=new Bitmap(32,32)) {
            using (Graphics g=Graphics.FromImage(bitmap)) {
                g.SmoothingMode=System.Drawing.Drawing2D.SmoothingMode.AntiAlias;
                g.Clear(Color.Transparent);
                using (SolidBrush frame=new SolidBrush(Color.FromArgb(49,65,84)))
                using (SolidBrush screen=new SolidBrush(Color.FromArgb(38,166,218)))
                using (SolidBrush light=new SolidBrush(Color.FromArgb(255,223,90)))
                using (Pen ray=new Pen(Color.FromArgb(255,223,90),1.5f)) {
                    g.FillRectangle(frame,1,3,30,22);
                    g.FillRectangle(screen,3,5,26,17);
                    g.FillRectangle(frame,13,24,6,4);
                    g.FillRectangle(frame,8,28,16,3);
                    g.FillEllipse(light,12,9,8,8);
                    g.DrawLine(ray,16,6,16,8); g.DrawLine(ray,16,18,16,20);
                    g.DrawLine(ray,9,13,11,13); g.DrawLine(ray,21,13,23,13);
                    g.DrawLine(ray,11,8,12,9); g.DrawLine(ray,20,17,21,18);
                    g.DrawLine(ray,11,18,12,17); g.DrawLine(ray,20,9,21,8);
                }
            }
            IntPtr handle=bitmap.GetHicon();
            try { using (Icon borrowed=Icon.FromHandle(handle)) { return (Icon)borrowed.Clone(); } }
            finally { DestroyIcon(handle); }
        }
    }
}

public sealed class MonitorDevice : IDisposable {
    public IntPtr Handle;
    public string Name;
    public uint Maximum;
    public uint Current;
    public string Error;
    public uint ContrastMaximum;
    public uint ContrastMinimum;
    public uint ContrastCurrent;
    public string ContrastError;
    public bool ContrastHighLevel;
    public bool PresetOk;
    public uint PresetCurrent;
    public List<uint> PresetValues=new List<uint>();
    public bool RgbOk;
    public uint[] GainCur=new uint[3];
    public uint[] GainMax=new uint[3];
    public string ColorError;
    public override string ToString() { return Name; }
    public void Dispose() {
        if (Handle != IntPtr.Zero) { NativeMonitor.DestroyPhysicalMonitor(Handle); Handle = IntPtr.Zero; }
    }
}
public static class NativeMonitor {
    static DateTime lastCommand=DateTime.MinValue;
    // All monitor I/O is serialized by the application's single worker.
    static void Pace() {
        double remaining=500 - (DateTime.UtcNow-lastCommand).TotalMilliseconds;
        if (remaining > 0) System.Threading.Thread.Sleep((int)Math.Ceiling(remaining));
        lastCommand=DateTime.UtcNow;
    }
    [StructLayout(LayoutKind.Sequential, CharSet=CharSet.Unicode)]
    public struct PhysicalMonitor {
        public IntPtr Handle;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst=128)] public string Description;
    }
    public delegate bool EnumProc(IntPtr monitor, IntPtr dc, IntPtr rect, IntPtr data);
    [DllImport("user32.dll")] static extern bool EnumDisplayMonitors(IntPtr dc, IntPtr clip, EnumProc callback, IntPtr data);
    [DllImport("dxva2.dll", SetLastError=true)] static extern bool GetNumberOfPhysicalMonitorsFromHMONITOR(IntPtr monitor, out uint count);
    [DllImport("dxva2.dll", SetLastError=true, CharSet=CharSet.Unicode)] static extern bool GetPhysicalMonitorsFromHMONITOR(IntPtr monitor, uint count, [Out] PhysicalMonitor[] physical);
    [DllImport("dxva2.dll", SetLastError=true)] static extern bool GetVCPFeatureAndVCPFeatureReply(IntPtr monitor, byte code, out uint type, out uint current, out uint maximum);
    [DllImport("dxva2.dll", SetLastError=true)] static extern bool SetVCPFeature(IntPtr monitor, byte code, uint value);
    [DllImport("dxva2.dll", SetLastError=true)] static extern bool GetMonitorContrast(IntPtr monitor, out uint minimum, out uint current, out uint maximum);
    [DllImport("dxva2.dll", SetLastError=true)] static extern bool SetMonitorContrast(IntPtr monitor, uint value);
    [DllImport("dxva2.dll", SetLastError=true)] public static extern bool DestroyPhysicalMonitor(IntPtr monitor);
    [DllImport("dxva2.dll")] static extern bool GetCapabilitiesStringLength(IntPtr monitor, out uint length);
    [DllImport("dxva2.dll")] static extern bool CapabilitiesRequestAndCapabilitiesReply(IntPtr monitor, System.Text.StringBuilder caps, uint length);
    static readonly byte[] GainCodes={0x16,0x18,0x1A};
    static Dictionary<string,List<uint>> presetCache=new Dictionary<string,List<uint>>();
    public static string PresetName(uint v) {
        switch (v) {
            case 1: return "sRGB"; case 2: return "Native"; case 3: return "4000 K"; case 4: return "5000 K";
            case 5: return "6500 K"; case 6: return "7500 K"; case 7: return "8200 K"; case 8: return "9300 K";
            case 9: return "10000 K"; case 10: return "11500 K"; case 11: return "User"; case 12: return "User 2"; case 13: return "User 3";
        }
        return "Mode " + v;
    }
    // Colour presets the monitor lists in its MCCS capabilities string (VCP 0x14); cached per model.
    static List<uint> ReadPresetList(MonitorDevice device) {
        List<uint> values;
        if (presetCache.TryGetValue(device.Name, out values)) return values;
        values=new List<uint>();
        try {
            uint length;
            Pace();
            if (GetCapabilitiesStringLength(device.Handle, out length) && length > 0) {
                System.Text.StringBuilder sb=new System.Text.StringBuilder((int)length);
                Pace();
                if (CapabilitiesRequestAndCapabilitiesReply(device.Handle, sb, length)) {
                    System.Text.RegularExpressions.Match m=System.Text.RegularExpressions.Regex.Match(sb.ToString(), @"[\s)]14\(([0-9A-Fa-f\s]*)\)");
                    if (m.Success) foreach (string t in m.Groups[1].Value.Split(new char[]{' '}, StringSplitOptions.RemoveEmptyEntries)) values.Add(Convert.ToUInt32(t, 16));
                }
            }
        } catch (Exception) { }
        if (values.Count > 0) presetCache[device.Name]=values;
        return values;
    }
    public static void ReadGains(MonitorDevice device) {
        device.RgbOk=false;
        uint type, current, maximum;
        for (int i=0; i<3; i++) {
            Pace();
            if (!GetVCPFeatureAndVCPFeatureReply(device.Handle, GainCodes[i], out type, out current, out maximum) || maximum == 0 || current > maximum) return;
            device.GainCur[i]=current; device.GainMax[i]=maximum;
        }
        device.RgbOk=true;
    }
    // Colour controls are optional: failures here never mark the monitor as failing.
    public static void ReadColor(MonitorDevice device) {
        device.PresetOk=false; device.RgbOk=false; device.ColorError=null;
        uint type, current, maximum;
        Pace();
        if (GetVCPFeatureAndVCPFeatureReply(device.Handle, 0x14, out type, out current, out maximum)) {
            device.PresetCurrent=current;
            device.PresetValues=new List<uint>(ReadPresetList(device));
            if (!device.PresetValues.Contains(current)) device.PresetValues.Add(current);
            device.PresetOk=true;
        }
        ReadGains(device);
    }
    public static void WritePreset(MonitorDevice device, uint value) {
        Pace();
        if (!SetVCPFeature(device.Handle, 0x14, value)) throw new Win32Exception(Marshal.GetLastWin32Error());
        device.PresetCurrent=value;
        // Show what the monitor really accepted; it may refuse or adjust a preset.
        try {
            uint type, current, maximum;
            Pace();
            if (GetVCPFeatureAndVCPFeatureReply(device.Handle, 0x14, out type, out current, out maximum)) device.PresetCurrent=current;
        } catch (Exception) { }
    }
    public static void WriteGain(MonitorDevice device, int channel, int percent) {
        uint value=(uint)Math.Round(device.GainMax[channel] * (Math.Max(0, Math.Min(100, percent)) / 100.0));
        Pace();
        if (!SetVCPFeature(device.Handle, GainCodes[channel], value)) throw new Win32Exception(Marshal.GetLastWin32Error());
        device.GainCur[channel]=value;
    }
    public static void Read(MonitorDevice device) {
        uint type, current, maximum;
        Pace();
        if (!GetVCPFeatureAndVCPFeatureReply(device.Handle, 0x10, out type, out current, out maximum))
            throw new Win32Exception(Marshal.GetLastWin32Error());
        if (maximum == 0 || current > maximum) throw new Exception("Monitor returned an invalid brightness range.");
        device.Current = current; device.Maximum = maximum;
    }
    public static void Write(MonitorDevice device, int percent) {
        uint value = (uint)Math.Round(device.Maximum * (Math.Max(0, Math.Min(100, percent)) / 100.0));
        Pace();
        if (!SetVCPFeature(device.Handle, 0x10, value)) throw new Win32Exception(Marshal.GetLastWin32Error());
        device.Current = value;
    }
    public static void ReadContrast(MonitorDevice device) {
        uint type, current, maximum, minimum;
        int vcpError=0;
        device.ContrastError=null;
        for (int attempt=0; attempt<2; attempt++) {
            Pace();
            if (GetVCPFeatureAndVCPFeatureReply(device.Handle, 0x12, out type, out current, out maximum)) {
                if (maximum == 0 || current > maximum) continue;
                device.ContrastMinimum=0; device.ContrastCurrent=current;
                device.ContrastMaximum=maximum; device.ContrastHighLevel=false;
                return;
            }
            vcpError=Marshal.GetLastWin32Error();
        }
        Pace();
        if (GetMonitorContrast(device.Handle, out minimum, out current, out maximum)) {
            if (maximum <= minimum || current < minimum || current > maximum)
                throw new Exception("Monitor returned an invalid contrast range.");
            device.ContrastMinimum=minimum; device.ContrastCurrent=current;
            device.ContrastMaximum=maximum; device.ContrastHighLevel=true;
            return;
        }
        int apiError=Marshal.GetLastWin32Error();
        throw new Exception("VCP 0x12: " + vcpError + "; Windows API: " + apiError + ". " + new Win32Exception(apiError).Message);
    }
    public static void WriteContrast(MonitorDevice device, int percent) {
        uint value = device.ContrastMinimum + (uint)Math.Round((device.ContrastMaximum - device.ContrastMinimum) * (Math.Max(0, Math.Min(100, percent)) / 100.0));
        Pace();
        bool success=device.ContrastHighLevel ? SetMonitorContrast(device.Handle, value) : SetVCPFeature(device.Handle, 0x12, value);
        if (!success) throw new Win32Exception(Marshal.GetLastWin32Error());
        device.ContrastCurrent = value;
    }
    public static List<MonitorDevice> Find() {
        List<MonitorDevice> result = new List<MonitorDevice>();
        EnumProc callback = delegate(IntPtr monitor, IntPtr dc, IntPtr rect, IntPtr data) {
            uint count;
            if (!GetNumberOfPhysicalMonitorsFromHMONITOR(monitor, out count)) {
                result.Add(new MonitorDevice { Name="Display", Error=new Win32Exception(Marshal.GetLastWin32Error()).Message });
                return true;
            }
            PhysicalMonitor[] items = new PhysicalMonitor[count];
            if (!GetPhysicalMonitorsFromHMONITOR(monitor, count, items)) {
                result.Add(new MonitorDevice { Name="Display", Error=new Win32Exception(Marshal.GetLastWin32Error()).Message });
                return true;
            }
            foreach (PhysicalMonitor item in items) {
                MonitorDevice device = new MonitorDevice { Handle=item.Handle, Name=item.Description };
                try { Read(device); } catch (Exception) { try { Read(device); } catch (Exception ex) { device.Error=ex.Message; } }
                try { ReadContrast(device); } catch (Exception ex) { device.ContrastError=ex.Message; }
                if (device.Error == null) { try { ReadColor(device); } catch (Exception ex) { device.ColorError=ex.Message; } }
                result.Add(device);
            }
            return true;
        };
        if (!EnumDisplayMonitors(IntPtr.Zero, IntPtr.Zero, callback, IntPtr.Zero)) {
            foreach (MonitorDevice device in result) device.Dispose();
            throw new Exception("Cannot enumerate displays.");
        }
        return result;
    }
}
public sealed class BigSlider : Control {
    int val, min=0, max=100;
    const int Thumb=26;
    public event EventHandler ValueChanged;
    public BigSlider() {
        SetStyle(ControlStyles.AllPaintingInWmPaint | ControlStyles.OptimizedDoubleBuffer | ControlStyles.UserPaint | ControlStyles.ResizeRedraw | ControlStyles.Selectable, true);
        TabStop=true; Height=36; Cursor=Cursors.Hand;
    }
    public int Value {
        get { return val; }
        set {
            int v=Math.Max(min, Math.Min(max, value));
            if (v == val) return;
            val=v; Invalidate();
            if (ValueChanged != null) ValueChanged(this, EventArgs.Empty);
        }
    }
    int ToValue(int x) {
        double f=(x - Thumb/2.0) / Math.Max(1, Width - Thumb);
        return (int)Math.Round(min + Math.Max(0, Math.Min(1, f)) * (max - min));
    }
    protected override void OnMouseDown(MouseEventArgs e) {
        if (e.Button == MouseButtons.Left && Enabled) { Focus(); Capture=true; Value=ToValue(e.X); }
        base.OnMouseDown(e);
    }
    protected override void OnMouseMove(MouseEventArgs e) {
        if (Capture && Enabled && (e.Button & MouseButtons.Left) != 0) Value=ToValue(e.X);
        base.OnMouseMove(e);
    }
    protected override void OnMouseUp(MouseEventArgs e) { Capture=false; base.OnMouseUp(e); }
    protected override bool IsInputKey(Keys key) {
        switch (key) {
            case Keys.Left: case Keys.Right: case Keys.Up: case Keys.Down:
            case Keys.PageUp: case Keys.PageDown: case Keys.Home: case Keys.End: return true;
        }
        return base.IsInputKey(key);
    }
    protected override void OnKeyDown(KeyEventArgs e) {
        switch (e.KeyCode) {
            case Keys.Left: case Keys.Down: Value=val-1; break;
            case Keys.Right: case Keys.Up: Value=val+1; break;
            case Keys.PageDown: Value=val-10; break;
            case Keys.PageUp: Value=val+10; break;
            case Keys.Home: Value=min; break;
            case Keys.End: Value=max; break;
        }
        base.OnKeyDown(e);
    }
    protected override void OnEnabledChanged(EventArgs e) { Invalidate(); base.OnEnabledChanged(e); }
    protected override void OnGotFocus(EventArgs e) { Invalidate(); base.OnGotFocus(e); }
    protected override void OnLostFocus(EventArgs e) { Invalidate(); base.OnLostFocus(e); }
    protected override void OnPaint(PaintEventArgs e) {
        Graphics g=e.Graphics;
        g.SmoothingMode=System.Drawing.Drawing2D.SmoothingMode.AntiAlias;
        g.Clear(Parent != null ? Parent.BackColor : BackColor);
        float cy=Height/2f, x0=Thumb/2f, x1=Width-Thumb/2f;
        float tx=x0 + (x1-x0) * (val-min) / (float)(max-min);
        Color accent=Enabled ? Color.FromArgb(0,120,212) : Color.FromArgb(175,175,175);
        Color rail=Enabled ? Color.FromArgb(205,208,212) : Color.FromArgb(225,225,225);
        using (Pen p=new Pen(rail, 12f)) { p.StartCap=System.Drawing.Drawing2D.LineCap.Round; p.EndCap=System.Drawing.Drawing2D.LineCap.Round; g.DrawLine(p, x0, cy, x1, cy); }
        using (Pen p=new Pen(accent, 12f)) { p.StartCap=System.Drawing.Drawing2D.LineCap.Round; p.EndCap=System.Drawing.Drawing2D.LineCap.Round; g.DrawLine(p, x0, cy, tx, cy); }
        RectangleF r=new RectangleF(tx-Thumb/2f+1, cy-Thumb/2f+1, Thumb-2, Thumb-2);
        using (SolidBrush b=new SolidBrush(Color.White)) g.FillEllipse(b, r);
        using (Pen p=new Pen(accent, 3f)) g.DrawEllipse(p, r);
        if (Focused && Enabled) using (Pen p=new Pen(Color.FromArgb(120,0,120,212), 1f)) g.DrawEllipse(p, r.X-3, r.Y-3, r.Width+6, r.Height+6);
    }
}
public sealed class PresetItem {
    public uint Value; public string Name;
    public override string ToString() { return Name; }
}
public sealed class BrightnessApp : ApplicationContext {
    NotifyIcon tray;
    Icon monitorIcon;
    Form popup;
    ComboBox displays;
    BigSlider slider;
    BigSlider contrastSlider;
    BigSlider[] gain=new BigSlider[3];
    Label[] gainLabel=new Label[3];
    Label brightnessLabel;
    Label contrastLabel;
    Label presetLabel;
    Label rgbHint;
    ComboBox preset;
    Button colorsBtn;
    Button refresh;
    Label status;
    System.Windows.Forms.Timer debounce;
    System.Windows.Forms.Timer recovery;
    bool busy;
    bool exiting;
    int recoverySeconds=15;
    DateTime nextRecovery=DateTime.MinValue;
    DateTime lastReload=DateTime.MinValue;
    List<MonitorDevice> devices = new List<MonitorDevice>();
    bool loading;
    bool brightnessPending;
    bool contrastPending;
    bool presetPending;
    bool[] gainPending=new bool[3];
    bool colorsExpanded;
    static readonly string[] GainNames={"Red","Green","Blue"};
    const int W=300;
    public BrightnessApp() {
        popup = new Form { Text="Monitor Brightness", ClientSize=new Size(W,240), FormBorderStyle=FormBorderStyle.FixedToolWindow, ShowInTaskbar=false, TopMost=true, StartPosition=FormStartPosition.Manual };
        displays = new ComboBox { DropDownStyle=ComboBoxStyle.DropDownList };
        brightnessLabel = new Label { Text="Brightness" };
        slider = new BigSlider();
        contrastLabel = new Label { Text="Contrast" };
        contrastSlider = new BigSlider();
        colorsBtn = new Button { Text="Colors \u25BC", FlatStyle=FlatStyle.System };
        refresh = new Button { Text="Refresh", FlatStyle=FlatStyle.System };
        presetLabel = new Label { Text="Preset", TextAlign=ContentAlignment.MiddleLeft };
        preset = new ComboBox { DropDownStyle=ComboBoxStyle.DropDownList };
        rgbHint = new Label { Text="RGB sliders work with the User preset.", ForeColor=Color.DimGray };
        status = new Label { ForeColor=Color.DimGray };
        List<Control> all=new List<Control> { displays, brightnessLabel, slider, contrastLabel, contrastSlider, colorsBtn, refresh, presetLabel, preset, rgbHint, status };
        for (int i=0; i<3; i++) {
            gainLabel[i]=new Label { Text=GainNames[i] };
            gain[i]=new BigSlider();
            all.Add(gainLabel[i]); all.Add(gain[i]);
        }
        popup.Controls.AddRange(all.ToArray());
        debounce = new System.Windows.Forms.Timer { Interval=700 };
        debounce.Tick += delegate {
            if (Dragging() || busy) return;
            debounce.Stop(); Apply();
        };
        recovery = new System.Windows.Forms.Timer { Interval=1000 };
        recovery.Tick += delegate {
            if (!busy && nextRecovery != DateTime.MinValue && DateTime.UtcNow >= nextRecovery) Reload();
        };
        recovery.Start();
        displays.SelectedIndexChanged += delegate { debounce.Stop(); ClearPending(); UpdateSelection(); };
        slider.ValueChanged += delegate {
            if (loading) return;
            brightnessLabel.Text="Brightness: " + slider.Value + "%";
            brightnessPending=true;
            debounce.Stop(); debounce.Start();
        };
        contrastSlider.ValueChanged += delegate {
            if (loading) return;
            contrastLabel.Text="Contrast: " + contrastSlider.Value + "%";
            contrastPending=true;
            debounce.Stop(); debounce.Start();
        };
        for (int i=0; i<3; i++) {
            int idx=i;
            gain[idx].ValueChanged += delegate {
                if (loading) return;
                gainLabel[idx].Text=GainNames[idx] + ": " + gain[idx].Value + "%";
                gainPending[idx]=true;
                debounce.Stop(); debounce.Start();
            };
        }
        preset.SelectedIndexChanged += delegate {
            if (loading) return;
            presetPending=true;
            UpdateColorEnable();
            debounce.Stop(); debounce.Start();
        };
        colorsBtn.Click += delegate { colorsExpanded=!colorsExpanded; Layout(); };
        refresh.Click += delegate { Reload(); };
        popup.FormClosing += delegate(object sender, FormClosingEventArgs e) { e.Cancel=true; popup.Hide(); };
        popup.Deactivate += delegate { popup.Hide(); };
        ContextMenuStrip menu = new ContextMenuStrip();
        menu.Items.Add("Brightness", null, delegate { ShowPopup(); });
        menu.Items.Add("Refresh monitors", null, delegate { Reload(); ShowPopup(); });
        ToolStripMenuItem autostart=new ToolStripMenuItem("Start with Windows");
        autostart.Checked=TraySettings.AutostartEnabled;
        autostart.Click += delegate {
            try { TraySettings.SetAutostart(!TraySettings.AutostartEnabled); autostart.Checked=TraySettings.AutostartEnabled; }
            catch (Exception ex) { MessageBox.Show("Could not update autostart: " + ex.Message, "Monitor Brightness", MessageBoxButtons.OK, MessageBoxIcon.Error); }
        };
        menu.Opening += delegate { autostart.Checked=TraySettings.AutostartEnabled; };
        menu.Items.Add(autostart);
        menu.Items.Add(new ToolStripSeparator());
        menu.Items.Add("Exit", null, delegate { ExitThread(); });
        monitorIcon=TraySettings.CreateMonitorIcon();
        popup.Icon=monitorIcon;
        tray = new NotifyIcon { Icon=monitorIcon, Text="Monitor Brightness - brightness and contrast", ContextMenuStrip=menu, Visible=true };
        tray.MouseClick += delegate(object sender, MouseEventArgs e) { if (e.Button == MouseButtons.Left) ShowPopup(); };
        slider.Enabled=false; contrastSlider.Enabled=false; preset.Enabled=false; for (int i=0; i<3; i++) gain[i].Enabled=false;
        Layout();
        EventHandler initialLoad=null;
        initialLoad=delegate { Application.Idle -= initialLoad; Reload(); };
        Application.Idle += initialLoad;
        tray.ShowBalloonTip(3500, "Monitor Brightness", "Click the tray icon to adjust brightness.", ToolTipIcon.Info);
    }
    bool Dragging() {
        return slider.Capture || contrastSlider.Capture || gain[0].Capture || gain[1].Capture || gain[2].Capture;
    }
    void ClearPending() {
        brightnessPending=false; contrastPending=false; presetPending=false;
        for (int i=0; i<3; i++) gainPending[i]=false;
    }
    // Positions all controls; sections that the selected monitor cannot control are hidden.
    void Layout() {
        MonitorDevice d=displays.SelectedItem as MonitorDevice;
        bool colorsAvail=d != null && (d.PresetOk || d.RgbOk);
        bool show=colorsAvail && colorsExpanded;
        int oldBottom=popup.Bottom;
        int y=12;
        displays.SetBounds(12, y, W-24, 26); y+=36;
        brightnessLabel.SetBounds(12, y, W-24, 20); y+=22;
        slider.SetBounds(8, y, W-16, 36); y+=44;
        contrastLabel.SetBounds(12, y, W-24, 20); y+=22;
        contrastSlider.SetBounds(8, y, W-16, 36); y+=46;
        colorsBtn.Visible=colorsAvail;
        colorsBtn.Text=colorsExpanded ? "Colors \u25B2" : "Colors \u25BC";
        colorsBtn.SetBounds(12, y, 130, 30);
        refresh.SetBounds(W-12-100, y, 100, 30); y+=40;
        bool showPreset=show && d.PresetOk, showRgb=show && d.RgbOk;
        presetLabel.Visible=showPreset; preset.Visible=showPreset;
        if (showPreset) {
            presetLabel.SetBounds(12, y, 54, 26); preset.SetBounds(70, y, W-82, 26); y+=34;
        }
        rgbHint.Visible=showRgb && !gain[0].Enabled;
        if (rgbHint.Visible) { rgbHint.SetBounds(12, y, W-24, 18); y+=22; }
        for (int i=0; i<3; i++) {
            gainLabel[i].Visible=showRgb; gain[i].Visible=showRgb;
            if (showRgb) {
                gainLabel[i].SetBounds(12, y, W-24, 20); y+=22;
                gain[i].SetBounds(8, y, W-16, 36); y+=42;
            }
        }
        status.SetBounds(12, y, W-24, status.Text.Length > 0 ? 36 : 4); y+=status.Height+8;
        popup.ClientSize=new Size(W, y);
        if (popup.Visible) {
            Rectangle area=Screen.FromControl(popup).WorkingArea;
            popup.Top=Math.Max(area.Top, Math.Min(oldBottom-popup.Height, area.Bottom-popup.Height));
        }
    }
    void SetStatus(string text) { status.Text=text; Layout(); }
    // Short transient messages go to the title bar so the window height never jumps.
    void SetTitle(string text) { popup.Text=text == null ? "Monitor Brightness" : "Monitor Brightness - " + text; }
    void Reload() {
        if (busy || exiting) return;
        if (nextRecovery != DateTime.MinValue && DateTime.UtcNow < nextRecovery) {
            SetStatus("DDC/CI cooling down. Automatic retry in " + Math.Max(1, (int)Math.Ceiling((nextRecovery-DateTime.UtcNow).TotalSeconds)) + "s.");
            return;
        }
        debounce.Stop();
        ClearPending();
        lastReload=DateTime.UtcNow;
        string previous = displays.SelectedItem == null ? null : displays.SelectedItem.ToString();
        loading=true;
        displays.Items.Clear();
        slider.Enabled=false; contrastSlider.Enabled=false; displays.Enabled=false;
        preset.Enabled=false; for (int i=0; i<3; i++) gain[i].Enabled=false;
        SetTitle("Reading..."); SetStatus("");
        RunIo(delegate {
            foreach (MonitorDevice device in devices) device.Dispose();
            devices.Clear();
            devices=NativeMonitor.Find();
        }, delegate(Exception error) {
          try {
            if (error != null) throw error;
            foreach (MonitorDevice device in devices) displays.Items.Add(device);
            int selected=devices.FindIndex(d => d.Name == previous);
            if (selected < 0) selected=devices.FindIndex(d => d.Name.IndexOf("ViewSonic", StringComparison.OrdinalIgnoreCase) >= 0 || d.Name.IndexOf("VX2780", StringComparison.OrdinalIgnoreCase) >= 0);
            if (selected < 0 && devices.Count > 0) selected=0;
            displays.SelectedIndex=selected;
          } catch (Exception ex) { SetStatus(ex.Message); }
          finally { loading=false; displays.Enabled=true; }
          if (error == null) { UpdateSelection(); SetTitle(null); }
          ScheduleRecovery(error != null);
        });
    }
    void RunIo(Action operation, Action<Exception> completed) {
        busy=true;
        BackgroundWorker worker=new BackgroundWorker();
        worker.DoWork += delegate { operation(); };
        worker.RunWorkerCompleted += delegate(object sender, RunWorkerCompletedEventArgs e) {
            busy=false;
            worker.Dispose();
            if (exiting) { ExitThread(); return; }
            completed(e.Error);
        };
        worker.RunWorkerAsync();
    }
    void ScheduleRecovery(bool failed) {
        foreach (MonitorDevice device in devices) {
            if (device.Error != null || device.ContrastError != null) failed=true;
        }
        if (!failed) { recoverySeconds=15; nextRecovery=DateTime.MinValue; return; }
        nextRecovery=DateTime.UtcNow.AddSeconds(recoverySeconds);
        recoverySeconds=Math.Min(120, recoverySeconds * 2);
        SetStatus(status.Text + "\r\nAutomatic retry after a pause.");
    }
    // RGB gain only has an effect in a user colour preset (0x0B and up in MCCS).
    void UpdateColorEnable() {
        MonitorDevice d=displays.SelectedItem as MonitorDevice;
        PresetItem p=preset.SelectedItem as PresetItem;
        bool userMode=d != null && d.RgbOk && (!d.PresetOk || (p != null && p.Value >= 0x0B));
        for (int i=0; i<3; i++) gain[i].Enabled=userMode;
        Layout();
    }
    void UpdateSelection() {
        if (loading) return;
        MonitorDevice device=displays.SelectedItem as MonitorDevice;
        slider.Enabled=device != null && device.Error == null;
        contrastSlider.Enabled=device != null && device.Handle != IntPtr.Zero && device.ContrastError == null && device.ContrastMaximum > 0;
        brightnessLabel.Text="Brightness: unavailable";
        contrastLabel.Text="Contrast: unavailable";
        preset.Items.Clear();
        if (device == null) { SetStatus("No monitors found. Click Refresh after reconnecting."); return; }
        loading=true;
        if (slider.Enabled) {
            slider.Value=(int)Math.Round(100.0 * device.Current / device.Maximum);
            brightnessLabel.Text="Brightness: " + slider.Value + "%";
        }
        if (contrastSlider.Enabled) {
            contrastSlider.Value=(int)Math.Round(100.0 * (device.ContrastCurrent - device.ContrastMinimum) / (device.ContrastMaximum - device.ContrastMinimum));
            contrastLabel.Text="Contrast: " + contrastSlider.Value + "%";
        }
        preset.Enabled=device.PresetOk;
        if (device.PresetOk) {
            foreach (uint v in device.PresetValues) {
                int at=preset.Items.Add(new PresetItem { Value=v, Name=NativeMonitor.PresetName(v) });
                if (v == device.PresetCurrent) preset.SelectedIndex=at;
            }
        }
        if (device.RgbOk) {
            for (int i=0; i<3; i++) {
                gain[i].Value=(int)Math.Round(100.0 * device.GainCur[i] / device.GainMax[i]);
                gainLabel[i].Text=GainNames[i] + ": " + gain[i].Value + "%";
            }
        }
        loading=false;
        string text=device.Error != null ? "Brightness unavailable: " + device.Error : "";
        if (device.ContrastError != null) text += (text.Length > 0 ? "\r\n" : "") + "Contrast unavailable: " + device.ContrastError;
        status.Text=text;
        UpdateColorEnable();
    }
    void Apply() {
        if (busy || exiting) return;
        if (nextRecovery != DateTime.MinValue && DateTime.UtcNow < nextRecovery) {
            ClearPending();
            UpdateSelection();
            SetStatus("DDC/CI cooling down. Automatic retry after a pause.");
            return;
        }
        MonitorDevice device=displays.SelectedItem as MonitorDevice;
        bool writeBrightness=brightnessPending, writeContrast=contrastPending, writePreset=presetPending;
        bool[] writeGain=(bool[])gainPending.Clone();
        ClearPending();
        if (device == null) return;
        int brightness=slider.Value, contrast=contrastSlider.Value;
        int[] gains={ gain[0].Value, gain[1].Value, gain[2].Value };
        PresetItem chosen=preset.SelectedItem as PresetItem;
        writeBrightness=writeBrightness && slider.Enabled;
        writeContrast=writeContrast && contrastSlider.Enabled;
        writePreset=writePreset && chosen != null && device.PresetOk;
        for (int i=0; i<3; i++) writeGain[i]=writeGain[i] && gain[i].Enabled && device.RgbOk;
        displays.Enabled=false;
        SetTitle("Applying..."); SetStatus("");
        RunIo(delegate {
            // Stop on the first error; do not send another command into a failing connection.
            if (writeBrightness) {
                try { NativeMonitor.Write(device, brightness); }
                catch (Exception ex) { device.Error=ex.Message; throw; }
            }
            if (writeContrast) {
                try { NativeMonitor.WriteContrast(device, contrast); }
                catch (Exception ex) { device.ContrastError=ex.Message; throw; }
            }
            if (writePreset) {
                try { NativeMonitor.WritePreset(device, chosen.Value); NativeMonitor.ReadGains(device); }
                catch (Exception ex) { device.ColorError=ex.Message; throw; }
            }
            for (int i=0; i<3; i++) {
                if (!writeGain[i]) continue;
                try { NativeMonitor.WriteGain(device, i, gains[i]); }
                catch (Exception ex) { device.ColorError=ex.Message; throw; }
            }
        }, delegate(Exception error) {
            displays.Enabled=true;
            if (error != null) {
                debounce.Stop(); ClearPending();
                UpdateSelection();
                SetTitle(null);
                ScheduleRecovery(true);
                if (device.ColorError != null) SetStatus(status.Text + (status.Text.Length > 0 ? "\r\n" : "") + "Colors: " + device.ColorError);
            } else {
                // Refresh the UI from the monitor only when the user has not already moved on,
                // otherwise a stale value would overwrite their newer choice.
                bool newerChoice=brightnessPending || contrastPending || presetPending || gainPending[0] || gainPending[1] || gainPending[2];
                if (writePreset && !newerChoice) UpdateSelection();
                SetTitle("Applied"); SetStatus("");
                if (brightnessPending || contrastPending || presetPending || gainPending[0] || gainPending[1] || gainPending[2]) { debounce.Stop(); debounce.Start(); }
            }
        });
    }
    void ShowPopup() {
        Rectangle area=Screen.FromPoint(Cursor.Position).WorkingArea;
        popup.Location=new Point(Math.Max(area.Left, Math.Min(Cursor.Position.X-popup.Width/2, area.Right-popup.Width)), Math.Max(area.Top, Math.Min(Cursor.Position.Y-popup.Height, area.Bottom-popup.Height)));
        popup.Show(); popup.Activate();
        RefreshIfUnavailable();
    }
    // Opening the window retries at once if a slider is unavailable, skipping the recovery pause.
    // The 10 s gap keeps repeated clicks from flooding a struggling DDC/CI link.
    void RefreshIfUnavailable() {
        if (busy || debounce.Enabled || (DateTime.UtcNow-lastReload).TotalSeconds < 10) return;
        MonitorDevice d=displays.SelectedItem as MonitorDevice;
        if (d != null && d.Error == null && d.ContrastError == null) return;
        nextRecovery=DateTime.MinValue;
        Reload();
    }
    protected override void ExitThreadCore() {
        recovery.Stop(); debounce.Stop();
        if (busy) {
            exiting=true;
            popup.Hide(); tray.Visible=false;
            return;
        }
        recovery.Dispose();
        debounce.Stop(); debounce.Dispose(); tray.Visible=false; tray.Dispose();
        foreach (MonitorDevice device in devices) device.Dispose();
        popup.Dispose(); base.ExitThreadCore();
        monitorIcon.Dispose();
    }
}
'@

[TraySettings]::Configure($PSCommandPath)
if ($ValidateOnly) { Write-Output 'Compilation OK'; return }
if ($EnableAutostart) {
    [TraySettings]::SetAutostart($true)
    Write-Output 'Autostart enabled for the current Windows user.'
}
if ($ConfigureOnly) { return }

if ($Diagnose) {
    $devices = [NativeMonitor]::Find()
    try {
        foreach ($device in $devices) {
            if ($device.Error) { Write-Output ("{0}: DDC/CI ERROR: {1}" -f $device.Name, $device.Error) }
            else { Write-Output ("{0}: brightness {1}/{2}; DDC/CI OK" -f $device.Name, $device.Current, $device.Maximum) }
            if ($device.ContrastError) { Write-Output ("{0}: contrast ERROR: {1}" -f $device.Name, $device.ContrastError) }
            elseif ($device.ContrastMaximum -gt 0) { Write-Output ("{0}: contrast {1}/{2}; DDC/CI OK" -f $device.Name, $device.ContrastCurrent, $device.ContrastMaximum) }
        }
        if ($devices.Count -eq 0) { Write-Output 'No physical monitors found.' }
    } finally { foreach ($device in $devices) { $device.Dispose() } }
    exit
}

$mutex = New-Object System.Threading.Mutex($false, 'Local\ViewSonicBrightnessTray')
$owned = $false
try {
    try { $owned = $mutex.WaitOne(0) } catch [System.Threading.AbandonedMutexException] { $owned = $true }
    if (-not $owned) { exit }
    [System.Windows.Forms.Application]::EnableVisualStyles()
    [System.Windows.Forms.Application]::Run((New-Object BrightnessApp))
} finally {
    if ($owned) { $mutex.ReleaseMutex() }
    $mutex.Dispose()
}
