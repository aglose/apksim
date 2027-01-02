import AVFAudio
import CoreHaptics
import PassKit

// Exercise the buffer ABI and graph without starting the engine or requesting a device.
@main struct CheckDeviceAudio {
    static func main() throws {
        let planar = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2)!
        let packed = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 48_000,
                                   channels: 2, interleaved: true)!
        precondition(planar.commonFormat == .pcmFormatFloat32 && !planar.isInterleaved)
        precondition(packed.isInterleaved && packed.channelCount == 2)
        precondition(packed.streamDescription.pointee.mBytesPerFrame == 4)
        precondition(AVAudioFormat(streamDescription: packed.streamDescription) == packed)

        let source = AVAudioPCMBuffer(pcmFormat: packed, frameCapacity: 16)!
        let target = AVAudioPCMBuffer(pcmFormat: planar, frameCapacity: 16)!
        source.frameLength = 3
        precondition(source.stride == 2 && source.floatChannelData == nil)
        precondition(source.audioBufferList.pointee.mNumberBuffers == 1)
        precondition(source.audioBufferList.pointee.mBuffers.mDataByteSize == 12)
        let channels = source.int16ChannelData!
        precondition(channels[1] == channels[0] + 1)
        for index in 0..<6 { channels[0][index] = 0 }
        channels[0][2] = -8192
        channels[1][2] = 16384

        let converter = AVAudioConverter(from: packed, to: planar)!
        try converter.convert(to: target, from: source)
        precondition(target.stride == 1 && target.frameLength == 3 && target.frameCapacity == 16)
        precondition(target.audioBufferList.pointee.mNumberBuffers == 2)
        precondition(target.audioBufferList.pointee.mBuffers.mDataByteSize == 12)
        precondition(target.floatChannelData![0][1] == -0.25 && target.floatChannelData![1][1] == 0.5)

        let engine = AVAudioEngine()
        let player = AVAudioPlayerNode()
        let mixer = engine.mainMixerNode
        engine.attach(player)
        engine.connect(player, to: mixer, fromBus: 0, toBus: 0, format: planar)
        precondition(player.engine === engine && engine.attachedNodes.contains(player))
        precondition(player.outputFormat(forBus: 0) == planar && mixer.inputFormat(forBus: 0) == planar)
        precondition(!engine.isRunning && !player.isPlaying)
        engine.detach(player)
        precondition(player.engine == nil && !engine.attachedNodes.contains(player))

        precondition(!CHHapticEngine.capabilitiesForHardware().supportsHaptics)
        precondition(!PKPaymentAuthorizationController.canMakePayments())
        print("DeviceAudio OK")
    }
}
