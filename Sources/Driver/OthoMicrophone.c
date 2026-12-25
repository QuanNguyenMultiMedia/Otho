// The microphone other apps see. Two devices share one second of sound: Otho plays the cleaned voice to a hidden one, and
// "Otho Microphone" gives it to whoever listens. Nothing here changes the sound, keeps it or sends it anywhere.
//
// "Otho Microphone" is there only while Otho is well. When Otho quits, crashes or hangs it goes, like a microphone that is
// unplugged, and apps move to the Mac's own input by themselves. A dead microphone in the middle of a call is the one thing
// that may not happen.
#include <CoreAudio/AudioServerPlugIn.h>
#include <dispatch/dispatch.h>
#include <mach/mach_time.h>
#include <pthread.h>
#include <stdatomic.h>

enum { kPlugIn = kAudioObjectPlugInObject, kMic = 2, kMicStream = 3, kFeed = 4, kFeedStream = 5 };
#define kMicUID CFSTR("com.quan.tonal.microphone")
#define kFeedUID CFSTR("com.quan.tonal.microphone.feed")
#define kRate 48000.0
#define kFrames 65536  // a power of two
#define kPeriod 16384

static pthread_mutex_t gLock = PTHREAD_MUTEX_INITIALIZER;
static UInt32 gRunningMic, gRunningFeed;
static _Atomic UInt64 gAnchor;
static Float64 gTicksPerPeriod;
static Float32 gRing[kFrames];
static _Atomic SInt64 gWrittenFrom, gWrittenTo;
static AudioServerPlugInHostRef gHost;

// Otho sets this on the hidden device once a second: a number while it is well, or nothing when it leaves.
#define kPropertyReady 'redy'
#define kSilentTooLong 0.5  // seconds without a word from Otho in the middle of its sound
#define kNeverStarted 5.0   // seconds an app may listen before Otho's first sound: some microphones are slow to open
#define kNoSign 3.5         // seconds without a sign of life
static Boolean gPresent;           // under gLock, as all of these
static SInt32 gReady, gFailed;     // the number Otho gave, and the one under which it failed: it counts on to come back
static UInt64 gSignAt, gListenedAt;
static _Atomic UInt64 gWroteAt;
static Float64 gTicksPerSecond;
static dispatch_source_t gTimer;

static void Check(void);
static Boolean IsPresent(void);
static HRESULT QueryInterface(void *self, REFIID iid, LPVOID *out);
static ULONG AddRef(void *self) { return 1; }
static ULONG Release(void *self) { return 1; }

#pragma mark Whether Otho is well

/// Ten looks a second while somebody listens, one otherwise.
static void SetPace(Boolean isHeard) {
    if (!gTimer) return;
    UInt64 every = isHeard ? NSEC_PER_SEC / 10 : NSEC_PER_SEC;
    dispatch_source_set_timer(gTimer, dispatch_time(DISPATCH_TIME_NOW, every), every, every / 10);
}

static Float64 Since(UInt64 then) {
    UInt64 now = mach_absolute_time();
    return now > then ? (now - then) / gTicksPerSecond : 0;
}

/// Shows or takes away the microphone. Never on the audio thread.
static void Show(Boolean present) {
    pthread_mutex_lock(&gLock);
    Boolean changed = gPresent != present;
    gPresent = present;
    // Whoever still listens gives Otho the time to start again.
    if (changed && present && gRunningMic) { gListenedAt = mach_absolute_time(); gWroteAt = 0; }
    pthread_mutex_unlock(&gLock);
    if (!changed || !gHost) return;
    AudioObjectPropertyAddress alive = { kAudioDevicePropertyDeviceIsAlive, kAudioObjectPropertyScopeGlobal, 0 };
    AudioObjectPropertyAddress lists[] = { { kAudioPlugInPropertyDeviceList, kAudioObjectPropertyScopeGlobal, 0 }, { kAudioObjectPropertyOwnedObjects, kAudioObjectPropertyScopeGlobal, 0 } };
    gHost->PropertiesChanged(gHost, kMic, 1, &alive);
    gHost->PropertiesChanged(gHost, kPlugIn, 2, lists);
}

static void Check(void) {
    pthread_mutex_lock(&gLock);
    Boolean gone = false;
    if (gPresent) {
        gone = Since(gSignAt) > kNoSign;
        if (gRunningMic) {
            UInt64 wrote = gWroteAt;
            Boolean stalled = wrote ? Since(wrote) > kSilentTooLong : Since(gListenedAt) > kNeverStarted;
            if (stalled) { gone = true; gFailed = gReady; }
        }
    }
    pthread_mutex_unlock(&gLock);
    if (gone) Show(false);
}

/// Otho's sign of life. After a failure the same number doesn't bring the microphone back, or it would come and go.
static void Sign(CFStringRef text) {
    SInt32 ready = text ? CFStringGetIntValue(text) : 0;
    pthread_mutex_lock(&gLock);
    gSignAt = mach_absolute_time();
    gReady = ready;
    if (ready == 0) gFailed = 0;
    Boolean present = ready != 0 && ready != gFailed;
    pthread_mutex_unlock(&gLock);
    Show(present);
}

static OSStatus Initialize(AudioServerPlugInDriverRef d, AudioServerPlugInHostRef host) {
    gHost = host;
    mach_timebase_info_data_t base;
    mach_timebase_info(&base);
    gTicksPerSecond = 1e9 * base.denom / base.numer;
    gTicksPerPeriod = gTicksPerSecond / kRate * kPeriod;
    gTimer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0));
    dispatch_source_set_event_handler(gTimer, ^{ Check(); });
    SetPace(false);
    dispatch_resume(gTimer);
    return noErr;
}
static OSStatus CreateDevice(AudioServerPlugInDriverRef d, CFDictionaryRef desc, const AudioServerPlugInClientInfo *c, AudioObjectID *out) { return kAudioHardwareUnsupportedOperationError; }
static OSStatus DestroyDevice(AudioServerPlugInDriverRef d, AudioObjectID id) { return kAudioHardwareUnsupportedOperationError; }
static OSStatus AddClient(AudioServerPlugInDriverRef d, AudioObjectID id, const AudioServerPlugInClientInfo *c) { return noErr; }
static OSStatus RemoveClient(AudioServerPlugInDriverRef d, AudioObjectID id, const AudioServerPlugInClientInfo *c) { return noErr; }
static OSStatus PerformChange(AudioServerPlugInDriverRef d, AudioObjectID id, UInt64 action, void *info) { return noErr; }
static OSStatus AbortChange(AudioServerPlugInDriverRef d, AudioObjectID id, UInt64 action, void *info) { return noErr; }

#pragma mark Properties

static Boolean IsPresent(void) {
    pthread_mutex_lock(&gLock);
    Boolean present = gPresent;
    pthread_mutex_unlock(&gLock);
    return present;
}

static AudioStreamBasicDescription Format(void) {
    return (AudioStreamBasicDescription){ .mSampleRate = kRate, .mFormatID = kAudioFormatLinearPCM,
        .mFormatFlags = kAudioFormatFlagIsFloat | kAudioFormatFlagsNativeEndian | kAudioFormatFlagIsPacked,
        .mBytesPerPacket = 4, .mFramesPerPacket = 1, .mBytesPerFrame = 4, .mChannelsPerFrame = 1, .mBitsPerChannel = 32 };
}

// The answer to a property: `size` bytes, or a status. With `out` NULL only the size is worked out.
#define GIVE(type, value) do { \
    if (out) { if (room < sizeof(type)) return kAudioHardwareBadPropertySizeError; *(type *)out = (value); } \
    *size = sizeof(type); return noErr; } while (0)
#define GIVE_LIST(type, count, ...) do { \
    type list[] = { __VA_ARGS__ }; UInt32 n = (count); \
    if (out) { if (n > room / sizeof(type)) n = room / sizeof(type); memcpy(out, list, n * sizeof(type)); } \
    *size = n * sizeof(type); return noErr; } while (0)

static OSStatus PlugInProperty(const AudioObjectPropertyAddress *a, const void *q, UInt32 qSize, UInt32 room, UInt32 *size, void *out) {
    switch (a->mSelector) {
    case kAudioObjectPropertyBaseClass: GIVE(AudioClassID, kAudioObjectClassID);
    case kAudioObjectPropertyClass: GIVE(AudioClassID, kAudioPlugInClassID);
    case kAudioObjectPropertyOwner: GIVE(AudioObjectID, kAudioObjectUnknown);
    case kAudioObjectPropertyManufacturer: GIVE(CFStringRef, CFSTR("Otho"));
    case kAudioPlugInPropertyResourceBundle: GIVE(CFStringRef, CFSTR(""));
    case kAudioObjectPropertyOwnedObjects:
    case kAudioPlugInPropertyDeviceList: GIVE_LIST(AudioObjectID, IsPresent() ? 2 : 1, kFeed, kMic);
    case kAudioPlugInPropertyBoxList: GIVE_LIST(AudioObjectID, 0, 0);
    case kAudioPlugInPropertyTranslateUIDToBox: GIVE(AudioObjectID, kAudioObjectUnknown);
    case kAudioPlugInPropertyTranslateUIDToDevice: {
        AudioObjectID found = kAudioObjectUnknown;
        if (out) {
            if (qSize != sizeof(CFStringRef) || !q) return kAudioHardwareBadPropertySizeError;
            CFStringRef uid = *(const CFStringRef *)q;
            if (CFEqual(uid, kMicUID) && IsPresent()) found = kMic; else if (CFEqual(uid, kFeedUID)) found = kFeed;
        }
        GIVE(AudioObjectID, found);
    }
    }
    return kAudioHardwareUnknownPropertyError;
}

static OSStatus DeviceProperty(AudioObjectID id, const AudioObjectPropertyAddress *a, UInt32 room, UInt32 *size, void *out) {
    Boolean isMic = id == kMic;
    // Each device has sound on one side only.
    Boolean hasSide = a->mScope == kAudioObjectPropertyScopeGlobal || a->mScope == (isMic ? kAudioObjectPropertyScopeInput : kAudioObjectPropertyScopeOutput);
    AudioObjectID stream = isMic ? kMicStream : kFeedStream;
    switch (a->mSelector) {
    case kAudioObjectPropertyBaseClass: GIVE(AudioClassID, kAudioObjectClassID);
    case kAudioObjectPropertyClass: GIVE(AudioClassID, kAudioDeviceClassID);
    case kAudioObjectPropertyOwner: GIVE(AudioObjectID, kPlugIn);
    case kAudioObjectPropertyName: GIVE(CFStringRef, isMic ? CFSTR("Otho Microphone") : CFSTR("Otho Microphone Feed"));
    case kAudioObjectPropertyManufacturer: GIVE(CFStringRef, CFSTR("Otho"));
    case kAudioDevicePropertyDeviceUID: GIVE(CFStringRef, isMic ? kMicUID : kFeedUID);
    case kAudioDevicePropertyModelUID: GIVE(CFStringRef, isMic ? CFSTR("OthoMicrophone") : CFSTR("OthoMicrophoneFeed"));
    case kAudioDevicePropertyTransportType: GIVE(UInt32, kAudioDeviceTransportTypeVirtual);
    case kAudioDevicePropertyRelatedDevices: GIVE_LIST(AudioObjectID, 1, id);
    case kAudioDevicePropertyClockDomain: GIVE(UInt32, 0);
    case kAudioDevicePropertyDeviceIsAlive: GIVE(UInt32, !isMic || IsPresent());
    case kAudioDevicePropertyDeviceIsRunning: {
        pthread_mutex_lock(&gLock);
        UInt32 running = (isMic ? gRunningMic : gRunningFeed) > 0;
        pthread_mutex_unlock(&gLock);
        GIVE(UInt32, running);
    }
    case kAudioDevicePropertyDeviceCanBeDefaultDevice: GIVE(UInt32, isMic && a->mScope == kAudioObjectPropertyScopeInput);
    case kAudioDevicePropertyDeviceCanBeDefaultSystemDevice: GIVE(UInt32, 0);
    case kAudioDevicePropertyLatency:
    case kAudioDevicePropertySafetyOffset: GIVE(UInt32, 0);
    case kAudioObjectPropertyOwnedObjects:
    case kAudioDevicePropertyStreams: GIVE_LIST(AudioObjectID, hasSide ? 1 : 0, stream);
    case kAudioObjectPropertyControlList: GIVE_LIST(AudioObjectID, 0, 0);
    case kAudioObjectPropertyCustomPropertyInfoList:
        GIVE_LIST(AudioServerPlugInCustomPropertyInfo, isMic ? 0 : 1, { kPropertyReady, kAudioServerPlugInCustomPropertyDataTypeCFString, kAudioServerPlugInCustomPropertyDataTypeNone });
    case kPropertyReady:
        if (isMic) break;
        GIVE(CFStringRef, IsPresent() ? CFSTR("1") : CFSTR("0"));
    case kAudioDevicePropertyNominalSampleRate: GIVE(Float64, kRate);
    case kAudioDevicePropertyAvailableNominalSampleRates: GIVE_LIST(AudioValueRange, 1, { kRate, kRate });
    case kAudioDevicePropertyIsHidden: GIVE(UInt32, !isMic);
    case kAudioDevicePropertyZeroTimeStampPeriod: GIVE(UInt32, kPeriod);
    case kAudioDevicePropertyPreferredChannelsForStereo: GIVE_LIST(UInt32, 2, 1, 1);
    case kAudioDevicePropertyPreferredChannelLayout: {
        AudioChannelLayout layout = { .mChannelLayoutTag = kAudioChannelLayoutTag_Mono };
        GIVE(AudioChannelLayout, layout);
    }
    }
    return kAudioHardwareUnknownPropertyError;
}

static OSStatus StreamProperty(AudioObjectID id, const AudioObjectPropertyAddress *a, UInt32 room, UInt32 *size, void *out) {
    Boolean isMic = id == kMicStream;
    switch (a->mSelector) {
    case kAudioObjectPropertyBaseClass: GIVE(AudioClassID, kAudioObjectClassID);
    case kAudioObjectPropertyClass: GIVE(AudioClassID, kAudioStreamClassID);
    case kAudioObjectPropertyOwner: GIVE(AudioObjectID, isMic ? kMic : kFeed);
    case kAudioObjectPropertyOwnedObjects: GIVE_LIST(AudioObjectID, 0, 0);
    case kAudioStreamPropertyIsActive: GIVE(UInt32, 1);
    case kAudioStreamPropertyDirection: GIVE(UInt32, isMic);
    case kAudioStreamPropertyTerminalType: GIVE(UInt32, isMic ? kAudioStreamTerminalTypeMicrophone : kAudioStreamTerminalTypeLine);
    case kAudioStreamPropertyStartingChannel: GIVE(UInt32, 1);
    case kAudioStreamPropertyLatency: GIVE(UInt32, 0);
    case kAudioStreamPropertyVirtualFormat:
    case kAudioStreamPropertyPhysicalFormat: GIVE(AudioStreamBasicDescription, Format());
    case kAudioStreamPropertyAvailableVirtualFormats:
    case kAudioStreamPropertyAvailablePhysicalFormats: GIVE_LIST(AudioStreamRangedDescription, 1, { Format(), { kRate, kRate } });
    }
    return kAudioHardwareUnknownPropertyError;
}

static OSStatus Property(AudioObjectID id, const AudioObjectPropertyAddress *a, const void *q, UInt32 qSize, UInt32 room, UInt32 *size, void *out) {
    if (!a || !size) return kAudioHardwareIllegalOperationError;
    switch (id) {
    case kPlugIn: return PlugInProperty(a, q, qSize, room, size, out);
    case kMic: case kFeed: return DeviceProperty(id, a, room, size, out);
    case kMicStream: case kFeedStream: return StreamProperty(id, a, room, size, out);
    }
    return kAudioHardwareBadObjectError;
}

static Boolean HasProperty(AudioServerPlugInDriverRef d, AudioObjectID id, pid_t pid, const AudioObjectPropertyAddress *a) {
    UInt32 size;
    return Property(id, a, NULL, 0, 0, &size, NULL) == noErr;
}
static OSStatus IsPropertySettable(AudioServerPlugInDriverRef d, AudioObjectID id, pid_t pid, const AudioObjectPropertyAddress *a, Boolean *out) {
    UInt32 size;
    // There is one rate and one format; setting those again is allowed.
    *out = a->mSelector == kPropertyReady || a->mSelector == kAudioDevicePropertyNominalSampleRate || a->mSelector == kAudioStreamPropertyVirtualFormat
        || a->mSelector == kAudioStreamPropertyPhysicalFormat || a->mSelector == kAudioStreamPropertyIsActive;
    return Property(id, a, NULL, 0, 0, &size, NULL);
}
static OSStatus GetPropertyDataSize(AudioServerPlugInDriverRef d, AudioObjectID id, pid_t pid, const AudioObjectPropertyAddress *a, UInt32 qSize, const void *q, UInt32 *size) {
    return Property(id, a, q, qSize, 0, size, NULL);
}
static OSStatus GetPropertyData(AudioServerPlugInDriverRef d, AudioObjectID id, pid_t pid, const AudioObjectPropertyAddress *a, UInt32 qSize, const void *q, UInt32 room, UInt32 *size, void *out) {
    if (!out) return kAudioHardwareIllegalOperationError;
    return Property(id, a, q, qSize, room, size, out);
}
static OSStatus SetPropertyData(AudioServerPlugInDriverRef d, AudioObjectID id, pid_t pid, const AudioObjectPropertyAddress *a, UInt32 qSize, const void *q, UInt32 size, const void *in) {
    UInt32 known;
    OSStatus status = Property(id, a, NULL, 0, 0, &known, NULL);
    if (status) return status;
    switch (a->mSelector) {
    case kPropertyReady:
        if (size != sizeof(CFStringRef)) return kAudioHardwareBadPropertySizeError;
        Sign(*(const CFStringRef *)in);
        return noErr;
    case kAudioDevicePropertyNominalSampleRate:
        if (size != sizeof(Float64)) return kAudioHardwareBadPropertySizeError;
        return *(const Float64 *)in == kRate ? noErr : kAudioHardwareIllegalOperationError;
    case kAudioStreamPropertyVirtualFormat:
    case kAudioStreamPropertyPhysicalFormat: {
        if (size != sizeof(AudioStreamBasicDescription)) return kAudioHardwareBadPropertySizeError;
        const AudioStreamBasicDescription *f = in, mine = Format();
        return f->mSampleRate == kRate && f->mFormatID == mine.mFormatID && f->mFormatFlags == mine.mFormatFlags && f->mChannelsPerFrame == 1 && f->mBitsPerChannel == 32
            ? noErr : kAudioDeviceUnsupportedFormatError;
    }
    case kAudioStreamPropertyIsActive: return noErr;
    }
    return kAudioHardwareUnsupportedOperationError;
}

#pragma mark Sound

static OSStatus StartIO(AudioServerPlugInDriverRef d, AudioObjectID id, UInt32 client) {
    if (id != kMic && id != kFeed) return kAudioHardwareBadObjectError;
    pthread_mutex_lock(&gLock);
    if (gRunningMic + gRunningFeed == 0) {
        // One timeline for both, from here on.
        gAnchor = mach_absolute_time();
        gWrittenFrom = 0;
        gWrittenTo = 0;
    }
    if (id == kMic && gRunningMic == 0) { gListenedAt = mach_absolute_time(); gWroteAt = 0; }
    (*(id == kMic ? &gRunningMic : &gRunningFeed))++;
    pthread_mutex_unlock(&gLock);
    if (id == kMic) SetPace(true);
    return noErr;
}
static OSStatus StopIO(AudioServerPlugInDriverRef d, AudioObjectID id, UInt32 client) {
    if (id != kMic && id != kFeed) return kAudioHardwareBadObjectError;
    pthread_mutex_lock(&gLock);
    UInt32 *running = id == kMic ? &gRunningMic : &gRunningFeed;
    if (*running) (*running)--;
    Boolean isHeard = gRunningMic > 0;
    pthread_mutex_unlock(&gLock);
    SetPace(isHeard);
    return noErr;
}
static OSStatus GetZeroTimeStamp(AudioServerPlugInDriverRef d, AudioObjectID id, UInt32 client, Float64 *sample, UInt64 *host, UInt64 *seed) {
    UInt64 anchor = gAnchor, now = mach_absolute_time();
    UInt64 periods = now > anchor ? (UInt64)((Float64)(now - anchor) / gTicksPerPeriod) : 0;
    *sample = (Float64)(periods * kPeriod);
    *host = anchor + (UInt64)((Float64)periods * gTicksPerPeriod);
    *seed = 1;
    return noErr;
}
static OSStatus WillDoIOOperation(AudioServerPlugInDriverRef d, AudioObjectID id, UInt32 client, UInt32 op, Boolean *will, Boolean *inPlace) {
    *will = (id == kMic && op == kAudioServerPlugInIOOperationReadInput) || (id == kFeed && op == kAudioServerPlugInIOOperationWriteMix);
    *inPlace = true;
    return noErr;
}
static OSStatus BeginIOOperation(AudioServerPlugInDriverRef d, AudioObjectID id, UInt32 client, UInt32 op, UInt32 frames, const AudioServerPlugInIOCycleInfo *c) { return noErr; }
static OSStatus EndIOOperation(AudioServerPlugInDriverRef d, AudioObjectID id, UInt32 client, UInt32 op, UInt32 frames, const AudioServerPlugInIOCycleInfo *c) { return noErr; }

static OSStatus DoIOOperation(AudioServerPlugInDriverRef d, AudioObjectID id, AudioObjectID stream, UInt32 client, UInt32 op, UInt32 frames, const AudioServerPlugInIOCycleInfo *c, void *main, void *secondary) {
    Float32 *x = main;
    if (id == kFeed && op == kAudioServerPlugInIOOperationWriteMix) {
        SInt64 at = (SInt64)c->mOutputTime.mSampleTime;
        // After a gap the old sound no longer counts.
        if (at != gWrittenTo) gWrittenFrom = at;
        for (UInt32 i = 0; i < frames; i++) gRing[(at + i) & (kFrames - 1)] = x[i];
        gWrittenTo = at + frames;
        gWroteAt = mach_absolute_time();
    } else if (id == kMic && op == kAudioServerPlugInIOOperationReadInput) {
        SInt64 at = (SInt64)c->mInputTime.mSampleTime, to = gWrittenTo, from = gWrittenFrom;
        if (from < to - kFrames / 2) from = to - kFrames / 2;
        // Silence where Otho has played nothing, never old sound again.
        for (UInt32 i = 0; i < frames; i++) x[i] = at + i >= from && at + i < to ? gRing[(at + i) & (kFrames - 1)] : 0;
    }
    return noErr;
}

static AudioServerPlugInDriverInterface gInterface = {
    NULL, QueryInterface, AddRef, Release, Initialize, CreateDevice, DestroyDevice, AddClient, RemoveClient, PerformChange, AbortChange,
    HasProperty, IsPropertySettable, GetPropertyDataSize, GetPropertyData, SetPropertyData,
    StartIO, StopIO, GetZeroTimeStamp, WillDoIOOperation, BeginIOOperation, DoIOOperation, EndIOOperation
};
static AudioServerPlugInDriverInterface *gInterfacePtr = &gInterface;

static HRESULT QueryInterface(void *self, REFIID iid, LPVOID *out) {
    CFUUIDRef asked = CFUUIDCreateFromUUIDBytes(NULL, iid);
    Boolean known = CFEqual(asked, IUnknownUUID) || CFEqual(asked, kAudioServerPlugInDriverInterfaceUUID);
    CFRelease(asked);
    *out = known ? &gInterfacePtr : NULL;
    return known ? S_OK : E_NOINTERFACE;
}

__attribute__((visibility("default"))) void *OthoMicrophone_Create(CFAllocatorRef allocator, CFUUIDRef type) {
    return CFEqual(type, kAudioServerPlugInTypeUUID) ? &gInterfacePtr : NULL;
}
