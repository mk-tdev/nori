using System;
using System.Diagnostics;
using System.IO;
using System.Runtime.InteropServices;
using Microsoft.Win32;

internal static class Launcher
{
    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    private static extern int MessageBox(IntPtr window, string message, string title, uint flags);

    [STAThread]
    private static int Main()
    {
        try
        {
            string install = AppDomain.CurrentDomain.BaseDirectory;
            string workspace = Convert.ToString(Registry.GetValue(@"HKEY_LOCAL_MACHINE\Software\mk-tdev\Nori", "Workspace", "")).Trim();
            if (String.IsNullOrEmpty(workspace) || !Directory.Exists(workspace))
                throw new DirectoryNotFoundException("The Nori workspace could not be found. Run Setup to choose an existing folder.");

            string powershell = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.System),
                @"WindowsPowerShell\v1.0\powershell.exe");
            string script = Path.Combine(install, "windows", "Nori.ps1");
            string sensor = Path.Combine(install, "sensor");
            string logs = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Nori", "windows");
            Directory.CreateDirectory(logs);
            string errorLog = Path.Combine(logs, "app-error.log");

            var info = new ProcessStartInfo(powershell,
                "-NoLogo -NoProfile -STA -ExecutionPolicy RemoteSigned -File " + Quote(script) +
                " -Workspace " + Quote(workspace) + " -SensorDirectory " + Quote(sensor) + " -AutoStartSensor -UseSensorTask")
            {
                WorkingDirectory = install,
                UseShellExecute = false,
                CreateNoWindow = true,
                RedirectStandardError = true
            };
            using (var dashboard = Process.Start(info))
            using (var output = new StreamWriter(errorLog, false))
            {
                dashboard.ErrorDataReceived += (sender, entry) =>
                {
                    if (entry.Data != null) { output.WriteLine(entry.Data); output.Flush(); }
                };
                dashboard.BeginErrorReadLine();
                dashboard.WaitForExit();
                if (dashboard.ExitCode != 0)
                    MessageBox(IntPtr.Zero, "Nori could not start. Details are in " + errorLog, "Nori", 0x10);
                return dashboard.ExitCode;
            }
        }
        catch (Exception error)
        {
            MessageBox(IntPtr.Zero, error.Message, "Nori", 0x10);
            return 1;
        }
    }

    private static string Quote(string path)
    {
        return "\"" + path.TrimEnd('\\') + (path.EndsWith(@"\") && path.Length == 3 ? @"\\" : "") + "\"";
    }
}
