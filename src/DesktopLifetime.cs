using System;
using System.Runtime.InteropServices;
using System.Text;
using Microsoft.Win32.SafeHandles;

internal sealed class DesktopLifetime
{
    private readonly Func<uint, bool> isDesktopProcess;
    private IntPtr window;
    private uint windowPid;

    internal DesktopLifetime(Func<uint, bool> isDesktopProcess)
    {
        this.isDesktopProcess = isDesktopProcess;
    }

    internal static bool IsCodexProcess(uint pid)
    {
        if (pid == 0) return false;
        const int queryLimitedInformation = 0x1000;
        using (var handle = OpenProcess(queryLimitedInformation, false, pid))
        {
            if (handle.IsInvalid) return false;
            var family = new StringBuilder(128);
            uint length = (uint)family.Capacity;
            return GetPackageFamilyName(handle, ref length, family) == 0 &&
                String.Equals(family.ToString(), "OpenAI.Codex_2p2nqsd0c76g0", StringComparison.OrdinalIgnoreCase);
        }
    }

    internal bool HasWindow()
    {
        uint pid;
        if (window != IntPtr.Zero && IsWindowVisible(window) &&
            PluginWindow.GetWindowThreadProcessId(window, out pid) != 0 && pid == windowPid)
            return true;

        window = IntPtr.Zero;
        EnumWindows(FindWindow, IntPtr.Zero);
        return window != IntPtr.Zero;
    }

    private bool FindWindow(IntPtr candidate, IntPtr unused)
    {
        const int gwOwner = 4, gwlExStyle = -20, wsExToolWindow = 0x80;
        if (!IsWindowVisible(candidate) || GetWindow(candidate, gwOwner) != IntPtr.Zero ||
            (GetWindowLong(candidate, gwlExStyle) & wsExToolWindow) != 0) return true;

        var className = new StringBuilder(64);
        if (GetClassName(candidate, className, className.Capacity) == 0 ||
            className.ToString() != "Chrome_WidgetWin_1") return true;

        uint pid;
        if (PluginWindow.GetWindowThreadProcessId(candidate, out pid) == 0 || !isDesktopProcess(pid))
            return true;
        window = candidate;
        windowPid = pid;
        return false;
    }

    private delegate bool EnumWindowCallback(IntPtr window, IntPtr data);
    [DllImport("user32.dll")] private static extern bool EnumWindows(EnumWindowCallback callback, IntPtr data);
    [DllImport("user32.dll")] private static extern bool IsWindowVisible(IntPtr window);
    [DllImport("user32.dll")] private static extern IntPtr GetWindow(IntPtr window, int command);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    private static extern int GetWindowLong(IntPtr window, int index);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    private static extern int GetClassName(IntPtr window, StringBuilder buffer, int capacity);
    [DllImport("kernel32.dll")] private static extern SafeProcessHandle OpenProcess(int access, bool inherit, uint pid);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, ExactSpelling = true)]
    private static extern int GetPackageFamilyName(SafeProcessHandle process, ref uint length, StringBuilder family);
}
