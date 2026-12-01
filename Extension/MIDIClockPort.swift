import CoreMIDI
import Darwin
import os

/// A virtual MIDI source "PedalBeat Clock" that carries PedalBeat's MIDI Clock (24 PPQN, Start / Stop / Continue,
/// Song Position) to every app on the device. Hosts list a plug-in's own MIDI output only inside their routing, but
/// their clock settings list the system's MIDI sources: Loopy Pro's Synchronization panel offers this one as a
/// MIDI Clock source, so Loopy follows PedalBeat's song tempo. Created while MIDI Clock Out is on.
///
/// `send` runs on the render thread: it fills a preallocated event list and passes it to CoreMIDI with the events'
/// host times, so the ticks keep their timing however large the audio buffer.
final class MIDIClockPort: @unchecked Sendable {
    static let name = "PedalBeat Clock"
    private static let log = Logger(subsystem: "com.pedalbeat.au", category: "midi")

    private var client = MIDIClientRef()
    private var source = MIDIEndpointRef()
    /// Why the port couldn't be created (nil: it works).
    private(set) var error: String?
    private let listBytes = 4096
    private let list: UnsafeMutablePointer<MIDIEventList>
    private var ticksPerSecond: Double = 1

    init() {
        list = UnsafeMutableRawPointer.allocate(byteCount: listBytes, alignment: 16).bindMemory(to: MIDIEventList.self, capacity: 1)
        var tb = mach_timebase_info_data_t()
        mach_timebase_info(&tb)
        ticksPerSecond = 1e9 * Double(tb.denom) / Double(tb.numer)
        var status = MIDIClientCreateWithBlock(Self.name as CFString, &client) { _ in }
        if status == noErr { status = MIDISourceCreateWithProtocol(client, Self.name as CFString, ._1_0, &source) }
        if status != noErr {
            error = status == kMIDINotPermitted ? "not permitted here (\(status))" : "error \(status)"
            Self.log.error("MIDI clock port: \(self.error ?? "", privacy: .public)")
        } else {
            Self.log.notice("MIDI clock port \(Self.name, privacy: .public) created")
        }
    }

    deinit {
        if source != 0 { MIDIEndpointDispose(source) }
        if client != 0 { MIDIClientDispose(client) }
        UnsafeMutableRawPointer(list).deallocate()
    }

    var isAvailable: Bool { source != 0 && error == nil }

    /// Render thread: `events` (frame offset, status, data 1, data 2, length) of a buffer that starts at `hostTime`.
    func send(hostTime: UInt64, sampleRate: Double, _ events: ((Int, UInt8, UInt8, UInt8, Int) -> Void) -> Void) {
        guard isAvailable, hostTime != 0 else { return }
        var packet = MIDIEventListInit(list, ._1_0)
        var count = 0
        let perFrame = ticksPerSecond / max(sampleRate, 1)
        events { offset, b0, b1, b2, length in
            // UMP type 1 (system real time / common), group 0.
            var word: UInt32 = 0x1000_0000 | UInt32(b0) << 16
            if length == 3 { word |= UInt32(b1) << 8 | UInt32(b2) }
            let time = hostTime &+ MIDITimeStamp(Double(max(offset, 0)) * perFrame)
            packet = MIDIEventListAdd(list, listBytes, packet, time, 1, &word)
            count += 1
        }
        if count > 0 { MIDIReceivedEventList(source, list) }
    }
}
