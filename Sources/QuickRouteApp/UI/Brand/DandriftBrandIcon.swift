import AppKit
import SwiftUI

/// Dandrift（蒲絮）品牌矢量图标与徽标绘制工具。
enum DandriftBrandIcon {
    /// 生成 18×18pt 菜单栏矢量模板图标（自动适配系统深/浅色菜单栏）。
    static func menuBarImage() -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let image = NSImage(size: size, flipped: false) { _ in
            guard let ctx = NSGraphicsContext.current?.cgContext else {
                return false
            }

            ctx.setAllowsAntialiasing(true)
            ctx.setShouldAntialias(true)
            ctx.setStrokeColor(NSColor.labelColor.cgColor)
            ctx.setFillColor(NSColor.labelColor.cgColor)

            let headCenter = CGPoint(x: 6.8, y: 7.4)

            // 1. 优雅微弯花茎
            let stemPath = CGMutablePath()
            stemPath.move(to: CGPoint(x: 3.1, y: 2.0))
            stemPath.addQuadCurve(to: headCenter, control: CGPoint(x: 4.3, y: 4.9))
            ctx.addPath(stemPath)
            ctx.setLineWidth(1.35)
            ctx.setLineCap(.round)
            ctx.strokePath()

            // 2. 左下半球极简放射绒丝与冠点
            let rayAngles: [CGFloat] = [92, 122, 152, 182, 210, 264, 294, 324, 354]
            for deg in rayAngles {
                let rad = deg * .pi / 180.0
                let start = CGPoint(x: headCenter.x + cos(rad) * 2.1, y: headCenter.y + sin(rad) * 2.1)
                let tip = CGPoint(x: headCenter.x + cos(rad) * 4.9, y: headCenter.y + sin(rad) * 4.9)

                ctx.setLineWidth(0.95)
                ctx.setLineCap(.round)
                ctx.move(to: start)
                ctx.addLine(to: tip)
                ctx.strokePath()

                ctx.addEllipse(in: CGRect(x: tip.x - 0.65, y: tip.y - 0.65, width: 1.3, height: 1.3))
                ctx.fillPath()
            }

            // 3. 花托核心（圆环 + 中心点）
            ctx.setLineWidth(1.1)
            ctx.addEllipse(in: CGRect(x: headCenter.x - 1.85, y: headCenter.y - 1.85, width: 3.7, height: 3.7))
            ctx.strokePath()
            ctx.addEllipse(in: CGRect(x: headCenter.x - 0.65, y: headCenter.y - 0.65, width: 1.3, height: 1.3))
            ctx.fillPath()

            // 4. 右上方 2 枚飘散小蒲絮
            drawMenuBarPappus(in: ctx, center: CGPoint(x: 11.7, y: 11.5), scale: 1.0, tiltDegrees: 38)
            drawMenuBarPappus(in: ctx, center: CGPoint(x: 15.1, y: 14.5), scale: 0.76, tiltDegrees: 50)

            return true
        }
        image.isTemplate = true
        return image
    }

    private static func drawMenuBarPappus(
        in ctx: CGContext,
        center: CGPoint,
        scale: CGFloat,
        tiltDegrees: CGFloat
    ) {
        ctx.saveGState()
        ctx.translateBy(x: center.x, y: center.y)
        ctx.rotate(by: -tiltDegrees * .pi / 180.0)
        ctx.scaleBy(x: scale, y: scale)

        // 籽实与柄
        ctx.setLineWidth(1.0)
        ctx.setLineCap(.round)
        ctx.move(to: CGPoint(x: 0, y: -1.8))
        ctx.addLine(to: CGPoint(x: 0, y: 0.6))
        ctx.strokePath()

        ctx.addEllipse(in: CGRect(x: -0.55, y: -2.15, width: 1.1, height: 1.3))
        ctx.fillPath()

        // 伞状三叉冠毛
        let hub = CGPoint(x: 0, y: 0.6)
        let tips: [CGPoint] = [
            CGPoint(x: -1.65, y: 2.05),
            CGPoint(x: 0.0, y: 2.5),
            CGPoint(x: 1.65, y: 2.05),
        ]
        ctx.setLineWidth(0.85)
        for tip in tips {
            ctx.move(to: hub)
            ctx.addLine(to: tip)
            ctx.strokePath()
            ctx.addEllipse(in: CGRect(x: tip.x - 0.48, y: tip.y - 0.48, width: 0.96, height: 0.96))
            ctx.fillPath()
        }

        ctx.restoreGState()
    }
}

/// M1 · 曜石碳黑（Obsidian Dark）蒲公英 SwiftUI 品牌徽标视图，供引导页、关于页与捕捉浮窗复用。
struct DandriftLogoBadgeView: View {
    var size: CGFloat = 36

    private var cornerRadius: CGFloat {
        size * (185.0 / 824.0)
    }

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            Color(red: 0x27 / 255.0, green: 0x29 / 255.0, blue: 0x2E / 255.0),
                            Color(red: 0x15 / 255.0, green: 0x17 / 255.0, blue: 0x1A / 255.0),
                            Color(red: 0x0A / 255.0, green: 0x0B / 255.0, blue: 0x0D / 255.0),
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )

            // 左下偏中柔白微光晕
            RadialGradient(
                colors: [
                    Color.white.opacity(0.14),
                    Color.white.opacity(0.04),
                    Color.clear,
                ],
                center: UnitPoint(x: 0.34, y: 0.62),
                startRadius: 0,
                endRadius: size * 0.48
            )

            Canvas { context, canvasSize in
                let s = min(canvasSize.width, canvasSize.height)
                // 坐标系映射为 0...100，Y 轴向下（SwiftUI 默认）
                let head = CGPoint(x: s * 0.345, y: s * 0.61)

                // 1. 微弯花茎
                var stem = Path()
                stem.move(to: CGPoint(x: s * 0.175, y: s * 0.92))
                stem.addCurve(
                    to: head,
                    control1: CGPoint(x: s * 0.205, y: s * 0.80),
                    control2: CGPoint(x: s * 0.27, y: s * 0.69)
                )
                context.stroke(
                    stem,
                    with: .linearGradient(
                        Gradient(colors: [
                            Color(white: 0.42),
                            Color(white: 0.72),
                            Color(white: 0.92),
                        ]),
                        startPoint: CGPoint(x: s * 0.175, y: s * 0.92),
                        endPoint: head
                    ),
                    style: StrokeStyle(lineWidth: max(1.2, s * 0.022), lineCap: .round)
                )

                // 2. 放射绒丝与圆点冠尖（数学角度对应 SwiftUI Y 向下，需取负以保持左下半球朝向）
                let outerRadius = s * 0.22
                let innerStart = s * 0.056
                let outerAngles: [Double] = stride(from: 88.0, through: 358.0, by: 22.5).map { $0 }
                for deg in outerAngles {
                    if abs(deg - 236.0) < 16.0 { continue }
                    let rad = deg * .pi / 180.0
                    let p1 = CGPoint(x: head.x + cos(rad) * innerStart, y: head.y - sin(rad) * innerStart)
                    let p2 = CGPoint(x: head.x + cos(rad) * outerRadius, y: head.y - sin(rad) * outerRadius)

                    var ray = Path()
                    ray.move(to: p1)
                    ray.addLine(to: p2)
                    context.stroke(
                        ray,
                        with: .color(Color.white.opacity(0.84)),
                        style: StrokeStyle(lineWidth: max(0.7, s * 0.012), lineCap: .round)
                    )

                    let dotR = max(0.85, s * 0.016)
                    let dotRect = CGRect(x: p2.x - dotR, y: p2.y - dotR, width: dotR * 2, height: dotR * 2)
                    context.fill(Path(ellipseIn: dotRect), with: .color(Color.white.opacity(0.96)))
                }

                // 3. 深黑银边花托核心与中心纯白亮点
                let coreR = s * 0.055
                let coreRect = CGRect(x: head.x - coreR, y: head.y - coreR, width: coreR * 2, height: coreR * 2)
                context.fill(
                    Path(ellipseIn: coreRect),
                    with: .color(Color(red: 0x0D / 255.0, green: 0x0F / 255.0, blue: 0x12 / 255.0))
                )
                context.stroke(
                    Path(ellipseIn: coreRect),
                    with: .color(Color(white: 0.86, opacity: 0.92)),
                    lineWidth: max(0.9, s * 0.015)
                )

                let jewelR = max(0.9, s * 0.018)
                let jewelRect = CGRect(x: head.x - jewelR, y: head.y - jewelR, width: jewelR * 2, height: jewelR * 2)
                context.fill(Path(ellipseIn: jewelRect), with: .color(.white))

                // 4. 右上方 3 枚伞状蒲絮
                drawSwiftUIPappus(
                    in: &context,
                    center: CGPoint(x: s * 0.555, y: s * 0.415),
                    scale: s * 0.00145,
                    tiltDegrees: 34,
                    color: .white.opacity(0.98)
                )
                drawSwiftUIPappus(
                    in: &context,
                    center: CGPoint(x: s * 0.72, y: s * 0.285),
                    scale: s * 0.00112,
                    tiltDegrees: 45,
                    color: Color(white: 0.82, opacity: 0.90)
                )
                drawSwiftUIPappus(
                    in: &context,
                    center: CGPoint(x: s * 0.85, y: s * 0.195),
                    scale: s * 0.00086,
                    tiltDegrees: 57,
                    color: Color(white: 0.64, opacity: 0.82)
                )
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(Color.white.opacity(0.18), lineWidth: max(0.75, size * 0.018))
        )
        .shadow(color: .black.opacity(0.28), radius: max(1.5, size * 0.06), x: 0, y: max(1, size * 0.03))
    }

    private func drawSwiftUIPappus(
        in context: inout GraphicsContext,
        center: CGPoint,
        scale: CGFloat,
        tiltDegrees: Double,
        color: Color
    ) {
        context.drawLayer { layer in
            layer.translateBy(x: center.x, y: center.y)
            layer.rotate(by: .degrees(tiltDegrees))
            layer.scaleBy(x: scale, y: scale)

            // 籽实与柄（SwiftUI Y 轴向下：顶部伞冠在负 Y，底部籽实在正 Y）
            var stalk = Path()
            stalk.move(to: CGPoint(x: 0, y: 42))
            stalk.addLine(to: CGPoint(x: 0, y: -12))
            layer.stroke(
                stalk,
                with: .color(color),
                style: StrokeStyle(lineWidth: 5.5, lineCap: .round)
            )

            let seedRect = CGRect(x: -5.5, y: 31, width: 11, height: 18)
            layer.fill(Path(ellipseIn: seedRect), with: .color(color))

            // 伞状放射冠毛
            let hub = CGPoint(x: 0, y: -12)
            let bristleAngles: [Double] = [-48, 0, 48]
            for deg in bristleAngles {
                let rad = deg * .pi / 180.0
                let len: CGFloat = deg == 0 ? 48 : 42
                let tip = CGPoint(x: hub.x + sin(rad) * len, y: hub.y - cos(rad) * len)

                var bristle = Path()
                bristle.move(to: hub)
                bristle.addLine(to: tip)
                layer.stroke(
                    bristle,
                    with: .color(color),
                    style: StrokeStyle(lineWidth: 4.5, lineCap: .round)
                )

                let dotR: CGFloat = 5.8
                layer.fill(
                    Path(ellipseIn: CGRect(x: tip.x - dotR, y: tip.y - dotR, width: dotR * 2, height: dotR * 2)),
                    with: .color(color)
                )
            }
        }
    }
}
