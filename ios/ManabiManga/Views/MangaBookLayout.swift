import CoreGraphics
import Foundation

enum MangaFirstPageLayout: String {
    case cover
    case rightHandPage

    static func automatic(firstPageLabel: String?) -> Self {
        let label = firstPageLabel?
            .folding(options: [.caseInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .split { $0.isWhitespace || $0 == "-" }
            .joined(separator: " ")
        switch label {
        case "cover", "front cover", "frontcover", "表紙", "表表紙", "カバー", "表カバー", "フロントカバー":
            return .cover
        default:
            return .rightHandPage
        }
    }
}

struct MangaSpread: Equatable {
    let first: Int
    let second: Int?
    let previous: Int?
    let next: Int?
    let isCover: Bool

    init(page: Int, count: Int, firstPageLayout: MangaFirstPageLayout = .cover) {
        let count = max(0, count)
        let page = min(max(0, page), max(0, count - 1))
        let firstPairedPage = firstPageLayout == .cover ? 1 : 0
        let beforeFirstPair = page < firstPairedPage
        first = beforeFirstPair ? 0 : page - (page - firstPairedPage) % 2
        isCover = count > 0 && beforeFirstPair
        second = !isCover && count - first > 1 ? first + 1 : nil
        previous = first > 0 ? max(0, first - 2) : nil
        let step = isCover ? 1 : 2
        next = count - first > step ? first + step : nil
    }

    func progress(count: Int) -> String {
        if let second { return "\(first + 1)–\(second + 1) / \(count)" }
        return "\(min(count, first + 1)) / \(count)"
    }
}

enum MangaBookLayout: Equatable {
    case single(CGRect)
    case book(left: CGRect, right: CGRect, folded: Bool)
    case tabletop(page: CGRect, desk: CGRect)

    func interactionRegion(trailingOnLeft: Bool) -> CGRect {
        switch self {
        case .single(let frame): frame
        case let .book(left, right, _): trailingOnLeft ? left : right
        case .tabletop(_, let desk): desk
        }
    }

    init(size: CGSize, division: CGRect?, posture: DuoPosture, compactHeight: Bool,
         flatDivision: CGRect? = nil, occlusions: [CGRect] = []) {
        let canvas = occlusions.reduce(CGRect(origin: .zero, size: size)) { area, obstruction in
            area.avoiding(obstruction)
        }
        if let fold = division?.intersection(canvas), !fold.isNull, !fold.isEmpty {
            if fold.height >= fold.width {
                let (left, right) = canvas.cutVertically(from: fold.minX, to: fold.maxX)
                // Split View can leave only a sliver on the other side of the fold.
                if min(left.width, right.width) < 150 {
                    self = .single(left.width >= right.width ? left : right)
                } else {
                    self = .book(left: left, right: right, folded: true)
                }
            } else {
                let upper = CGRect(x: canvas.minX, y: canvas.minY, width: canvas.width, height: fold.minY - canvas.minY)
                let lower = CGRect(x: canvas.minX, y: fold.maxY, width: canvas.width, height: canvas.maxY - fold.maxY)
                if min(upper.height, lower.height) < 140 {
                    self = .single(upper.height >= lower.height ? upper : lower)
                } else {
                    self = .tabletop(page: upper, desk: lower)
                }
            }
            return
        }

        guard posture != .closed, (flatDivision != nil || posture == .fullyOpen),
              !compactHeight, canvas.width >= 680, canvas.width > canvas.height else {
            self = .single(canvas)
            return
        }
        let spine = flatDivision.flatMap { $0.height > $0.width ? $0.midX : nil } ?? canvas.midX
        guard min(spine - canvas.minX, canvas.maxX - spine) >= 180 else {
            self = .single(canvas)
            return
        }
        let (left, right) = canvas.cutVertically(from: spine - 2, to: spine + 2)
        self = .book(left: left, right: right, folded: false)
    }
}

/// The viewport can include matte under a camera. Move the paper only when the print itself is obstructed.
enum MangaPaperLayout {
    static func viewport(in frame: CGRect, page: CGSize, spineOnRight: Bool? = nil,
                         occlusions: [CGRect]) -> CGRect {
        guard page.width > 0, page.height > 0, !frame.isEmpty else { return frame }
        func printedPage(in area: CGRect) -> CGRect {
            let scale = min(area.width / page.width, area.height / page.height)
            let size = CGSize(width: page.width * scale, height: page.height * scale)
            let x = spineOnRight.map { $0 ? area.maxX - size.width : area.minX } ?? (area.midX - size.width / 2)
            return CGRect(x: x, y: area.midY - size.height / 2, width: size.width, height: size.height)
        }

        var pending = [frame]
        var areas: [CGRect] = []
        while let area = pending.popLast() {
            let print = printedPage(in: area)
            if let obstruction = occlusions.first(where: { !print.intersection($0).isEmpty }) {
                // Moving away from one cutout can move the sheet into another.
                pending.append(contentsOf: area.unobstructedAreas(beside: obstruction))
            } else {
                areas.append(area)
            }
        }
        let ideal = printedPage(in: frame)
        let area = areas.max { lhs, rhs in
            let a = printedPage(in: lhs), b = printedPage(in: rhs)
            if a.width != b.width { return a.width < b.width }
            return hypot(a.midX - ideal.midX, a.midY - ideal.midY) > hypot(b.midX - ideal.midX, b.midY - ideal.midY)
        } ?? frame
        guard spineOnRight != nil else { return area }
        let print = printedPage(in: area)
        return CGRect(x: print.minX, y: area.minY, width: print.width, height: area.height)
    }
}

extension CGRect {
    fileprivate func cutVertically(from start: CGFloat, to end: CGFloat) -> (CGRect, CGRect) {
        (CGRect(x: minX, y: minY, width: start - minX, height: height),
         CGRect(x: end, y: minY, width: maxX - end, height: height))
    }

    /// Keep the largest uninterrupted rectangle beside an active camera or other occlusion.
    func avoiding(_ obstruction: CGRect) -> CGRect {
        unobstructedAreas(beside: obstruction).max { $0.width * $0.height < $1.width * $1.height } ?? self
    }

    fileprivate func unobstructedAreas(beside obstruction: CGRect) -> [CGRect] {
        let blocked = intersection(obstruction)
        guard !blocked.isEmpty else { return [self] }
        let (left, right) = cutVertically(from: blocked.minX, to: blocked.maxX)
        let top = CGRect(x: minX, y: minY, width: width, height: blocked.minY - minY)
        let bottom = CGRect(x: minX, y: blocked.maxY, width: width, height: maxY - blocked.maxY)
        return [left, right, top, bottom].filter { !$0.isEmpty }
    }
}
