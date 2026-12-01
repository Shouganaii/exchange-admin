// Composes an original soundtrack for the promo video and adds it to the video.
// Everything is synthesized here (no samples or loops), so the music belongs to the
// project and needs no license.
//
//   soundtrack VIDEO.mp4 OUT.mp4 OUT.wav
//
// Structure (matches the video's cuts, see video.swift):
//   0.0–3.1   title     warm C major pad, filter slowly opening
//   3.1–6.2   problem   A minor → F, ticking hi-hat, riser into the drop
//   6.2–23.7  app tour  120 BPM: kick, clap, hats, bass, plucked arpeggio, C–G–Am–F
//   23.7–28.1 end card  impact, big C chord, shimmering arpeggio, fade out
// A soft whoosh leads into every cut.
import Foundation
import AVFoundation

let sr = 48_000.0
let total = 28.1
let n = Int(total * sr)
let cuts: [Double] = [3.1, 6.2, 9.7, 13.2, 16.9, 20.6, 23.7]
let drop = 6.2, endCard = 23.7
let beat = 0.5, bar = 2.0          // 120 BPM

func hz(_ midi: Double) -> Double { 440 * pow(2, (midi - 69) / 12) }

var L = [Float](repeating: 0, count: n), R = [Float](repeating: 0, count: n)
var sendL = [Float](repeating: 0, count: n), sendR = [Float](repeating: 0, count: n)   // reverb send

// Sidechain-style pump from the kick during the tour
func duck(_ t: Double) -> Double {
    guard t >= drop, t < endCard else { return 1 }
    let since = (t - drop).truncatingRemainder(dividingBy: beat)
    return 1 - 0.38 * exp(-since / 0.11)
}

// MARK: Chords

struct Chord { let start: Double; let end: Double; let notes: [Double]; let bass: Double; let gain: Double; let cutoffFrom: Double; let cutoffTo: Double }
let C: [Double] = [48, 55, 60, 64], G: [Double] = [47, 55, 59, 62], Am: [Double] = [45, 52, 57, 60], F: [Double] = [45, 53, 57, 60]
var chords: [Chord] = [
    Chord(start: 0, end: 3.25, notes: C, bass: 36, gain: 2.6, cutoffFrom: 700, cutoffTo: 2200),
    Chord(start: 3.1, end: 4.7, notes: Am, bass: 33, gain: 2.4, cutoffFrom: 1000, cutoffTo: 1800),
    Chord(start: 4.65, end: 6.3, notes: F, bass: 29, gain: 2.6, cutoffFrom: 1200, cutoffTo: 3600),
]
let progression = [(C, 36.0), (G, 31.0), (Am, 33.0), (F, 29.0)]
var t0 = drop, k = 0
while t0 < endCard - 0.01 {
    let (notes, bass) = progression[k % 4]
    chords.append(Chord(start: t0, end: min(t0 + bar, endCard) + 0.15, notes: notes, bass: bass, gain: 1.4, cutoffFrom: 2200, cutoffTo: 2600))
    t0 += bar; k += 1
}
chords.append(Chord(start: endCard, end: total, notes: [48, 55, 60, 64, 67, 72], bass: 36, gain: 2.4, cutoffFrom: 4000, cutoffTo: 1400))

// Pad: band-limited detuned saws (additive), soft low-pass by damping upper harmonics
for c in chords {
    let s0 = Int(c.start * sr), s1 = min(n, Int(c.end * sr))
    let len = Double(s1 - s0) / sr
    for (vi, note) in c.notes.enumerated() {
        for (di, cents) in [-9.0, 0, 9.0].enumerated() {
            let f = hz(note) * pow(2, cents / 1200)
            let pan = 0.5 + 0.35 * (Double(di) - 1) * (vi % 2 == 0 ? 1 : -1)
            let phase0 = Double(vi * 3 + di) * 1.7
            for i in s0..<s1 {
                let t = Double(i) / sr, local = t - c.start
                let env = min(1, local / 0.25) * min(1, (c.end - t) / 0.3)
                let cutoff = c.cutoffFrom + (c.cutoffTo - c.cutoffFrom) * (local / len)
                var v = 0.0
                var h = 1.0
                while h <= 9 {
                    let fh = f * h
                    if fh > 9000 { break }
                    v += sin(2 * .pi * fh * t + phase0 * h) / h / (1 + pow(fh / cutoff, 2))
                    h += 1
                }
                let a = v * env * c.gain * 0.018 * duck(t)
                L[i] += Float(a * (1 - pan)); R[i] += Float(a * pan)
                sendL[i] += Float(a * (1 - pan) * 0.8); sendR[i] += Float(a * pan * 0.8)
            }
        }
    }
    // Bass from the drop on: sine plus a little 2nd/3rd harmonic, eighth-note pulse
    if c.start >= drop - 0.01 {
        let f = hz(c.bass)
        for i in s0..<s1 {
            let t = Double(i) / sr
            let e = (t - c.start).truncatingRemainder(dividingBy: 0.25)
            let env = exp(-e / 0.16) * min(1, (c.end - t) / 0.05)
            let v = sin(2 * .pi * f * t) + 0.35 * sin(4 * .pi * f * t) + 0.12 * sin(6 * .pi * f * t)
            let a = v * env * 0.16 * (c.start >= endCard ? 0.0 : 1) * duck(t)
            L[i] += Float(a); R[i] += Float(a)
        }
    }
}

// MARK: Drums

var rng = SystemRandomNumberGenerator()
func noise() -> Double { Double.random(in: -1...1, using: &rng) }

func kick(at t: Double, gain: Double) {
    let s0 = Int(t * sr), len = Int(0.45 * sr)
    for j in 0..<len where s0 + j < n {
        let tau = Double(j) / sr
        let phase = 2 * .pi * (46 * tau + 110 * 0.032 * (1 - exp(-tau / 0.032)))
        let a = sin(phase) * exp(-tau / 0.26) * gain + noise() * exp(-tau / 0.004) * 0.08 * gain
        L[s0 + j] += Float(a); R[s0 + j] += Float(a)
    }
}

func hat(at t: Double, gain: Double, pan: Double) {
    let s0 = Int(t * sr), len = Int(0.08 * sr)
    var p1 = 0.0, p2 = 0.0
    for j in 0..<len where s0 + j < n {
        let x = noise(); let hp = x - 2 * p1 + p2; p2 = p1; p1 = x   // crude high-pass
        let a = hp * exp(-Double(j) / sr / 0.022) * gain * 0.25
        L[s0 + j] += Float(a * (1 - pan)); R[s0 + j] += Float(a * pan)
    }
}

func clap(at t: Double, gain: Double) {
    let s0 = Int(t * sr), len = Int(0.3 * sr)
    var lp = 0.0, prev = 0.0
    for j in 0..<len where s0 + j < n {
        let tau = Double(j) / sr
        let x = noise(); lp += 0.35 * (x - lp); let bp = lp - prev; prev = lp
        let bursts = tau < 0.03 ? (sin(tau / 0.01 * .pi) > 0 ? 1.0 : 0.6) : 1
        let a = (bp * 2.2 * bursts + sin(2 * .pi * 190 * tau) * 0.25) * exp(-tau / 0.11) * gain
        L[s0 + j] += Float(a); R[s0 + j] += Float(a)
        sendL[s0 + j] += Float(a * 0.6); sendR[s0 + j] += Float(a * 0.6)
    }
}

// Problem section: ticking clock
var tt = 3.3
while tt < drop - 0.05 { hat(at: tt, gain: 0.55, pan: tt.truncatingRemainder(dividingBy: 0.5) < 0.2 ? 0.35 : 0.65); tt += 0.25 }
// Tour groove
var b = 0
var bt = drop
while bt < endCard - 0.01 {
    kick(at: bt, gain: 0.8)
    if b % 2 == 1 && bt >= 9.7 { clap(at: bt, gain: 0.55) }
    hat(at: bt + 0.25, gain: 0.8, pan: 0.6)
    if bt >= 13.2 { hat(at: bt + 0.125, gain: 0.35, pan: 0.4); hat(at: bt + 0.375, gain: 0.35, pan: 0.4) }
    bt += beat; b += 1
}

// MARK: Plucked arpeggio (sixteenths) with ping-pong delay

func pluck(at t: Double, midi: Double, gain: Double, pan: Double) {
    let s0 = Int(t * sr), len = Int(0.5 * sr), f = hz(midi)
    for j in 0..<len where s0 + j < n {
        let tau = Double(j) / sr
        let v = sin(2 * .pi * f * tau) + 0.4 * sin(4 * .pi * f * tau) * exp(-tau / 0.05) + 0.15 * sin(6 * .pi * f * tau) * exp(-tau / 0.03)
        let a = v * exp(-tau / 0.17) * gain * min(1, tau / 0.002)
        for (echo, g, p) in [(0.0, 1.0, pan), (0.375, 0.42, 1 - pan), (0.75, 0.18, pan)] {
            let idx = s0 + j + Int(echo * sr)
            guard idx < n else { continue }
            L[idx] += Float(a * g * (1 - p)); R[idx] += Float(a * g * p)
            sendL[idx] += Float(a * g * 0.5); sendR[idx] += Float(a * g * 0.5)
        }
    }
}
let pattern = [0, 1, 2, 3, 2, 1, 3, 2]
for c in chords where c.start >= drop - 0.01 {
    var s = c.start, step = 0
    let stop = c.start >= endCard ? c.start + 3.0 : min(c.end - 0.15, endCard)
    let tones = c.notes.prefix(4).map { $0 + 12 }
    while s < stop {
        let fade = c.start >= endCard ? max(0, 1 - (s - c.start) / 3.6) : (s < 9.7 ? 0.6 : 1)
        pluck(at: s, midi: tones[pattern[step % pattern.count] % tones.count], gain: 0.11 * fade, pan: step % 2 == 0 ? 0.3 : 0.7)
        s += 0.125; step += 1
    }
}

// MARK: Transitions: whoosh into every cut, impacts on the drop and the end card

for cut in cuts {
    let dur = cut == drop || cut == endCard ? 1.4 : 0.7
    let s0 = Int((cut - dur) * sr), s1 = Int((cut + 0.15) * sr)
    var lpL = 0.0, lpR = 0.0
    for i in max(0, s0)..<min(n, s1) {
        let t = Double(i) / sr, p = (t - (cut - dur)) / dur
        let cutoff = 300 + 7000 * min(1, p) * min(1, p)
        let coef = 1 - exp(-2 * .pi * cutoff / sr)
        lpL += coef * (noise() - lpL); lpR += coef * (noise() - lpR)
        let env = p <= 1 ? pow(max(0, p), 2.2) : max(0, 1 - (t - cut) / 0.15)
        let g = (cut == drop || cut == endCard ? 0.22 : 0.12) * env
        L[i] += Float(lpL * g); R[i] += Float(lpR * g)
        sendL[i] += Float(lpL * g * 0.5); sendR[i] += Float(lpR * g * 0.5)
    }
}
for hit in [drop, endCard] {
    let s0 = Int(hit * sr), len = Int(2.2 * sr)
    for j in 0..<len where s0 + j < n {
        let tau = Double(j) / sr
        let a = sin(2 * .pi * (42 * tau + 60 * 0.05 * (1 - exp(-tau / 0.05)))) * exp(-tau / 0.7) * 0.5
            + noise() * exp(-tau / 0.05) * 0.12
        L[s0 + j] += Float(a); R[s0 + j] += Float(a)
        sendL[s0 + j] += Float(a * 0.4); sendR[s0 + j] += Float(a * 0.4)
    }
}

// MARK: Reverb (Schroeder: 4 combs + 2 all-passes per channel)

func reverb(_ x: [Float], offset: Int) -> [Float] {
    var y = [Float](repeating: 0, count: n)
    for d in [1557, 1617, 1491, 1422].map({ Int(Double($0 + offset) * sr / 44_100) }) {
        var buf = [Float](repeating: 0, count: d), idx = 0, lp: Float = 0
        for i in 0..<n {
            let out = buf[idx]
            lp = out * 0.75 + lp * 0.25
            buf[idx] = x[i] + lp * 0.84
            idx = (idx + 1) % d
            y[i] += out * 0.25
        }
    }
    for d in [556, 441].map({ Int(Double($0 + offset) * sr / 44_100) }) {
        var buf = [Float](repeating: 0, count: d), idx = 0
        for i in 0..<n {
            let b = buf[idx]; let v = y[i] + b * 0.5
            buf[idx] = v; y[i] = b - v * 0.5
            idx = (idx + 1) % d
        }
    }
    return y
}
let wetL = reverb(sendL, offset: 0), wetR = reverb(sendR, offset: 23)

// MARK: Master

let bad = (0..<n).filter { !L[$0].isFinite || !R[$0].isFinite || !wetL[$0].isFinite || !wetR[$0].isFinite }.count
precondition(bad == 0, "\(bad) non-finite samples")
var peak: Float = 0
for i in 0..<n {
    let t = Double(i) / sr
    let fade = Float(min(1, t / 0.08) * min(1, (total - t) / 1.6))
    L[i] = tanh((L[i] + wetL[i] * 0.32) * 1.15) * fade
    R[i] = tanh((R[i] + wetR[i] * 0.32) * 1.15) * fade
    peak = max(peak, abs(L[i]), abs(R[i]))
}
let norm = 0.89 / peak   // −1 dBFS
var sum = 0.0
for i in 0..<n { L[i] *= norm; R[i] *= norm; sum += Double(L[i] * L[i] + R[i] * R[i]) }
print(String(format: "peak -1.0 dBFS, RMS %.1f dBFS", 10 * log10(sum / Double(2 * n))))

// MARK: Write WAV + AAC, then add the music to the video

let args = CommandLine.arguments
let videoIn = URL(fileURLWithPath: args[1]), videoOut = URL(fileURLWithPath: args[2]), wavOut = URL(fileURLWithPath: args[3])
let format = AVAudioFormat(standardFormatWithSampleRate: sr, channels: 2)!
let pcm = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(n))!
pcm.frameLength = AVAudioFrameCount(n)
for i in 0..<n { pcm.floatChannelData![0][i] = L[i]; pcm.floatChannelData![1][i] = R[i] }

try? FileManager.default.removeItem(at: wavOut)
do {
    let wav = try AVAudioFile(forWriting: wavOut, settings: [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: sr, AVNumberOfChannelsKey: 2,
                                                            AVLinearPCMBitDepthKey: 24, AVLinearPCMIsFloatKey: false])
    try wav.write(from: pcm)
}
let m4a = FileManager.default.temporaryDirectory.appendingPathComponent("xa-soundtrack.m4a")
try? FileManager.default.removeItem(at: m4a)
do {
    let aac = try AVAudioFile(forWriting: m4a, settings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: sr, AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: 256_000])
    try aac.write(from: pcm)
}

let comp = AVMutableComposition()
let sem = DispatchSemaphore(value: 0)
Task.detached {
    let video = AVURLAsset(url: videoIn), audio = AVURLAsset(url: m4a)
    let vTrack = try await video.loadTracks(withMediaType: .video)[0]
    let aTrack = try await audio.loadTracks(withMediaType: .audio)[0]
    let vDur = try await video.load(.duration)
    let aDur = try await audio.load(.duration)
    let cv = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid)!
    try cv.insertTimeRange(CMTimeRange(start: .zero, duration: vDur), of: vTrack, at: .zero)
    let ca = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)!
    try ca.insertTimeRange(CMTimeRange(start: .zero, duration: CMTimeMinimum(vDur, aDur)), of: aTrack, at: .zero)
    try? FileManager.default.removeItem(at: videoOut)
    let export = AVAssetExportSession(asset: comp, presetName: AVAssetExportPresetPassthrough)!
    export.outputURL = videoOut
    export.outputFileType = .mp4
    export.exportAsynchronously {
        print(export.status == .completed ? "wrote \(videoOut.path)" : "export failed")
        sem.signal()
    }
}
sem.wait()
