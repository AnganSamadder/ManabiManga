import PDFKit
import SwiftUI

/// All coordinates, including the fold and the definition card, are local to this canvas.
struct MangaReaderCanvas: View {
    @Environment(\.layoutDirection) private var interfaceDirection
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @State private var showingControls = false
    @ObservedObject var model: PDFReaderViewModel
    let document: PDFDocument
    let layout: MangaBookLayout
    let safeFrame: CGRect
    let occlusions: [CGRect]

    private var spread: MangaSpread {
        MangaSpread(page: model.currentPage, count: document.pageCount, firstPageLayout: model.firstPageLayout)
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color(uiColor: .systemBackground)
                .contentShape(Rectangle())
                .onTapGesture(perform: blankTapped)
                .accessibilityHidden(true)
            switch layout {
            case .single(let bounds):
                let frame = paperFrame(on: model.currentPage, in: bounds)
                pageView()
                    .overlay { lookup(on: frame) }
                    .inReaderFrame(frame)
            case let .book(left, right, folded):
                if #available(iOS 26, *) {
                    BookPageTurnNavigation().frame(width: 0, height: 0)
                }
                if !folded && !spread.isCover {
                    Rectangle()
                        .fill(.secondary.opacity(0.2))
                        .allowsHitTesting(false)
                        .inReaderFrame(CGRect(x: left.maxX, y: left.minY, width: max(0, right.minX - left.maxX), height: left.height))
                        .accessibilityHidden(true)
                }
                blankPaper.inReaderFrame(left)
                blankPaper.inReaderFrame(right)
                if spread.isCover && !folded {
                    leaf(0, frame: left.union(right))
                } else if spread.isCover {
                    leaf(0, frame: left, spineOnRight: true)
                } else {
                    leaf(spread.first, frame: right, spineOnRight: false)
                    if let second = spread.second { leaf(second, frame: left, spineOnRight: true) }
                }
            case let .tabletop(bounds, desk):
                let page = paperFrame(on: model.currentPage, in: bounds)
                let lookupFitsDesk = desk.height >= 260
                pageView()
                    .overlay { if !lookupFitsDesk { lookup(on: page) } }
                    .inReaderFrame(page)
                Color(uiColor: .systemBackground)
                    .contentShape(Rectangle())
                    .onTapGesture(perform: blankTapped)
                    .inReaderFrame(desk)
                if lookupFitsDesk && (model.showDefinitionPopover || model.isLookingUp) {
                    lookup(in: .zero).inReaderFrame(usable(desk))
                } else if !controlsVisible {
                    Label("Tap a word for its definition", systemImage: "character.book.closed")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .allowsHitTesting(false)
                        .inReaderFrame(usable(desk))
                }
            }
            if controlsVisible {
                controls.transition(.opacity)
            }
        }
        .accessibilityAction(.escape) { dismiss() }
        .sensoryFeedback(.selection, trigger: spread.first) { _, _ in
            if case .book = layout { return true }
            return false
        }
        // Page order and hinge frames are physical. Dictionary text follows the interface language.
        .environment(\.layoutDirection, .leftToRight)
    }

    private var controlsVisible: Bool { showingControls || voiceOver }

    private func blankTapped() {
        model.dismissPopover()
        setControls(!showingControls)
    }

    private func setControls(_ visible: Bool) {
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) {
            showingControls = visible
        }
    }

    private func usable(_ frame: CGRect) -> CGRect {
        let safe = frame.intersection(safeFrame)
        guard !safe.isNull else { return frame }
        return occlusions.reduce(safe) { $0.avoiding($1) }
    }

    @ViewBuilder
    private var controls: some View {
        switch layout {
        case .single(let frame):
            header(in: frame)
            pager(in: frame, spreadMode: false)
        case let .book(left, right, _):
            header(in: left)
            firstPageMenu
                .buttonStyle(.plain)
                .readerGlass(interactive: true)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                .inReaderFrame(usable(right).insetBy(dx: 10, dy: 6))
            pager(in: right, spreadMode: true)
        case let .tabletop(_, desk):
            header(in: desk)
            pager(in: desk, spreadMode: false)
        }
    }

    private func header(in frame: CGRect) -> some View {
        let safe = usable(frame).insetBy(dx: 10, dy: 6)
        return Button { dismiss() } label: {
            HStack(spacing: 8) {
                Image(systemName: "chevron.backward").font(.body.weight(.semibold))
                Text(model.document.title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 44)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .readerGlass(interactive: true)
        .accessibilityLabel("Back to library")
        .accessibilityIdentifier("reader.back")
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .inReaderFrame(safe)
    }

    private func pager(in frame: CGRect, spreadMode: Bool) -> some View {
        let safe = usable(frame).insetBy(dx: 6, dy: 6)
        let page = model.currentPage
        let next = spreadMode ? spread.next : (page + 1 < document.pageCount ? page + 1 : nil)
        let previous = spreadMode ? spread.previous : (page > 0 ? page - 1 : nil)
        return HStack(spacing: 0) {
            turnButton(forward: true, target: next)
            ReaderProgress(text: spreadMode ? spread.progress(count: document.pageCount) : "\(page + 1) / \(document.pageCount)")
            turnButton(forward: false, target: previous)
        }
        .buttonStyle(.plain)
        .readerGlass()
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .inReaderFrame(safe)
    }

    private var blankPaper: some View {
        Color.clear
            .contentShape(Rectangle())
            .onTapGesture(perform: blankTapped)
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

    private func paperFrame(on index: Int, in bounds: CGRect, spineOnRight: Bool? = nil) -> CGRect {
        guard let page = document.page(at: index) else { return bounds }
        let box = page.bounds(for: .cropBox)
        let size = abs(page.rotation % 180) == 90 ? CGSize(width: box.height, height: box.width) : box.size
        return MangaPaperLayout.viewport(in: bounds, page: size, spineOnRight: spineOnRight, occlusions: occlusions)
    }

    private func leaf(_ index: Int, frame: CGRect, spineOnRight: Bool? = nil) -> some View {
        let paper = paperFrame(on: index, in: frame, spineOnRight: spineOnRight)
        return pageView(index: index)
            // A new printed page gets its own native view. Replacing the document
            // of a focused PDFView during a SwiftUI update reenters the responder graph.
            .id(index)
            .overlay {
                if model.currentPage == index { lookup(on: paper) }
            }
            .accessibilitySortPriority(index == spread.first ? 2 : 1)
            .inReaderFrame(paper)
    }

    private func pageView(index: Int? = nil) -> some View {
        PDFViewWrapper(
            document: document,
            currentPage: $model.currentPage,
            zoomLevel: $model.zoomLevel,
            edgeToEdge: true,
            fixedPageIndex: index,
            viewportMemory: model.viewportMemory,
            selectedWord: model.selectedWord,
            onWordTap: { point, page in
                model.handleWordTap(at: point, on: page, focusPageIndex: index, onMiss: blankTapped,
                                    onWordRecognized: { setControls(false) })
            },
            onPageChange: { model.dismissPopover() },
            onBlankTap: blankTapped,
            onSelectionBoundsChange: { bounds in model.wordAnchorBounds = bounds },
            onLeafSwipe: turn,
            onLeafFocus: { if let index { model.currentPage = index } }
        )
        .clipped()
    }

    private func lookup(on frame: CGRect) -> some View {
        let safe = usable(frame).offsetBy(dx: -frame.minX, dy: -frame.minY)
        let anchor = model.wordAnchorBounds.offsetBy(dx: -safe.minX, dy: -safe.minY)
        return lookup(in: anchor).inReaderFrame(safe)
    }

    @ViewBuilder
    private func lookup(in anchor: CGRect) -> some View {
        if model.showDefinitionPopover, let result = model.dictionaryResult {
            DefinitionPopoverContainer(result: result, anchorBounds: anchor, fontSize: model.popoverFontSize,
                                       surface: model.selectedWord?.surface, copyOptions: model.wordCopyOptions,
                                       onDismiss: model.dismissPopover)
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
            Image(systemName: "book.pages")
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("First PDF page")
        .accessibilityIdentifier("reader.first-page")
    }

    private func turnButton(forward: Bool, target: Int?) -> some View {
        Button {
            if let target { model.currentPage = target }
        } label: {
            Image(systemName: forward ? "chevron.left" : "chevron.right")
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(target == nil ? 0.35 : 1)
        .disabled(target == nil)
        .accessibilityLabel(forward ? "Next" : "Previous")
        .accessibilityIdentifier(forward ? "reader.next" : "reader.previous")
    }
}

private extension View {
    @ViewBuilder
    func readerGlass(interactive: Bool = false) -> some View {
        if #available(iOS 26, *) {
            glassEffect(interactive ? .regular.interactive() : .regular, in: .capsule)
        } else {
            background(.regularMaterial, in: Capsule())
        }
    }

    func inReaderFrame(_ rect: CGRect) -> some View {
        frame(width: rect.width, height: rect.height)
            .position(x: rect.midX, y: rect.midY)
    }
}

struct ReaderProgress: View {
    let text: String

    var body: some View {
        Text(verbatim: text)
            .font(.subheadline.weight(.semibold).monospacedDigit())
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            .padding(.horizontal, 2)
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
