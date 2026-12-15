import SwiftUI

struct ContentView: View {
    @EnvironmentObject var engine: ReloadEngine
    @AppStorage("interval_sec") private var intervalSec: Int = 2   // default B = 2s

    // A B C D E  ->  1 2 3 4 5 seconds
    private let presets: [(String, Int)] = [("A", 1), ("B", 2), ("C", 3), ("D", 4), ("E", 5)]

    var body: some View {
        ZStack {
            Color.monoBg.ignoresSafeArea()
            ScrollView {
                VStack(spacing: 0) {
                    modeRow.padding(.bottom, 12)
                    browserCard.padding(.bottom, 20)

                    // Status line
                    Capsule()
                        .fill(lineColor)
                        .frame(height: 14)
                        .animation(.easeInOut(duration: 0.3), value: engine.status)
                        .padding(.bottom, 40)

                    presetRow.padding(.bottom, 12)

                    // Value in Roman numerals: number yellow, "s" grey
                    (Text(toRoman(intervalSec)).foregroundColor(.monoAccent)
                        + Text("s").foregroundColor(Color(hex: 0x94A3B8)))
                        .font(.system(size: 20, weight: .bold))

                    Slider(value: Binding(
                        get: { Double(intervalSec) },
                        set: { intervalSec = Int($0.rounded()) }
                    ), in: 1...100, step: 1)
                    .tint(Color(hex: 0x80CBC4))
                    .disabled(engine.running)
                    .padding(.top, 4)
                    .padding(.bottom, 20)

                    Button {
                        if engine.running { engine.stop() } else { engine.start(intervalSeconds: intervalSec) }
                    } label: {
                        Text(engine.running ? "STOP" : "START")
                            .font(.system(size: 22, weight: .bold))
                            .foregroundColor(engine.running ? .white : .monoOnAccent)
                            .frame(maxWidth: .infinity, minHeight: 64)
                            .background(
                                RoundedRectangle(cornerRadius: 32)
                                    .fill(engine.running ? Color.monoRed : Color.monoAccent)
                            )
                    }
                }
                .padding(16)
            }
        }
    }

    // Mobile / Desktop
    private var modeRow: some View {
        HStack(spacing: 8) {
            modeChip(title: "📱 Mobile", desktop: false)
            modeChip(title: "🖥 Desktop", desktop: true)
        }
    }

    private func modeChip(title: String, desktop: Bool) -> some View {
        let selected = engine.desktopMode == desktop
        return Button {
            engine.setDesktopMode(desktop)
        } label: {
            Text(title)
                .font(.system(size: 16, weight: .bold))
                .foregroundColor(selected ? .monoOnAccent : .white)
                .frame(maxWidth: .infinity, minHeight: 48)
                .background(
                    RoundedRectangle(cornerRadius: 24)
                        .fill(selected ? Color.monoAccent : Color.monoBar)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 24)
                        .stroke(selected ? Color.clear : Color.monoBorder, lineWidth: 1)
                )
        }
    }

    // A B C D E
    private var presetRow: some View {
        HStack(spacing: 8) {
            ForEach(presets, id: \.0) { (label, sec) in
                let selected = intervalSec == sec
                Button {
                    intervalSec = sec
                } label: {
                    Text(label)
                        .font(.system(size: 16, weight: .bold))
                        .foregroundColor(selected ? .monoOnAccent : .white)
                        .frame(maxWidth: .infinity, minHeight: 40)
                        .background(
                            RoundedRectangle(cornerRadius: 20)
                                .fill(selected ? Color.monoAccent : Color.monoBar)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 20)
                                .stroke(selected ? Color.clear : Color.monoBorder, lineWidth: 1)
                        )
                }
                .disabled(engine.running)
            }
        }
        .opacity(engine.running ? 0.5 : 1)
    }

    private var lineColor: Color {
        guard engine.running else { return .monoIdle }
        switch engine.status {
        case .good: return .monoGreen
        case .slow: return .monoYellow
        case .error: return .monoRed
        case .idle: return .monoIdle
        }
    }

    private var loading: Bool { engine.running && engine.progress < 1 }

    // Frosted mini browser: content hidden, only the reload activity shows
    private var browserCard: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "lock.fill")
                    .font(.system(size: 11))
                    .foregroundColor(Color(hex: 0xCBD5E1))
                Spacer(minLength: 8)
                if loading {
                    ProgressView().progressViewStyle(.circular).tint(.monoAccent).scaleEffect(0.7)
                } else {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(.monoMuted)
                }
            }
            .padding(.horizontal, 12)
            .frame(height: 36)
            .background(Color.monoBar)

            ProgressView(value: engine.running ? engine.progress : 0)
                .progressViewStyle(.linear)
                .tint(.monoAccent)
                .frame(height: 3)
                .opacity(loading ? 1 : 0)

            ZStack {
                if engine.running, let wv = engine.webView {
                    BrowserView(webView: wv)
                        .blur(radius: 25)            // page not readable
                    Color.monoBg.opacity(0.92)       // frost
                } else {
                    Color.monoBg
                    Text("Press Start")
                        .font(.system(size: 15))
                        .foregroundColor(.monoMuted)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()
        }
        .frame(height: 360)
        .background(Color.monoCard)
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(Color.monoBorder, lineWidth: 1))
    }

    private func toRoman(_ nIn: Int) -> String {
        var n = nIn
        if n <= 0 { return String(nIn) }
        let values = [100, 90, 50, 40, 10, 9, 5, 4, 1]
        let sym = ["C", "XC", "L", "XL", "X", "IX", "V", "IV", "I"]
        var out = ""
        for i in 0..<values.count {
            while n >= values[i] { out += sym[i]; n -= values[i] }
        }
        return out
    }
}
