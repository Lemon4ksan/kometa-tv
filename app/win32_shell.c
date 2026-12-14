// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// Native Win32 OLE IDropTarget + WM_DROPFILES + CF_HDROP/CF_UNICODETEXT
// clipboard bridge for kometa-tv without modifying vendor/goose-raven.

#include <stdint.h>
#include <stddef.h>
#include <string.h>

typedef struct {
    uint8_t *data;
    int64_t  len;
} KtvBytesRw;

#ifdef _WIN32

#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#include <windows.h>
#include <ole2.h>
#include <shellapi.h>

#define KTV_DROP_QUEUE_CAP 64
#define KTV_DROP_PATH_CAP  2048
#define KTV_WM_INIT_DROP   (WM_APP + 0x4B)
#define KTV_WM_COPYGLOBAL  0x0049
#define KTV_MSGFLT_ALLOW   1
#define KTV_WIN_SYS_WIN32  0x0091

typedef struct {
    int       system;
    void     *display;
    uintptr_t window;
    uintptr_t visual;
    int       transparent;
} KtvRavenNativeWindow;

typedef int      (*KtvRavenNativeFn)(uint32_t window, KtvRavenNativeWindow *native);
typedef BOOL     (WINAPI *KtvOpenClipboardFn)(HWND);
typedef BOOL     (WINAPI *KtvCloseClipboardFn)(void);
typedef BOOL     (WINAPI *KtvIsFmtAvailFn)(UINT);
typedef HANDLE   (WINAPI *KtvGetClipboardDataFn)(UINT);
typedef LONG_PTR (WINAPI *KtvSetWindowLongPtrWFn)(HWND, int, LONG_PTR);
typedef LRESULT  (WINAPI *KtvCallWindowProcWFn)(WNDPROC, HWND, UINT, WPARAM, LPARAM);
typedef BOOL     (WINAPI *KtvPostMessageWFn)(HWND, UINT, WPARAM, LPARAM);
typedef DWORD    (WINAPI *KtvGetWinThreadPidFn)(HWND, LPDWORD);
typedef BOOL     (WINAPI *KtvChangeMsgFilterExFn)(HWND, UINT, DWORD, void *);
typedef BOOL     (WINAPI *KtvEnumWindowsFn)(WNDENUMPROC, LPARAM);
typedef BOOL     (WINAPI *KtvIsWindowVisibleFn)(HWND);
typedef HWND     (WINAPI *KtvGetActiveWinFn)(void);
typedef HWND     (WINAPI *KtvGetForegroundWinFn)(void);
typedef int      (WINAPI *KtvGetClassNameWFn)(HWND, LPWSTR, int);

typedef void     (WINAPI *KtvDragAcceptFilesFn)(HWND, BOOL);
typedef UINT     (WINAPI *KtvDragQueryFileWFn)(HDROP, UINT, LPWSTR, UINT);
typedef void     (WINAPI *KtvDragFinishFn)(HDROP);

typedef HRESULT  (WINAPI *KtvOleInitializeFn)(LPVOID);
typedef HRESULT  (WINAPI *KtvRegisterDragDropFn)(HWND, LPDROPTARGET);
typedef HRESULT  (WINAPI *KtvRevokeDragDropFn)(HWND);
typedef void     (WINAPI *KtvReleaseStgMediumFn)(LPSTGMEDIUM);

static struct {
    int                     resolved;
    KtvOpenClipboardFn      open_clipboard;
    KtvCloseClipboardFn     close_clipboard;
    KtvIsFmtAvailFn         is_fmt_avail;
    KtvGetClipboardDataFn   get_clipboard_data;
    KtvSetWindowLongPtrWFn  set_win_long_ptr_w;
    KtvCallWindowProcWFn    call_win_proc_w;
    KtvPostMessageWFn       post_msg_w;
    KtvGetWinThreadPidFn    get_win_thread_pid;
    KtvChangeMsgFilterExFn  change_msg_filter_ex;
    KtvEnumWindowsFn        enum_windows;
    KtvIsWindowVisibleFn    is_window_visible;
    KtvGetActiveWinFn       get_active_win;
    KtvGetForegroundWinFn   get_foreground_win;
    KtvGetClassNameWFn      get_class_name_w;

    KtvDragAcceptFilesFn    drag_accept_files;
    KtvDragQueryFileWFn     drag_query_file_w;
    KtvDragFinishFn         drag_finish;

    KtvOleInitializeFn      ole_initialize;
    KtvRegisterDragDropFn   register_drag_drop;
    KtvRevokeDragDropFn     revoke_drag_drop;
    KtvReleaseStgMediumFn   release_stg_medium;
} g_w32 = {0};

static int ktv_load_sym(HMODULE mod, void *out_fn, const char *name) {
    if (!mod) { return 0; }
    FARPROC p = GetProcAddress(mod, name);
    if (!p) { return 0; }
    memcpy(out_fn, &p, sizeof(p));
    return 1;
}

static HMODULE ktv_load_dll(const char *name) {
    HMODULE m = GetModuleHandleA(name);
    if (!m) { m = LoadLibraryA(name); }
    return m;
}

static void ktv_ensure_apis(void) {
    if (g_w32.resolved) { return; }
    g_w32.resolved = 1;

    HMODULE u32 = ktv_load_dll("user32.dll");
    (void)ktv_load_sym(u32, &g_w32.open_clipboard, "OpenClipboard");
    (void)ktv_load_sym(u32, &g_w32.close_clipboard, "CloseClipboard");
    (void)ktv_load_sym(u32, &g_w32.is_fmt_avail, "IsClipboardFormatAvailable");
    (void)ktv_load_sym(u32, &g_w32.get_clipboard_data, "GetClipboardData");
    (void)ktv_load_sym(u32, &g_w32.set_win_long_ptr_w, "SetWindowLongPtrW");
    (void)ktv_load_sym(u32, &g_w32.call_win_proc_w, "CallWindowProcW");
    (void)ktv_load_sym(u32, &g_w32.post_msg_w, "PostMessageW");
    (void)ktv_load_sym(u32, &g_w32.get_win_thread_pid, "GetWindowThreadProcessId");
    (void)ktv_load_sym(u32, &g_w32.change_msg_filter_ex, "ChangeWindowMessageFilterEx");
    (void)ktv_load_sym(u32, &g_w32.enum_windows, "EnumWindows");
    (void)ktv_load_sym(u32, &g_w32.is_window_visible, "IsWindowVisible");
    (void)ktv_load_sym(u32, &g_w32.get_active_win, "GetActiveWindow");
    (void)ktv_load_sym(u32, &g_w32.get_foreground_win, "GetForegroundWindow");
    (void)ktv_load_sym(u32, &g_w32.get_class_name_w, "GetClassNameW");

    HMODULE sh32 = ktv_load_dll("shell32.dll");
    (void)ktv_load_sym(sh32, &g_w32.drag_accept_files, "DragAcceptFiles");
    (void)ktv_load_sym(sh32, &g_w32.drag_query_file_w, "DragQueryFileW");
    (void)ktv_load_sym(sh32, &g_w32.drag_finish, "DragFinish");

    HMODULE ole = ktv_load_dll("ole32.dll");
    (void)ktv_load_sym(ole, &g_w32.ole_initialize, "OleInitialize");
    (void)ktv_load_sym(ole, &g_w32.register_drag_drop, "RegisterDragDrop");
    (void)ktv_load_sym(ole, &g_w32.revoke_drag_drop, "RevokeDragDrop");
    (void)ktv_load_sym(ole, &g_w32.release_stg_medium, "ReleaseStgMedium");
}

static CRITICAL_SECTION g_lock;
static volatile LONG    g_lock_init = 0;

static void ktv_lock_enter(void) {
    while (InterlockedCompareExchange(&g_lock_init, 1, 0) == 1) {
        Sleep(0);
    }
    if (g_lock_init == 1) {
        InitializeCriticalSection(&g_lock);
        InterlockedExchange(&g_lock_init, 2);
    }
    EnterCriticalSection(&g_lock);
}

static void ktv_lock_leave(void) {
    LeaveCriticalSection(&g_lock);
}

static char     g_drop_paths[KTV_DROP_QUEUE_CAP][KTV_DROP_PATH_CAP];
static int32_t  g_drop_lens[KTV_DROP_QUEUE_CAP];
static int32_t  g_drop_head = 0;
static int32_t  g_drop_count = 0;
static volatile LONG g_drop_hover = 0;

static HWND     g_hwnd = NULL;
static WNDPROC  g_orig_wndproc = NULL;
static int      g_ole_registered = 0;
static int      g_drop_allow = 0;

static void ktv_queue_push_utf8(const char *path, int32_t len) {
    if (!path || len <= 0 || len >= KTV_DROP_PATH_CAP) { return; }
    ktv_lock_enter();
    if (g_drop_count < KTV_DROP_QUEUE_CAP) {
        int32_t slot = (g_drop_head + g_drop_count) % KTV_DROP_QUEUE_CAP;
        memcpy(g_drop_paths[slot], path, (size_t)len);
        g_drop_paths[slot][len] = '\0';
        g_drop_lens[slot] = len;
        g_drop_count++;
    }
    ktv_lock_leave();
}

static void ktv_push_hdrop(HDROP hdrop) {
    if (!hdrop || !g_w32.drag_query_file_w) { return; }
    UINT count = g_w32.drag_query_file_w(hdrop, 0xFFFFFFFFu, NULL, 0);
    WCHAR wbuf[KTV_DROP_PATH_CAP];
    char  ubuf[KTV_DROP_PATH_CAP];
    for (UINT i = 0; i < count; i++) {
        UINT wlen = g_w32.drag_query_file_w(hdrop, i, wbuf, (UINT)(sizeof(wbuf) / sizeof(wbuf[0])));
        if (wlen == 0 || wlen >= KTV_DROP_PATH_CAP) { continue; }
        wbuf[wlen] = L'\0';
        int n = WideCharToMultiByte(CP_UTF8, 0, wbuf, (int)wlen, ubuf, (int)(sizeof(ubuf) - 1), NULL, NULL);
        if (n > 0) {
            ktv_queue_push_utf8(ubuf, (int32_t)n);
        }
    }
}

typedef struct {
    IDropTarget iface;
    LONG        ref_count;
} KtvDropTarget;

static const uint8_t KTV_GUID_IUNKNOWN[16] = {
    0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
    0xC0, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x46
};

static const uint8_t KTV_GUID_IDROPTARGET[16] = {
    0x22, 0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
    0xC0, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x46
};

static HRESULT STDMETHODCALLTYPE ktv_dt_query_interface(
    IDropTarget *This,
    REFIID       riid,
    void       **ppvObject
) {
    if (!ppvObject) { return E_POINTER; }
    if (riid && (memcmp(riid, KTV_GUID_IUNKNOWN, 16) == 0 || memcmp(riid, KTV_GUID_IDROPTARGET, 16) == 0)) {
        *ppvObject = This;
        This->lpVtbl->AddRef(This);
        return S_OK;
    }
    *ppvObject = NULL;
    return E_NOINTERFACE;
}

static ULONG STDMETHODCALLTYPE ktv_dt_add_ref(IDropTarget *This) {
    KtvDropTarget *self = (KtvDropTarget *)This;
    return (ULONG)InterlockedIncrement(&self->ref_count);
}

static ULONG STDMETHODCALLTYPE ktv_dt_release(IDropTarget *This) {
    KtvDropTarget *self = (KtvDropTarget *)This;
    LONG r = InterlockedDecrement(&self->ref_count);
    return (ULONG)(r > 0 ? r : 0);
}

static int ktv_data_has_hdrop(IDataObject *pDataObj) {
    if (!pDataObj || !pDataObj->lpVtbl || !pDataObj->lpVtbl->QueryGetData) { return 0; }
    FORMATETC fmt;
    memset(&fmt, 0, sizeof(fmt));
    fmt.cfFormat = CF_HDROP;
    fmt.dwAspect = DVASPECT_CONTENT;
    fmt.lindex   = -1;
    fmt.tymed    = TYMED_HGLOBAL;
    return pDataObj->lpVtbl->QueryGetData(pDataObj, &fmt) == S_OK;
}

static HRESULT STDMETHODCALLTYPE ktv_dt_drag_enter(
    IDropTarget *This,
    IDataObject *pDataObj,
    DWORD        grfKeyState,
    POINTL       pt,
    DWORD       *pdwEffect
) {
    (void)This;
    (void)grfKeyState;
    (void)pt;
    g_drop_allow = ktv_data_has_hdrop(pDataObj);
    InterlockedExchange(&g_drop_hover, g_drop_allow ? 1 : 0);
    if (pdwEffect) {
        *pdwEffect = g_drop_allow ? DROPEFFECT_COPY : DROPEFFECT_NONE;
    }
    return S_OK;
}

static HRESULT STDMETHODCALLTYPE ktv_dt_drag_over(
    IDropTarget *This,
    DWORD        grfKeyState,
    POINTL       pt,
    DWORD       *pdwEffect
) {
    (void)This;
    (void)grfKeyState;
    (void)pt;
    InterlockedExchange(&g_drop_hover, g_drop_allow ? 1 : 0);
    if (pdwEffect) {
        *pdwEffect = g_drop_allow ? DROPEFFECT_COPY : DROPEFFECT_NONE;
    }
    return S_OK;
}

static HRESULT STDMETHODCALLTYPE ktv_dt_drag_leave(IDropTarget *This) {
    (void)This;
    g_drop_allow = 0;
    InterlockedExchange(&g_drop_hover, 0);
    return S_OK;
}

static HRESULT STDMETHODCALLTYPE ktv_dt_drop(
    IDropTarget *This,
    IDataObject *pDataObj,
    DWORD        grfKeyState,
    POINTL       pt,
    DWORD       *pdwEffect
) {
    (void)This;
    (void)grfKeyState;
    (void)pt;
    g_drop_allow = 0;
    InterlockedExchange(&g_drop_hover, 0);
    if (pdwEffect) { *pdwEffect = DROPEFFECT_NONE; }
    if (!pDataObj || !pDataObj->lpVtbl || !pDataObj->lpVtbl->GetData) { return S_OK; }

    FORMATETC fmt;
    memset(&fmt, 0, sizeof(fmt));
    fmt.cfFormat = CF_HDROP;
    fmt.dwAspect = DVASPECT_CONTENT;
    fmt.lindex   = -1;
    fmt.tymed    = TYMED_HGLOBAL;

    STGMEDIUM stg;
    memset(&stg, 0, sizeof(stg));
    if (pDataObj->lpVtbl->GetData(pDataObj, &fmt, &stg) == S_OK) {
        if (stg.tymed == TYMED_HGLOBAL && stg.hGlobal) {
            void *ptr = GlobalLock(stg.hGlobal);
            if (ptr) {
                ktv_push_hdrop((HDROP)stg.hGlobal);
                GlobalUnlock(stg.hGlobal);
            }
            if (pdwEffect) { *pdwEffect = DROPEFFECT_COPY; }
        }
        if (g_w32.release_stg_medium) {
            g_w32.release_stg_medium(&stg);
        }
    }
    return S_OK;
}

static IDropTargetVtbl g_drop_vtbl = {
    ktv_dt_query_interface,
    ktv_dt_add_ref,
    ktv_dt_release,
    ktv_dt_drag_enter,
    ktv_dt_drag_over,
    ktv_dt_drag_leave,
    ktv_dt_drop
};

static KtvDropTarget g_drop_target = {
    { &g_drop_vtbl },
    1
};

static void ktv_try_register_ole_drop(HWND hwnd) {
    if (!hwnd || g_ole_registered) { return; }
    if (!g_w32.ole_initialize || !g_w32.register_drag_drop) { return; }
    if (!g_w32.get_win_thread_pid) { return; }
    if (g_w32.get_win_thread_pid(hwnd, NULL) != GetCurrentThreadId()) { return; }
    HRESULT init_hr = g_w32.ole_initialize(NULL);
    if (FAILED(init_hr) && init_hr != RPC_E_CHANGED_MODE) { return; }
    if (g_w32.revoke_drag_drop) {
        (void)g_w32.revoke_drag_drop(hwnd);
    }
    if (SUCCEEDED(g_w32.register_drag_drop(hwnd, &g_drop_target.iface))) {
        g_ole_registered = 1;
    }
}

static LRESULT CALLBACK ktv_wnd_proc(HWND hwnd, UINT uMsg, WPARAM wParam, LPARAM lParam) {
    WNDPROC orig = g_orig_wndproc;
    if (uMsg == KTV_WM_INIT_DROP) {
        ktv_try_register_ole_drop(hwnd);
        return 0;
    }
    if (uMsg == WM_DROPFILES) {
        HDROP hdrop = (HDROP)wParam;
        ktv_push_hdrop(hdrop);
        if (g_w32.drag_finish) {
            g_w32.drag_finish(hdrop);
        }
        InterlockedExchange(&g_drop_hover, 0);
        return 0;
    }
    if (uMsg == WM_NCDESTROY) {
        if (g_ole_registered && g_w32.revoke_drag_drop) {
            (void)g_w32.revoke_drag_drop(hwnd);
            g_ole_registered = 0;
        }
        if (orig && g_w32.set_win_long_ptr_w) {
            (void)g_w32.set_win_long_ptr_w(hwnd, GWLP_WNDPROC, (LONG_PTR)orig);
            g_orig_wndproc = NULL;
        }
        g_hwnd = NULL;
        InterlockedExchange(&g_drop_hover, 0);
    }
    if (orig && g_w32.call_win_proc_w) {
        return g_w32.call_win_proc_w(orig, hwnd, uMsg, wParam, lParam);
    }
    return 0;
}

typedef struct {
    DWORD pid;
    HWND  found;
} KtvEnumCtx;

static BOOL CALLBACK ktv_enum_win_cb(HWND hwnd, LPARAM lParam) {
    KtvEnumCtx *ctx = (KtvEnumCtx *)lParam;
    if (!ctx || !g_w32.get_win_thread_pid || !g_w32.is_window_visible) { return FALSE; }
    DWORD pid = 0;
    (void)g_w32.get_win_thread_pid(hwnd, &pid);
    if (pid != ctx->pid || !g_w32.is_window_visible(hwnd)) { return TRUE; }
    if (g_w32.get_class_name_w) {
        WCHAR cls[64];
        int clen = g_w32.get_class_name_w(hwnd, cls, 64);
        if (clen >= 12 && memcmp(cls, L"Raven_Window", 12 * sizeof(WCHAR)) == 0) {
            ctx->found = hwnd;
            return FALSE;
        }
    }
    if (!ctx->found) {
        ctx->found = hwnd;
    }
    return TRUE;
}

static HWND ktv_resolve_hwnd(uint32_t raw_win_id) {
    if (raw_win_id != 0xFFFFFFFFu && raw_win_id != 0u) {
        HMODULE rmod = GetModuleHandleA("raven.dll");
        if (rmod) {
            KtvRavenNativeFn get_native = NULL;
            if (ktv_load_sym(rmod, &get_native, "Rwindow_get_native_handle") && get_native) {
                KtvRavenNativeWindow nw;
                memset(&nw, 0, sizeof(nw));
                if (get_native(raw_win_id, &nw) && nw.system == KTV_WIN_SYS_WIN32 && nw.window != 0) {
                    return (HWND)nw.window;
                }
            }
        }
    }
    DWORD cur_pid = GetCurrentProcessId();
    if (g_w32.get_active_win) {
        HWND act = g_w32.get_active_win();
        DWORD apid = 0;
        if (act && g_w32.get_win_thread_pid) {
            (void)g_w32.get_win_thread_pid(act, &apid);
            if (apid == cur_pid) { return act; }
        }
    }
    if (g_w32.get_foreground_win) {
        HWND fg = g_w32.get_foreground_win();
        DWORD fpid = 0;
        if (fg && g_w32.get_win_thread_pid) {
            (void)g_w32.get_win_thread_pid(fg, &fpid);
            if (fpid == cur_pid) { return fg; }
        }
    }
    if (g_w32.enum_windows) {
        KtvEnumCtx ctx;
        ctx.pid = cur_pid;
        ctx.found = NULL;
        (void)g_w32.enum_windows(ktv_enum_win_cb, (LPARAM)&ctx);
        if (ctx.found) { return ctx.found; }
    }
    return NULL;
}

static int32_t ktv_write_utf8_dst(KtvBytesRw dst, const char *src, int32_t len) {
    if (!dst.data || dst.len <= 0 || !src || len <= 0) { return 0; }
    size_t max_out = (dst.len > (int64_t)INT32_MAX) ? (size_t)INT32_MAX : (size_t)dst.len;
    size_t n = (size_t)len;
    if (n > max_out) {
        n = max_out;
        while (n > 0 && (((uint8_t)src[n]) & 0xC0u) == 0x80u) {
            n--;
        }
    }
    if (n > 0) {
        memcpy(dst.data, src, n);
    }
    return (int32_t)n;
}

static int32_t ktv_append_to_dst(KtvBytesRw dst, int32_t off, const char *src, int32_t len) {
    if (!dst.data || dst.len <= 0 || !src || len <= 0) { return off; }
    int64_t rem = dst.len - (int64_t)off;
    if (rem <= 0) { return off; }
    int32_t n = (len > rem) ? (int32_t)rem : len;
    memcpy(dst.data + off, src, (size_t)n);
    return off + n;
}

static int32_t ktv_read_clipboard_hdrop(KtvBytesRw dst) {
    if (!g_w32.drag_query_file_w || !g_w32.get_clipboard_data) { return 0; }
    HANDLE h = g_w32.get_clipboard_data(CF_HDROP);
    if (!h) { return 0; }
    void *locked = GlobalLock(h);
    if (!locked) { return 0; }

    HDROP hdrop = (HDROP)h;
    UINT count = g_w32.drag_query_file_w(hdrop, 0xFFFFFFFFu, NULL, 0);
    WCHAR wbuf[KTV_DROP_PATH_CAP];
    char  ubuf[KTV_DROP_PATH_CAP];
    int32_t out_len = 0;

    for (UINT i = 0; i < count; i++) {
        UINT wlen = g_w32.drag_query_file_w(hdrop, i, wbuf, (UINT)(sizeof(wbuf) / sizeof(wbuf[0])));
        if (wlen == 0 || wlen >= KTV_DROP_PATH_CAP) { continue; }
        wbuf[wlen] = L'\0';
        int n = WideCharToMultiByte(CP_UTF8, 0, wbuf, (int)wlen, ubuf, (int)(sizeof(ubuf) - 1), NULL, NULL);
        if (n <= 0) { continue; }
        if (out_len > 0) {
            int32_t next_off = ktv_append_to_dst(dst, out_len, "\n", 1);
            if (next_off == out_len) { break; }
            out_len = next_off;
        }
        int32_t next_off = ktv_append_to_dst(dst, out_len, ubuf, (int32_t)n);
        if (next_off - out_len < n) {
            out_len = next_off;
            break;
        }
        out_len = next_off;
    }
    GlobalUnlock(h);
    return out_len;
}

static int32_t ktv_read_clipboard_unicode(KtvBytesRw dst) {
    if (!g_w32.get_clipboard_data) { return 0; }
    HANDLE h = g_w32.get_clipboard_data(CF_UNICODETEXT);
    if (!h) { return 0; }
    const WCHAR *wstr = (const WCHAR *)GlobalLock(h);
    if (!wstr) { return 0; }

    SIZE_T max_wchars = GlobalSize(h) / sizeof(WCHAR);
    SIZE_T wlen = 0;
    while (wlen < max_wchars && wstr[wlen] != L'\0') {
        wlen++;
    }
    int32_t out_len = 0;
    if (wlen > 0 && wlen <= (SIZE_T)INT32_MAX) {
        int dst_cap = (dst.len > (int64_t)INT32_MAX) ? INT32_MAX : (int)dst.len;
        int n = WideCharToMultiByte(CP_UTF8, 0, wstr, (int)wlen, (char *)dst.data, dst_cap, NULL, NULL);
        if (n > 0) {
            out_len = (int32_t)n;
        } else if (GetLastError() == ERROR_INSUFFICIENT_BUFFER) {
            int need = WideCharToMultiByte(CP_UTF8, 0, wstr, (int)wlen, NULL, 0, NULL, NULL);
            if (need > 0 && need <= 65536) {
                char *tmp = (char *)HeapAlloc(GetProcessHeap(), 0, (size_t)need);
                if (tmp) {
                    int n2 = WideCharToMultiByte(CP_UTF8, 0, wstr, (int)wlen, tmp, need, NULL, NULL);
                    if (n2 > 0) {
                        out_len = ktv_write_utf8_dst(dst, tmp, (int32_t)n2);
                    }
                    HeapFree(GetProcessHeap(), 0, tmp);
                }
            }
        }
    }
    GlobalUnlock(h);
    return out_len;
}

static int32_t ktv_read_clipboard_ansi(KtvBytesRw dst) {
    if (!g_w32.get_clipboard_data) { return 0; }
    HANDLE h = g_w32.get_clipboard_data(CF_TEXT);
    if (!h) { return 0; }
    const char *astr = (const char *)GlobalLock(h);
    if (!astr) { return 0; }

    SIZE_T max_bytes = GlobalSize(h);
    SIZE_T alen = 0;
    while (alen < max_bytes && astr[alen] != '\0') {
        alen++;
    }
    int32_t out_len = 0;
    if (alen > 0 && alen <= 65536) {
        int wneed = MultiByteToWideChar(CP_ACP, 0, astr, (int)alen, NULL, 0);
        if (wneed > 0 && wneed <= 65536) {
            WCHAR *wtmp = (WCHAR *)HeapAlloc(GetProcessHeap(), 0, (size_t)wneed * sizeof(WCHAR));
            if (wtmp) {
                int wn = MultiByteToWideChar(CP_ACP, 0, astr, (int)alen, wtmp, wneed);
                if (wn > 0) {
                    int dst_cap = (dst.len > (int64_t)INT32_MAX) ? INT32_MAX : (int)dst.len;
                    int un = WideCharToMultiByte(CP_UTF8, 0, wtmp, wn, (char *)dst.data, dst_cap, NULL, NULL);
                    if (un > 0) {
                        out_len = (int32_t)un;
                    }
                }
                HeapFree(GetProcessHeap(), 0, wtmp);
            }
        }
    }
    GlobalUnlock(h);
    return out_len;
}

void ktv_shell_attach(uint32_t raw_win_id) {
    ktv_ensure_apis();
    HWND hwnd = ktv_resolve_hwnd(raw_win_id);
    if (!hwnd) { return; }
    if (g_hwnd == hwnd && g_orig_wndproc != NULL) { return; }

    g_hwnd = hwnd;
    if (g_w32.change_msg_filter_ex) {
        (void)g_w32.change_msg_filter_ex(hwnd, WM_DROPFILES, KTV_MSGFLT_ALLOW, NULL);
        (void)g_w32.change_msg_filter_ex(hwnd, KTV_WM_COPYGLOBAL, KTV_MSGFLT_ALLOW, NULL);
        (void)g_w32.change_msg_filter_ex(hwnd, WM_COPYDATA, KTV_MSGFLT_ALLOW, NULL);
    }
    if (g_w32.drag_accept_files) {
        g_w32.drag_accept_files(hwnd, TRUE);
    }
    if (g_w32.set_win_long_ptr_w && !g_orig_wndproc) {
        LONG_PTR prev = g_w32.set_win_long_ptr_w(hwnd, GWLP_WNDPROC, (LONG_PTR)ktv_wnd_proc);
        if (prev != 0 && prev != (LONG_PTR)ktv_wnd_proc) {
            g_orig_wndproc = (WNDPROC)prev;
        }
    }
    ktv_try_register_ole_drop(hwnd);
    if (!g_ole_registered && g_w32.post_msg_w) {
        (void)g_w32.post_msg_w(hwnd, KTV_WM_INIT_DROP, 0, 0);
    }
}

void ktv_shell_detach(void) {
    ktv_ensure_apis();
    if (g_hwnd) {
        if (g_ole_registered && g_w32.revoke_drag_drop) {
            (void)g_w32.revoke_drag_drop(g_hwnd);
            g_ole_registered = 0;
        }
        if (g_orig_wndproc && g_w32.set_win_long_ptr_w) {
            (void)g_w32.set_win_long_ptr_w(g_hwnd, GWLP_WNDPROC, (LONG_PTR)g_orig_wndproc);
            g_orig_wndproc = NULL;
        }
        g_hwnd = NULL;
    }
    InterlockedExchange(&g_drop_hover, 0);
}

int32_t ktv_shell_drop_hover(void) {
    return g_drop_hover != 0 ? 1 : 0;
}

int32_t ktv_shell_pop_drop(KtvBytesRw dst) {
    if (!dst.data || dst.len <= 0) { return 0; }
    ktv_lock_enter();
    int32_t written = 0;
    if (g_drop_count > 0) {
        int32_t slot = g_drop_head;
        written = ktv_write_utf8_dst(dst, g_drop_paths[slot], g_drop_lens[slot]);
        g_drop_head = (g_drop_head + 1) % KTV_DROP_QUEUE_CAP;
        g_drop_count--;
    }
    ktv_lock_leave();
    return written;
}

int32_t ktv_shell_clipboard_get(KtvBytesRw dst) {
    if (!dst.data || dst.len <= 0) { return 0; }
    ktv_ensure_apis();
    if (!g_w32.open_clipboard || !g_w32.close_clipboard || !g_w32.is_fmt_avail) {
        return 0;
    }

    HWND owner = g_hwnd;
    BOOL opened = FALSE;
    for (int attempt = 0; attempt < 4; attempt++) {
        opened = g_w32.open_clipboard(owner);
        if (!opened && owner) {
            opened = g_w32.open_clipboard(NULL);
        }
        if (opened) { break; }
        Sleep(2);
    }
    if (!opened) { return 0; }

    int32_t out_len = 0;
    if (g_w32.is_fmt_avail(CF_HDROP)) {
        out_len = ktv_read_clipboard_hdrop(dst);
    }
    if (out_len <= 0 && g_w32.is_fmt_avail(CF_UNICODETEXT)) {
        out_len = ktv_read_clipboard_unicode(dst);
    }
    if (out_len <= 0 && g_w32.is_fmt_avail(CF_TEXT)) {
        out_len = ktv_read_clipboard_ansi(dst);
    }

    (void)g_w32.close_clipboard();
    return out_len;
}

#else

void ktv_shell_attach(uint32_t raw_win_id) {
    (void)raw_win_id;
}

void ktv_shell_detach(void) {
}

int32_t ktv_shell_drop_hover(void) {
    return 0;
}

int32_t ktv_shell_pop_drop(KtvBytesRw dst) {
    (void)dst;
    return 0;
}

int32_t ktv_shell_clipboard_get(KtvBytesRw dst) {
    (void)dst;
    return 0;
}

#endif
