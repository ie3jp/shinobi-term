import SwiftUI

struct ANSIColor: Equatable {
    let red: UInt8
    let green: UInt8
    let blue: UInt8

    var color: Color {
        Color(red: Double(red) / 255, green: Double(green) / 255, blue: Double(blue) / 255)
    }

    /// Same 16 base colors as SwiftTerm's `terminalAppColors`, so Read mode
    /// matches the live terminal.
    static let base: [ANSIColor] = [
        .init(red: 0, green: 0, blue: 0), .init(red: 194, green: 54, blue: 33),
        .init(red: 37, green: 188, blue: 36), .init(red: 173, green: 173, blue: 39),
        .init(red: 73, green: 46, blue: 225), .init(red: 211, green: 56, blue: 211),
        .init(red: 51, green: 187, blue: 200), .init(red: 203, green: 204, blue: 205),
        .init(red: 129, green: 131, blue: 131), .init(red: 252, green: 57, blue: 31),
        .init(red: 49, green: 231, blue: 34), .init(red: 234, green: 236, blue: 35),
        .init(red: 88, green: 51, blue: 255), .init(red: 249, green: 53, blue: 248),
        .init(red: 20, green: 240, blue: 240), .init(red: 233, green: 235, blue: 235),
    ]

    static let defaultForeground = ANSIColor(red: 230, green: 230, blue: 230)
    static let defaultBackground = ANSIColor(red: 0, green: 0, blue: 0)

    static func indexed(_ index: Int) -> ANSIColor {
        switch index {
        case 0..<16:
            return base[index]
        case 16..<232:
            let levels: [UInt8] = [0x00, 0x5F, 0x87, 0xAF, 0xD7, 0xFF]
            let value = index - 16
            return ANSIColor(red: levels[(value / 36) % 6], green: levels[(value / 6) % 6], blue: levels[value % 6])
        case 232..<256:
            let gray = UInt8(8 + (index - 232) * 10)
            return ANSIColor(red: gray, green: gray, blue: gray)
        default:
            return defaultForeground
        }
    }
}

struct ANSIStyle: Equatable {
    var foreground: ANSIColor?
    var background: ANSIColor?
    var bold = false
    var dim = false
    var italic = false
    var underline = false
    var inverse = false
    var strikethrough = false

    mutating func apply(_ parameters: [Int]) {
        var index = 0
        while index < parameters.count {
            let code = parameters[index]
            index += 1
            switch code {
            case 0: self = ANSIStyle()
            case 1: bold = true
            case 2: dim = true
            case 3: italic = true
            case 4: underline = true
            case 7: inverse = true
            case 9: strikethrough = true
            case 21: underline = true
            case 22: bold = false; dim = false
            case 23: italic = false
            case 24: underline = false
            case 27: inverse = false
            case 29: strikethrough = false
            case 30...37: foreground = ANSIColor.base[code - 30]
            case 39: foreground = nil
            case 40...47: background = ANSIColor.base[code - 40]
            case 49: background = nil
            case 90...97: foreground = ANSIColor.base[code - 90 + 8]
            case 100...107: background = ANSIColor.base[code - 100 + 8]
            case 38, 48, 58:
                let (color, consumed) = Self.extendedColor(parameters, from: index)
                index += consumed
                if code == 38 { foreground = color }
                if code == 48 { background = color }
            default:
                break
            }
        }
    }

    private static func extendedColor(_ parameters: [Int], from index: Int) -> (ANSIColor?, Int) {
        guard index < parameters.count else { return (nil, 0) }
        switch parameters[index] {
        case 5 where index + 1 < parameters.count:
            return (ANSIColor.indexed(parameters[index + 1]), 2)
        case 2 where index + 3 < parameters.count:
            let channel = { (value: Int) in UInt8(clamping: value) }
            return (ANSIColor(
                red: channel(parameters[index + 1]),
                green: channel(parameters[index + 2]),
                blue: channel(parameters[index + 3])
            ), 4)
        default:
            return (nil, 1)
        }
    }

    var resolvedForeground: ANSIColor? {
        inverse ? (background ?? ANSIColor.defaultBackground) : foreground
    }

    var resolvedBackground: ANSIColor? {
        inverse ? (foreground ?? ANSIColor.defaultForeground) : background
    }
}

enum ANSIText {
    static func attributed(_ line: String) -> AttributedString {
        var result = AttributedString()
        var style = ANSIStyle()
        var pending = String.UnicodeScalarView()
        var scanner = ANSIScanner(line)

        func flush() {
            guard !pending.isEmpty else { return }
            var run = AttributedString(String(pending))
            decorate(&run, with: style)
            result.append(run)
            pending = String.UnicodeScalarView()
        }

        while let token = scanner.next() {
            switch token {
            case .text(let scalar):
                if scalar.value >= 0x20 || scalar == "\t" {
                    pending.append(scalar)
                }
            case .sgr(let parameters):
                flush()
                style.apply(parameters)
            case .ignored:
                break
            }
        }
        flush()
        return result
    }

    private static func decorate(_ run: inout AttributedString, with style: ANSIStyle) {
        if style.dim {
            run.foregroundColor = (style.resolvedForeground ?? ANSIColor.defaultForeground).color.opacity(0.6)
        } else if let foreground = style.resolvedForeground {
            run.foregroundColor = foreground.color
        }
        if let background = style.resolvedBackground {
            run.backgroundColor = background.color
        }
        var intent: InlinePresentationIntent = []
        if style.bold { intent.insert(.stronglyEmphasized) }
        if style.italic { intent.insert(.emphasized) }
        if !intent.isEmpty { run.inlinePresentationIntent = intent }
        if style.underline { run.underlineStyle = .single }
        if style.strikethrough { run.strikethroughStyle = .single }
    }
}
