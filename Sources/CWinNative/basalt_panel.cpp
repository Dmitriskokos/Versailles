#include "basalt_panel.h"
#include <windows.h>
#include <wtsapi32.h>
#include <atomic>
#include <string>

namespace {
std::atomic<HWND> panel{};
void (*changeMode)(int);
bool active = false, hot = false;
int status = 0;
HFONT font;
const wchar_t* labels[] = {
    L"Пауза", L"Запуск…", L"Джарвис · слушаю", L"Слышу речь", L"Распознаю…",
    L"Выполняю…", L"Нет микрофона", L"Ошибка модели речи", L"Скажите «Джарвис»", L"Останавливаю…",
    L"Слишком длинная фраза", L"Нет связи с Basalt"
};
void show(HWND h, int code) {
    status = code;
    std::wstring title = labels[code];
    title += active ? L"   |   Пауза" : L"   |   Включить";
    if (hot) title += L"  F8";
    SetWindowTextW(h, title.c_str());
    InvalidateRect(h, nullptr, FALSE);
}
void setMode(HWND h, bool enable) {
    active = enable;
    show(h, enable ? 1 : 9);
    changeMode(enable ? 1 : 0);
}
LRESULT CALLBACK process(HWND h, UINT m, WPARAM w, LPARAM l) {
    switch (m) {
    case WM_HOTKEY:
    case WM_LBUTTONUP: setMode(h, !active); return 0;
    case WM_CLOSE:
    case WM_WTSSESSION_CHANGE:
    case WM_POWERBROADCAST:
        if (m == WM_WTSSESSION_CHANGE && w != WTS_SESSION_LOCK && w != WTS_REMOTE_DISCONNECT && w != WTS_CONSOLE_DISCONNECT) break;
        if (m == WM_POWERBROADCAST && w != PBT_APMSUSPEND) break;
        if (active) setMode(h, false);
        return TRUE;
    case WM_NCHITTEST: {
        POINT pt{static_cast<short>(LOWORD(l)), static_cast<short>(HIWORD(l))};
        ScreenToClient(h, &pt);
        RECT r{}; GetClientRect(h, &r);
        return pt.x < r.right / 8 ? HTCAPTION : HTCLIENT;
    }
    case WM_APP + 41:
        if (w == 12) { if (active) setMode(h,false); return 0; }
        if (w >= sizeof(labels)/sizeof(*labels)) return 0;
        if (w == 6 || w == 7 || w == 11) active = false;
        if (active == (w != 0 && w != 6 && w != 7 && w != 11)) show(h, static_cast<int>(w));
        return 0;
    case WM_PAINT: {
        PAINTSTRUCT ps{}; HDC dc = BeginPaint(h, &ps);
        RECT r{}; GetClientRect(h, &r);
        HBRUSH bg = CreateSolidBrush(RGB(17,29,40)); FillRect(dc, &r, bg); DeleteObject(bg);
        const int mid = r.bottom/2, rad = mid/4;
        HBRUSH dot = CreateSolidBrush(!active ? RGB(252,184,83) : status == 3 ? RGB(114,189,255) : RGB(76,232,175));
        auto prev = SelectObject(dc, dot);
        Ellipse(dc, mid-rad,mid-rad,mid+rad,mid+rad);
        SelectObject(dc,prev); DeleteObject(dot);
        SetBkMode(dc, TRANSPARENT); SetTextColor(dc,RGB(232,243,255));
        auto before = SelectObject(dc, font);
        wchar_t title[160]{}; GetWindowTextW(h,title,160);
        r.left = mid*2;
        DrawTextW(dc,title,-1,&r,DT_SINGLELINE|DT_VCENTER|DT_NOPREFIX);
        SelectObject(dc,before); EndPaint(h,&ps); return 0;
    }
    case WM_DESTROY:
        if (active) changeMode(0);
        UnregisterHotKey(h,1); WTSUnRegisterSessionNotification(h); PostQuitMessage(0); return 0;
    }
    return DefWindowProcW(h,m,w,l);
}
}

void basalt_panel_status(int state) {
    if (auto h = panel.load()) PostMessageW(h,WM_APP+41,state,0);
}
void basalt_panel_run(void (*change)(int)) {
    changeMode = change;
    WNDCLASSW wc{}; wc.lpfnWndProc = process; wc.hInstance = GetModuleHandleW(nullptr);
    wc.lpszClassName = L"VersaillesHandsFree"; wc.hCursor = LoadCursorW(nullptr,MAKEINTRESOURCEW(32649));
    if (!RegisterClassW(&wc)) return;
    RECT work{}; SystemParametersInfoW(SPI_GETWORKAREA,0,&work,0);
    int dpi = GetDpiForSystem(), width = MulDiv(346,dpi,96), height = MulDiv(40,dpi,96);
    font = CreateFontW(-MulDiv(15,dpi,96),0,0,0,600,0,0,0,DEFAULT_CHARSET,0,0,CLEARTYPE_QUALITY,0,L"Segoe UI");
    HWND h = CreateWindowExW(WS_EX_TOPMOST|WS_EX_TOOLWINDOW|WS_EX_NOACTIVATE,wc.lpszClassName,L"Versailles",
        WS_POPUP,work.right-width-16,work.bottom-height-16,width,height,nullptr,nullptr,wc.hInstance,nullptr);
    if (!h) return;
    panel.store(h);
    WTSRegisterSessionNotification(h,NOTIFY_FOR_THIS_SESSION);
    hot = RegisterHotKey(h,1,MOD_NOREPEAT,VK_F8);
    SetWindowRgn(h,CreateRoundRectRgn(0,0,width,height,height,height),TRUE);
    ShowWindow(h,SW_SHOWNOACTIVATE);
    setMode(h,true);
    MSG msg{};
    while (GetMessageW(&msg,nullptr,0,0)>0) { TranslateMessage(&msg); DispatchMessageW(&msg); }
    panel.store(nullptr); DeleteObject(font);
}
