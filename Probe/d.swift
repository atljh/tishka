import WinSDK
let snap = CreateToolhelp32Snapshot(DWORD(TH32CS_SNAPPROCESS), 0)
var e = PROCESSENTRY32W()
print(Process32FirstW(snap, &e), GetConsoleWindow() as Any)
