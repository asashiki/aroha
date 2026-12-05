// Aroha VTInterp — VapourSynth plugin: 2x frame interpolation with Apple's VideoToolbox frame processor
// (VTLowLatencyFrameInterpolation, macOS 26+). Input YUV420P8, output YUV420P8 at twice the frame rate.
// Frame props on output: _ArohaSynth (1 = interpolated), _ArohaMs (processor time), _ArohaReason.
#import <Foundation/Foundation.h>
#import <VideoToolbox/VideoToolbox.h>
#include <mach/mach_time.h>
#include "VapourSynth4.h"

typedef struct {
    VSNode *node; VSVideoInfo vi; int w, h;
    VTFrameProcessor *proc; CVPixelBufferPoolRef inPool, outPool;
    double sceneThresh;
} Ctx;

static double now_ms(void){ static mach_timebase_info_data_t tb; if(!tb.denom) mach_timebase_info(&tb); return (double)mach_absolute_time()*tb.numer/tb.denom/1e6; }

static CVPixelBufferRef toNV12(Ctx *d, const VSFrame *f, const VSAPI *api) {
    CVPixelBufferRef pb = NULL; CVPixelBufferPoolCreatePixelBuffer(NULL, d->inPool, &pb); if (!pb) return NULL;
    CVPixelBufferLockBaseAddress(pb, 0);
    uint8_t *y = CVPixelBufferGetBaseAddressOfPlane(pb, 0); size_t ys = CVPixelBufferGetBytesPerRowOfPlane(pb, 0);
    uint8_t *uv = CVPixelBufferGetBaseAddressOfPlane(pb, 1); size_t uvs = CVPixelBufferGetBytesPerRowOfPlane(pb, 1);
    const uint8_t *sy = api->getReadPtr(f, 0); ptrdiff_t sys = api->getStride(f, 0);
    for (int r = 0; r < d->h; r++) memcpy(y + r*ys, sy + r*sys, d->w);
    const uint8_t *su = api->getReadPtr(f, 1), *sv = api->getReadPtr(f, 2); ptrdiff_t ss = api->getStride(f, 1);
    int cw = d->w/2, ch = d->h/2;
    for (int r = 0; r < ch; r++) { uint8_t *o = uv + r*uvs; const uint8_t *u = su + r*ss, *v = sv + r*ss;
        for (int c = 0; c < cw; c++) { o[2*c] = u[c]; o[2*c+1] = v[c]; } }
    CVPixelBufferUnlockBaseAddress(pb, 0);
    return pb;
}

static void fromNV12(Ctx *d, CVPixelBufferRef pb, VSFrame *f, const VSAPI *api) {
    CVPixelBufferLockBaseAddress(pb, kCVPixelBufferLock_ReadOnly);
    const uint8_t *y = CVPixelBufferGetBaseAddressOfPlane(pb, 0); size_t ys = CVPixelBufferGetBytesPerRowOfPlane(pb, 0);
    const uint8_t *uv = CVPixelBufferGetBaseAddressOfPlane(pb, 1); size_t uvs = CVPixelBufferGetBytesPerRowOfPlane(pb, 1);
    uint8_t *dy = api->getWritePtr(f, 0); ptrdiff_t dys = api->getStride(f, 0);
    for (int r = 0; r < d->h; r++) memcpy(dy + r*dys, y + r*ys, d->w);
    uint8_t *du = api->getWritePtr(f, 1), *dv = api->getWritePtr(f, 2); ptrdiff_t ds = api->getStride(f, 1);
    int cw = d->w/2, ch = d->h/2;
    for (int r = 0; r < ch; r++) { const uint8_t *i = uv + r*uvs; uint8_t *u = du + r*ds, *v = dv + r*ds;
        for (int c = 0; c < cw; c++) { u[c] = i[2*c]; v[c] = i[2*c+1]; } }
    CVPixelBufferUnlockBaseAddress(pb, kCVPixelBufferLock_ReadOnly);
}

// Mean absolute luma difference on a sparse grid (0..255) — cheap scene-cut guard.
static double lumaDiff(Ctx *d, const VSFrame *a, const VSFrame *b, const VSAPI *api) {
    const uint8_t *pa = api->getReadPtr(a, 0), *pb = api->getReadPtr(b, 0); ptrdiff_t s = api->getStride(a, 0);
    long sum = 0, n = 0;
    for (int r = 0; r < d->h; r += 16) for (int c = 0; c < d->w; c += 16) { sum += abs(pa[r*s+c] - pb[r*s+c]); n++; }
    return n ? (double)sum / n : 0;
}

static const VSFrame *VS_CC getFrame(int n, int ar, void *inst, void **fd, VSFrameContext *fc, VSCore *core, const VSAPI *api) {
    Ctx *d = inst; int s = n / 2; int last = d->vi.numFrames / 2 - 1;
    if (ar == arInitial) {
        api->requestFrameFilter(s, d->node, fc);
        if ((n & 1) && s < last) api->requestFrameFilter(s + 1, d->node, fc);
        return NULL;
    }
    if (ar != arAllFramesReady) return NULL;
    const VSFrame *a = api->getFrameFilter(s, d->node, fc);
    const char *reason = NULL;
    if (!(n & 1)) reason = "source";
    else if (s >= last) reason = "end";
    const VSFrame *b = reason ? NULL : api->getFrameFilter(s + 1, d->node, fc);
    if (b && lumaDiff(d, a, b, api) > d->sceneThresh) reason = "scene";
    VSFrame *out;
    double ms = 0;
    if (reason) {
        out = api->copyFrame(a, core);
    } else {
        out = api->newVideoFrame(&d->vi.format, d->w, d->h, a, core);
        CVPixelBufferRef pa = toNV12(d, a, api), pbuf = toNV12(d, b, api), po = NULL;
        CVPixelBufferPoolCreatePixelBuffer(NULL, d->outPool, &po);
        BOOL ok = NO; NSError *err = nil;
        if (pa && pbuf && po) @autoreleasepool {
            CMTime t0 = CMTimeMake((int64_t)s * d->vi.fpsDen * 2, (int32_t)d->vi.fpsNum);
            CMTime t1 = CMTimeMake((int64_t)(s+1) * d->vi.fpsDen * 2, (int32_t)d->vi.fpsNum);
            CMTime tm = CMTimeMake((int64_t)(2*s+1) * d->vi.fpsDen, (int32_t)d->vi.fpsNum);
            VTFrameProcessorFrame *fa = [[VTFrameProcessorFrame alloc] initWithBuffer:pa presentationTimeStamp:t0];
            VTFrameProcessorFrame *fb = [[VTFrameProcessorFrame alloc] initWithBuffer:pbuf presentationTimeStamp:t1];
            VTFrameProcessorFrame *fo = [[VTFrameProcessorFrame alloc] initWithBuffer:po presentationTimeStamp:tm];
            VTLowLatencyFrameInterpolationParameters *p = [[VTLowLatencyFrameInterpolationParameters alloc]
                initWithSourceFrame:fb previousFrame:fa interpolationPhase:@[@0.5f] destinationFrames:@[fo]];
            double t = now_ms();
            @synchronized (d->proc) { ok = p && [d->proc processWithParameters:p error:&err]; }
            ms = now_ms() - t;
        }
        if (ok) fromNV12(d, po, out, api);
        else { api->freeFrame(out); out = api->copyFrame(a, core); reason = "error"; }
        if (pa) CVPixelBufferRelease(pa); if (pbuf) CVPixelBufferRelease(pbuf); if (po) CVPixelBufferRelease(po);
    }
    VSMap *props = api->getFramePropertiesRW(out);
    api->mapSetInt(props, "_DurationNum", d->vi.fpsDen, maReplace);
    api->mapSetInt(props, "_DurationDen", d->vi.fpsNum, maReplace);
    api->mapSetInt(props, "_ArohaSynth", reason ? 0 : 1, maReplace);
    api->mapSetFloat(props, "_ArohaMs", ms, maReplace);
    api->mapSetData(props, "_ArohaReason", reason ? reason : "synth", -1, dtUtf8, maReplace);
    api->freeFrame(a); if (b) api->freeFrame(b);
    return out;
}

static void VS_CC freeCtx(void *inst, VSCore *core, const VSAPI *api) {
    Ctx *d = inst; api->freeNode(d->node);
    if (d->proc) [d->proc endSession];
    d->proc = nil;
    if (d->inPool) CVPixelBufferPoolRelease(d->inPool); if (d->outPool) CVPixelBufferPoolRelease(d->outPool);
    free(d);
}

static void VS_CC create(const VSMap *in, VSMap *out, void *ud, VSCore *core, const VSAPI *api) {
    Ctx tmp = {0}; int err;
    tmp.node = api->mapGetNode(in, "clip", 0, NULL);
    const VSVideoInfo *vi = api->getVideoInfo(tmp.node);
    tmp.sceneThresh = api->mapGetFloat(in, "scene", 0, &err); if (err) tmp.sceneThresh = 40;
    if (vi->format.colorFamily != cfYUV || vi->format.bitsPerSample != 8 || vi->format.subSamplingW != 1 || vi->format.subSamplingH != 1) {
        api->mapSetError(out, "VTInterp: 只接受 YUV420P8"); api->freeNode(tmp.node); return; }
    if (!vi->fpsNum || !vi->numFrames) { api->mapSetError(out, "VTInterp: 需要恒定帧率与已知帧数"); api->freeNode(tmp.node); return; }
    if (!VTLowLatencyFrameInterpolationConfiguration.isSupported) { api->mapSetError(out, "VTInterp: 本机不支持系统补帧"); api->freeNode(tmp.node); return; }
    tmp.w = vi->width; tmp.h = vi->height;
    VTLowLatencyFrameInterpolationConfiguration *cfg = [[VTLowLatencyFrameInterpolationConfiguration alloc]
        initWithFrameWidth:tmp.w frameHeight:tmp.h numberOfInterpolatedFrames:1];
    NSError *e = nil; tmp.proc = [VTFrameProcessor new];
    if (!cfg || ![tmp.proc startSessionWithConfiguration:cfg error:&e]) {
        api->mapSetError(out, "VTInterp: 系统补帧初始化失败（分辨率可能超出上限）"); api->freeNode(tmp.node); return; }
    CVPixelBufferPoolCreate(NULL, NULL, (__bridge CFDictionaryRef)cfg.sourcePixelBufferAttributes, &tmp.inPool);
    CVPixelBufferPoolCreate(NULL, NULL, (__bridge CFDictionaryRef)cfg.destinationPixelBufferAttributes, &tmp.outPool);
    tmp.vi = *vi; tmp.vi.numFrames = vi->numFrames * 2;
    int64_t num = vi->fpsNum * 2, den = vi->fpsDen; tmp.vi.fpsNum = num; tmp.vi.fpsDen = den;
    Ctx *d = calloc(1, sizeof(Ctx)); *d = tmp;
    VSFilterDependency deps[] = {{d->node, rpGeneral}};
    api->createVideoFilter(out, "VTInterp", &d->vi, getFrame, freeCtx, fmParallelRequests, deps, 1, d, core);
}

VS_EXTERNAL_API(void) VapourSynthPluginInit2(VSPlugin *plugin, const VSPLUGINAPI *vspapi) {
    vspapi->configPlugin("win.aroha.vtinterp", "aroha", "Aroha VideoToolbox 2x interpolation", VS_MAKE_VERSION(1, 0), VAPOURSYNTH_API_VERSION, 0, plugin);
    vspapi->registerFunction("VTInterp", "clip:vnode;scene:float:opt;", "clip:vnode;", create, NULL, plugin);
}
