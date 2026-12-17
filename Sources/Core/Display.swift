import CoreGraphics

/// Screen bounds and notch-safe right-hand strip in Quartz coordinates.
public struct BarDisplay {
    public let bounds: CGRect
    public let rightEdgeArea: CGRect?

    public init(frame: CGRect, right: CGRect?, desktopTop: CGFloat) {
        func quartz(_ rect: CGRect) -> CGRect {
            CGRect(x: rect.minX, y: desktopTop - rect.maxY, width: rect.width, height: rect.height)
        }
        bounds = quartz(frame)
        rightEdgeArea = right.map(quartz)
    }

    public func canOpen(_ item: CGRect, beside anchor: CGRect) -> Bool {
        guard item.width > 0, item.height > 0, abs(item.midY - anchor.midY) < 5,
              bounds.contains(CGPoint(x: anchor.midX, y: anchor.midY)),
              bounds.contains(CGPoint(x: item.midX, y: item.midY)) else { return false }
        let safe = rightEdgeArea ?? bounds
        return item.minX >= safe.minX && item.maxX <= safe.maxX && anchor.midX >= safe.minX
    }
}
