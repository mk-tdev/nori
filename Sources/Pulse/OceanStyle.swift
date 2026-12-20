import SwiftUI

private struct WindowMaterial: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .underWindowBackground
        view.blendingMode = .behindWindow
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}

struct OceanBackground: View {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        Group {
            if reduceTransparency {
                Color(nsColor: .windowBackgroundColor)
            } else {
                WindowMaterial()
            }
        }
        .ignoresSafeArea()
    }
}

private struct OceanPanel: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    let accent: Color?

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
        content
            .background {
                shape.fill(reduceTransparency ? Color(white: 0.18) : .white.opacity(0.055))
                if !reduceTransparency {
                    shape.fill(LinearGradient(colors: [(accent ?? .white).opacity(accent == nil ? 0.025 : 0.07), .clear],
                                              startPoint: .topLeading, endPoint: .bottomTrailing))
                }
            }
            .overlay {
                shape.strokeBorder(.white.opacity(contrast == .increased ? 0.36 : 0.1))
                    .allowsHitTesting(false)
            }
    }
}

extension View {
    func oceanPanel(accent: Color? = nil) -> some View {
        modifier(OceanPanel(accent: accent))
    }

    @ViewBuilder
    func primaryAction() -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26, *) {
            buttonStyle(.glassProminent)
        } else {
            buttonStyle(.borderedProminent)
        }
        #else
        buttonStyle(.borderedProminent)
        #endif
    }
}
