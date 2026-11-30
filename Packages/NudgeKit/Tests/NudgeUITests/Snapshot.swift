import AppKit
@testable import NudgeUI
import SwiftUI

/// Renders a view through AppKit (an offscreen window and `NSHostingView`), not `ImageRenderer`: rows sit in a
/// `ScrollView`, which `ImageRenderer` draws as an empty box on macOS. Dark mode, letter avatars (no network).
@MainActor
enum Snapshot {
    struct Bitmap: Equatable {
        let width: Int
        let height: Int
        let pixels: Data
        let rep: NSBitmapImageRep

        static func == (a: Bitmap, b: Bitmap) -> Bool {
            a.width == b.width && a.height == b.height && a.pixels == b.pixels
        }

        /// Saves a PNG to the temporary directory so a failing comparison can be looked at; returns its path.
        @discardableResult
        func write(_ name: String) -> String {
            let url = FileManager.default.temporaryDirectory.appending(path: "\(name).png")
            try? rep.representation(using: .png, properties: [:])?.write(to: url)
            return url.path
        }
    }

    /// A view kept on screen (offscreen) so it can be drawn again after the state it observes changes.
    @MainActor
    final class Host<V: View> {
        let view: NSHostingView<AnyView>
        private let window: NSWindow
        private let width: CGFloat

        init(_ root: V, width: CGFloat) {
            _ = NSApplication.shared
            self.width = width
            view = NSHostingView(rootView: AnyView(root
                .frame(width: width)
                .fixedSize(horizontal: false, vertical: true)
                .environment(\.colorScheme, .dark)
                .environment(\.loadsAvatars, false)))
            window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: 100),
                              styleMask: .borderless, backing: .buffered, defer: false)
            window.appearance = NSAppearance(named: .darkAqua)
            window.contentView = view
        }

        func bitmap() -> Bitmap {
            // One turn of the run loop lets SwiftUI commit pending updates before the view is sized and drawn.
            RunLoop.main.run(until: .now.addingTimeInterval(0.05))
            view.layoutSubtreeIfNeeded()
            let size = NSSize(width: width, height: view.fittingSize.height)
            window.setContentSize(size)
            view.frame = NSRect(origin: .zero, size: size)
            view.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: .now.addingTimeInterval(0.05))
            view.layoutSubtreeIfNeeded()
            let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
            view.cacheDisplay(in: view.bounds, to: rep)
            let data = rep.bitmapData.map { Data(bytes: $0, count: rep.bytesPerRow * rep.pixelsHigh) } ?? Data()
            return Bitmap(width: rep.pixelsWide, height: rep.pixelsHigh, pixels: data, rep: rep)
        }
    }

    static func render<V: View>(_ view: V, width: CGFloat) -> Bitmap {
        Host(view, width: width).bitmap()
    }
}
