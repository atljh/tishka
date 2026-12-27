import WinSDK
import Dispatch
let m = GetModuleHandleW("dispatch.dll".withCString(encodedAs: UTF16.self) { _wcsdup($0) })
print(GetProcAddress(m, "_dispatch_get_main_queue_handle_4CF") as Any, GetProcAddress(m, "_dispatch_main_queue_callback_4CF") as Any)
