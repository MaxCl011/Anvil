import SwiftUI

/// Launch intro: centered Anvil mark ringed by two opposing semi-circles that swirl,
/// then expand outward and fade out cleanly as the main interface reveals underneath.
struct AnvilSplashView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var subtitle: String? = nil
    var detail: String? = nil
    var onRevealStart: (() -> Void)? = nil
    let onFinished: () -> Void

    @State private var logoScale: CGFloat = 0.88
    @State private var logoOpacity: Double = 0.0
    @State private var ringRotation: Double = -20
    @State private var ringScale: CGFloat = 0.92
    @State private var ringOpacity: Double = 0.0
    @State private var ringLineWidth: CGFloat = 3.0
    @State private var backdropOpacity: Double = 1.0
    @State private var hasDismissed = false

    var body: some View {
        ZStack {
            // Adaptive native window backdrop with subtle forge warmth
            AnvilTheme.surfaceWindow
                .overlay(
                    RadialGradient(
                        colors: [
                            AnvilTheme.ember.opacity(0.09),
                            Color.clear
                        ],
                        center: .center,
                        startRadius: 10,
                        endRadius: 240
                    )
                )
                .opacity(backdropOpacity)

            ZStack {
                // Two opposing semi-circles swirling around the Anvil mark
                ZStack {
                    SemiCircleArc(startAngle: .degrees(210), endAngle: .degrees(348))
                        .stroke(
                            AngularGradient(
                                gradient: Gradient(stops: [
                                    .init(color: AnvilTheme.ember.opacity(0.0), location: 0.0),
                                    .init(color: AnvilTheme.ember.opacity(0.55), location: 0.55),
                                    .init(color: AnvilTheme.emberBright, location: 1.0)
                                ]),
                                center: .center,
                                startAngle: .degrees(210),
                                endAngle: .degrees(348)
                            ),
                            style: StrokeStyle(lineWidth: ringLineWidth, lineCap: .round)
                        )

                    SemiCircleArc(startAngle: .degrees(30), endAngle: .degrees(168))
                        .stroke(
                            AngularGradient(
                                gradient: Gradient(stops: [
                                    .init(color: AnvilTheme.ember.opacity(0.0), location: 0.0),
                                    .init(color: Color.primary.opacity(0.28), location: 0.50),
                                    .init(color: AnvilTheme.ember, location: 1.0)
                                ]),
                                center: .center,
                                startAngle: .degrees(30),
                                endAngle: .degrees(168)
                            ),
                            style: StrokeStyle(lineWidth: ringLineWidth, lineCap: .round)
                        )
                }
                .frame(width: 152, height: 152)
                .rotationEffect(.degrees(ringRotation))
                .scaleEffect(ringScale)
                .opacity(ringOpacity)

                // Centered Anvil logo mark
                AnvilMarkView(size: 82)
                    .scaleEffect(logoScale)
                    .opacity(logoOpacity)

                if let subtitle, !subtitle.isEmpty {
                    VStack(spacing: 4) {
                        Text(subtitle)
                            .font(.callout.weight(.medium))
                            .foregroundStyle(.primary)
                        if let detail, !detail.isEmpty {
                            Text(detail)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                                .frame(maxWidth: 340)
                        }
                    }
                    .offset(y: detail != nil ? 124 : 112)
                    .opacity(logoOpacity)
                }
            }
        }
        .ignoresSafeArea()
        .contentShape(Rectangle())
        .onTapGesture {
            dismissImmediately()
        }
        .task {
            await runSequence()
        }
    }

    @MainActor
    private func runSequence() async {
        if reduceMotion {
            logoScale = 1.0
            ringScale = 1.0
            withAnimation(.easeOut(duration: 0.18)) {
                logoOpacity = 1.0
                ringOpacity = 0.85
            }
            try? await Task.sleep(nanoseconds: 280_000_000)
            guard !hasDismissed else { return }
            onRevealStart?()
            withAnimation(.easeOut(duration: 0.24)) {
                logoOpacity = 0.0
                ringOpacity = 0.0
                backdropOpacity = 0.0
            }
            try? await Task.sleep(nanoseconds: 260_000_000)
            finish()
            return
        }

        // Phase 1: Crisp logo settle + swirling two semi-circles
        withAnimation(.easeOut(duration: 0.26)) {
            logoScale = 1.0
            logoOpacity = 1.0
            ringScale = 1.0
            ringOpacity = 1.0
        }

        withAnimation(.timingCurve(0.42, 0.0, 0.20, 1.0, duration: 0.86)) {
            ringRotation = 340
        }

        try? await Task.sleep(nanoseconds: 780_000_000)
        guard !hasDismissed else { return }

        // Phase 2: Semi-circles expand outward and fade out as the app content reveals
        onRevealStart?()
        withAnimation(.timingCurve(0.22, 0.85, 0.36, 1.0, duration: 0.50)) {
            ringRotation = 410
            ringScale = 2.65
            ringLineWidth = 1.2
            ringOpacity = 0.0
            logoScale = 1.08
            logoOpacity = 0.0
            backdropOpacity = 0.0
        }

        try? await Task.sleep(nanoseconds: 520_000_000)
        finish()
    }

    private func dismissImmediately() {
        guard !hasDismissed else { return }
        hasDismissed = true
        onRevealStart?()
        withAnimation(.easeOut(duration: 0.16)) {
            ringOpacity = 0.0
            logoOpacity = 0.0
            backdropOpacity = 0.0
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.17) {
            onFinished()
        }
    }

    private func finish() {
        guard !hasDismissed else { return }
        hasDismissed = true
        onFinished()
    }
}

private struct SemiCircleArc: Shape {
    let startAngle: Angle
    let endAngle: Angle

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let radius = min(rect.width, rect.height) / 2
        path.addArc(
            center: center,
            radius: radius,
            startAngle: startAngle,
            endAngle: endAngle,
            clockwise: false
        )
        return path
    }
}
