import SwiftUI

@MainActor
final class EditorState: ObservableObject {
    @Published var tool: Tool { didSet { UserDefaults.standard.set(tool.rawValue, forKey: "editor.tool") } }
    @Published var color: Int { didSet { UserDefaults.standard.set(color, forKey: "editor.color"); onStyle() } }
    @Published var size: Int { didSet { UserDefaults.standard.set(size, forKey: "editor.size"); onStyle() } }
    @Published var canUndo = false

    var onStyle: () -> Void = {}
    var undo: () -> Void = {}
    var copy: () -> Void = {}
    var save: () -> Void = {}
    var readText: () -> Void = {}
    var cancel: () -> Void = {}

    init() {
        let d = UserDefaults.standard
        let last = Tool(rawValue: d.string(forKey: "editor.tool") ?? "") ?? .arrow
        tool = last == .select ? .arrow : last
        color = min(max(d.integer(forKey: "editor.color"), 0), Ink.all.count - 1)
        size = d.object(forKey: "editor.size") == nil ? 1 : min(max(d.integer(forKey: "editor.size"), 0), 2)
    }
}

/// Seçimin altında duran araç çubuğu
struct EditorBar: View {
    @ObservedObject var state: EditorState

    var body: some View {
        HStack(spacing: 8) {
            HStack(spacing: 1) {
                ForEach(Tool.allCases, id: \.self) { t in
                    BarButton(symbol: t.symbol, help: "\(t.title)  \(t.key.uppercased())", on: state.tool == t) { state.tool = t }
                }
            }
            .padding(4)
            .barSurface()

            HStack(spacing: 0) {
                ForEach(Ink.all.indices, id: \.self) { i in
                    Button { state.color = i } label: {
                        Circle()
                            .fill(Color(nsColor: Ink.all[i]))
                            .overlay(Circle().strokeBorder(.white.opacity(i == 5 ? 0.35 : 0), lineWidth: 1))
                            .frame(width: 14, height: 14)
                            .padding(3)
                            .overlay(Circle().strokeBorder(.white, lineWidth: 1.5).opacity(state.color == i ? 1 : 0))
                            .frame(width: 24, height: 30)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("\(i + 1)")
                }
                Color.white.opacity(0.14).frame(width: 1, height: 18).padding(.horizontal, 6)
                ForEach(0..<3) { i in
                    Button { state.size = i } label: {
                        Circle()
                            .fill(.white.opacity(state.size == i ? 1 : 0.38))
                            .frame(width: [5, 8, 12][i], height: [5, 8, 12][i])
                            .frame(width: 22, height: 30)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(L("Kalınlık", "Thickness"))
                }
            }
            .padding(.horizontal, 8).padding(.vertical, 4)
            .barSurface()

            HStack(spacing: 1) {
                BarButton(symbol: "arrow.uturn.backward", help: L("Geri al  ⌘Z", "Undo  ⌘Z"), action: state.undo)
                    .disabled(!state.canUndo)
                BarButton(symbol: "text.viewfinder", help: L("Yazı seç  ⇧⌘C", "Select text  ⇧⌘C"), action: state.readText)
                BarButton(symbol: "square.and.arrow.down", help: L("Farklı kaydet  ⌘S", "Save as  ⌘S"), action: state.save)
                BarButton(symbol: "xmark", help: L("Vazgeç  ⎋", "Cancel  ⎋"), action: state.cancel)
                Button(action: state.copy) {
                    Text(L("Kopyala", "Copy"))
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.black)
                        .padding(.horizontal, 14)
                        .frame(height: 30)
                        .background(.white, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                        .contentShape(Rectangle())
                }
                .buttonStyle(PressStyle())
                .help("↩")
                .padding(.leading, 5)
            }
            .padding(4)
            .barSurface()
        }
        .fixedSize()
        .environment(\.colorScheme, .dark)
    }
}

private struct BarButton: View {
    let symbol: String
    let help: String
    var on = false
    let action: () -> Void
    @State private var hover = false
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(on ? .black : .white.opacity(enabled ? 0.92 : 0.28))
                .frame(width: 32, height: 30)
                .background {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(on ? .white : .white.opacity(hover && enabled ? 0.12 : 0))
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .onHover { hover = $0 }
        .help(help)
    }
}

struct PressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.94 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

extension View {
    /// Altındaki görüntü ne olursa olsun okunsun diye cam değil, neredeyse opak nötr siyah
    func barSurface() -> some View {
        background {
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .fill(Color(white: 0.09).opacity(0.96))
                .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).strokeBorder(.white.opacity(0.12), lineWidth: 0.5))
                .shadow(color: .black.opacity(0.35), radius: 14, y: 5)
        }
    }
}
