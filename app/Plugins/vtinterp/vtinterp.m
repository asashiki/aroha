// Aroha VTInterp — VapourSynth plugin: frame interpolation with Apple's VideoToolbox frame processors.
//   aroha.VTInterp(clip, fps_num, fps_den, scene=40)
// Output rate = fps_num/fps_den (e.g. display refresh). Exact 2x / 4x use VTLowLatencyFrameInterpolation,
// any other ratio (24→60 = 2.5x) uses VTFrameRateConversion. All in-between frames of one source pair are
// produced in a single processor call and cached. Input / output: YUV420P8.
// Frame props: _ArohaSynth (1 = interpolated), _ArohaMs (processor time of the pair, on its first output), _ArohaReason.
#import <Foundation/Foundation.h>
#import <VideoToolbox/VideoToolbox.h>
#include <mach/mach_time.h>
#include "VapourSynth4.h"

typedef struct {
    VSNode *node; VSVideoInfo vi; int w, h;
    int64_t sn, sd, on, od;          // source / output fps
    int srcFrames;
    BOOL lowLatency;
    VTFrameProcessor *proc; CVPixelBufferPoolRef inPool, outPool;
    // Frame-rate conversion wants 64RGBAHalf: NV12 ⇄ RGhA through VTPixelTransferSession (hardware).
    BOOL needsRGB; VTPixelTransferSessionRef toRGB, toYUV; CVPixelBufferPoolRef nv12Pool;
    double sceneThresh;
    // cache: results for source pair `cachePair`
    int cachePair; NSMutableArray *cacheOut; NSMutableArray<NSNumber *> *cacheK; double cacheMs; BOOL cacheReported;
    NSLock *lock;
} Ctx;

static double now_ms(void){ static mach_timebase_info_data_t tb; if(!tb.denom) mach_timebase_info(&tb); return (double)mach_absolute_time()*tb.numer/tb.denom/1e6; }

// Source position of output frame k, as integer part s and fraction f.
static void srcPos(Ctx *d, int64_t k, int *s, double *f) {
    // x = k * (od/on) * (sn/sd) = k*od*sn / (on*sd)
    __int128 num = (__int128)k * d->od * d->sn, den = (__int128)d->on * d->sd;
    *s = (int)(num / den);
    *f = (double)(num % den) / (double)den;
}

static CVPixelBufferRef toNV12(Ctx *d, const VSFrame *f, const VSAPI *api) {
    CVPixelBufferRef pb = NULL; CVPixelBufferPoolCreatePixelBuffer(NULL, d->needsRGB ? d->nv12Pool : d->inPool, &pb); if (!pb) return NULL;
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
    if (!d->needsRGB) return pb;
    CVPixelBufferRef rgb = NULL; CVPixelBufferPoolCreatePixelBuffer(NULL, d->inPool, &rgb);
    if (!rgb || VTPixelTransferSessionTransferImage(d->toRGB, pb, rgb) != noErr) { CVPixelBufferRelease(pb); if (rgb) CVPixelBufferRelease(rgb); return NULL; }
    CVPixelBufferRelease(pb);
    return rgb;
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

// Interpolate every output frame that falls strictly inside source pair (s, s+1). Returns NO on failure.
static BOOL fillPair(Ctx *d, int s, const VSFrame *a, const VSFrame *b, const VSAPI *api) {
    [d->cacheOut removeAllObjects]; [d->cacheK removeAllObjects]; d->cachePair = s; d->cacheMs = 0; d->cacheReported = NO;
    NSMutableArray<NSNumber *> *phases = [NSMutableArray array];
    // first output index whose source position is > s
    int64_t k = (int64_t)(((__int128)s * d->on * d->sd) / ((__int128)d->od * d->sn));
    for (;; k++) { int ss; double f; srcPos(d, k, &ss, &f); if (ss < s || (ss == s && f == 0)) continue; if (ss > s) break;
        [phases addObject:@((float)f)]; [d->cacheK addObject:@(k)]; }
    if (phases.count == 0) return YES;
    double tc = now_ms();
    CVPixelBufferRef pa = toNV12(d, a, api), pb = toNV12(d, b, api);
    double convIn = now_ms() - tc;
    NSMutableArray *dst = [NSMutableArray array];
    BOOL ok = pa && pb;
    for (NSUInteger i = 0; ok && i < phases.count; i++) {
        CVPixelBufferRef o = NULL; CVPixelBufferPoolCreatePixelBuffer(NULL, d->outPool, &o); if (!o) { ok = NO; break; }
        [d->cacheOut addObject:(__bridge_transfer id)o];
        CMTime t = CMTimeMakeWithSeconds((s + phases[i].doubleValue) * d->sd / (double)d->sn, 240000);
        [dst addObject:[[VTFrameProcessorFrame alloc] initWithBuffer:o presentationTimeStamp:t]];
    }
    if (ok) {
        CMTime ta = CMTimeMakeWithSeconds(s * d->sd / (double)d->sn, 240000), tb = CMTimeMakeWithSeconds((s + 1) * d->sd / (double)d->sn, 240000);
        VTFrameProcessorFrame *fa = [[VTFrameProcessorFrame alloc] initWithBuffer:pa presentationTimeStamp:ta];
        VTFrameProcessorFrame *fb = [[VTFrameProcessorFrame alloc] initWithBuffer:pb presentationTimeStamp:tb];
        id<VTFrameProcessorParameters> p = d->lowLatency
            ? [[VTLowLatencyFrameInterpolationParameters alloc] initWithSourceFrame:fb previousFrame:fa interpolationPhase:phases destinationFrames:dst]
            : [[VTFrameRateConversionParameters alloc] initWithSourceFrame:fa nextFrame:fb opticalFlow:nil interpolationPhase:phases
                                                            submissionMode:VTFrameRateConversionParametersSubmissionModeSequential destinationFrames:dst];
        NSError *err = nil; double t0 = now_ms();
        ok = p && [d->proc processWithParameters:p error:&err];
        if (ok && d->needsRGB) {
            for (NSUInteger i = 0; ok && i < d->cacheOut.count; i++) {
                CVPixelBufferRef y = NULL; CVPixelBufferPoolCreatePixelBuffer(NULL, d->nv12Pool, &y);
                ok = y && VTPixelTransferSessionTransferImage(d->toYUV, (__bridge CVPixelBufferRef)d->cacheOut[i], y) == noErr;
                if (y) d->cacheOut[i] = (__bridge_transfer id)y;
            }
        }
        d->cacheMs = now_ms() - t0 + convIn;
    }
    if (pa) CVPixelBufferRelease(pa); if (pb) CVPixelBufferRelease(pb);
    if (!ok) { [d->cacheOut removeAllObjects]; [d->cacheK removeAllObjects]; d->cachePair = -1; }
    return ok;
}

static const VSFrame *VS_CC getFrame(int n, int ar, void *inst, void **fd, VSFrameContext *fc, VSCore *core, const VSAPI *api) {
    Ctx *d = inst; int s; double f; srcPos(d, n, &s, &f);
    int last = d->srcFrames - 1;
    if (s > last) s = last;
    if (ar == arInitial) {
        api->requestFrameFilter(s, d->node, fc);
        if (f > 0 && s < last) api->requestFrameFilter(s + 1, d->node, fc);
        return NULL;
    }
    if (ar != arAllFramesReady) return NULL;
    const VSFrame *a = api->getFrameFilter(s, d->node, fc);
    const VSFrame *b = (f > 0 && s < last) ? api->getFrameFilter(s + 1, d->node, fc) : NULL;
    const char *reason = NULL; double ms = 0; VSFrame *out = NULL;
    if (f == 0) reason = "source";
    else if (!b) reason = "end";
    else if (f > 0 && lumaDiff(d, a, b, api) > d->sceneThresh) reason = "scene";
    if (reason) {
        out = api->copyFrame((reason[0] == 's' && reason[1] == 'c' && f >= 0.5) ? b : a, core);
    } else {
        [d->lock lock];
        BOOL ok = YES;
        if (d->cachePair != s) ok = fillPair(d, s, a, b, api);
        NSUInteger idx = ok ? [d->cacheK indexOfObject:@(n)] : NSNotFound;
        if (idx != NSNotFound) {
            out = api->newVideoFrame(&d->vi.format, d->w, d->h, a, core);
            fromNV12(d, (__bridge CVPixelBufferRef)d->cacheOut[idx], out, api);
            if (!d->cacheReported) { ms = d->cacheMs; d->cacheReported = YES; }
        } else { out = api->copyFrame(a, core); reason = "error"; }
        [d->lock unlock];
    }
    VSMap *props = api->getFramePropertiesRW(out);
    api->mapSetInt(props, "_DurationNum", d->od, maReplace);
    api->mapSetInt(props, "_DurationDen", d->on, maReplace);
    api->mapSetInt(props, "_ArohaSynth", reason ? 0 : 1, maReplace);
    api->mapSetFloat(props, "_ArohaMs", ms, maReplace);
    api->mapSetData(props, "_ArohaReason", reason ? reason : "synth", -1, dtUtf8, maReplace);
    api->freeFrame(a); if (b) api->freeFrame(b);
    return out;
}

static void VS_CC freeCtx(void *inst, VSCore *core, const VSAPI *api) {
    Ctx *d = inst; api->freeNode(d->node);
    if (d->proc) [d->proc endSession];
    d->proc = nil; d->cacheOut = nil; d->cacheK = nil; d->lock = nil;
    if (d->inPool) CVPixelBufferPoolRelease(d->inPool); if (d->outPool) CVPixelBufferPoolRelease(d->outPool);
    if (d->nv12Pool) CVPixelBufferPoolRelease(d->nv12Pool);
    if (d->toRGB) { VTPixelTransferSessionInvalidate(d->toRGB); CFRelease(d->toRGB); }
    if (d->toYUV) { VTPixelTransferSessionInvalidate(d->toYUV); CFRelease(d->toYUV); }
    free(d);
}

static void VS_CC create(const VSMap *in, VSMap *out, void *ud, VSCore *core, const VSAPI *api) {
    int err; VSNode *node = api->mapGetNode(in, "clip", 0, NULL);
    const VSVideoInfo *vi = api->getVideoInfo(node);
    #define FAIL(msg) do { api->mapSetError(out, "VTInterp: " msg); api->freeNode(node); return; } while (0)
    if (vi->format.colorFamily != cfYUV || vi->format.bitsPerSample != 8 || vi->format.subSamplingW != 1 || vi->format.subSamplingH != 1) FAIL("只接受 YUV420P8");
    if (!vi->fpsNum || !vi->numFrames) FAIL("需要恒定帧率与已知帧数");
    int64_t on = api->mapGetInt(in, "fps_num", 0, &err); if (err) on = vi->fpsNum * 2;
    int64_t od = api->mapGetInt(in, "fps_den", 0, &err); if (err) od = vi->fpsDen;
    double ratio = (double)on * vi->fpsDen / ((double)od * vi->fpsNum);
    if (ratio < 1.01) FAIL("目标帧率不高于片源，无需补帧");
    BOOL lowLatency = fabs(ratio - 2) < 1e-6 || fabs(ratio - 4) < 1e-6;
    id<VTFrameProcessorConfiguration> cfg = nil;
    if (lowLatency) {
        if (!VTLowLatencyFrameInterpolationConfiguration.isSupported) FAIL("本机不支持系统补帧（低延迟档）");
        cfg = [[VTLowLatencyFrameInterpolationConfiguration alloc] initWithFrameWidth:vi->width frameHeight:vi->height
                                                     numberOfInterpolatedFrames:(NSInteger)llround(ratio) - 1];
    } else {
        if (!VTFrameRateConversionConfiguration.isSupported) FAIL("本机不支持系统补帧（帧率转换）");
        cfg = [[VTFrameRateConversionConfiguration alloc] initWithFrameWidth:vi->width frameHeight:vi->height usePrecomputedFlow:NO
                   qualityPrioritization:VTFrameRateConversionConfigurationQualityPrioritizationNormal
                   revision:VTFrameRateConversionConfiguration.defaultRevision];
    }
    VTFrameProcessor *proc = [VTFrameProcessor new]; NSError *e = nil;
    if (!cfg || ![proc startSessionWithConfiguration:cfg error:&e]) FAIL("系统补帧初始化失败（分辨率可能超出上限）");
    Ctx *d = calloc(1, sizeof(Ctx));
    d->node = node; d->w = vi->width; d->h = vi->height; d->proc = proc; d->lowLatency = lowLatency;
    d->sn = vi->fpsNum; d->sd = vi->fpsDen; d->on = on; d->od = od; d->srcFrames = vi->numFrames;
    d->sceneThresh = api->mapGetFloat(in, "scene", 0, &err); if (err) d->sceneThresh = 40;
    d->cachePair = -1; d->cacheOut = [NSMutableArray array]; d->cacheK = [NSMutableArray array]; d->lock = [NSLock new];
    CVPixelBufferPoolCreate(NULL, NULL, (__bridge CFDictionaryRef)[(id)cfg sourcePixelBufferAttributes], &d->inPool);
    CVPixelBufferPoolCreate(NULL, NULL, (__bridge CFDictionaryRef)[(id)cfg destinationPixelBufferAttributes], &d->outPool);
    NSDictionary *sa = [(id)cfg sourcePixelBufferAttributes];
    d->needsRGB = [sa[(id)kCVPixelBufferPixelFormatTypeKey] isKindOfClass:NSArray.class]
        ? ![[sa[(id)kCVPixelBufferPixelFormatTypeKey] firstObject] isEqual:@(kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange)]
        : ![sa[(id)kCVPixelBufferPixelFormatTypeKey] isEqual:@(kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange)];
    if (d->needsRGB) {
        NSDictionary *nv = @{(id)kCVPixelBufferPixelFormatTypeKey: @(kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange),
                             (id)kCVPixelBufferWidthKey: @(d->w), (id)kCVPixelBufferHeightKey: @(d->h),
                             (id)kCVPixelBufferIOSurfacePropertiesKey: @{}};
        CVPixelBufferPoolCreate(NULL, NULL, (__bridge CFDictionaryRef)nv, &d->nv12Pool);
        VTPixelTransferSessionCreate(NULL, &d->toRGB); VTPixelTransferSessionCreate(NULL, &d->toYUV);
    }
    d->vi = *vi; d->vi.fpsNum = on; d->vi.fpsDen = od;
    d->vi.numFrames = (int)(((__int128)vi->numFrames * on * vi->fpsDen) / ((__int128)od * vi->fpsNum));
    VSFilterDependency deps[] = {{d->node, rpGeneral}};
    api->createVideoFilter(out, "VTInterp", &d->vi, getFrame, freeCtx, fmParallelRequests, deps, 1, d, core);
}

VS_EXTERNAL_API(void) VapourSynthPluginInit2(VSPlugin *plugin, const VSPLUGINAPI *vspapi) {
    vspapi->configPlugin("win.aroha.vtinterp", "aroha", "Aroha VideoToolbox frame interpolation", VS_MAKE_VERSION(2, 0), VAPOURSYNTH_API_VERSION, 0, plugin);
    vspapi->registerFunction("VTInterp", "clip:vnode;fps_num:int:opt;fps_den:int:opt;scene:float:opt;", "clip:vnode;", create, NULL, plugin);
}
