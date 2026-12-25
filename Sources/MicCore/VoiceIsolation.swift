import AudioToolbox

/// Apple's own voice isolation, the one behind the Mac's Voice Isolation: keeps the voice, drops noise and the room's echo.
public final class VoiceIsolation {
    private let unit: AudioUnit
    private var input: UnsafeMutablePointer<Float>
    private let scratch: UnsafeMutablePointer<Float>
    private var time = AudioTimeStamp()
    public let latency: TimeInterval

    /// Nil when this Mac doesn't have it.
    public init?(sampleRate: Double, maxFrames: Int) {
        var what = AudioComponentDescription(componentType: kAudioUnitType_Effect, componentSubType: kAudioUnitSubType_AUSoundIsolation,
                                             componentManufacturer: kAudioUnitManufacturer_Apple, componentFlags: 0, componentFlagsMask: 0)
        var made: AudioUnit?
        guard let component = AudioComponentFindNext(nil, &what), AudioComponentInstanceNew(component, &made) == noErr, let made else { return nil }
        var format = AudioStreamBasicDescription(mSampleRate: sampleRate, mFormatID: kAudioFormatLinearPCM,
                                                 mFormatFlags: kAudioFormatFlagsNativeFloatPacked | kAudioFormatFlagIsNonInterleaved,
                                                 mBytesPerPacket: 4, mFramesPerPacket: 1, mBytesPerFrame: 4, mChannelsPerFrame: 1, mBitsPerChannel: 32, mReserved: 0)
        var frames = UInt32(maxFrames)
        func set<T: BitwiseCopyable>(_ property: AudioUnitPropertyID, _ scope: AudioUnitScope, _ value: inout T) -> Bool {
            AudioUnitSetProperty(made, property, scope, 0, &value, UInt32(MemoryLayout<T>.size)) == noErr
        }
        guard set(kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input, &format), set(kAudioUnitProperty_StreamFormat, kAudioUnitScope_Output, &format),
              set(kAudioUnitProperty_MaximumFramesPerSlice, kAudioUnitScope_Global, &frames), AudioUnitInitialize(made) == noErr else {
            AudioComponentInstanceDispose(made)
            return nil
        }
        AudioUnitSetParameter(made, AudioUnitParameterID(kAUSoundIsolationParam_WetDryMixPercent), kAudioUnitScope_Global, 0, 100, 0)
        AudioUnitSetParameter(made, AudioUnitParameterID(kAUSoundIsolationParam_SoundToIsolate), kAudioUnitScope_Global, 0, Float(kAUSoundIsolationSoundType_Voice), 0)
        var seconds = 0.0, size = UInt32(MemoryLayout<Double>.size)
        AudioUnitGetProperty(made, kAudioUnitProperty_Latency, kAudioUnitScope_Global, 0, &seconds, &size)
        latency = seconds
        unit = made
        scratch = .allocate(capacity: maxFrames)
        scratch.initialize(repeating: 0, count: maxFrames)
        input = scratch
        time.mFlags = .sampleTimeValid
        var source = AURenderCallbackStruct(inputProc: { me, _, _, _, frames, out in
            let me = Unmanaged<VoiceIsolation>.fromOpaque(me).takeUnretainedValue()
            guard let out else { return noErr }
            for buffer in UnsafeMutableAudioBufferListPointer(out) { buffer.mData?.copyMemory(from: me.input, byteCount: Int(frames) * 4) }
            return noErr
        }, inputProcRefCon: Unmanaged.passUnretained(self).toOpaque())
        AudioUnitSetProperty(made, kAudioUnitProperty_SetRenderCallback, kAudioUnitScope_Input, 0, &source, UInt32(MemoryLayout<AURenderCallbackStruct>.size))
    }

    deinit { AudioUnitUninitialize(unit); AudioComponentInstanceDispose(unit); scratch.deallocate() }

    /// In place. Leaves the sound as it was when the unit fails.
    public func process(_ x: UnsafeMutablePointer<Float>, frames: Int) {
        input = x
        var list = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(mNumberChannels: 1, mDataByteSize: UInt32(frames * 4), mData: scratch))
        var flags = AudioUnitRenderActionFlags()
        let status = AudioUnitRender(unit, &flags, &time, 0, UInt32(frames), &list)
        time.mSampleTime += Double(frames)
        if status == noErr, let out = list.mBuffers.mData { x.update(from: out.assumingMemoryBound(to: Float.self), count: frames) }
    }
}
