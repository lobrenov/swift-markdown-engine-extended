//
//  WideTableOverlayIOS.swift
//  MarkdownEngine
//
//  Fork: on iOS, the horizontal scroll view a live table grid sits in, over its table's hidden source lines, as
//  `WideTableOverlay` is on the Mac. A table wider than the text column scrolls sideways in it; the page scrolls
//  vertically. Its offset is kept per table (`tableHorizontalScrollOffsets`).
//

#if os(iOS)
import UIKit

final class WideTableOverlay: UIScrollView, UIScrollViewDelegate {

    /// The table's ordinal: the key its offset is kept under.
    let sourceID: Int

    /// Where the table's source starts in the document.
    var anchorTextLocation = 0

    weak var ownerTextView: NativeTextView?

    /// The grid.
    let documentView: UIView?

    /// Room left of the table (the text column's left, in a reading column).
    var leftContentInset: CGFloat = 0 {
        didSet {
            guard abs(contentInset.left - leftContentInset) > 0.5 else { return }
            contentInset.left = leftContentInset
        }
    }

    init(sourceID: Int, grid: UIView, ownerTextView: NativeTextView) {
        self.sourceID = sourceID
        self.ownerTextView = ownerTextView
        documentView = grid
        super.init(frame: .zero)
        delegate = self
        backgroundColor = .clear
        showsVerticalScrollIndicator = false
        showsHorizontalScrollIndicator = true
        alwaysBounceVertical = false
        alwaysBounceHorizontal = false
        contentInsetAdjustmentBehavior = .never
        scrollsToTop = false
        addSubview(grid)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    /// An offset set before the first layout, applied once the content has its size.
    private var pendingOffset: CGFloat?

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let documentView else { return }
        let size = CGSize(width: documentView.frame.width, height: bounds.height)
        if contentSize != size { contentSize = size }
        if contentOffset.y != 0 { contentOffset.y = 0 }
        if let pendingOffset, contentSize.width > 0, bounds.width > 0 {
            self.pendingOffset = nil
            horizontalOffset = pendingOffset
        }
    }

    /// A live table grid takes only its cells; the rest of its frame (the margins) is the text's.
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        guard super.point(inside: point, with: event), let grid = documentView as? TableGridView else { return false }
        return grid.claims(grid.convert(point, from: self))
    }

    var horizontalOffset: CGFloat {
        get { contentOffset.x + contentInset.left }
        set {
            guard contentSize.width > 0, bounds.width > 0 else { pendingOffset = newValue; return }
            let maximum = max(0, contentSize.width - bounds.width + contentInset.left)
            contentOffset.x = min(max(0, newValue), maximum) - contentInset.left
        }
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        ownerTextView?.tableHorizontalScrollOffsets[sourceID] = horizontalOffset
    }
}

extension NativeTextView {

    /// A table edit and the first grids reconcile at once; other restyles (typing elsewhere) once per turn.
    func updateWideTableOverlays(immediately: Bool = false) {
        guard configuration.liveTables else { return }
        if immediately || isEditingTableText || wideTableOverlays.isEmpty {
            pendingWideTableOverlayUpdate = false
            performTableGridUpdate()
            return
        }
        if pendingWideTableOverlayUpdate { return }
        pendingWideTableOverlayUpdate = true
        RunLoop.main.perform(inModes: [.common]) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.pendingWideTableOverlayUpdate else { return }
                self.pendingWideTableOverlayUpdate = false
                self.performTableGridUpdate()
            }
        }
    }

    /// Drops every grid at once (a document switch).
    func removeAllWideTableOverlays() {
        dropLiftedTableGrid()
        for (_, overlay) in wideTableOverlays { overlay.removeFromSuperview() }
        wideTableOverlays.removeAll()
        tableGridHeights.removeAll()
        focusedTableCell = nil
        coalescingTableEdit = nil
    }
}
#endif
