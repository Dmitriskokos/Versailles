#define WIN32_LEAN_AND_MEAN
#define NOMINMAX
#include <windows.h>
#include <wtsapi32.h>
#include <wchar.h>

#include "versailles_win_screen.h"

extern "C" int versailles_win_session_locked(void) {
    LPWSTR answer = nullptr;
    DWORD size = 0;
    if (!WTSQuerySessionInformationW(WTS_CURRENT_SERVER_HANDLE, WTS_CURRENT_SESSION, WTSSessionInfoEx, &answer, &size)) return -1;
    const auto* info = reinterpret_cast<const WTSINFOEXW*>(answer);
    int state = -1;
    if (size >= sizeof(WTSINFOEXW) && info->Level == 1) {
        const auto flags = info->Data.WTSInfoExLevel1.SessionFlags;
        if (flags == WTS_SESSIONSTATE_LOCK) state = 1;
        else if (flags == WTS_SESSIONSTATE_UNLOCK) state = 0;
    }
    WTSFreeMemory(answer);
    return state;
}

extern "C" int versailles_win_on_console(void) {
    DWORD own = 0;
    return ProcessIdToSessionId(GetCurrentProcessId(), &own) && WTSGetActiveConsoleSessionId() == own ? 1 : 0;
}

extern "C" int versailles_win_desktop_locked(void) {
    HDESK desktop = OpenInputDesktop(0, FALSE, DESKTOP_READOBJECTS);
    if (!desktop) return -1;
    wchar_t name[64]{};
    DWORD needed = 0;
    const int state = GetUserObjectInformationW(desktop, UOI_NAME, name, sizeof(name), &needed)
        ? (_wcsicmp(name, L"Default") == 0 ? 0 : 1) : -1;
    CloseDesktop(desktop);
    return state;
}
