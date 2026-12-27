import WinSDK
let s: SOCKET = socket(AF_UNIX, SOCK_STREAM, 0)
var p = WSAPOLLFD(fd: s, events: SHORT(POLLIN), revents: 0)
print(WSAPoll(&p, 1, -1), WSAGetLastError(), WSAECONNREFUSED, INVALID_SOCKET)
print(ioctlsocket(s, FIONBIO, nil))
