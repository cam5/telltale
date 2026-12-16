import Foundation

public struct AudioIncident: Codable, Equatable, Sendable {
    public var t_ms: Int          // offset from the anchor
    public var kind: String       // config_change | engine_stopped | stall | format_changed | restarted | restart_failed | device_lost
    public var detail: String
    public init(t_ms: Int, kind: String, detail: String) { self.t_ms = t_ms; self.kind = kind; self.detail = detail }
}
public struct Pause: Codable, Equatable, Sendable {
    public var start_ms: Int; public var end_ms: Int
    public init(start_ms: Int, end_ms: Int) { self.start_ms = start_ms; self.end_ms = end_ms }
}

public struct Manifest: Codable, Sendable {
    public struct Anchor: Codable, Sendable { public var wall_epoch_ms: Int64; public var wall_iso: String; public var clock: String }
    public struct Display: Codable, Sendable { public var id: UInt32; public var width_pt: Int; public var height_pt: Int; public var scale_factor: Double; public var origin_x: Int; public var origin_y: Int }
    public struct Video: Codable, Sendable { public var file: String; public var width: Int; public var height: Int; public var start_offset_ms: Double; public var duration_ms: Int; public var frames: Int; public var dropped_writer_not_ready: Int }
    public struct Audio: Codable, Sendable {
        public var enabled: Bool; public var codec: String; public var sample_rate: Double; public var channels: Int
        public var frames_received: Int64; public var received_ms: Int      // frames / rate
        public var recorded_span_ms: Int                                   // first to last buffer, host clock
        public var last_buffer_offset_ms: Int
        public var ended_early: Bool                                       // no audio for the final seconds of the session
        public var buffers_not_accepted: Int                                // mic buffers the writer did not take
        public var incidents: [AudioIncident]
        public var input: Input?                                            // nil with --no-mic
    }
    public struct Input: Codable, Sendable {
        public var uid: String; public var name: String
        public var selection: String                                        // chosen (--input) | default, as at the start
    }
    public struct Privacy: Codable, Sendable { public var redact_text: Bool; public var secure_input_keys_dropped: Int; public var pause_hotkey: String }
    public var format_version = 1
    public var session_id: String
    public var tool: String
    public var os_version: String
    public var anchor: Anchor
    public var display: Display
    public var video: Video
    public var audio: Audio
    public var pauses: [Pause]
    public var privacy: Privacy
    public var event_tap_incidents: [String]
    public var ledger_events: Int
    public var files: [String]
}
