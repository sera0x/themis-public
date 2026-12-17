// Vendored from kubai-icons packages/swift (Line style), trimmed for THEMIS:
// rest pose only (no LineMotion poses/dashes/bends — THEMIS icons are still).
// Copyright (c) 2026 Kubai087. Kubai Icons License — see KubaiLineIcon.swift.

import SwiftUI

/// The colours a line icon is painted in. THEMIS uses one colour (white on
/// black, black on the white play circle), so light/area/badge are unused
/// by the outline/fill variants drawn here.
struct LinePalette {
    var dark: Color
    var light: Color
    var area: Color
    var badge: Color?

    func color(_ ink: LineInk) -> Color {
        switch ink {
        case .dark: return dark
        case .light: return light
        case .area: return area
        case .black: return .black
        case .white: return .white
        case .badge(let base): return badge ?? color(base)
        }
    }
}

/// Draws a line scene at rest, the way the browser draws lineMarkup() and
/// the Kubai Swift package draws it with no motion pose applied. Gap/occ
/// masks (e.g. shuffle's crossing) are honoured exactly as upstream.
enum LineRenderer {
    private static let box = Path(CGRect(x: -6, y: -6, width: 36, height: 36))

    static func draw(_ scene: LineScene, palette: LinePalette, in ctx: GraphicsContext, size: CGSize) {
        var c = ctx
        let unit = min(size.width, size.height) / 24
        c.translateBy(x: (size.width - unit * 24) / 2, y: (size.height - unit * 24) / 2)
        c.scaleBy(x: unit, y: unit)
        c.drawLayer { root in
            for item in scene.items {
                root.drawLayer { layer in
                    paint(item.op, mask: false, palette: palette)(&layer)
                    for mask in item.masks {
                        var m = layer
                        m.blendMode = .destinationIn
                        m.drawLayer { mc in
                            mc.fill(box, with: .color(.white))
                            for op in mask { paint(op, mask: true, palette: palette)(&mc) }
                        }
                    }
                }
            }
        }
    }

    /// One shape at rest: ghost layers (motion-only) stay hidden.
    private static func paint(_ op: LineOp, mask: Bool, palette: LinePalette) -> (inout GraphicsContext) -> Void {
        return { ctx in
            guard !op.ghost else { return }
            var g = ctx
            if let tf = op.tf { g.concatenate(tf) }
            if mask { g.blendMode = op.ink == .black ? .destinationOut : .normal }
            let shading = GraphicsContext.Shading.color(mask ? .white : palette.color(op.ink))
            switch op.style {
            case .fill(let eo):
                g.fill(op.path, with: shading, style: FillStyle(eoFill: eo))
            case .stroke(let width, let butt, let miter, _):
                g.stroke(op.path, with: shading, style: StrokeStyle(lineWidth: width, lineCap: butt ? .butt : .round,
                                                                     lineJoin: miter ? .miter : .round, miterLimit: 4))
            case .fillStroke(let width, _):
                g.fill(op.path, with: shading)
                g.stroke(op.path, with: shading, style: StrokeStyle(lineWidth: width, lineCap: .butt, lineJoin: .round, miterLimit: 4))
            }
        }
    }
}
