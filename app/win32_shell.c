// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// Native Win32 OLE IDropTarget + WM_DROPFILES + CF_HDROP/CF_UNICODETEXT
// clipboard bridge for kometa-tv without modifying vendor/goose-raven.

#include <stdint.h>
#include <stddef.h>
#include <stdio.h>
#include <string.h>

typedef struct {
    const uint8_t *data;
    int64_t        len;
} KtvBytes;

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
#include <math.h>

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
typedef LRESULT  (WINAPI *KtvSendMessageWFn)(HWND, UINT, WPARAM, LPARAM);
typedef HICON    (WINAPI *KtvCreateIconIndirectFn)(PICONINFO);
typedef BOOL     (WINAPI *KtvDestroyIconFn)(HICON);
typedef HBITMAP  (WINAPI *KtvCreateDibSectionFn)(HDC, const BITMAPINFO *, UINT, void **, HANDLE, DWORD);
typedef HBITMAP  (WINAPI *KtvCreateBitmapFn)(int, int, UINT, UINT, const void *);
typedef BOOL     (WINAPI *KtvDeleteObjectFn)(HGDIOBJ);
typedef BOOL     (WINAPI *KtvOpenClipboardFn)(HWND);
typedef BOOL     (WINAPI *KtvCloseClipboardFn)(void);
typedef BOOL     (WINAPI *KtvEmptyClipboardFn)(void);
typedef BOOL     (WINAPI *KtvIsFmtAvailFn)(UINT);
typedef HANDLE   (WINAPI *KtvGetClipboardDataFn)(UINT);
typedef HANDLE   (WINAPI *KtvSetClipboardDataFn)(UINT, HANDLE);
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
    KtvEmptyClipboardFn     empty_clipboard;
    KtvIsFmtAvailFn         is_fmt_avail;
    KtvGetClipboardDataFn   get_clipboard_data;
    KtvSetClipboardDataFn   set_clipboard_data;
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
    KtvSendMessageWFn       send_msg_w;
    KtvCreateIconIndirectFn create_icon_indirect;
    KtvDestroyIconFn        destroy_icon;
    KtvCreateDibSectionFn   create_dib_section;
    KtvCreateBitmapFn       create_bitmap;
    KtvDeleteObjectFn       delete_object;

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
    (void)ktv_load_sym(u32, &g_w32.empty_clipboard, "EmptyClipboard");
    (void)ktv_load_sym(u32, &g_w32.is_fmt_avail, "IsClipboardFormatAvailable");
    (void)ktv_load_sym(u32, &g_w32.get_clipboard_data, "GetClipboardData");
    (void)ktv_load_sym(u32, &g_w32.set_clipboard_data, "SetClipboardData");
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
    (void)ktv_load_sym(u32, &g_w32.send_msg_w, "SendMessageW");
    (void)ktv_load_sym(u32, &g_w32.create_icon_indirect, "CreateIconIndirect");
    (void)ktv_load_sym(u32, &g_w32.destroy_icon, "DestroyIcon");

    HMODULE g32 = ktv_load_dll("gdi32.dll");
    (void)ktv_load_sym(g32, &g_w32.create_dib_section, "CreateDIBSection");
    (void)ktv_load_sym(g32, &g_w32.create_bitmap, "CreateBitmap");
    (void)ktv_load_sym(g32, &g_w32.delete_object, "DeleteObject");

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
static HICON    g_icon_big = NULL;
static HICON    g_icon_small = NULL;

static float ktv_clampf(float v, float lo, float hi) {
    if (v < lo) { return lo; }
    if (v > hi) { return hi; }
    return v;
}

static void ktv_poly_edge(float px, float py, float ax, float ay, float bx, float by, float s, float *min_d2, float *min_o) {
    float ex = bx - ax, ey = by - ay;
    float vx = px - ax, vy = py - ay;
    float ee = ex * ex + ey * ey;
    float t = ee > 1e-6f ? ktv_clampf((vx * ex + vy * ey) / ee, 0.0f, 1.0f) : 0.0f;
    float pqx = vx - ex * t, pqy = vy - ey * t;
    float d2 = pqx * pqx + pqy * pqy;
    float o = s * (vx * ey - vy * ex);
    if (d2 < *min_d2) { *min_d2 = d2; }
    if (o < *min_o) { *min_o = o; }
}

static float ktv_sdf_round_box(float px, float py, float cx, float cy, float hx, float hy, float r) {
    float qx = fabsf(px - cx) - (hx - r);
    float qy = fabsf(py - cy) - (hy - r);
    float ox = qx > 0.0f ? qx : 0.0f;
    float oy = qy > 0.0f ? qy : 0.0f;
    float inside = qx > qy ? qx : qy;
    if (inside > 0.0f) { inside = 0.0f; }
    return sqrtf(ox * ox + oy * oy) + inside - r;
}

static float ktv_sdf_poly(float px, float py, const float *xs, const float *ys, int n) {
    float cross = (xs[1] - xs[0]) * (ys[0] - ys[n - 1]) - (ys[1] - ys[0]) * (xs[0] - xs[n - 1]);
    float s = cross < 0.0f ? -1.0f : 1.0f;
    float min_d2 = 1e9f, min_o = 1e9f;
    for (int i = 0; i < n; i++) {
        int j = (i + 1 < n) ? (i + 1) : 0;
        ktv_poly_edge(px, py, xs[i], ys[i], xs[j], ys[j], s, &min_d2, &min_o);
    }
    float mag = sqrtf(min_d2);
    return min_o > 0.0f ? -mag : mag;
}

static void ktv_over_pm(float *pr, float *pg, float *pb, float *ca, float sr, float sg, float sb, float sa) {
    float inv = 1.0f - sa;
    *pr = sr * sa + (*pr) * inv;
    *pg = sg * sa + (*pg) * inv;
    *pb = sb * sa + (*pb) * inv;
    *ca = sa + (*ca) * inv;
}

static void ktv_eval_comet_sample(float px, float py, float *or_r, float *or_g, float *or_b, float *or_a) {
    /* Concept 1C: Heavy Monolith K matching app/kometa_tv.svg (64x64 viewBox). */
    static const float slash_x[5] = { 40.0f, 54.0f, 34.0f, 25.0f, 25.0f };
    static const float slash_y[5] = { 10.0f, 10.0f, 30.0f, 30.0f, 25.0f };
    static const float leg_x[4]   = { 25.0f, 37.0f, 54.0f, 40.0f };
    static const float leg_y[4]   = { 35.0f, 35.0f, 54.0f, 54.0f };

    float d_tile = ktv_sdf_round_box(px, py, 32.0f, 32.0f, 28.0f, 28.0f, 4.0f);
    if (d_tile > 1.75f) { *or_r = *or_g = *or_b = *or_a = 0.0f; return; }

    float pr = 0.0f, pg = 0.0f, pb = 0.0f, ca = 0.0f;
    float tile_a = ktv_clampf(0.5f - d_tile, 0.0f, 1.0f);
    if (tile_a > 0.0f) {
        ktv_over_pm(&pr, &pg, &pb, &ca, 8.0f / 255.0f, 8.0f / 255.0f, 10.0f / 255.0f, tile_a);
    }
    float stroke_a = ktv_clampf(0.5f - (fabsf(d_tile) - 1.0f), 0.0f, 1.0f);
    if (stroke_a > 0.0f) {
        ktv_over_pm(&pr, &pg, &pb, &ca, 40.0f / 255.0f, 40.0f / 255.0f, 50.0f / 255.0f, stroke_a);
    }

    float d_pillar = ktv_sdf_round_box(px, py, 15.5f, 32.0f, 5.5f, 22.0f, 0.0f);
    float pillar_a = ktv_clampf(0.5f - d_pillar, 0.0f, 1.0f);
    if (pillar_a > 0.0f) {
        ktv_over_pm(&pr, &pg, &pb, &ca, 244.0f / 255.0f, 244.0f / 255.0f, 246.0f / 255.0f, pillar_a);
    }

    float d_slash = ktv_sdf_poly(px, py, slash_x, slash_y, 5);
    float slash_a = ktv_clampf(0.5f - d_slash, 0.0f, 1.0f);
    if (slash_a > 0.0f) {
        ktv_over_pm(&pr, &pg, &pb, &ca, 212.0f / 255.0f, 1.0f, 0.0f, slash_a);
    }

    float d_leg = ktv_sdf_poly(px, py, leg_x, leg_y, 4);
    float leg_a = ktv_clampf(0.5f - d_leg, 0.0f, 1.0f);
    if (leg_a > 0.0f) {
        ktv_over_pm(&pr, &pg, &pb, &ca, 244.0f / 255.0f, 244.0f / 255.0f, 246.0f / 255.0f, leg_a);
    }

    if (ca <= 0.001f) { *or_r = *or_g = *or_b = *or_a = 0.0f; return; }
    *or_r = pr / ca; *or_g = pg / ca; *or_b = pb / ca; *or_a = ca;
}

static HICON ktv_bake_comet_icon(int sz) {
    if (!g_w32.create_dib_section || !g_w32.create_bitmap || !g_w32.create_icon_indirect || !g_w32.delete_object) {
        return NULL;
    }
    if (sz <= 0 || sz > 64) { return NULL; }

    BITMAPINFO bmi;
    memset(&bmi, 0, sizeof(bmi));
    bmi.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
    bmi.bmiHeader.biWidth = sz;
    bmi.bmiHeader.biHeight = -sz;
    bmi.bmiHeader.biPlanes = 1;
    bmi.bmiHeader.biBitCount = 32;
    bmi.bmiHeader.biCompression = BI_RGB;

    uint8_t *bits = NULL;
    HBITMAP hcolor = g_w32.create_dib_section(NULL, &bmi, DIB_RGB_COLORS, (void **)&bits, NULL, 0);
    if (!hcolor || !bits) {
        if (hcolor) { (void)g_w32.delete_object(hcolor); }
        return NULL;
    }

    float scale = 64.0f / (float)sz;
    for (int iy = 0; iy < sz; iy++) {
        for (int ix = 0; ix < sz; ix++) {
            float rr = 0.0f, gg = 0.0f, bb = 0.0f, aa = 0.0f;
            for (int sy = 0; sy < 4; sy++) {
                float py = ((float)iy + ((float)sy + 0.5f) * 0.25f) * scale;
                for (int sx = 0; sx < 4; sx++) {
                    float px = ((float)ix + ((float)sx + 0.5f) * 0.25f) * scale;
                    float sr, sg, sb, sa;
                    ktv_eval_comet_sample(px, py, &sr, &sg, &sb, &sa);
                    rr += sr * sa; gg += sg * sa; bb += sb * sa; aa += sa;
                }
            }
            size_t off = (size_t)(iy * sz + ix) * 4u;
            if (aa > 0.001f) {
                float inv = 255.0f / aa;
                bits[off + 0] = (uint8_t)ktv_clampf(bb * inv + 0.5f, 0.0f, 255.0f);
                bits[off + 1] = (uint8_t)ktv_clampf(gg * inv + 0.5f, 0.0f, 255.0f);
                bits[off + 2] = (uint8_t)ktv_clampf(rr * inv + 0.5f, 0.0f, 255.0f);
                bits[off + 3] = (uint8_t)ktv_clampf(aa * (255.0f / 16.0f) + 0.5f, 0.0f, 255.0f);
            } else {
                bits[off + 0] = bits[off + 1] = bits[off + 2] = bits[off + 3] = 0;
            }
        }
    }

    uint8_t mask_bits[512];
    memset(mask_bits, 0, sizeof(mask_bits));
    HBITMAP hmask = g_w32.create_bitmap(sz, sz, 1, 1, mask_bits);
    HICON hicon = NULL;
    if (hmask) {
        ICONINFO ii;
        memset(&ii, 0, sizeof(ii));
        ii.fIcon = TRUE;
        ii.hbmMask = hmask;
        ii.hbmColor = hcolor;
        hicon = g_w32.create_icon_indirect(&ii);
        (void)g_w32.delete_object(hmask);
    }
    (void)g_w32.delete_object(hcolor);
    return hicon;
}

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
    if (!g_icon_big) { g_icon_big = ktv_bake_comet_icon(48); }
    if (!g_icon_small) { g_icon_small = ktv_bake_comet_icon(16); }
    if (g_w32.send_msg_w) {
        if (g_icon_big) { (void)g_w32.send_msg_w(hwnd, WM_SETICON, ICON_BIG, (LPARAM)g_icon_big); }
        if (g_icon_small) { (void)g_w32.send_msg_w(hwnd, WM_SETICON, ICON_SMALL, (LPARAM)g_icon_small); }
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
    if (g_w32.destroy_icon) {
        if (g_icon_big) { (void)g_w32.destroy_icon(g_icon_big); g_icon_big = NULL; }
        if (g_icon_small) { (void)g_w32.destroy_icon(g_icon_small); g_icon_small = NULL; }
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

static int ktv_open_clipboard_retry(void) {
    if (!g_w32.open_clipboard || !g_w32.close_clipboard) { return 0; }
    HWND owner = g_hwnd;
    for (int attempt = 0; attempt < 4; attempt++) {
        BOOL opened = g_w32.open_clipboard(owner);
        if (!opened && owner) {
            opened = g_w32.open_clipboard(NULL);
        }
        if (opened) { return 1; }
        Sleep(2);
    }
    return 0;
}

int32_t ktv_shell_clipboard_get(KtvBytesRw dst) {
    if (!dst.data || dst.len <= 0) { return 0; }
    ktv_ensure_apis();
    if (!g_w32.is_fmt_avail || !ktv_open_clipboard_retry()) {
        return 0;
    }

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

int32_t ktv_shell_clipboard_set_rgba(KtvBytes rgba, int32_t w, int32_t h) {
    if (!rgba.data || w <= 0 || h <= 0 || w > 8192 || h > 8192) { return 0; }
    int64_t row_bytes = (int64_t)w * 4;
    int64_t img_bytes = row_bytes * (int64_t)h;
    if (rgba.len < img_bytes) { return 0; }

    ktv_ensure_apis();
    if (!g_w32.empty_clipboard || !g_w32.set_clipboard_data || !ktv_open_clipboard_retry()) {
        return 0;
    }

    SIZE_T total_bytes = sizeof(BITMAPINFOHEADER) + (SIZE_T)img_bytes;
    HGLOBAL hmem = GlobalAlloc(GMEM_MOVEABLE, total_bytes);
    if (!hmem) {
        (void)g_w32.close_clipboard();
        return 0;
    }
    uint8_t *ptr = (uint8_t *)GlobalLock(hmem);
    if (!ptr) {
        GlobalFree(hmem);
        (void)g_w32.close_clipboard();
        return 0;
    }

    BITMAPINFOHEADER bih;
    memset(&bih, 0, sizeof(bih));
    bih.biSize = sizeof(BITMAPINFOHEADER);
    bih.biWidth = w;
    bih.biHeight = h;
    bih.biPlanes = 1;
    bih.biBitCount = 32;
    bih.biCompression = BI_RGB;
    bih.biSizeImage = (DWORD)img_bytes;
    memcpy(ptr, &bih, sizeof(bih));

    uint8_t *dst_px = ptr + sizeof(BITMAPINFOHEADER);
    for (int32_t y = 0; y < h; y++) {
        const uint8_t *srow = rgba.data + (int64_t)(h - 1 - y) * row_bytes;
        uint8_t *drow = dst_px + (int64_t)y * row_bytes;
        for (int32_t x = 0; x < w; x++) {
            int64_t o = (int64_t)x * 4;
            drow[o]     = srow[o + 2];
            drow[o + 1] = srow[o + 1];
            drow[o + 2] = srow[o];
            drow[o + 3] = srow[o + 3];
        }
    }
    GlobalUnlock(hmem);

    (void)g_w32.empty_clipboard();
    if (!g_w32.set_clipboard_data(CF_DIB, hmem)) {
        GlobalFree(hmem);
        (void)g_w32.close_clipboard();
        return 0;
    }
    (void)g_w32.close_clipboard();
    return 1;
}

void ktv_shell_attach_console(void) {
    HANDLE hout = GetStdHandle(STD_OUTPUT_HANDLE);
    if (hout != NULL && hout != INVALID_HANDLE_VALUE) { return; }
    if (AttachConsole(ATTACH_PARENT_PROCESS)) {
        FILE *fp = NULL;
        (void)freopen_s(&fp, "CONOUT$", "w", stdout);
        (void)freopen_s(&fp, "CONOUT$", "w", stderr);
    }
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

int32_t ktv_shell_clipboard_set_rgba(KtvBytes rgba, int32_t w, int32_t h) {
    (void)rgba;
    (void)w;
    (void)h;
    return 0;
}

void ktv_shell_attach_console(void) {
}

#endif
