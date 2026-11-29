#ifndef UNICODE
#define UNICODE
#endif
#define _WIN32_WINNT 0x0602
#include <windows.h>
#include <tlhelp32.h>
#include <strsafe.h>
#include <wchar.h>

static const wchar_t desktop_image[] = L"ChatGPT.exe";
static const DWORD desktop_window_gone = 24;
static wchar_t monitor_path[32768];

static BOOL is_desktop_package(HANDLE process)
{
    typedef LONG (WINAPI *ReadFamily)(HANDLE, UINT32 *, PWSTR);
    ReadFamily read_family = (ReadFamily)GetProcAddress(GetModuleHandleW(L"kernel32.dll"), "GetPackageFamilyName");
    wchar_t family[128];
    UINT32 capacity = ARRAYSIZE(family);
    return read_family && read_family(process, &capacity, family) == ERROR_SUCCESS &&
           _wcsicmp(family, L"OpenAI.Codex_2p2nqsd0c76g0") == 0;
}

// Electron starts its renderer and utility processes after its desktop process.
static HANDLE find_desktop(DWORD session, DWORD *desktop_pid)
{
    HANDLE snapshot = CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0);
    if (snapshot == INVALID_HANDLE_VALUE) return NULL;
    PROCESSENTRY32W item = {0};
    item.dwSize = sizeof(item);
    HANDLE best = NULL;
    FILETIME oldest = {0};
    for (BOOL next = Process32FirstW(snapshot, &item); next; next = Process32NextW(snapshot, &item)) {
        DWORD owner_session;
        if (_wcsicmp(item.szExeFile, desktop_image) != 0 ||
            !ProcessIdToSessionId(item.th32ProcessID, &owner_session) || owner_session != session) continue;
        HANDLE process = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION | SYNCHRONIZE, FALSE, item.th32ProcessID);
        if (!process) continue;
        FILETIME created, unused1, unused2, unused3;
        if (is_desktop_package(process) && WaitForSingleObject(process, 0) == WAIT_TIMEOUT &&
            GetProcessTimes(process, &created, &unused1, &unused2, &unused3) &&
            (!best || CompareFileTime(&created, &oldest) < 0)) {
            if (best) CloseHandle(best);
            best = process;
            oldest = created;
            *desktop_pid = item.th32ProcessID;
        } else {
            CloseHandle(process);
        }
    }
    CloseHandle(snapshot);
    return best;
}

struct window_search { DWORD pid; BOOL visible; };

static BOOL CALLBACK check_window(HWND hwnd, LPARAM data)
{
    struct window_search *search = (struct window_search *)data;
    DWORD pid = 0;
    GetWindowThreadProcessId(hwnd, &pid);
    if (pid != search->pid || !IsWindowVisible(hwnd) || GetWindow(hwnd, GW_OWNER) ||
        (GetWindowLongPtrW(hwnd, GWL_EXSTYLE) & WS_EX_TOOLWINDOW)) return TRUE;
    wchar_t name[64];
    if (!GetClassNameW(hwnd, name, ARRAYSIZE(name)) || wcscmp(name, L"Chrome_WidgetWin_1")) return TRUE;
    search->visible = TRUE;
    return FALSE;
}

static BOOL has_window(DWORD pid)
{
    struct window_search search = {pid, FALSE};
    EnumWindows(check_window, (LPARAM)&search);
    return search.visible;
}

static void CALLBACK window_event(HWINEVENTHOOK hook, DWORD event, HWND hwnd, LONG object, LONG child,
                                  DWORD event_thread, DWORD event_time)
{
    (void)hook; (void)event_thread; (void)event_time;
    if (hwnd && (event == EVENT_SYSTEM_FOREGROUND || (object == OBJID_WINDOW && child == CHILDID_SELF)))
        PostThreadMessageW(GetCurrentThreadId(), WM_APP, 0, 0);
}

static BOOL wait_for_window(HANDLE desktop, DWORD pid, BOOL want_visible)
{
    if (WaitForSingleObject(desktop, 0) != WAIT_TIMEOUT) return FALSE;
    if (has_window(pid) == want_visible) return TRUE;

    MSG msg;
    PeekMessageW(&msg, NULL, 0, 0, PM_NOREMOVE);
    HWINEVENTHOOK visibility = SetWinEventHook(EVENT_OBJECT_DESTROY, EVENT_OBJECT_HIDE, NULL,
        window_event, pid, 0, WINEVENT_OUTOFCONTEXT);
    HWINEVENTHOOK foreground = SetWinEventHook(EVENT_SYSTEM_FOREGROUND, EVENT_SYSTEM_FOREGROUND, NULL,
        window_event, pid, 0, WINEVENT_OUTOFCONTEXT);
    BOOL found = FALSE;
    while (WaitForSingleObject(desktop, 0) == WAIT_TIMEOUT) {
        // Take the snapshot after subscribing so an already-restored window is seen, too.
        if (has_window(pid) == want_visible) { found = TRUE; break; }
        DWORD wait = MsgWaitForMultipleObjectsEx(1, &desktop, visibility ? 15000 : 1000,
                                                  QS_ALLINPUT, MWMO_INPUTAVAILABLE);
        if (wait == WAIT_OBJECT_0 || wait == WAIT_FAILED) break;
        while (PeekMessageW(&msg, NULL, 0, 0, PM_REMOVE)) {
            TranslateMessage(&msg);
            DispatchMessageW(&msg);
        }
    }
    if (foreground) UnhookWinEvent(foreground);
    if (visibility) UnhookWinEvent(visibility);
    return found;
}

static HANDLE start_monitor(void)
{
    STARTUPINFOW startup = {0};
    PROCESS_INFORMATION process = {0};
    startup.cb = sizeof(startup);
    if (!CreateProcessW(monitor_path, NULL, NULL, NULL, FALSE, 0, NULL, NULL, &startup, &process))
        return NULL;
    CloseHandle(process.hThread);
    return process.hProcess;
}

static void follow_desktop(HANDLE desktop, DWORD pid)
{
    while (wait_for_window(desktop, pid, TRUE)) {
        HANDLE monitor = start_monitor();
        if (!monitor) {
            if (WaitForSingleObject(desktop, 3000) != WAIT_TIMEOUT) return;
            continue;
        }
        HANDLE handles[] = { desktop, monitor };
        DWORD wait = WaitForMultipleObjects(ARRAYSIZE(handles), handles, FALSE, INFINITE);
        DWORD code = 0;
        GetExitCodeProcess(monitor, &code);
        CloseHandle(monitor);
        if (wait != WAIT_OBJECT_0 + 1) return;
        // An explicit tray-menu Exit is respected until the next hide/show cycle.
        if (code != desktop_window_gone && !wait_for_window(desktop, pid, FALSE)) return;
    }
}

int WINAPI wWinMain(HINSTANCE instance, HINSTANCE previous, PWSTR arguments, int show)
{
    (void)instance; (void)previous; (void)show;
    DWORD len = GetModuleFileNameW(NULL, monitor_path, ARRAYSIZE(monitor_path));
    if (!len || len >= ARRAYSIZE(monitor_path)) return 1;
    wchar_t *leaf = wcsrchr(monitor_path, L'\\');
    if (!leaf || FAILED(StringCchCopyW(leaf + 1, ARRAYSIZE(monitor_path) - (leaf + 1 - monitor_path),
                                       L"Start.exe"))) return 1;
    DWORD session, pid = 0;
    if (!ProcessIdToSessionId(GetCurrentProcessId(), &session)) return 1;
    BOOL activation = wcscmp(arguments, L"--activation") == 0;
    ULONGLONG deadline = GetTickCount64() + (activation ? 20000 : 0);
    HANDLE desktop;
    while (!(desktop = find_desktop(session, &pid))) {
        if (GetTickCount64() >= deadline) return 0;
        Sleep(300);
    }
    wchar_t name[80];
    StringCchPrintfW(name, ARRAYSIZE(name), L"Local\\CodexPluginChineseWatcher-%lu", (unsigned long)pid);
    SetLastError(ERROR_SUCCESS);
    HANDLE singleton = CreateMutexW(NULL, FALSE, name);
    DWORD existed = GetLastError();
    if (singleton && existed != ERROR_ALREADY_EXISTS) follow_desktop(desktop, pid);
    if (singleton) CloseHandle(singleton);
    CloseHandle(desktop);
    return 0;
}
