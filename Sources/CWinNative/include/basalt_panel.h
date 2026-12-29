#pragma once
#ifdef __cplusplus
extern "C" {
#endif
void basalt_panel_run(void (*change)(int));
void basalt_panel_status(int state);
#ifdef __cplusplus
}
#endif
