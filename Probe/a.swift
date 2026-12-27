import WinSDK
var u = sockaddr_un()
print(MemoryLayout<sockaddr_un>.size, u.sun_family)
