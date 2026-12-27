import WinSDK
var icon = NOTIFYICONDATAW()
print(Shell_NotifyIconW(DWORD(NIM_ADD), &icon))
var b = BLENDFUNCTION(BlendOp: BYTE(AC_SRC_OVER), BlendFlags: 0, SourceConstantAlpha: 255, AlphaFormat: BYTE(AC_SRC_ALPHA))
print(UpdateLayeredWindow(nil, nil, nil, nil, nil, nil, 0, &b, DWORD(ULW_ALPHA)))
print(SetProcessDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2))
