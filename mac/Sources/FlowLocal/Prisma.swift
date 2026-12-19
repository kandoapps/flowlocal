import SwiftUI

struct Channels: View {
    var body: some View {
        HStack(spacing: -2) {
            ForEach(0..<3) { i in
                Circle().fill(NL.spectrum[i]).frame(width: 10, height: 10)
            }
        }.accessibilityHidden(true)
    }
}

// A single white audio signal passes through three faces of a glass prism.
struct PrismSignal: View {
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.scenePhase) private var phase
    @State private var hover = false
    var live = false

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 24, paused: reduce || phase != .active)) { clock in
            Canvas { context, size in
                let time = reduce ? 0 : clock.date.timeIntervalSinceReferenceDate
                let w = size.width, h = size.height
                let r = min(w * 0.24, h * 0.47)
                let x = w * 0.47, y = h * 0.54
                let a = CGPoint(x: x, y: y-r)
                let b = CGPoint(x: x-r, y: y+r*0.72)
                let c = CGPoint(x: x+r, y: b.y)
                let d = CGPoint(x: x-r*0.28, y: a.y-r*0.07)
                let e = CGPoint(x: b.x-r*0.26, y: b.y-r*0.14)
                let origin = CGPoint(x: x-r*0.58, y: y)
                func facet(_ vertices: [CGPoint], _ alpha: [Double]) {
                    var path = Path()
                    path.addLines(vertices)
                    path.closeSubpath()
                    let colors = alpha.map { Color(red: 0.78, green: 0.86, blue: 1).opacity($0) }
                    context.fill(path, with: .linearGradient(Gradient(colors: colors), startPoint: vertices[0], endPoint: vertices[1]))
                    context.stroke(path, with: .color(.white.opacity(0.64)), lineWidth: 0.8)
                }
                facet([d,e,b,a], [0.64,0.08,0.28,0.62])
                facet([e,c,b], [0.05,0.48,0.1])
                facet([a,b,c], [0.46,0.04,0.16,0.02,0.58])
                facet([a,c,CGPoint(x:c.x-r*0.12,y:c.y-2)], [0.12,0.65,0.15])
                func beam(_ path: Path, _ color: Color) {
                    context.drawLayer { layer in
                        layer.addFilter(.blur(radius: 7))
                        layer.stroke(path, with: .color(color.opacity(0.84)), lineWidth: 10)
                    }
                    context.stroke(path, with: .color(color), lineWidth: 2)
                    context.stroke(path, with: .color(.white.opacity(0.45)), lineWidth: 0.65)
                }
                var wave = Path()
                for i in 0...128 {
                    let u = Double(i)/128
                    let pulse = sin(u*58-time*3) * sin(u*17+time*1.6)
                    let amp = pow(sin(u * .pi), 3) * (live ? 0.46 : 0.24)
                    let point = CGPoint(x: u*origin.x, y: y + r*amp*pulse)
                    if i == 0 { wave.move(to: point) } else { wave.addLine(to: point) }
                }
                beam(wave, .white)
                for i in 0..<3 {
                    var ray = Path()
                    ray.move(to: origin)
                    let slope = Double(i-1) * (0.32 + sin(time*1.6)*0.045)
                    ray.addLine(to: CGPoint(x:x+r*0.58, y:y+slope*r*0.24))
                    ray.addLine(to: CGPoint(x:w+4, y:y+slope*h))
                    beam(ray, NL.spectrum[i])
                }
                let halo = Path(ellipseIn: CGRect(x:origin.x-28,y:y-28,width:56,height:56))
                context.fill(halo, with: .radialGradient(Gradient(colors:[.white,.white.opacity(0.35),.clear]),center:origin,startRadius:1,endRadius:28))
            }
        }
        .mask(LinearGradient(colors: [.clear,.white,.white,.white,.white,.white],startPoint:.leading,endPoint:.trailing))
        .scaleEffect(hover && !reduce ? 1.055 : 1)
        .motion(Motion.base, value: hover)
        .onHover { hover = $0 }
        .accessibilityHidden(true)
    }
}

struct PrismCover<Content: View>: View {
    var live = false
    @ViewBuilder var content: () -> Content
    var body: some View {
        HStack(spacing: 12) {
            content().padding(.leading, 24).padding(.vertical, 24)
            PrismSignal(live: live).frame(minWidth: 170, maxWidth: .infinity)
        }
        .frame(minHeight: 176)
        .background(Color(red: 0.047, green: 0.047, blue: 0.055))
        .clipShape(RoundedRectangle(cornerRadius: 18))
        .overlay { RoundedRectangle(cornerRadius: 18).strokeBorder(.white.opacity(0.14)) }
        .environment(\.colorScheme, .dark)
    }
}

struct PrismaHeading: View {
    let title: String
    let detail: String

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 32) {
                PageTitle(title).fixedSize()
                Spacer(minLength: 0)
                caption.frame(width: 390, alignment: .leading)
            }
            VStack(alignment: .leading, spacing: 8) { PageTitle(title); caption }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.bottom, 20)
        .overlay(alignment: .bottom) { NL.border.frame(height: 1) }
    }
    private var caption: some View {
        Text(detail).font(NLFont.ui(15)).lineSpacing(3)
            .foregroundStyle(NL.textSecondary).fixedSize(horizontal: false, vertical: true)
    }
}

/// Переключатель разделов с общей скользящей подложкой.
struct PrismaTabs<Value: Hashable>: View {
    let items: [(Value, String, String)]
    @Binding var selection: Value
    @Namespace private var indicator
    @State private var hover: Value?

    var body: some View {
        HStack(spacing: 6) {
            ForEach(items, id: \.0) { value, title, symbol in
                let active = value == selection
                Button {
                    withMotion(Motion.position) { selection = value }
                } label: {
                    VStack(spacing: 7) {
                        Image(systemName: symbol).font(.system(size: 17, weight: .medium))
                            .foregroundStyle(active ? NL.accent : NL.iconTertiary)
                        Text(title).font(NLFont.ui(14, .medium))
                            .lineLimit(1).minimumScaleFactor(0.78)
                            .foregroundStyle(active ? NL.textPrimary : NL.textSecondary)
                    }
                    .frame(maxWidth: .infinity).frame(height: 68)
                    .background {
                        if active {
                            RoundedRectangle(cornerRadius: 13).fill(NL.accentSubtle)
                                .overlay { RoundedRectangle(cornerRadius: 13).strokeBorder(NL.accent.opacity(0.4)) }
                                .matchedGeometryEffect(id: "tab", in: indicator)
                        } else if hover == value {
                            RoundedRectangle(cornerRadius: 13).fill(NL.hover)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { hover = $0 ? value : nil }
                .accessibilityAddTraits(active ? .isSelected : [])
            }
        }
        .motion(Motion.fast, value: hover)
        .nlCard(padding: 6)
    }
}
