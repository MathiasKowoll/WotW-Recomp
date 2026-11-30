// d3d11warm.dll: compiles a D3D11 game's pipeline combinations ahead of play.
//
// Built with MinGW as a Windows DLL and translated like DXVK, so it runs inside the port's own process (the app's
// Metal shader cache) on the same translated DXVK the game uses: the runtime calls WarmMain instead of the game
// (RT_RUN_MODULE="d3d11warm!WarmMain <shader dir> <plan> [threads]"). For every plan line it creates the shaders,
// input layout, blend and depth states and render targets the line names and draws once, so DXVK creates the
// Vulkan pipeline and KosmicKrisp compiles its Metal functions into the cache the game reads later.
//
// Shader dir: DXBC blobs named <name>.dxbc. Plan lines (one combination each):
//   <vs> <ps|-> <formats>/<dsv>/<blend>/<depth>/<samples> [<input layout>] [<strides>]
//     formats   DXGI formats of the render targets, comma-separated (empty: none)
//     dsv       N none, D D32_FLOAT, S D24_UNORM_S8_UINT, T D32_FLOAT_S8X24_UINT
//     blend     enable,src,dst,op,srcA,dstA,opA,writemask per target, targets separated by '|'
//     depth     enable,write,func
//     layout    NAME,index,format,slot,offset,class,step;...
//     strides   s0,s1,...
//   optional key=value fields after them (lines recorded by DXVK's own recorder, d3d11_warm_record.h):
//     t=<topology> rs=<fill,cull,ccw,depthclip,bias,msaa,aaline> st=<stencil> a2c=<0|1> sm=<sample mask, hex>
//     gs=/hs=/ds=<shader> dsvf=<DXGI depth format>; "-" for an absent layout or strides; render target format 0 is an
//     empty slot
//   cs <shader>   a compute shader, dispatched once
// Each worker thread has its own device (DXVK compiles on each device's own thread), and takes the plan in
// contiguous chunks so that its shader cache stays small. Progress: "RT-PROGRESS <done> <total>" on stdout.
#define COBJMACROS
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <d3d11.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

typedef HRESULT (WINAPI *PFN_CREATE)(IDXGIAdapter *, D3D_DRIVER_TYPE, HMODULE, UINT, const D3D_FEATURE_LEVEL *, UINT, UINT,
                                     ID3D11Device **, D3D_FEATURE_LEVEL *, ID3D11DeviceContext **);
static PFN_CREATE create_device;
static char shader_dir[1024];
static char **lines; static long nlines;
static volatile LONG next_chunk, done_lines, failed_lines;
#define CHUNK 256

// ---------------- small helpers ----------------
static char *read_file(const char *path, long *n) {
    FILE *f = fopen(path, "rb"); if (!f) return NULL;
    fseek(f, 0, SEEK_END); long s = ftell(f); fseek(f, 0, SEEK_SET);
    char *b = malloc(s + 1);
    if (fread(b, 1, s, f) != (size_t)s) { fclose(f); free(b); return NULL; }
    fclose(f); b[s] = 0; if (n) *n = s; return b;
}
typedef struct { char name[96]; char *code; long size; ID3D11DeviceChild *obj; } Shader;
typedef struct { char key[1600]; ID3D11InputLayout *il; } Layout;
typedef struct {
    ID3D11Device *dev; ID3D11DeviceContext *ctx;
    Shader sh[512]; int nsh;
    Layout ly[512]; int nly;
    struct { int fmt, samples; ID3D11Texture2D *tex; ID3D11RenderTargetView *rtv; } rt[64]; int nrt;
    struct { int fmt, samples; ID3D11Texture2D *tex; ID3D11DepthStencilView *dsv; } ds[16]; int nds;
    ID3D11Buffer *vb;
    ID3D11Query *q;
} Worker;

static int why(const char *what, const char *name);
static void release_cache(Worker *w) {
    for (int i = 0; i < w->nsh; i++) { if (w->sh[i].obj) ID3D11DeviceChild_Release(w->sh[i].obj); free(w->sh[i].code); }
    for (int i = 0; i < w->nly; i++) if (w->ly[i].il) ID3D11InputLayout_Release(w->ly[i].il);
    w->nsh = w->nly = 0;
}
// type 0 vertex, 1 pixel, 2 geometry, 3 hull, 4 domain, 5 compute
static Shader *get_shader(Worker *w, const char *name, int type) {
    for (int i = 0; i < w->nsh; i++) if (!strcmp(w->sh[i].name, name)) return w->sh[i].obj ? &w->sh[i] : NULL;
    Shader *s = &w->sh[w->nsh++]; memset(s, 0, sizeof *s);
    snprintf(s->name, sizeof s->name, "%s", name);
    char p[1200]; snprintf(p, sizeof p, "%s\\%s.dxbc", shader_dir, name);
    s->code = read_file(p, &s->size);
    if (!s->code) { why("cannot read", p); return NULL; }
    HRESULT hr;
    switch (type) {
    case 0: hr = ID3D11Device_CreateVertexShader(w->dev, s->code, s->size, NULL, (ID3D11VertexShader **)&s->obj); break;
    case 1: hr = ID3D11Device_CreatePixelShader(w->dev, s->code, s->size, NULL, (ID3D11PixelShader **)&s->obj); break;
    case 2: hr = ID3D11Device_CreateGeometryShader(w->dev, s->code, s->size, NULL, (ID3D11GeometryShader **)&s->obj); break;
    case 3: hr = ID3D11Device_CreateHullShader(w->dev, s->code, s->size, NULL, (ID3D11HullShader **)&s->obj); break;
    case 4: hr = ID3D11Device_CreateDomainShader(w->dev, s->code, s->size, NULL, (ID3D11DomainShader **)&s->obj); break;
    default: hr = ID3D11Device_CreateComputeShader(w->dev, s->code, s->size, NULL, (ID3D11ComputeShader **)&s->obj); break;
    }
    if (FAILED(hr)) { s->obj = NULL; char m[160]; snprintf(m, sizeof m, "hr 0x%lx", (unsigned long)hr); why("shader creation failed", m); return NULL; }
    return s;
}
static ID3D11RenderTargetView *get_rtv(Worker *w, int fmt, int samples) {
    for (int i = 0; i < w->nrt; i++) if (w->rt[i].fmt == fmt && w->rt[i].samples == samples) return w->rt[i].rtv;
    if (w->nrt == 64) return NULL;
    D3D11_TEXTURE2D_DESC d = { 8, 8, 1, 1, (DXGI_FORMAT)fmt, { (UINT)samples, 0 }, D3D11_USAGE_DEFAULT, D3D11_BIND_RENDER_TARGET, 0, 0 };
    ID3D11Texture2D *t = NULL; ID3D11RenderTargetView *v = NULL;
    if (FAILED(ID3D11Device_CreateTexture2D(w->dev, &d, NULL, &t))) return NULL;
    if (FAILED(ID3D11Device_CreateRenderTargetView(w->dev, (ID3D11Resource *)t, NULL, &v))) { ID3D11Texture2D_Release(t); return NULL; }
    w->rt[w->nrt].fmt = fmt; w->rt[w->nrt].samples = samples; w->rt[w->nrt].tex = t; w->rt[w->nrt].rtv = v; w->nrt++;
    return v;
}
static ID3D11DepthStencilView *get_dsv(Worker *w, int fmt, int samples) {
    for (int i = 0; i < w->nds; i++) if (w->ds[i].fmt == fmt && w->ds[i].samples == samples) return w->ds[i].dsv;
    if (w->nds == 16) return NULL;
    D3D11_TEXTURE2D_DESC d = { 8, 8, 1, 1, (DXGI_FORMAT)fmt, { (UINT)samples, 0 }, D3D11_USAGE_DEFAULT, D3D11_BIND_DEPTH_STENCIL, 0, 0 };
    ID3D11Texture2D *t = NULL; ID3D11DepthStencilView *v = NULL;
    if (FAILED(ID3D11Device_CreateTexture2D(w->dev, &d, NULL, &t))) return NULL;
    if (FAILED(ID3D11Device_CreateDepthStencilView(w->dev, (ID3D11Resource *)t, NULL, &v))) { ID3D11Texture2D_Release(t); return NULL; }
    w->ds[w->nds].fmt = fmt; w->ds[w->nds].samples = samples; w->ds[w->nds].tex = t; w->ds[w->nds].dsv = v; w->nds++;
    return v;
}
static ID3D11InputLayout *get_layout(Worker *w, const Shader *vs, const char *spec) {
    char key[1600]; snprintf(key, sizeof key, "%s|%s", vs->name, spec);
    for (int i = 0; i < w->nly; i++) if (!strcmp(w->ly[i].key, key)) return w->ly[i].il;
    if (w->nly == 512) { for (int i = 0; i < w->nly; i++) if (w->ly[i].il) ID3D11InputLayout_Release(w->ly[i].il); w->nly = 0; }
    D3D11_INPUT_ELEMENT_DESC e[32]; char names[32][64]; int n = 0;
    const char *p = spec;
    while (*p && n < 32) {
        int idx, fmt, slot, off, cls, step; char nm[64];
        if (sscanf(p, "%63[^,],%d,%d,%d,%d,%d,%d", nm, &idx, &fmt, &slot, &off, &cls, &step) != 7) break;
        snprintf(names[n], 64, "%s", nm);
        e[n] = (D3D11_INPUT_ELEMENT_DESC){ names[n], (UINT)idx, (DXGI_FORMAT)fmt, (UINT)slot, (UINT)off, (D3D11_INPUT_CLASSIFICATION)cls, (UINT)step };
        n++;
        const char *q = strchr(p, ';'); if (!q) break; p = q + 1;
    }
    ID3D11InputLayout *il = NULL;
    if (n && FAILED(ID3D11Device_CreateInputLayout(w->dev, e, n, vs->code, vs->size, &il))) il = NULL;
    snprintf(w->ly[w->nly].key, sizeof w->ly[w->nly].key, "%s", key); w->ly[w->nly].il = il; w->nly++;
    return il;
}

// ---------------- one plan line ----------------
static volatile LONG nwhy;
static int why(const char *what, const char *name) {   // the first failures, for the log
    if (InterlockedIncrement(&nwhy) <= 8) { fprintf(stderr, "d3d11warm: not drawn: %s %s\n", what, name ? name : ""); fflush(stderr); }
    return 0;
}
static int warm_line(Worker *w, char *line) {
    char *tok[16] = { 0 }; int nt = 0;
    for (char *s = line; *s && nt < 16; ) {   // split at spaces (strtok is not thread-safe)
        while (*s == ' ' || *s == '\r') s++;
        if (!*s) break;
        tok[nt++] = s;
        while (*s && *s != ' ' && *s != '\r') s++;
        if (*s) *s++ = 0;
    }
    if (nt < 2) return 0;
    if (w->nsh > 500) release_cache(w);   // before this line's shaders: a full cache is emptied as a whole
    if (!strcmp(tok[0], "cs")) {   // a compute shader: dispatched once
        Shader *cs = get_shader(w, tok[1], 5);
        if (!cs) return why("compute shader", tok[1]);
        ID3D11DeviceContext_CSSetShader(w->ctx, (ID3D11ComputeShader *)cs->obj, NULL, 0);
        ID3D11DeviceContext_Dispatch(w->ctx, 1, 1, 1);
        ID3D11DeviceContext_CSSetShader(w->ctx, NULL, NULL, 0);
        return 1;
    }
    if (nt < 3) return 0;
    // key=value fields (recorded lines), and the positional layout and strides among the rest
    char *layout = NULL, *strd = NULL; int npos = 0;
    int topo = D3D11_PRIMITIVE_TOPOLOGY_TRIANGLELIST, stencil = 0, a2c = 0, dsvf = 0;
    unsigned sm = 0xffffffffu;
    D3D11_RASTERIZER_DESC rd = { D3D11_FILL_SOLID, D3D11_CULL_BACK, FALSE, 0, 0.0f, 0.0f, TRUE, FALSE, FALSE, FALSE };
    char *gsn = NULL, *hsn = NULL, *dsn = NULL;
    for (int i = 3; i < nt; i++) {
        char *eq = strchr(tok[i], '=');
        if (!eq) { if (npos == 0) layout = tok[i]; else if (npos == 1) strd = tok[i]; npos++; continue; }
        *eq = 0; const char *k = tok[i], *v = eq + 1;
        if (!strcmp(k, "t")) topo = atoi(v);
        else if (!strcmp(k, "rs")) {
            int fm = 3, cm = 3, ccw = 0, clip = 1, bias = 0, msaa = 0, aal = 0;
            sscanf(v, "%d,%d,%d,%d,%d,%d,%d", &fm, &cm, &ccw, &clip, &bias, &msaa, &aal);
            rd.FillMode = fm; rd.CullMode = cm; rd.FrontCounterClockwise = ccw; rd.DepthClipEnable = clip;
            rd.DepthBias = bias ? 1 : 0; rd.MultisampleEnable = msaa; rd.AntialiasedLineEnable = aal;
        }
        else if (!strcmp(k, "st")) stencil = atoi(v);
        else if (!strcmp(k, "a2c")) a2c = atoi(v);
        else if (!strcmp(k, "sm")) sm = (unsigned)strtoul(v, NULL, 16);
        else if (!strcmp(k, "gs")) gsn = (char *)v;
        else if (!strcmp(k, "hs")) hsn = (char *)v;
        else if (!strcmp(k, "ds")) dsn = (char *)v;
        else if (!strcmp(k, "dsvf")) dsvf = atoi(v);
    }
    if (layout && !strcmp(layout, "-")) layout = NULL;
    if (strd && !strcmp(strd, "-")) strd = NULL;
    Shader *vs = get_shader(w, tok[0], 0);
    Shader *ps = strcmp(tok[1], "-") ? get_shader(w, tok[1], 1) : NULL;
    if (!vs) return why("vertex shader", tok[0]);
    if (strcmp(tok[1], "-") && !ps) return why("pixel shader", tok[1]);
    // state: formats/dsv/blend/depth/samples
    char *f[5] = { 0 }; int nf = 0; char *st = tok[2];
    for (char *s = st; nf < 5; ) { f[nf++] = s; char *q = strchr(s, '/'); if (!q) break; *q = 0; s = q + 1; }
    if (nf < 5) return 0;
    int samples = atoi(f[4]); if (samples < 1) samples = 1;
    ID3D11RenderTargetView *rtv[8] = { 0 }; int nrt = 0;
    for (char *s = f[0]; *s && nrt < 8; ) {
        int fmt = atoi(s);
        rtv[nrt] = fmt ? get_rtv(w, fmt, samples) : NULL;
        if (fmt && !rtv[nrt]) return why("render target format", s);
        nrt++;
        char *q = strchr(s, ','); if (!q) break; s = q + 1;
    }
    int dfmt = f[1][0] == 'D' ? DXGI_FORMAT_D32_FLOAT : f[1][0] == 'S' ? DXGI_FORMAT_D24_UNORM_S8_UINT : f[1][0] == 'T' ? DXGI_FORMAT_D32_FLOAT_S8X24_UINT
             : f[1][0] == 'X' ? dsvf : 0;
    ID3D11DepthStencilView *dsv = dfmt ? get_dsv(w, dfmt, samples) : NULL;
    if (dfmt && !dsv) return why("depth format", f[1]);
    D3D11_BLEND_DESC bd = { 0 }; int nb = 0;
    for (char *s = f[2]; *s && nb < 8; ) {
        int en, src, dst, op, sa, da, oa, mask;
        if (sscanf(s, "%d,%d,%d,%d,%d,%d,%d,%d", &en, &src, &dst, &op, &sa, &da, &oa, &mask) != 8) break;
        bd.RenderTarget[nb] = (D3D11_RENDER_TARGET_BLEND_DESC){ en, src, dst, op, sa, da, oa, (UINT8)mask };
        nb++;
        char *q = strchr(s, '|'); if (!q) break; s = q + 1;
    }
    if (!nb) bd.RenderTarget[nb++] = (D3D11_RENDER_TARGET_BLEND_DESC){ 0, 2, 1, 1, 2, 1, 1, 15 };
    bd.IndependentBlendEnable = nb > 1;
    bd.AlphaToCoverageEnable = a2c;
    int den = 0, dwr = 0, dfn = D3D11_COMPARISON_LESS_EQUAL; sscanf(f[3], "%d,%d,%d", &den, &dwr, &dfn);
    D3D11_DEPTH_STENCIL_DESC dd = { den, dwr ? D3D11_DEPTH_WRITE_MASK_ALL : D3D11_DEPTH_WRITE_MASK_ZERO, dfn ? dfn : D3D11_COMPARISON_ALWAYS };
    if (stencil) {
        dd.StencilEnable = TRUE; dd.StencilReadMask = dd.StencilWriteMask = 0xff;
        dd.FrontFace = dd.BackFace = (D3D11_DEPTH_STENCILOP_DESC){ D3D11_STENCIL_OP_KEEP, D3D11_STENCIL_OP_KEEP, D3D11_STENCIL_OP_KEEP, D3D11_COMPARISON_ALWAYS };
    }
    ID3D11BlendState *bs = NULL; ID3D11DepthStencilState *ds = NULL; ID3D11RasterizerState *rs = NULL;
    if (FAILED(ID3D11Device_CreateBlendState(w->dev, &bd, &bs))) return why("blend state", f[2]);
    if (FAILED(ID3D11Device_CreateDepthStencilState(w->dev, &dd, &ds))) { ID3D11BlendState_Release(bs); return 0; }
    if (FAILED(ID3D11Device_CreateRasterizerState(w->dev, &rd, &rs))) rs = NULL;
    Shader *gs = gsn ? get_shader(w, gsn, 2) : NULL, *hs = hsn ? get_shader(w, hsn, 3) : NULL, *dsh = dsn ? get_shader(w, dsn, 4) : NULL;
    ID3D11InputLayout *il = layout ? get_layout(w, vs, layout) : NULL;
    UINT strides[16] = { 0 }, offs[16] = { 0 }; ID3D11Buffer *vbs[16]; int ns = 0;
    if (strd) for (char *s = strd; *s && ns < 16; ) { strides[ns] = (UINT)atoi(s); vbs[ns] = w->vb; ns++; char *q = strchr(s, ','); if (!q) break; s = q + 1; }

    ID3D11DeviceContext *c = w->ctx;
    ID3D11DeviceContext_OMSetRenderTargets(c, nrt, rtv, dsv);
    ID3D11DeviceContext_OMSetBlendState(c, bs, NULL, sm);
    ID3D11DeviceContext_OMSetDepthStencilState(c, ds, 0);
    ID3D11DeviceContext_RSSetState(c, rs);
    ID3D11DeviceContext_IASetInputLayout(c, il);
    ID3D11DeviceContext_IASetPrimitiveTopology(c, topo);
    ID3D11DeviceContext_GSSetShader(c, gs ? (ID3D11GeometryShader *)gs->obj : NULL, NULL, 0);
    ID3D11DeviceContext_HSSetShader(c, hs ? (ID3D11HullShader *)hs->obj : NULL, NULL, 0);
    ID3D11DeviceContext_DSSetShader(c, dsh ? (ID3D11DomainShader *)dsh->obj : NULL, NULL, 0);
    if (ns) ID3D11DeviceContext_IASetVertexBuffers(c, 0, ns, vbs, strides, offs);
    ID3D11DeviceContext_VSSetShader(c, (ID3D11VertexShader *)vs->obj, NULL, 0);
    ID3D11DeviceContext_PSSetShader(c, ps ? (ID3D11PixelShader *)ps->obj : NULL, NULL, 0);
    ID3D11DeviceContext_Draw(c, 3, 0);
    ID3D11BlendState_Release(bs); ID3D11DepthStencilState_Release(ds); if (rs) ID3D11RasterizerState_Release(rs);
    return 1;
}

// A device keeps every pipeline it made for as long as it lives (DXVK, and the driver's in-memory cache): each worker
// makes a new one every DEVICE_LINES combinations, so the warm-up's memory stays flat. What was compiled stays in
// Metal's cache on disk.
#define DEVICE_LINES 4096
static int open_device(Worker *w) {
    // the feature levels a Unity 2018 D3D11 player asks for: DXVK enables device features by the level it gets
    const D3D_FEATURE_LEVEL fl[] = { D3D_FEATURE_LEVEL_11_1, D3D_FEATURE_LEVEL_11_0, D3D_FEATURE_LEVEL_10_1, D3D_FEATURE_LEVEL_10_0 };
    if (FAILED(create_device(NULL, D3D_DRIVER_TYPE_HARDWARE, NULL, 0, fl, 4, D3D11_SDK_VERSION, &w->dev, NULL, &w->ctx))) {
        fprintf(stderr, "d3d11warm: D3D11CreateDevice failed\n"); return 0;
    }
    D3D11_BUFFER_DESC bdsc = { 1 << 16, D3D11_USAGE_DEFAULT, D3D11_BIND_VERTEX_BUFFER, 0, 0, 0 };
    ID3D11Device_CreateBuffer(w->dev, &bdsc, NULL, &w->vb);
    D3D11_QUERY_DESC qd = { D3D11_QUERY_EVENT, 0 };
    if (FAILED(ID3D11Device_CreateQuery(w->dev, &qd, &w->q))) { fprintf(stderr, "d3d11warm: CreateQuery failed\n"); return 0; }
    D3D11_VIEWPORT vp = { 0, 0, 8, 8, 0, 1 };
    ID3D11DeviceContext_RSSetViewports(w->ctx, 1, &vp);
    return 1;
}
static void close_device(Worker *w) {
    release_cache(w);
    for (int i = 0; i < w->nrt; i++) { ID3D11RenderTargetView_Release(w->rt[i].rtv); ID3D11Texture2D_Release(w->rt[i].tex); }
    for (int i = 0; i < w->nds; i++) { ID3D11DepthStencilView_Release(w->ds[i].dsv); ID3D11Texture2D_Release(w->ds[i].tex); }
    w->nrt = w->nds = 0;
    if (w->vb) ID3D11Buffer_Release(w->vb);
    if (w->q) ID3D11Query_Release(w->q);
    ID3D11DeviceContext_ClearState(w->ctx);
    ID3D11DeviceContext_Release(w->ctx); ID3D11Device_Release(w->dev);
    w->vb = NULL; w->q = NULL; w->ctx = NULL; w->dev = NULL;
}
static DWORD WINAPI worker(void *arg) {
    Worker *w = calloc(1, sizeof *w);
    if (!open_device(w)) return 1;
    long since = 0;
    for (;;) {
        if (since >= DEVICE_LINES) { close_device(w); if (!open_device(w)) return 1; since = 0; }
        since += CHUNK;
        long start = (long)InterlockedIncrement(&next_chunk) - 1; start *= CHUNK;
        if (start >= nlines) break;
        long end = start + CHUNK < nlines ? start + CHUNK : nlines;
        long failed = 0;
        for (long i = start; i < end; i++) if (!warm_line(w, lines[i])) failed++;
        // wait until the device's own thread has compiled this chunk: an event query after its last draw. The
        // progress then counts compiled combinations, and the recorded commands do not pile up.
        ID3D11DeviceContext_End(w->ctx, (ID3D11Asynchronous *)w->q);
        ID3D11DeviceContext_Flush(w->ctx);
        BOOL ok = FALSE;
        while (ID3D11DeviceContext_GetData(w->ctx, (ID3D11Asynchronous *)w->q, &ok, sizeof ok, 0) != S_OK) Sleep(2);
        InterlockedExchangeAdd(&failed_lines, failed);
        InterlockedExchangeAdd(&done_lines, end - start);
    }
    close_device(w);
    return 0;
}

// WarmMain("<shader dir> <plan file> [threads]")
__declspec(dllexport) int WarmMain(const char *args) {
    char plan[1024] = ""; int nthreads = 8;
    if (!args || sscanf(args, "%1023s %1023s %d", shader_dir, plan, &nthreads) < 2) { fprintf(stderr, "d3d11warm: WarmMain(\"<shader dir> <plan> [threads]\")\n"); return 2; }
    HMODULE d3d = LoadLibraryA("d3d11.dll");
    create_device = d3d ? (PFN_CREATE)GetProcAddress(d3d, "D3D11CreateDevice") : NULL;
    if (!create_device) { fprintf(stderr, "d3d11warm: no d3d11.dll\n"); return 2; }
    char *text = read_file(plan, NULL);
    if (!text) { fprintf(stderr, "d3d11warm: cannot read %s\n", plan); return 2; }
    long cap = 1024;
    lines = malloc(cap * sizeof *lines);
    for (char *s = text; *s; ) {
        char *e = strchr(s, '\n'); if (e) *e = 0;
        if (*s && *s != '#') { if (nlines == cap) { cap *= 2; lines = realloc(lines, cap * sizeof *lines); } lines[nlines++] = s; }
        if (!e) break;
        s = e + 1;
    }
    if (nthreads < 1) nthreads = 1;
    if (nthreads > 64) nthreads = 64;
    HANDLE t[64];
    for (int i = 0; i < nthreads; i++) t[i] = CreateThread(NULL, 0, worker, NULL, 0, NULL);
    LONG last = -1;
    for (;;) {
        DWORD r = WaitForMultipleObjects(nthreads, t, TRUE, 500);
        LONG d = done_lines;
        if (d != last) { printf("RT-PROGRESS %ld %ld\n", (long)d, nlines); fflush(stdout); last = d; }
        if (r != WAIT_TIMEOUT) break;
    }
    printf("d3d11warm: %ld combinations, %ld not drawn (a shader or state could not be made)\n", nlines, (long)failed_lines);
    fflush(stdout);
    return 0;
}
