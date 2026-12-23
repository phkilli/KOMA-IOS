import SwiftUI

struct KomaLaunchOverlayView: View {
    static let baseColor = Color(red: 0.027, green: 0.031, blue: 0.059)

    @EnvironmentObject var store: KomaStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let coordinator: AppLaunchCoordinator

    @State private var logoAppeared = false
    @State private var sheenProgress: CGFloat = -1.2

    private let particles: [LaunchParticle] = LaunchParticle.presets

    var body: some View {
        let accent = store.selectedTheme.accentColor
        let secondary = store.selectedTheme.secondaryColor
        let isPad = UIDevice.current.userInterfaceIdiom == .pad

        ZStack {
            Self.baseColor.ignoresSafeArea()

            // Animated Aurora Backdrop (Locked 120Hz ProMotion)
            GeometryReader { geo in
                let maxDim = max(geo.size.width, geo.size.height)
                TimelineView(.animation(paused: reduceMotion || coordinator.isExiting)) { timeline in
                    let t = timeline.date.timeIntervalSinceReferenceDate
                    ZStack {
                        RadialGradient(
                            colors: [accent.opacity(0.32), Color.clear],
                            center: UnitPoint(
                                x: 0.25 + 0.12 * sin(t * 0.7),
                                y: 0.28 + 0.10 * cos(t * 0.6)
                            ),
                            startRadius: 20,
                            endRadius: max(380, maxDim * 0.58)
                        )

                        RadialGradient(
                            colors: [secondary.opacity(0.24), Color.clear],
                            center: UnitPoint(
                                x: 0.78 + 0.10 * cos(t * 0.55),
                                y: 0.68 + 0.12 * sin(t * 0.65)
                            ),
                            startRadius: 20,
                            endRadius: max(340, maxDim * 0.54)
                        )

                        if !reduceMotion {
                            Canvas { context, size in
                                for p in particles {
                                    let cycle = (t * p.speed + p.phase).truncatingRemainder(dividingBy: 1.0)
                                    let y = size.height * (1.08 - cycle * 1.18)
                                    let x = size.width * p.xRatio + sin(t * p.driftFreq + p.phase * 6.28) * 18
                                    let alpha = sin(cycle * .pi) * p.maxOpacity
                                    let rect = CGRect(x: x, y: y, width: p.size, height: p.size)
                                    context.opacity = max(0, alpha)
                                    context.fill(
                                        Circle().path(in: rect),
                                        with: .color(p.useSecondary ? secondary : accent)
                                    )
                                }
                            }
                        }
                    }
                    .frame(width: geo.size.width, height: geo.size.height)
                }
            }
            .ignoresSafeArea()

            // Centerpiece Wordmark & Diagonal Sheen
            VStack(spacing: isPad ? 10 : 8) {
                Text("コマ")
                    .font(.system(size: isPad ? 19 : 16, weight: .bold, design: .rounded))
                    .tracking(isPad ? 12 : 10)
                    .foregroundStyle(accent.opacity(0.75))

                wordmarkWithSheen(accent: accent, isPad: isPad)
                    .shadow(color: accent.opacity(0.45), radius: 22, x: 0, y: 0)
            }
            .scaleEffect(logoAppeared ? 1.0 : 0.92)
            .opacity(logoAppeared ? 1.0 : 0.0)

            // Bottom Frosted Liquid Glass Status Pill
            VStack {
                Spacer()
                VStack(spacing: 8) {
                    Text(coordinator.statusMessage)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.92))
                        .contentTransition(.numericText())

                    GeometryReader { geo in
                        let clamped = min(max(coordinator.progress, 0.05), 1.0)
                        ZStack(alignment: .leading) {
                            Capsule()
                                .fill(Color.white.opacity(0.16))
                            Capsule()
                                .fill(store.selectedTheme.accentGradient)
                                .frame(width: geo.size.width * clamped)
                                .shadow(color: accent.opacity(0.6), radius: 6, x: 0, y: 0)
                        }
                    }
                    .frame(width: 160, height: 3.5)
                    .animation(.easeOut(duration: 0.28), value: coordinator.progress)
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
                .background(.ultraThinMaterial, in: Capsule())
                .overlay(
                    Capsule()
                        .strokeBorder(Color.white.opacity(0.22), lineWidth: 0.8)
                )
                .padding(.bottom, 54)
            }
        }
        .scaleEffect(coordinator.isExiting && !reduceMotion ? 1.12 : 1.0)
        .blur(radius: coordinator.isExiting && !reduceMotion ? 10 : 0)
        .opacity(coordinator.isExiting ? 0.0 : 1.0)
        .allowsHitTesting(!coordinator.isExiting)
        .onAppear {
            if reduceMotion {
                logoAppeared = true
            } else {
                withAnimation(.spring(response: 0.65, dampingFraction: 0.82)) {
                    logoAppeared = true
                }
                withAnimation(.easeInOut(duration: 1.15).delay(0.2)) {
                    sheenProgress = 1.4
                }
            }
        }
    }

    private func wordmarkWithSheen(accent: Color, isPad: Bool) -> some View {
        let baseText = Text("KOMA")
            .font(.system(size: isPad ? 62 : 48, weight: .black, design: .rounded))
            .tracking(isPad ? 15 : 12)

        return baseText
            .foregroundStyle(
                LinearGradient(
                    colors: [.white, .white.opacity(0.88), accent.opacity(0.75)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
            .overlay {
                if !reduceMotion {
                    GeometryReader { geo in
                        LinearGradient(
                            colors: [.clear, .white.opacity(0.85), .clear],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                        .frame(width: geo.size.width * 0.45)
                        .rotationEffect(.degrees(18))
                        .offset(x: sheenProgress * geo.size.width)
                    }
                    .mask(baseText)
                }
            }
    }
}

private struct LaunchParticle: Sendable {
    let xRatio: Double
    let speed: Double
    let phase: Double
    let driftFreq: Double
    let size: Double
    let maxOpacity: Double
    let useSecondary: Bool

    static let presets: [LaunchParticle] = (0..<24).map { idx in
        let seed = Double(idx)
        return LaunchParticle(
            xRatio: (sin(seed * 12.9898) * 0.5 + 0.5),
            speed: 0.045 + Double(idx % 5) * 0.015,
            phase: Double(idx) / 24.0,
            driftFreq: 0.6 + Double(idx % 4) * 0.25,
            size: 2.5 + Double(idx % 4) * 1.4,
            maxOpacity: 0.28 + Double(idx % 3) * 0.14,
            useSecondary: idx % 3 == 0
        )
    }
}
