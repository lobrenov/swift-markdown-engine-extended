//
//  TableStyleTests.swift
//  MarkdownEngineTests
//
//  Fork: a table's frame, lines, header fill, header text and corners from `MarkdownEditorConfiguration.table`, in
//  the rendered image and the live grid.
//

#if canImport(AppKit)
import AppKit
#else
import UIKit
#endif
import Testing
@testable import MarkdownEngine

/// Colours and checks the style tests share.
enum TableStyleSample {
    static let border = PlatformColor(red: 1, green: 0, blue: 0, alpha: 1)
    static let headerFill = PlatformColor(red: 0, green: 1, blue: 0, alpha: 1)
    static let headerText = PlatformColor(red: 0, green: 0, blue: 1, alpha: 1)

    static var styled: MarkdownEditorConfiguration {
        var config = MarkdownEditorConfiguration.default
        config.table = .init(border: border, headerFill: headerFill, headerText: headerText, cornerRadius: 10)
        return config
    }

    /// Whether an opaque colour is mostly `wanted`'s one full channel (bitmaps may convert colour spaces).
    static func isClose(_ rgba: [CGFloat]?, _ wanted: PlatformColor) -> Bool {
        guard let rgba, rgba[3] > 0.9 else { return false }
        var (r, g, b, a): (CGFloat, CGFloat, CGFloat, CGFloat) = (0, 0, 0, 0)
        wanted.getRed(&r, green: &g, blue: &b, alpha: &a)
        return zip(rgba.prefix(3), [r, g, b]).allSatisfy { $1 > 0.5 ? $0 > 0.8 : $0 < 0.55 }
    }
}

@Suite("Fork — Table style image")
struct TableStyleImageTests {
    private func context(_ source: String, _ configuration: MarkdownEditorConfiguration) -> MarkdownStyler.StylingContext {
        let font = PlatformFont.systemFont(ofSize: 15)
        return MarkdownStyler.StylingContext(
            nsText: source as NSString, tokens: [], codeTokens: [], activeTokenIndices: [], baseFont: font,
            layoutBridge: nil, baseDefaultLineHeight: 18, codeBackgroundColor: .clear,
            latexMarkerFont: font, configuration: configuration, wikiLinkIDProvider: { _ in nil }
        )
    }

    private var light: PlatformAppearance {
        #if canImport(AppKit)
        NSAppearance(named: .aqua)!
        #else
        UITraitCollection(userInterfaceStyle: .light)
        #endif
    }

    private func render(_ source: String, _ configuration: MarkdownEditorConfiguration) throws
        -> (image: PlatformImage, rendered: Bool) {
        let parsed = try #require(MarkdownStyler.parseTableSource(source))
        return MarkdownStyler.tableImage(for: source, parsed: parsed, ctx: context(source, configuration),
                                         appearance: light, availableWidth: 2000)
    }

    /// The image drawn at 1x into an sRGB bitmap, and the unpremultiplied RGBA at a point (top-left origin).
    private func pixels(_ image: PlatformImage) -> (CGFloat, CGFloat) -> [CGFloat]? {
        let (width, height) = (Int(image.size.width), Int(image.size.height))
        let bitmap = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                               space: CGColorSpace(name: CGColorSpace.sRGB)!,
                               bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        bitmap.translateBy(x: 0, y: CGFloat(height))
        bitmap.scaleBy(x: 1, y: -1)
        let rect = CGRect(origin: .zero, size: image.size)
        #if canImport(AppKit)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: bitmap, flipped: true)
        image.draw(in: rect, from: .zero, operation: .copy, fraction: 1, respectFlipped: true, hints: nil)
        NSGraphicsContext.restoreGraphicsState()
        #else
        UIGraphicsPushContext(bitmap)
        image.draw(in: rect)
        UIGraphicsPopContext()
        #endif
        let bytes = Array(UnsafeBufferPointer(start: bitmap.data!.assumingMemoryBound(to: UInt8.self), count: width * height * 4))
        return { x, y in
            let (px, py) = (Int(x), Int(y))
            guard px >= 0, py >= 0, px < width, py < height else { return nil }
            let i = py * width * 4 + px * 4
            let a = CGFloat(bytes[i + 3]) / 255
            guard a > 0 else { return [0, 0, 0, 0] }
            return [CGFloat(bytes[i]) / 255 / a, CGFloat(bytes[i + 1]) / 255 / a, CGFloat(bytes[i + 2]) / 255 / a, a]
        }
    }

    @Test func theImageDrawsTheStylesFrameHeaderFillAndCorners() throws {
        let (image, _) = try render("| style one | b |\n|---|---|\n| 1 | 2 |", TableStyleSample.styled)
        let at = pixels(image)
        let size = image.size
        #expect(at(0, 0)?[3] ?? 1 < 0.1, "the corner is rounded off")
        #expect(TableStyleSample.isClose(at(0, size.height / 2), TableStyleSample.border))
        #expect(TableStyleSample.isClose(at(size.width - 12, 6), TableStyleSample.headerFill))
    }

    @Test func withoutAStyleTheImageKeepsSquareCornersAndMutedTints() throws {
        let (image, _) = try render("| style two | b |\n|---|---|\n| 1 | 2 |", .default)
        let at = pixels(image)
        let size = image.size
        let corner = at(0, 0)?[3] ?? 0
        let frame = at(0, size.height - 3)?[3] ?? 0
        let header = at(size.width - 12, 6)?[3] ?? 1
        #expect(corner > 0.3, "square: the frame reaches the corner")
        #expect(frame > 0.3 && frame < 0.7, "the frame is muted at 50%")
        #expect(header > 0 && header < 0.2, "the header is muted at 8%")
    }

    @Test func aStyleChangeRendersFresh() throws {
        let source = "| style three | b |\n|---|---|\n| 1 | 2 |"
        _ = try render(source, .default)
        #expect(try render(source, TableStyleSample.styled).rendered)
        var radius = TableStyleSample.styled
        radius.table.cornerRadius = 4
        #expect(try render(source, radius).rendered)
        #expect(try render(source, radius).rendered == false)
    }
}

#if os(macOS)
@MainActor
@Suite("Fork — Table style in the live grid")
struct TableStyleGridTests {
    private func isClose(_ color: NSColor?, _ wanted: NSColor) -> Bool {
        guard let color = color?.usingColorSpace(.sRGB) else { return false }
        return TableStyleSample.isClose([color.redComponent, color.greenComponent, color.blueComponent, color.alphaComponent], wanted)
    }

    @Test func theHeaderTextTakesTheStylesColourInTheGrid() {
        let h = GridHarness("| a |\n|---|\n| 1 |\n", configuration: TableStyleSample.styled)
        func colour(_ view: NativeTextView) -> NSColor? {
            view.textStorage?.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor
        }
        #expect(isClose(colour(h.cell(0, 0)), TableStyleSample.headerText))
        #expect(!isClose(colour(h.cell(1, 0)), TableStyleSample.headerText))
    }

    @Test func aChangeOfTheStyleAloneReachesTheHeaderCells() {
        let h = GridHarness("| a |\n|---|\n| 1 |\n")
        var config = h.host.configuration
        config.table = TableStyleSample.styled.table
        h.host.configuration = config
        h.host.updateWideTableOverlays(immediately: true)
        let colour = h.cell(0, 0).textStorage?.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor
        #expect(isClose(colour, TableStyleSample.headerText))
    }

    @Test func theGridDrawsTheStylesFrameAndHeaderFill() {
        let h = GridHarness("| a | b |\n|---|---|\n| 1 | 2 |\n", configuration: TableStyleSample.styled)
        let grid = h.grid
        grid.display()
        let rep = grid.bitmapImageRepForCachingDisplay(in: grid.bounds)!
        grid.cacheDisplay(in: grid.bounds, to: rep)
        let scale = CGFloat(rep.pixelsWide) / grid.bounds.width
        func at(_ x: CGFloat, _ y: CGFloat) -> NSColor? { rep.colorAt(x: Int(x * scale), y: Int(y * scale))?.usingColorSpace(.sRGB) }
        let (left, top) = (TableGridView.gutter, TableGridView.topMargin)
        let mid = top + grid.layout.size.height / 2
        #expect(isClose(at(left, mid), TableStyleSample.border))
        #expect(isClose(at(left + grid.layout.size.width - 12, top + 6), TableStyleSample.headerFill))
        #expect(at(left, top)?.alphaComponent ?? 1 < 0.5, "the corner is rounded off")
    }
}
#endif
