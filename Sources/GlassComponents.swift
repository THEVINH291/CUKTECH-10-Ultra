import SwiftUI

// MARK: - Ambient Liquid Glass Backdrop (Zero-Blur Static Metal Texture — macOS 26 / 27)

struct LiquidGlassBackdrop: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ZStack {
            (colorScheme == .dark
                ? Color(red: 0.05, green: 0.07, blue: 0.11).opacity(0.68)
                : Color(red: 0.93, green: 0.96, blue: 1.0).opacity(0.60))

            // Smooth RadialGradients need NO Gaussian .blur() pass and cache into a single Metal texture
            GeometryReader { geo in
                let w = geo.size.width
                let h = geo.size.height
                ZStack {
                    Circle()
                        .fill(
                            RadialGradient(
                                colors: [Color.cyan.opacity(colorScheme == .dark ? 0.18 : 0.16), .clear],
                                center: .center, startRadius: 0, endRadius: max(w, h) * 0.45
                            )
                        )
                        .frame(width: w * 0.85, height: w * 0.85)
                        .position(x: w * 0.20, y: h * 0.16)

                    Circle()
                        .fill(
                            RadialGradient(
                                colors: [Color.blue.opacity(colorScheme == .dark ? 0.16 : 0.14), .clear],
                                center: .center, startRadius: 0, endRadius: max(w, h) * 0.44
                            )
                        )
                        .frame(width: w * 0.80, height: w * 0.80)
                        .position(x: w * 0.84, y: h * 0.26)

                    Circle()
                        .fill(
                            RadialGradient(
                                colors: [Color.mint.opacity(colorScheme == .dark ? 0.12 : 0.11), .clear],
                                center: .center, startRadius: 0, endRadius: max(w, h) * 0.42
                            )
                        )
                        .frame(width: w * 0.75, height: w * 0.75)
                        .position(x: w * 0.54, y: h * 0.90)
                }
            }
            .drawingGroup()
        }
        .ignoresSafeArea()
    }
}

// MARK: - Concentric Liquid Glass Card (GPU-Optimized for Locked 60fps Scrolling on macOS 26)

struct LiquidCardModifier: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme
    var cornerRadius: CGFloat = 24
    var tint: Color? = nil
    var interactive: Bool = false

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content
            .background {
                ZStack {
                    shape.fill(.ultraThinMaterial)
                    if let tint {
                        shape.fill(tint)
                    }
                    shape.fill(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(colorScheme == .dark ? 0.08 : 0.35),
                                Color.white.opacity(colorScheme == .dark ? 0.01 : 0.06)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                }
            }
            .overlay {
                shape.strokeBorder(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(colorScheme == .dark ? 0.24 : 0.65),
                            Color.white.opacity(colorScheme == .dark ? 0.06 : 0.18)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 0.85
                )
            }
            .clipShape(shape)
    }
}

extension View {
    func liquidCard(
        cornerRadius: CGFloat = 24,
        tint: Color? = nil,
        interactive: Bool = false
    ) -> some View {
        modifier(LiquidCardModifier(cornerRadius: cornerRadius, tint: tint, interactive: interactive))
    }
}

// MARK: - Status Pill Badge (Zero Continuous 60fps Redraws)

struct StatusGlassPill: View {
    let text: String
    let color: Color
    var pulse: Bool = false

    var body: some View {
        HStack(spacing: 7) {
            Circle()
                .fill(color)
                .frame(width: 7.5, height: 7.5)
                .shadow(color: pulse ? color.opacity(0.75) : .clear, radius: 4)
            Text(text)
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .foregroundStyle(.primary)
                .lineLimit(1)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .glassEffect(.regular.tint(color.opacity(0.14)), in: Capsule())
    }
}

/// Lightweight frosted pill for badges INSIDE glass cards (avoids expensive nested glass-on-glass refraction)
struct InnerBadgePill: View {
    let text: String
    let color: Color

    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .bold, design: .rounded))
            .monospacedDigit()
            .foregroundStyle(color)
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(
                Capsule()
                    .fill(color.opacity(0.14))
                    .overlay(Capsule().strokeBorder(color.opacity(0.24), lineWidth: 0.75))
            )
    }
}

// MARK: - Power Ring Gauge (120W GaN Hero)

struct PowerRingGauge: View {
    let watts: Double
    let maxWatts: Double
    let subtitle: String

    private var progress: Double {
        min(max(watts / max(maxWatts, 1), 0), 1)
    }

    private var ringGradient: AngularGradient {
        AngularGradient(
            gradient: Gradient(colors: [.cyan, .blue, .mint, .cyan]),
            center: .center,
            startAngle: .degrees(-90),
            endAngle: .degrees(270)
        )
    }

    var body: some View {
        ZStack {
            Circle()
                .stroke(Color.primary.opacity(0.09), style: StrokeStyle(lineWidth: 14, lineCap: .round))

            Circle()
                .trim(from: 0, to: progress)
                .stroke(ringGradient, style: StrokeStyle(lineWidth: 14, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .shadow(color: Color.cyan.opacity(0.35), radius: 10)
                .animation(.spring(response: 0.55, dampingFraction: 0.82), value: progress)

            VStack(spacing: 2) {
                Text("TỔNG CÔNG SUẤT")
                    .font(.system(size: 9.5, weight: .bold, design: .rounded))
                    .tracking(1.1)
                    .foregroundStyle(.secondary)

                HStack(alignment: .firstTextBaseline, spacing: 2) {
                    Text(String(format: "%.1f", watts))
                        .font(.system(size: 36, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .contentTransition(.numericText())
                    Text("W")
                        .font(.system(size: 15, weight: .semibold, design: .rounded))
                        .foregroundStyle(.secondary)
                }

                Text(subtitle)
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: 168, height: 168)
    }
}

// MARK: - Dual Real-Time Charts (Downsampled for <0.2ms Canvas Render)

private enum ChartPerformanceHelper {
    static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f
    }()

    static func downsample(_ samples: [PowerSample], maxPoints: Int = 120) -> [PowerSample] {
        guard samples.count > maxPoints, maxPoints >= 2 else { return samples }
        let strideVal = Double(samples.count - 1) / Double(maxPoints - 1)
        var out: [PowerSample] = []
        out.reserveCapacity(maxPoints)
        for i in 0..<maxPoints {
            let idx = min(samples.count - 1, Int((Double(i) * strideVal).rounded()))
            out.append(samples[idx])
        }
        return out
    }
}

struct WattageAreaChartView: View {
    let samples: [PowerSample]
    let currentWatts: Double
    var title: String = "Công suất (W)"

    private var plotted: [PowerSample] {
        ChartPerformanceHelper.downsample(samples)
    }

    private var maxAxisWatts: Double {
        let peak = plotted.map(\.totalWatts).max() ?? 0
        if peak <= 30 { return 40 }
        if peak <= 60 { return 75 }
        if peak <= 95 { return 100 }
        return 125
    }

    var body: some View {
        let ptsSamples = plotted
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(title)
                    .font(.system(size: 14, weight: .bold, design: .rounded))
                Spacer()
                InnerBadgePill(text: String(format: "%.1f W", currentWatts), color: .orange)
            }

            GeometryReader { geo in
                let maxY = maxAxisWatts
                let chartH = max(geo.size.height - 22, 40)
                let chartW = max(geo.size.width - 34, 40)

                ZStack(alignment: .topLeading) {
                    Canvas { context, _ in
                        let steps = 4
                        for i in 0...steps {
                            let y = chartH * CGFloat(i) / CGFloat(steps)
                            var grid = Path()
                            grid.move(to: CGPoint(x: 0, y: y))
                            grid.addLine(to: CGPoint(x: chartW, y: y))
                            context.stroke(
                                grid,
                                with: .color(Color.primary.opacity(i == steps ? 0.14 : 0.06)),
                                style: StrokeStyle(lineWidth: 1, dash: i == steps ? [] : [3, 3])
                            )
                        }

                        guard ptsSamples.count > 1 else { return }
                        let stepX = chartW / CGFloat(max(ptsSamples.count - 1, 1))
                        let pts: [CGPoint] = ptsSamples.enumerated().map { idx, s in
                            let x = CGFloat(idx) * stepX
                            let clamped = min(max(s.totalWatts, 0), maxY)
                            let y = chartH * (1.0 - clamped / maxY)
                            return CGPoint(x: x, y: y)
                        }

                        var line = Path()
                        line.move(to: pts[0])
                        for i in 1..<pts.count {
                            line.addLine(to: pts[i])
                        }

                        var area = line
                        area.addLine(to: CGPoint(x: pts.last!.x, y: chartH))
                        area.addLine(to: CGPoint(x: pts.first!.x, y: chartH))
                        area.closeSubpath()

                        context.fill(
                            area,
                            with: .linearGradient(
                                Gradient(colors: [Color.orange.opacity(0.34), Color.orange.opacity(0.05), .clear]),
                                startPoint: CGPoint(x: 0, y: 0),
                                endPoint: CGPoint(x: 0, y: chartH)
                            )
                        )
                        context.stroke(
                            line,
                            with: .color(Color.orange),
                            style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round)
                        )

                        if let last = pts.last {
                            context.fill(Path(ellipseIn: CGRect(x: last.x - 5, y: last.y - 5, width: 10, height: 10)), with: .color(.orange.opacity(0.35)))
                            context.fill(Path(ellipseIn: CGRect(x: last.x - 2.5, y: last.y - 2.5, width: 5, height: 5)), with: .color(.white))
                        }
                    }

                    VStack(alignment: .trailing) {
                        Text("W")
                            .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                            .foregroundStyle(.secondary)
                        ForEach([1.0, 0.66, 0.33, 0.0], id: \.self) { frac in
                            Text("\(Int((maxY * frac).rounded()))")
                                .font(.system(size: 10, weight: .medium, design: .rounded))
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                            if frac > 0 { Spacer() }
                        }
                    }
                    .frame(width: 30, height: chartH, alignment: .trailing)
                    .offset(x: chartW + 4, y: -6)

                    chartTimeTicks(samples: ptsSamples, width: chartW)
                        .offset(y: chartH + 5)
                }
            }
            .frame(height: 178)
        }
        .padding(16)
        .liquidCard(cornerRadius: 22)
    }
}

struct VoltageCurrentChartView: View {
    let samples: [PowerSample]
    let currentVoltageV: Double
    let totalCurrentA: Double
    var title: String = "Điện áp (V) & Dòng điện (A)"
    var voltageLabel: String = "Điện áp (V)"
    var currentLabel: String = "Dòng điện (A)"

    private var plotted: [PowerSample] {
        ChartPerformanceHelper.downsample(samples)
    }

    var body: some View {
        let ptsSamples = plotted
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(title)
                    .font(.system(size: 14, weight: .bold, design: .rounded))
                Spacer()
                InnerBadgePill(text: String(format: "%.2fV · %.2fA", currentVoltageV, totalCurrentA), color: .cyan)
            }

            GeometryReader { geo in
                let maxY: Double = 30.0
                let chartH = max(geo.size.height - 22, 40)
                let chartW = max(geo.size.width - 30, 40)

                ZStack(alignment: .topLeading) {
                    Canvas { context, _ in
                        for i in 0...3 {
                            let y = chartH * CGFloat(i) / 3.0
                            var grid = Path()
                            grid.move(to: CGPoint(x: 0, y: y))
                            grid.addLine(to: CGPoint(x: chartW, y: y))
                            context.stroke(
                                grid,
                                with: .color(Color.primary.opacity(i == 3 ? 0.14 : 0.06)),
                                style: StrokeStyle(lineWidth: 1, dash: i == 3 ? [] : [3, 3])
                            )
                        }

                        guard ptsSamples.count > 1 else { return }
                        let stepX = chartW / CGFloat(max(ptsSamples.count - 1, 1))

                        var vLine = Path()
                        for (idx, s) in ptsSamples.enumerated() {
                            let x = CGFloat(idx) * stepX
                            let y = chartH * (1.0 - min(max(s.primaryVoltageV, 0), maxY) / maxY)
                            if idx == 0 { vLine.move(to: CGPoint(x: x, y: y)) } else { vLine.addLine(to: CGPoint(x: x, y: y)) }
                        }
                        context.stroke(vLine, with: .color(Color.blue), style: StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round))

                        var aLine = Path()
                        for (idx, s) in ptsSamples.enumerated() {
                            let x = CGFloat(idx) * stepX
                            let y = chartH * (1.0 - min(max(s.totalCurrentA, 0), maxY) / maxY)
                            if idx == 0 { aLine.move(to: CGPoint(x: x, y: y)) } else { aLine.addLine(to: CGPoint(x: x, y: y)) }
                        }
                        context.stroke(aLine, with: .color(Color.cyan), style: StrokeStyle(lineWidth: 2.0, lineCap: .round, dash: [4, 3]))
                    }

                    VStack(alignment: .trailing) {
                        ForEach([30, 20, 10, 0], id: \.self) { val in
                            Text("\(val)")
                                .font(.system(size: 10, weight: .medium, design: .rounded))
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                            if val > 0 { Spacer() }
                        }
                    }
                    .frame(width: 24, height: chartH, alignment: .trailing)
                    .offset(x: chartW + 4, y: -4)

                    chartTimeTicks(samples: ptsSamples, width: chartW)
                        .offset(y: chartH + 5)
                }
            }
            .frame(height: 158)

            HStack(spacing: 14) {
                HStack(spacing: 5) {
                    Circle().fill(Color.blue).frame(width: 7, height: 7)
                    Text(voltageLabel)
                        .font(.system(size: 11, weight: .medium, design: .rounded))
                        .foregroundStyle(.secondary)
                }
                HStack(spacing: 5) {
                    Circle().fill(Color.cyan).frame(width: 7, height: 7)
                    Text(currentLabel)
                        .font(.system(size: 11, weight: .medium, design: .rounded))
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
        }
        .padding(16)
        .liquidCard(cornerRadius: 22)
    }
}

private func chartTimeTicks(samples: [PowerSample], width: CGFloat) -> some View {
    let count = samples.count
    let indices: [Int] = count >= 4
        ? [0, count / 3, (count * 2) / 3, count - 1]
        : (count >= 2 ? [0, count - 1] : (count == 1 ? [0] : []))

    return HStack {
        ForEach(indices, id: \.self) { idx in
            Text(ChartPerformanceHelper.timeFormatter.string(from: samples[idx].timestamp))
                .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                .foregroundStyle(.secondary)
            if idx != indices.last { Spacer() }
        }
    }
    .frame(width: width)
}

// MARK: - Live Multi-Port Power Area Chart (Used in TFT Preview)

struct LivePowerChartView: View {
    let samples: [PowerSample]
    let showPerPort: Bool

    var body: some View {
        GeometryReader { geo in
            let maxY: Double = 120.0
            let w = geo.size.width
            let h = geo.size.height

            ZStack(alignment: .topLeading) {
                Canvas { context, size in
                    let gridLevels: [Double] = [0, 30, 60, 90, 120]
                    for level in gridLevels {
                        let y = size.height * (1.0 - level / maxY)
                        var path = Path()
                        path.move(to: CGPoint(x: 0, y: y))
                        path.addLine(to: CGPoint(x: size.width, y: y))
                        context.stroke(
                            path,
                            with: .color(Color.primary.opacity(level == 0 ? 0.14 : 0.06)),
                            style: StrokeStyle(lineWidth: 1, dash: level == 0 ? [] : [4, 4])
                        )
                    }

                    guard samples.count > 1 else { return }

                    func makePoints(_ keyPath: KeyPath<PowerSample, Double>) -> [CGPoint] {
                        let stepX = size.width / CGFloat(max(samples.count - 1, 1))
                        return samples.enumerated().map { idx, sample in
                            let x = CGFloat(idx) * stepX
                            let clamped = min(max(sample[keyPath: keyPath], 0), maxY)
                            let y = size.height * (1.0 - clamped / maxY)
                            return CGPoint(x: x, y: y)
                        }
                    }

                    func smoothPath(points: [CGPoint]) -> Path {
                        var path = Path()
                        guard let first = points.first else { return path }
                        path.move(to: first)
                        for i in 1..<points.count {
                            let prev = points[i - 1]
                            let curr = points[i]
                            let midX = (prev.x + curr.x) / 2
                            path.addCurve(to: curr, control1: CGPoint(x: midX, y: prev.y), control2: CGPoint(x: midX, y: curr.y))
                        }
                        return path
                    }

                    let totalPts = makePoints(\.totalWatts)
                    let totalLine = smoothPath(points: totalPts)
                    var areaPath = totalLine
                    if let last = totalPts.last, let first = totalPts.first {
                        areaPath.addLine(to: CGPoint(x: last.x, y: size.height))
                        areaPath.addLine(to: CGPoint(x: first.x, y: size.height))
                        areaPath.closeSubpath()
                    }

                    context.fill(
                        areaPath,
                        with: .linearGradient(
                            Gradient(colors: [Color.cyan.opacity(0.32), Color.blue.opacity(0.08), .clear]),
                            startPoint: CGPoint(x: 0, y: 0),
                            endPoint: CGPoint(x: 0, y: size.height)
                        )
                    )
                    context.stroke(
                        totalLine,
                        with: .linearGradient(Gradient(colors: [.cyan, .blue, .mint]), startPoint: .zero, endPoint: CGPoint(x: size.width, y: 0)),
                        style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round)
                    )

                    if showPerPort {
                        let series: [(KeyPath<PowerSample, Double>, Color)] = [
                            (\.c1Watts, PortID.c1.tint),
                            (\.c2Watts, PortID.c2.tint),
                            (\.c3Watts, PortID.c3.tint),
                            (\.aWatts, PortID.usbA.tint)
                        ]
                        for (kp, col) in series {
                            context.stroke(
                                smoothPath(points: makePoints(kp)),
                                with: .color(col.opacity(0.75)),
                                style: StrokeStyle(lineWidth: 1.4, lineCap: .round, lineJoin: .round)
                            )
                        }
                    }

                    if let last = totalPts.last {
                        context.fill(Path(ellipseIn: CGRect(x: last.x - 6, y: last.y - 6, width: 12, height: 12)), with: .color(.cyan.opacity(0.35)))
                        context.fill(Path(ellipseIn: CGRect(x: last.x - 3, y: last.y - 3, width: 6, height: 6)), with: .color(.white))
                    }
                }

                VStack {
                    ForEach([120, 90, 60, 30], id: \.self) { val in
                        Text("\(val)W")
                            .font(.system(size: 10, weight: .medium, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(.secondary.opacity(0.8))
                        if val != 30 { Spacer() }
                    }
                }
                .padding(.vertical, 2)
                .frame(height: max(h - 14, 20), alignment: .topLeading)
                .allowsHitTesting(false)
            }
            .frame(width: w, height: h)
        }
    }
}

// MARK: - Virtual 1.57" TFT Charger Screen Preview (CUKTECH 10 Ultra)

struct ChargerTFTPreview: View {
    let totalWatts: Double
    let ports: [PortState]
    let settings: ChargerSettings
    let samples: [PowerSample]

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 30, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [Color(red: 0.17, green: 0.19, blue: 0.23), Color(red: 0.08, green: 0.09, blue: 0.12)],
                        startPoint: .topLeading, endPoint: .bottomTrailing
                    )
                )
                .overlay(RoundedRectangle(cornerRadius: 30, style: .continuous).strokeBorder(Color.white.opacity(0.18), lineWidth: 1))
                .shadow(color: .black.opacity(0.35), radius: 18, x: 0, y: 10)

            ZStack {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(Color.black)

                screenContent
                    .opacity(0.28 + settings.previewBrightness * 0.72)
                    .rotationEffect(.degrees(Double(settings.previewRotation.rawValue)))
                    .animation(.spring(response: 0.45, dampingFraction: 0.8), value: settings.previewRotation)
                    .padding(14)
            }
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Color.cyan.opacity(0.35), lineWidth: 1))
            .padding(16)
        }
        .frame(width: 248, height: 248)
    }

    @ViewBuilder
    private var screenContent: some View {
        switch settings.previewTheme {
        case .telemetry:
            VStack(spacing: 8) {
                HStack {
                    Text(settings.screenLanguage == .chinese ? "酷态科 10 Ultra" : "CUKTECH 10U")
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .foregroundStyle(.cyan)
                    Spacer()
                    Text(settings.screenDirectionLock ? "LOCK" : "AUTO")
                        .font(.system(size: 9, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.mint)
                }

                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    Text(String(format: "%.1f", totalWatts))
                        .font(.system(size: 32, weight: .heavy, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.white)
                    Text("W")
                        .font(.system(size: 14, weight: .bold, design: .rounded))
                        .foregroundStyle(.cyan)
                    Spacer()
                }

                Divider().overlay(Color.white.opacity(0.15))

                VStack(spacing: 5) {
                    ForEach(ports) { p in
                        HStack {
                            Text(p.id.rawValue)
                                .font(.system(size: 10, weight: .bold, design: .monospaced))
                                .foregroundStyle(p.isEnabled ? p.id.tint : .gray)
                                .frame(width: 22, alignment: .leading)
                            Text(String(format: "%4.1fV", p.voltage))
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(.white.opacity(0.75))
                            Text(String(format: "%4.1fA", p.current))
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(.white.opacity(0.75))
                            Spacer()
                            Text(p.isEnabled ? String(format: "%4.1fW", p.watts) : "OFF")
                                .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                                .foregroundStyle(p.isEnabled ? .white : .red.opacity(0.85))
                        }
                    }
                }
            }

        case .minimal:
            VStack(spacing: 8) {
                Spacer()
                Text(settings.screenLanguage == .chinese ? "总输出功率" : "TOTAL OUTPUT")
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundStyle(.cyan.opacity(0.85))
                HStack(alignment: .firstTextBaseline, spacing: 2) {
                    Text(String(format: "%.1f", totalWatts))
                        .font(.system(size: 46, weight: .black, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.white)
                    Text("W")
                        .font(.system(size: 18, weight: .bold, design: .rounded))
                        .foregroundStyle(.cyan)
                }
                Text("GaN 120W · \(settings.sceneMode.title)")
                    .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(.mint)
                Spacer()
            }

        case .waveform:
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("POWER CURVE")
                        .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                        .foregroundStyle(.cyan)
                    Spacer()
                    Text(String(format: "%.1fW", totalWatts))
                        .font(.system(size: 12, weight: .bold, design: .monospaced))
                        .foregroundStyle(.white)
                }
                LivePowerChartView(samples: Array(samples.suffix(36)), showPerPort: false)
                    .frame(height: 112)
                HStack {
                    Text("MAX 120W")
                    Spacer()
                    Text(settings.screenTimeout.label)
                }
                .font(.system(size: 9.5, design: .monospaced))
                .foregroundStyle(.white.opacity(0.65))
            }
        }
    }
}
