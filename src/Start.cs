using System;
using System.ComponentModel;
using System.Diagnostics;
using System.Drawing;
using System.IO;
using System.Runtime.InteropServices;
using System.Threading;
using System.Windows.Automation;
using System.Windows.Forms;

public static class PluginWindow
{
    [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr window, out uint pid);
    [DllImport("user32.dll")] public static extern bool IsWindow(IntPtr window);
    [DllImport("user32.dll")] public static extern bool IsIconic(IntPtr window);
    [DllImport("user32.dll")] public static extern uint GetDpiForWindow(IntPtr window);
    [DllImport("user32.dll")] public static extern bool SetWindowPos(
        IntPtr window, IntPtr after, int x, int y, int w, int h, uint flags);
}

internal static class Start
{
    private const string SuspendEvent = @"Local\CodexPluginChineseSuspend";
    private const int DismissedByUser = 23;
    private const int DesktopWindowGone = 24; // The native watcher can resume as soon as a window returns.
    private static uint lastPid;
    private static bool lastWasCodex;

    [STAThread]
    private static void Main(string[] args)
    {
        var desktop = new DesktopLifetime(DesktopLifetime.IsCodexProcess);
        bool activation = args.Length == 1 && args[0] == "--activation";
        var startup = Stopwatch.StartNew();
        while (!desktop.HasWindow())
        {
            if (!activation || startup.ElapsedMilliseconds >= 45000) { Environment.ExitCode = DesktopWindowGone; return; }
            Thread.Sleep(350);
        }

        using (var closing = new EventWaitHandle(false, EventResetMode.ManualReset, @"Local\CodexPluginChineseClosing"))
        using (var instance = new Mutex(false, @"Local\CodexDesktopPluginChineseMonitor"))
        {
            if (!TakeMutex(instance, 0) && (!closing.WaitOne(0) || !TakeMutex(instance, 7500))) return;
            try
            {
                closing.Reset();
                if (!desktop.HasWindow()) { Environment.ExitCode = DesktopWindowGone; return; }
                string directory = AppDomain.CurrentDomain.BaseDirectory;
                string script = Path.Combine(directory, "PluginChinese.ps1");
                if (!File.Exists(script))
                {
                    if (!activation) MessageBox.Show("找不到翻译脚本。", "Codex 插件中文");
                    return;
                }
                RunWithTray(script, directory, desktop, closing);
            }
            finally { instance.ReleaseMutex(); }
        }
    }

    private static bool TakeMutex(Mutex mutex, int timeout)
    {
        try { return mutex.WaitOne(timeout); }
        catch (AbandonedMutexException) { return true; }
    }

    private static void RunWithTray(string script, string directory, DesktopLifetime desktop, EventWaitHandle closing)
    {
        using (var quit = new ManualResetEvent(false))
        using (var wake = new AutoResetEvent(false))
        using (var suspend = new EventWaitHandle(false, EventResetMode.ManualReset, SuspendEvent))
        using (var context = new ApplicationContext())
        using (var menu = new ContextMenu())
        using (var tray = new NotifyIcon())
        using (var timer = new System.Windows.Forms.Timer { Interval = 700 })
        {
            suspend.Reset();
            var toggle = menu.MenuItems.Add("暂停自动翻译");
            toggle.Click += delegate
            {
                if (suspend.WaitOne(0))
                {
                    suspend.Reset();
                    toggle.Text = "暂停自动翻译";
                    tray.Text = "Codex 插件中文";
                }
                else
                {
                    suspend.Set();
                    toggle.Text = "继续自动翻译";
                    tray.Text = "Codex 插件中文（已暂停）";
                }
                wake.Set();
            };
            menu.MenuItems.Add("退出").Click += delegate { closing.Set(); context.ExitThread(); };
            tray.Icon = SystemIcons.Information;
            tray.Text = "Codex 插件中文";
            tray.ContextMenu = menu;
            tray.Visible = true;
            var monitor = new Thread(() => Watch(script, directory, quit, wake, suspend));
            monitor.SetApartmentState(ApartmentState.MTA);
            monitor.IsBackground = true;
            monitor.Start();
            var missing = new Stopwatch();
            timer.Tick += delegate
            {
                if (desktop.HasWindow()) { missing.Reset(); return; }
                if (!missing.IsRunning) { missing.Start(); return; }
                if (missing.ElapsedMilliseconds < 1400) return;

                // An activation may arrive while the previous window is disappearing.
                // Recheck after publishing the handover so a fast reopen keeps a monitor.
                closing.Set();
                if (desktop.HasWindow()) { closing.Reset(); missing.Reset(); return; }
                Environment.ExitCode = DesktopWindowGone;
                context.ExitThread();
            };
            timer.Start();
            try { Application.Run(context); }
            finally
            {
                closing.Set();
                timer.Stop();
                quit.Set();
                suspend.Set();
                wake.Set();
                tray.Visible = false;
                monitor.Join(5000);
            }
        }
    }

    private static void Watch(string script, string directory, ManualResetEvent quit,
                              AutoResetEvent wake, EventWaitHandle suspend)
    {
        int owner;
        using (var self = Process.GetCurrentProcess()) owner = self.Id;
        var options = new ProcessStartInfo
        {
            FileName = Path.Combine(Environment.SystemDirectory, @"WindowsPowerShell\v1.0\powershell.exe"),
            Arguments = "-NoLogo -NoProfile -NonInteractive -STA -ExecutionPolicy RemoteSigned -File \"" + script + "\" -MonitorPid " + owner,
            WorkingDirectory = directory,
            UseShellExecute = false,
            CreateNoWindow = true
        };
        var signals = new WaitHandle[] { quit, wake };
        IntPtr dismissedWindow = IntPtr.Zero;
        string dismissedPage = null;
        while (!quit.WaitOne(0))
        {
            if (suspend.WaitOne(0)) { WaitHandle.WaitAny(signals); continue; }
            int delay = 1800;
            try
            {
                IntPtr window = ForegroundCodex();
                if (window != IntPtr.Zero)
                {
                    delay = 1150;
                    var root = AutomationElement.FromHandle(window);
                    var page = root.Current.ClassName == "Chrome_WidgetWin_1" ? PluginView.Find(root) : null;
                    if (page == null || dismissedWindow != window || dismissedPage != page.Title)
                    {
                        dismissedWindow = IntPtr.Zero;
                        dismissedPage = null;
                        if (page != null && !quit.WaitOne(0) && !suspend.WaitOne(0))
                        {
                            using (var helper = Process.Start(options))
                            {
                                while (!helper.WaitForExit(300))
                                {
                                    if (!quit.WaitOne(0) && !suspend.WaitOne(0)) continue;
                                    if (!helper.WaitForExit(3000))
                                    {
                                        try { helper.Kill(); } catch (InvalidOperationException) { }
                                        helper.WaitForExit();
                                    }
                                    break;
                                }
                                if (helper.ExitCode == DismissedByUser)
                                {
                                    // The user can navigate to a different plugin in the same window.
                                    IntPtr current = ForegroundCodex();
                                    dismissedWindow = current == IntPtr.Zero ? window : current;
                                    var currentPage = PluginWindow.IsWindow(dismissedWindow) ?
                                        PluginView.Find(AutomationElement.FromHandle(dismissedWindow)) : null;
                                    dismissedPage = currentPage == null ? page.Title : currentPage.Title;
                                }
                                else if (helper.ExitCode != 0) delay = 8000;
                            }
                        }
                    }
                }
            }
            catch (ElementNotAvailableException) { }
            catch (COMException) { }
            catch (ArgumentException) { }
            catch (InvalidOperationException) { }
            catch (Win32Exception) { delay = 5000; }
            WaitHandle.WaitAny(signals, delay);
        }
    }

    private static IntPtr ForegroundCodex()
    {
        IntPtr window = PluginWindow.GetForegroundWindow();
        uint pid;
        PluginWindow.GetWindowThreadProcessId(window, out pid);
        if (pid != lastPid)
        {
            lastPid = pid;
            lastWasCodex = DesktopLifetime.IsCodexProcess(pid);
        }
        return lastWasCodex ? window : IntPtr.Zero;
    }
}
