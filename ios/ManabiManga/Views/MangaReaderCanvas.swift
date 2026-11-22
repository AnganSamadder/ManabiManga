import PDFKit
import SwiftUI

/// All coordinates, including the fold and the definition card, are local to this canvas.
struct MangaReaderCanvas: View {
    @Environment(\.layoutDirection) private var interfaceDirection
    @ObservedObject var model: PDFReaderViewModel
    let document: PDFDocument
    let layout: MangaBookLayout

    private var spread: MangaSpread {
        MangaSpread(page: model.currentPage, count: document.pageCount, firstPageLayout: model.firstPageLayout)
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.black
            switch layout {
            case .single(let frame):
                pageView().overlay { lookup(in: model.wordAnchorBounds) }.inReaderFrame(frame)
            case let .book(left, right, folded):
                if #available(iOS 26, *) {
                    BookPageTurnNavigation().frame(width: 0, height: 0)
                }
                blankPaper.inReaderFrame(left)
                blankPaper.inReaderFrame(right)
                if spread.isCover && !folded {
                    leaf(0, frame: left.union(right))
                } else if spread.isCover {
                    // A right-bound manga's front cover has its spine on the right.
                    // Turning it reveals page 2 on the verso, now on the right-hand side.
                    leaf(0, frame: left, spineOnRight: true)
                } else {
                    leaf(spread.first, frame: right, spineOnRight: false)
                    if let second = spread.second { leaf(second, frame: left, spineOnRight: true) }
                }
                HStack(spacing: 0) {
                    turnButton(forward: true, target: spread.next)
                    firstPageMenu
                    Spacer()
                }
                .inReaderFrame(footer(of: left))
                HStack {
                    Spacer()
                    ReaderProgress(text: spread.progress(count: document.pageCount))
                    turnButton(forward: false, target: spread.previous)
                }
                .foregroundStyle(.white)
                .inReaderFrame(footer(of: right))
            case let .tabletop(page, desk):
                let lookupFitsDesk = desk.height >= 260
                pageView()
                    .overlay { if !lookupFitsDesk { lookup(in: model.wordAnchorBounds) } }
                    .inReaderFrame(page)
                VStack {
                    HStack {
                        turnButton(forward: true, target: model.currentPage + 1 < document.pageCount ? model.currentPage + 1 : nil)
                        Spacer()
                        ReaderProgress(text: "\(model.currentPage + 1) / \(document.pageCount)")
                            .foregroundStyle(.white)
                        Spacer()
                        turnButton(forward: false, target: model.currentPage > 0 ? model.currentPage - 1 : nil)
                    }
                    if model.showDefinitionPopover || model.isLookingUp {
                        if lookupFitsDesk { lookup(in: .zero) } else { Spacer() }
                    } else {
                        Spacer()
                        Text("Tap a word for its definition")
                            .foregroundStyle(.white.opacity(0.8))
                        Spacer()
                    }
                }.inReaderFrame(desk)
            }
        }
        .sensoryFeedback(.selection, trigger: spread.first) { _, _ in
            if case .book = layout { return true }
            return false
        }
        // Page order and hinge frames are physical. Dictionary text follows the interface language.
        .environment(\.layoutDirection, .leftToRight)
    }

    private func footer(of frame: CGRect) -> CGRect {
        CGRect(x: frame.minX, y: frame.maxY - 44, width: frame.width, height: 44)
    }

    private var blankPaper: some View {
        Color.clear
            .contentShape(Rectangle())
            .onTapGesture { model.dismissPopover() }
            .gesture(DragGesture(minimumDistance: 32).onEnded { drag in
                let travel = drag.translation
                guard abs(travel.width) > abs(travel.height) * 1.5 else { return }
                turn(forward: travel.width > 0)
            })
            .accessibilityHidden(true)
    }

    private func turn(forward: Bool) {
        if let target = forward ? spread.next : spread.previous { model.currentPage = target }
    }

    private func leaf(_ index: Int, frame: CGRect, spineOnRight: Bool? = nil) -> some View {
        var paper = CGRect(x: frame.minX, y: frame.minY, width: frame.width, height: max(0, frame.height - 44))
        if let spineOnRight, let page = document.page(at: index) {
            // Align the printed inside edges when height limits the scale, as in a bound volume.
            let pageSize = page.bounds(for: .cropBox).size
            let rotated = abs(page.rotation % 180) == 90
            let width = rotated ? pageSize.height : pageSize.width
            let height = rotated ? pageSize.width : pageSize.height
            if width > 0, height > 0 {
                paper.size.width = min(paper.width, paper.height * width / height)
                if spineOnRight { paper.origin.x = frame.maxX - paper.width }
            }
        }
        return pageView(index: index)
            // A new printed page gets its own native view. Replacing the document
            // of a focused PDFView during a SwiftUI update reenters the responder graph.
            .id(index)
            .overlay {
                if model.currentPage == index { lookup(in: model.wordAnchorBounds) }
            }
            .accessibilitySortPriority(index == spread.first ? 2 : 1)
            .inReaderFrame(paper)
    }

    private func pageView(index: Int? = nil) -> some View {
        PDFViewWrapper(
            document: document,
            currentPage: $model.currentPage,
            zoomLevel: $model.zoomLevel,
            fixedPageIndex: index,
            viewportMemory: model.viewportMemory,
            selectedWord: model.selectedWord,
            onWordTap: { point, page in
                if let index { model.currentPage = index }
                model.handleWordTap(at: point, on: page)
            },
            onPageChange: { model.dismissPopover() },
            onBlankTap: { model.dismissPopover() },
            onSelectionBoundsChange: { bounds in model.wordAnchorBounds = bounds },
            onLeafSwipe: turn,
            onLeafFocus: { if let index { model.currentPage = index } }
        )
        .clipped()
    }

    @ViewBuilder
    private func lookup(in anchor: CGRect) -> some View {
        if model.showDefinitionPopover, let result = model.dictionaryResult {
            DefinitionPopoverContainer(result: result, anchorBounds: anchor, fontSize: model.popoverFontSize,
                                       surface: model.selectedWord?.surface, onDismiss: model.dismissPopover)
                .environment(\.layoutDirection, interfaceDirection)
        } else if model.isLookingUp {
            VStack {
                Spacer()
                ProgressView("Looking up…")
                    .padding(12)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
                    .padding(.bottom, 12)
            }.allowsHitTesting(false)
        }
    }

    private var firstPageMenu: some View {
        Menu {
            Picker("First PDF page", selection: Binding(get: { model.firstPageLayout }, set: model.setFirstPageLayout)) {
                Text("Right-hand page").tag(MangaFirstPageLayout.rightHandPage)
                Text("Cover").tag(MangaFirstPageLayout.cover)
            }
        } label: {
            ViewThatFits(in: .horizontal) {
                Label("First page", systemImage: "book.pages")
                    .font(.subheadline)
                    .fixedSize()
                Image(systemName: "book.pages")
            }
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
        }
        .foregroundStyle(.white)
        .accessibilityLabel("First PDF page")
        .accessibilityIdentifier("reader.first-page")
    }

    private func turnButton(forward: Bool, target: Int?) -> some View {
        Button {
            if let target { model.currentPage = target }
        } label: {
            Image(systemName: forward ? "arrow.left" : "arrow.right")
                .frame(width: 52, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.white.opacity(target == nil ? 0.3 : 0.9))
        .disabled(target == nil)
        .accessibilityLabel(forward ? "Next" : "Previous")
        .accessibilityIdentifier(forward ? "reader.next" : "reader.previous")
    }
}

private extension View {
    func inReaderFrame(_ rect: CGRect) -> some View {
        frame(width: rect.width, height: rect.height)
            .position(x: rect.midX, y: rect.midY)
    }
}

struct ReaderProgress: View {
    let text: String

    var body: some View {
        Text(verbatim: text)
            .font(.subheadline.monospacedDigit())
            .lineLimit(1)
            .fixedSize()
            .accessibilityIdentifier("reader.progress")
    }
}

/// The full-screen back swipe and an RTL page turn travel in the same direction.
/// Keep the system edge gesture and Back button available while the book owns content swipes.
@available(iOS 26, *)
private struct BookPageTurnNavigation: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> Controller { Controller() }
    func updateUIViewController(_ controller: Controller, context: Context) {
        controller.suppressContentBackSwipe()
    }

    static func dismantleUIViewController(_ controller: Controller, coordinator: ()) {
        controller.dismantle()
    }

    final class Controller: UIViewController {
        private final class Suppression {
            var ownerCount = 0
            var shouldRestoreEnabled = false
        }

        // SwiftUI can attach a replacement controller before removing the old one.
        private static let suppressions = NSMapTable<UIGestureRecognizer, Suppression>.weakToStrongObjects()
        private weak var suspendedGesture: UIGestureRecognizer?
        private var isDismantled = false

        override func didMove(toParent parent: UIViewController?) {
            super.didMove(toParent: parent)
            if parent == nil {
                restore()
            } else {
                suppressContentBackSwipe()
            }
        }

        override func viewDidLayoutSubviews() {
            super.viewDidLayoutSubviews()
            suppressContentBackSwipe()
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            suppressContentBackSwipe()
        }

        func suppressContentBackSwipe() {
            guard !isDismantled, parent != nil,
                  let gesture = navigationController?.interactiveContentPopGestureRecognizer else { return }

            let suppression = Self.suppressions.object(forKey: gesture) ?? Suppression()
            if suspendedGesture !== gesture {
                restore()
                suppression.ownerCount += 1
                Self.suppressions.setObject(suppression, forKey: gesture)
                suspendedGesture = gesture
            }

            if gesture.isEnabled {
                suppression.shouldRestoreEnabled = true
                gesture.isEnabled = false
            }
        }

        func dismantle() {
            isDismantled = true
            restore()
        }

        private func restore() {
            guard let gesture = suspendedGesture else { return }
            suspendedGesture = nil
            guard let suppression = Self.suppressions.object(forKey: gesture) else { return }
            suppression.ownerCount -= 1
            if suppression.ownerCount == 0 {
                Self.suppressions.removeObject(forKey: gesture)
                if suppression.shouldRestoreEnabled { gesture.isEnabled = true }
            }
        }
    }
}
