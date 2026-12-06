// Tiny windowless launcher for MonitorBrightness.ps1.
// Built as a WinExe and starts PowerShell with CREATE_NO_WINDOW, so no console
// (and no Windows Terminal tab) ever appears, unlike "-WindowStyle Hidden".
using System;
using System.Diagnostics;
using System.IO;

static class Launcher {
    [STAThread]
    static int Main() {
        string dir = AppDomain.CurrentDomain.BaseDirectory;
        string script = Path.Combine(dir, "MonitorBrightness.ps1");
        string ps = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.System),
            "WindowsPowerShell\\v1.0\\powershell.exe");
        if (!File.Exists(script)) return 2;
        var psi = new ProcessStartInfo(ps,
            "-NoProfile -STA -ExecutionPolicy Bypass -File \"" + script + "\"") {
            UseShellExecute = false,
            CreateNoWindow = true,
            WorkingDirectory = dir
        };
        Process.Start(psi);
        return 0;
    }
}
