import Foundation

func assTime(_ ms: Int) -> String {
    let cs = max(0, Int((Double(ms) / 10).rounded())); let h = cs / 360000, m = cs / 6000 % 60, s = cs / 100 % 60
    return String(format: "%d:%02d:%02d.%02d", h, m, s, cs % 100)
}
func assText(_ s: String) -> String {
    s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "{", with: "\\{")
        .replacingOccurrences(of: "}", with: "\\}").replacingOccurrences(of: "\n", with: " ⏎ ")
}
func ring(_ r: Int) -> String {   // circle outline of radius r, bbox (0,0)-(2r,2r)
    let k = Int(Double(r) * 0.5523)
    return "m 0 \(r) b 0 \(r - k) \(r - k) 0 \(r) 0 b \(r + k) 0 \(2 * r) \(r - k) \(2 * r) \(r) b \(2 * r) \(r + k) \(r + k) \(2 * r) \(r) \(2 * r) b \(r - k) \(2 * r) 0 \(r + k) 0 \(r)"
}

public let clickShowMs = 400
public let clickRadius = 24
/// Mouse marks are drawn this long after their ledger time, one 30 fps frame: the screen reacts after the input
/// event, so a mark drawn at the event time is on screen before the click it marks. The ledger keeps the event time.
public let mouseDrawDelayMs = 33

/// overlay.ass generated from the ledger only, on the video's own timeline (`t_video_ms`).
/// width/height are the video size, which equals the display size in points, so ledger coordinates map 1:1
/// when the display is the main display at origin (0,0).
public func makeASS(_ events: [LedgerEvent], width: Int, height: Int, mouseDelayMs: Int = mouseDrawDelayMs) -> String {
    var s = """
    [Script Info]
    ScriptType: v4.00+
    PlayResX: \(width)
    PlayResY: \(height)
    WrapStyle: 2
    ScaledBorderAndShadow: yes

    [V4+ Styles]
    Format: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, OutlineColour, BackColour, Bold, Italic, Underline, StrikeOut, ScaleX, ScaleY, Spacing, Angle, BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginV, Encoding
    Style: Shape,Helvetica,20,&H000000FF,&H000000FF,&H000000FF,&H00000000,0,0,0,0,100,100,0,0,1,5,0,7,0,0,0,1
    Style: Typed,Helvetica,30,&H00FFFFFF,&H00FFFFFF,&H00000000,&H80000000,1,0,0,0,100,100,0,0,3,3,0,2,40,40,60,1
    Style: Keys,Helvetica,26,&H0000FFFF,&H0000FFFF,&H00000000,&H80000000,1,0,0,0,100,100,0,0,3,3,0,1,40,40,130,1
    Style: Note,Helvetica,22,&H00FFFFFF,&H00FFFFFF,&H00000000,&H80000000,0,0,0,0,100,100,0,0,3,2,0,7,20,20,20,1

    [Events]
    Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text

    """
    func line(_ a: Int, _ b: Int, _ style: String, _ text: String) {
        s += "Dialogue: 0,\(assTime(a)),\(assTime(b)),\(style),,0,0,0,,\(text)\n"
    }
    for e in events {
        let t = e.t_video_ms, d = e.duration_ms ?? 0
            let m = t + mouseDelayMs   // mouse marks only
        switch e.type {
        case "mouse.click", "mouse.doubleclick":
            guard let p = e.pos else { break }
            let dbl = e.type == "mouse.doubleclick", r = dbl ? clickRadius + 12 : clickRadius
            line(m, m + (dbl ? clickShowMs + 200 : clickShowMs), "Shape",
                 "{\\an7\\pos(\(p.x - r),\(p.y - r))\\p1\\1a&HFF&\\bord\(dbl ? 8 : 5)\\3c&H0000FF&}\(ring(r))")
        case "mouse.drag":
            guard let p = e.pos, let q = e.pos_end else { break }
            line(m, m + d + clickShowMs, "Shape", "{\\an7\\pos(0,0)\\p1\\1a&HFF&\\bord5\\3c&H00A5FF&}m \(p.x) \(p.y) l \(q.x) \(q.y) l \(p.x) \(p.y)")
            line(m, m + d + clickShowMs, "Shape", "{\\an7\\pos(\(p.x - 12),\(p.y - 12))\\p1\\1a&HFF&\\bord5\\3c&H00A5FF&}\(ring(12))")
            line(m + d, m + d + clickShowMs, "Shape", "{\\an7\\pos(\(q.x - 12),\(q.y - 12))\\p1\\1a&HFF&\\bord5\\3c&H00A5FF&}\(ring(12))")
        case "mouse.scroll":
            guard let p = e.pos else { break }
            line(t, t + d + clickShowMs, "Note", "{\\an5\\pos(\(p.x),\(p.y))}scroll \(e.scroll_dx ?? 0),\(e.scroll_dy ?? 0)")
        case "key.type":
            line(t, t + d + 1500, "Typed", assText(e.text ?? ""))
        case "key.shortcut":
            line(t, t + 1500, "Keys", assText(e.text ?? ""))
        case "app.focus":
            line(t, t + 2000, "Note", "app: " + assText(e.text ?? ""))
        default: break
        }
    }
    return s
}
