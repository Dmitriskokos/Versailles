// versailles_win_screen.h - What Windows says about the screen, where the WinSDK of Swift has no header for it.

#ifndef VERSAILLES_WIN_SCREEN_H
#define VERSAILLES_WIN_SCREEN_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

// What the Windows session query says: 1 locked, 0 unlocked, -1 the query could not answer.
int versailles_win_session_locked(void);
// What the active input desktop says: 1 a secure desktop, 0 the ordinary desktop, -1 could not answer.
int versailles_win_desktop_locked(void);
// 1 when this session is the one on the computer's own screen, 0 when it is another, a remote one or not known. Unlike the
// session query, it needs no service to be running.
int versailles_win_on_console(void);

// 1 when Windows.Graphics.Capture can run on this machine.
int versailles_win_capture_supported(void);
// One picture of the monitor that contains (left, top). 0 on success: *bgra is malloc'd BGRA, top-down, release with
// versailles_win_free. Any other value: use the older BitBlt path. timeout_ms is how long to wait for the first frame.
int versailles_win_capture_monitor(
    int left,
    int top,
    int timeout_ms,
    uint8_t** bgra,
    int* width,
    int* height
);
#ifdef __cplusplus
}
#endif

#endif
