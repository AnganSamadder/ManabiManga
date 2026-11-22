import SwiftUI

enum DuoPosture: Equatable {
    case unavailable
    case closed
    case partiallyOpen
    case fullyOpen

    #if os(iOS) && !targetEnvironment(macCatalyst)
    @available(iOS 27.1, *)
    fileprivate init(_ context: DeviceHingeContext) {
        switch context.hinge?.status {
        case .closed:
            self = .closed
        case .partiallyOpen:
            self = .partiallyOpen
        case .fullyOpen:
            self = .fullyOpen
        default:
            self = .unavailable
        }
    }
    #endif
}

extension View {
    @ViewBuilder
    func onDuoPostureChange(_ action: @escaping (DuoPosture) -> Void) -> some View {
        #if os(iOS) && !targetEnvironment(macCatalyst)
        if #available(iOS 27.1, *) {
            onHingeChange { oldContext, newContext in
                let oldPosture = DuoPosture(oldContext)
                let newPosture = DuoPosture(newContext)
                if oldPosture != newPosture {
                    action(newPosture)
                }
            }
        } else {
            self
        }
        #else
        self
        #endif
    }
}

struct ReaderDisplayRegions {
    var division: CGRect?
    var flatDivision: CGRect?
    var occlusions: [CGRect] = []
}

extension GeometryProxy {
    nonisolated func readerPaperOcclusions(_ regions: ReaderDisplayRegions, safe: CGRect) -> [CGRect] {
        #if os(iOS) && !targetEnvironment(macCatalyst)
        if #available(iOS 27.1, *) { return regions.occlusions }
        // Earlier systems expose camera clearance through safe areas instead of reserved regions.
        let canvas = CGRect(origin: .zero, size: size)
        return [CGRect(x: 0, y: 0, width: size.width, height: safe.minY),
                CGRect(x: 0, y: 0, width: safe.minX, height: size.height),
                CGRect(x: safe.maxX, y: 0, width: size.width - safe.maxX, height: size.height)]
            .map { $0.intersection(canvas) }.filter { !$0.isEmpty }
        #else
        return []
        #endif
    }

    nonisolated var readerDisplayRegions: ReaderDisplayRegions {
        #if os(iOS) && !targetEnvironment(macCatalyst)
        if #available(iOS 27.1, *) {
            // The inactive, zero-width division identifies the inner display even on a cold open.
            let fold = reservedRegions(kind: .division, options: .includeInactive,
                                       layoutDirectionBehavior: .fixed).first
            let occlusions = reservedRegions(kind: .occlusion, layoutDirectionBehavior: .fixed)
            return ReaderDisplayRegions(division: fold?.isActive == true ? fold?.frame : nil,
                                        flatDivision: fold?.isActive == false ? fold?.frame : nil,
                                        occlusions: occlusions.map(\.frame))
        }
        #endif
        return ReaderDisplayRegions()
    }
}
