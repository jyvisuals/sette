import AVFoundation
import Accelerate

/// The short stretch of episode that passes the head while the listener winds the tape.
/// Read only the local copy. Never seek the playing item or fetch audio for a preview.
enum SlowReel {
    static let span = 3.048
    static let sampleRate = 16_000

    struct Pass: Sendable {
        let file: URL
        let backwards: Bool
        let start: Double
        let length: Double

        /// Follow the current direction, even if the finger hasn't crossed its starting point.
        /// Don't wind through a break the listener has chosen to skip.
        init?(file: URL?, at spot: Double, backwards: Bool, duration: Double, skipping ads: [AdBreak]) {
            guard let file, file.isFileURL, duration.isFinite, (0...max(0, duration)).contains(spot) else { return nil }
            var low = 0.0
            var high = duration
            for ad in ads {
                if spot >= ad.end {
                    low = max(low, ad.end)
                } else if spot <= ad.start {
                    high = min(high, ad.start)
                } else {
                    return nil
                }
            }
            let length = min(span, high - low)
            guard length >= 0.17 else { return nil }
            self.file = file
            self.backwards = backwards
            self.start = min(high - length, max(low, backwards ? spot - length : spot))
            self.length = length
        }

        func render() -> Data? {
            SlowReel.clip(file: file, from: start, length: length, backwards: backwards)
        }
    }

    static func clip(file: URL, from start: Double, length: Double, backwards: Bool) -> Data? {
        guard file.isFileURL, start.isFinite, start >= 0, length >= 0.16, length <= span else { return nil }
        var fileRef: ExtAudioFileRef?
        guard ExtAudioFileOpenURL(file as CFURL, &fileRef) == noErr, let fileRef else { return nil }
        defer { ExtAudioFileDispose(fileRef) }

        // The copy can be incomplete or disappear mid-drag. Use the fallible Core Audio
        // seek instead of AVAudioFile.framePosition, which can raise an exception.
        var source = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout.size(ofValue: source))
        var pcm = AudioStreamBasicDescription(
            mSampleRate: Double(sampleRate), mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagsNativeFloatPacked, mBytesPerPacket: 4,
            mFramesPerPacket: 1, mBytesPerFrame: 4, mChannelsPerFrame: 1, mBitsPerChannel: 32, mReserved: 0)
        guard ExtAudioFileGetProperty(fileRef, kExtAudioFileProperty_FileDataFormat, &size, &source) == noErr,
            (8000...192000).contains(source.mSampleRate), start * source.mSampleRate < Double(Int64.max),
            ExtAudioFileSetProperty(fileRef, kExtAudioFileProperty_ClientDataFormat, size, &pcm) == noErr,
            ExtAudioFileSeek(fileRef, Int64(start * source.mSampleRate)) == noErr
        else { return nil }
        var frames = UInt32(length * Double(sampleRate))
        var mono = [Float](repeating: 0, count: Int(frames))
        let status = mono.withUnsafeMutableBytes { bytes in
            let buffer = AudioBuffer(mNumberChannels: 1, mDataByteSize: UInt32(bytes.count), mData: bytes.baseAddress)
            var list = AudioBufferList(mNumberBuffers: 1, mBuffers: buffer)
            return ExtAudioFileRead(fileRef, &frames, &list)
        }
        guard status == noErr, frames >= sampleRate / 6 else { return nil }

        // The 85 Hz high pass and two soft low passes from the Slow Reel audition.
        func section(_ hz: Double, high: Bool = false) -> [Double] {
            let angle = 2 * Double.pi * hz / Double(sampleRate)
            let c = cos(angle)
            let alpha = sin(angle) / sqrt(2)
            let b = (high ? 1 + c : 1 - c) / 2
            return [b, high ? -2 * b : 2 * b, b, -2 * c, 1 - alpha].map { $0 / (1 + alpha) }
        }
        let coefficients = section(85, high: true) + section(3600) + section(4068)
        guard var filter = vDSP.Biquad(coefficients: coefficients, channelCount: 1, sectionCount: 3, ofType: Float.self)
        else { return nil }
        let samples = filter.apply(input: mono.prefix(Int(frames)))
        let level = vDSP.rootMeanSquare(samples)
        guard level.isFinite, level > 0.0001 else { return nil }
        var voice = compress(samples)
        if backwards { voice.reverse() }
        return wave(sweep(voice))
    }

    /// Shorten speech to 1.77x without lifting the pitch. Every 20 ms, align the next
    /// overlapping window to the outgoing waveform before blending them (WSOLA).
    private static func compress(_ sound: [Float]) -> [Float] {
        let hop = sampleRate / 50
        let overlap = (0..<hop).map { Float(0.5 - 0.5 * cos(.pi * Double($0) / Double(hop))) }
        var out = Array(sound.prefix(hop * 2))
        var cursor = hop
        while true {
            let center = Int(Double(cursor) * 1.77)
            let low = center - hop / 2
            let high = min(center + hop / 2, sound.count - 2 * hop)
            guard low <= high else { break }
            let score = vDSP.correlate(sound[low..<(high + hop)], withKernel: out[cursor...])
            let match = low + Int(vDSP.indexOfMaximum(score).0)
            for i in 0..<hop {
                out[cursor + i] += overlap[i] * (sound[match + i] - out[cursor + i])
            }
            out.append(contentsOf: sound[(match + hop)..<(match + 2 * hop)])
            cursor += hop
        }
        return out
    }

    /// Ease into the wind, coast, then slow down as the tape settles.
    private static func sweep(_ voice: [Float]) -> [Float] {
        let count = Int(Double(voice.count) * 1.77 * 1.66 / span)
        func ease(_ fraction: Double) -> Double { 0.5 - 0.5 * cos(.pi * min(1, fraction)) }
        var indices = [Float]()
        indices.reserveCapacity(count)
        var distance = 0.0
        for i in 0..<count {
            indices.append(Float(distance))
            let t = Double(i) / Double(count)
            distance += 0.84 + 0.33 * ease(t * 1.66 / 0.53) * ease((1 - t) * 1.66 / 0.56)
        }
        vDSP.multiply(Float(Double(voice.count - 2) / distance), indices, result: &indices)
        var pass = vDSP.linearInterpolate(elementsOf: voice, using: indices)
        for i in 0..<min(count, sampleRate * 105 / 1000) {
            pass[i] *= Float(ease(Double(i) / (0.062 * Double(sampleRate))))
            pass[count - 1 - i] *= Float(ease(Double(i) / (0.105 * Double(sampleRate))))
        }
        // A little under the voices of a show (-27.5 dBFS RMS, -8.8 dBFS peak). Don't lift room tone.
        let gain = min(2, 0.0422 / vDSP.rootMeanSquare(pass), 0.363 / vDSP.maximumMagnitude(pass))
        return vDSP.multiply(gain, pass)
    }

    /// A mono PCM file in memory for AVAudioPlayer. No snippets are written to disk.
    private static func wave(_ samples: [Float]) -> Data {
        let size = UInt32(samples.count * 2)
        let rate = UInt32(sampleRate)
        var data = Data("RIFF".utf8)
        withUnsafeBytes(of: size + 36) { data.append(contentsOf: $0) }
        data.append(contentsOf: "WAVEfmt ".utf8)
        // 16-byte format block, linear PCM, mono, 2 bytes per frame, 16 bits per sample.
        let format: [UInt32] = [16, 1 | (1 << 16), rate, rate * 2, 2 | (16 << 16)]
        format.withUnsafeBytes { data.append(contentsOf: $0) }
        data.append(contentsOf: "data".utf8)
        withUnsafeBytes(of: size) { data.append(contentsOf: $0) }
        let pcm = samples.map { Int16((min(1, max(-1, $0)) * 32767).rounded()) }
        pcm.withUnsafeBytes { data.append(contentsOf: $0) }
        return data
    }
}
