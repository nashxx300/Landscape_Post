import AppKit
import SwiftUI
import XCTest
@testable import PhotoSortUI

/// Seitenleiste + Inhalt + Inspektor müssen ins Fenster passen, auch bei Mindestbreite und breit gezogener Seitenleiste.
@MainActor
final class WindowLayoutTests: XCTestCase {
    private func allSplitViews(in v: NSView) -> [NSSplitView] {
        ((v as? NSSplitView).map { [$0] } ?? []) + v.subviews.flatMap { allSplitViews(in: $0) }
    }

    func testColumnsStayInsideMinimumWindow() async throws {
        let b = BrowserModel()
        let root = RootView()
            .environment(b).environment(b.selection).environment(b.filter).environment(b.activity)
            .environment(b.toasts).environment(b.ratings).environment(b.files).environment(b.curation)
            .frame(minWidth: 1000, minHeight: 640)
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1000, height: 700),
                         styleMask: [.titled, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.contentViewController = NSHostingController(rootView: root)
        w.setContentSize(NSSize(width: 1000, height: 700))
        w.orderBack(nil)
        defer { w.close() }
        try await Task.sleep(for: .milliseconds(600))

        let content = try XCTUnwrap(w.contentView)
        let sidebarSplit = try XCTUnwrap(allSplitViews(in: content).first {
            ($0.delegate as? NSSplitViewController)?.splitViewItems.first?.behavior == .sidebar
        })
        sidebarSplit.setPosition(741, ofDividerAt: 0)
        try await Task.sleep(for: .milliseconds(400))

        XCTAssertLessThanOrEqual(sidebarSplit.arrangedSubviews[0].frame.width, DKShell.sidebarWidth.max)
        for s in allSplitViews(in: content) {
            XCTAssertLessThanOrEqual(s.frame.width, 1000.5, "Inhalt ragt aus dem Fenster")
            for v in s.arrangedSubviews { XCTAssertLessThanOrEqual(v.frame.maxX, 1000.5) }
        }
    }
}
