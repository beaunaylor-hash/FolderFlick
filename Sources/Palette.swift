import AppKit
import SwiftUI

enum Destination {
    case folder(URL)
    case browse
}

final class PaletteState: ObservableObject {
    let file: URL
    let folders: [URL]
    @Published var highlighted: Int?
    init(file: URL, folders: [URL]) { self.file = file; self.folders = Array(folders.prefix(4)) }
}

private enum Ring {
    static let radius: CGFloat = 96
    static let tile = CGSize(width: 112, height: 64)
    static let size = CGSize(width: 320, height: 272)
    // Coordinates in the SwiftUI view, with a top-left origin.
    static let offsets = [CGPoint(x: 0, y: -radius), CGPoint(x: radius, y: 0),
                          CGPoint(x: 0, y: radius), CGPoint(x: -radius, y: 0)]
    static func rect(_ index: Int) -> CGRect {
        let p = offsets[index]
        return CGRect(x: (size.width - tile.width) / 2 + p.x,
                      y: (size.height - tile.height) / 2 + p.y, width: tile.width, height: tile.height)
    }
}

private struct PaletteView: View {
    @ObservedObject var state: PaletteState
    var body: some View {
        ZStack {
            Circle()
                .strokeBorder(Color.primary.opacity(0.24), lineWidth: 1.5)
                .frame(width: Ring.radius * 2, height: Ring.radius * 2)
                .accessibilityHidden(true)
            ForEach(0..<4) { index in
                let folder = index < state.folders.count ? state.folders[index] : nil
                let selected = state.highlighted == index
                let rect = Ring.rect(index)
                VStack(spacing: 3) {
                    Image(systemName: folder == nil ? "folder.badge.plus" : "folder.fill")
                        .font(.system(size: 22, weight: .medium))
                        .foregroundStyle(selected ? Color.white : .accentColor)
                    Text(folder?.lastPathComponent ?? "Choose folder…")
                        .font(.system(size: 12, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                    if let folder, state.folders.contains(where: { $0 != folder && $0.lastPathComponent == folder.lastPathComponent }) {
                        Text(folder.deletingLastPathComponent().lastPathComponent).font(.system(size: 9)).lineLimit(1)
                    }
                }
                .padding(.horizontal, 5)
                .frame(width: rect.width, height: rect.height)
                .foregroundStyle(selected ? Color.white : .primary)
                .background {
                    if selected { RoundedRectangle(cornerRadius: 16).fill(Color.accentColor) }
                    else { RoundedRectangle(cornerRadius: 16).fill(.regularMaterial) }
                }
                .overlay {
                    if selected { RoundedRectangle(cornerRadius: 16).strokeBorder(Color.accentColor, lineWidth: 3) }
                }
                .shadow(color: .black.opacity(0.21), radius: 3, y: 1)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(folder?.path ?? "Choose folder")
                .position(x: rect.midX, y: rect.midY)
            }
        }
        .frame(width: Ring.size.width, height: Ring.size.height)
    }
}

final class Palette {
    private let panel: NSPanel
    let state: PaletteState

    static func appKitPoint(_ point: CGPoint) -> NSPoint {
        NSPoint(x: point.x, y: (NSScreen.screens.first?.frame.maxY ?? 0) - point.y)
    }

    init(file: URL, folders: [URL], at point: CGPoint) {
        state = PaletteState(file: file, folders: folders)
        let anchor = Self.appKitPoint(point)
        let visible = (NSScreen.screens.first { $0.frame.contains(anchor) } ?? NSScreen.main)?.visibleFrame ?? .zero
        let rect = NSRect(x: max(visible.minX, min(anchor.x - Ring.size.width / 2, visible.maxX - Ring.size.width)),
                          y: max(visible.minY, min(anchor.y - Ring.size.height / 2, visible.maxY - Ring.size.height)),
                          width: Ring.size.width, height: Ring.size.height)
        panel = NSPanel(contentRect: rect, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .popUpMenu
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.contentView = NSHostingView(rootView: PaletteView(state: state))
        panel.setFrame(rect, display: false)
        panel.orderFrontRegardless()
    }

    private func index(at point: CGPoint) -> Int? {
        let p = Self.appKitPoint(point)
        let local = CGPoint(x: p.x - panel.frame.minX, y: panel.frame.maxY - p.y)
        return (0..<4).first { Ring.rect($0).contains(local) }
    }

    func hover(_ point: CGPoint) { state.highlighted = index(at: point) }

    func finish(_ point: CGPoint?) -> Destination? {
        defer { panel.orderOut(nil) }
        guard let point, let i = index(at: point) else { return nil }
        return i < state.folders.count ? .folder(state.folders[i]) : .browse
    }
}
