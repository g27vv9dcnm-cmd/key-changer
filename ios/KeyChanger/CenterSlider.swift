import SwiftUI

/// まん中に目印のあるスライダー。位置は -1〜1 で、まん中が 0。
/// 触れただけでは値が飛ばず、指を動かした分だけ動く。
struct CenterSlider: View {
    let name: String
    let position: Double
    let valueText: String
    /// 指が触れたとき true、離れたとき false
    let onTouch: (Bool) -> Void
    let onMove: (Double) -> Void
    /// 画面の読み上げ(VoiceOver)で、上下になぞったとき。+1 か -1
    let onStep: (Double) -> Void

    @GestureState private var isTouching = false
    @State private var startPosition: Double?

    private let thumb: CGFloat = 28

    var body: some View {
        GeometryReader { geometry in
            let half = max((geometry.size.width - thumb) / 2, 1)
            ZStack {
                Capsule().fill(Theme.track).frame(height: 6)
                Capsule().fill(Theme.accent)
                    .frame(width: half * abs(position), height: 6)
                    .offset(x: half * position / 2)
                Capsule().fill(Theme.muted).frame(width: 2, height: 16)
                Circle().fill(.white)
                    .overlay(Circle().strokeBorder(.black.opacity(0.12)))
                    .shadow(color: .black.opacity(0.2), radius: 2, y: 1)
                    .frame(width: thumb, height: thumb)
                    .scaleEffect(isTouching ? 1.15 : 1)
                    .offset(x: half * position)
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
            .contentShape(.rect)
            .gesture(DragGesture(minimumDistance: 0)
                .updating($isTouching) { _, state, _ in state = true }
                .onChanged {
                    Self.note("動\(Int($0.translation.width))")
                    move(by: $0.translation.width / half)
                }
                // 画面の動きが間に合わないと、最後の動きは「離した」と一緒に届く。それも取りこぼさない。
                .onEnded { Self.note("離\(Int($0.translation.width))") })
        }
        .frame(height: 44)
        // 電話や画面の切り替えで指の動きが途中で打ち切られたときも、離したものとして扱う
        .onChange(of: isTouching) {
            Self.note(isTouching ? "触" : "終")
            if !isTouching { release() }
        }
        .onDisappear(perform: release)
        .accessibilityElement()
        .accessibilityLabel(name)
        .accessibilityValue(valueText + " " + Self.trace.joined(separator: " "))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: onStep(1)
            case .decrement: onStep(-1)
            @unknown default: break
            }
        }
    }

    static var trace: [String] = []
    static let began = Date.now
    static func note(_ text: String) { trace.append("\(text)@\(Int(Date.now.timeIntervalSince(began) * 1000))") }

    private func move(by distance: Double) {
        if startPosition == nil {
            startPosition = position
            onTouch(true)
        }
        onMove(min(max((startPosition ?? position) + distance, -1), 1))
    }

    private func release() {
        guard startPosition != nil else { return }
        startPosition = nil
        onTouch(false)
    }
}
