import CoreGraphics

/// Yan yana iki pencerenin yer değiştirmesi: odaktaki pencerenin öbür yarıdaki eşini bulur.
///
/// Yarılar tam eşit olmak zorunda değil (çizgi kaydırılmış olabilir); iki pencere kareleriyle
/// takas edilir, böylece oran korunur.
public enum SideSwap {
    /// Ekranın bu oranından genişse pencere "yarı" sayılmaz (ör. ekranı kaplayan pencere).
    public static let maximumWidthRatio: CGFloat = 0.8
    /// Bundan küçük pencereler (paletler, araç pencereleri) eş sayılmaz.
    public static let minimumSide: CGFloat = 150

    /// `candidates` önden arkaya sıralı olmalı; dönen değer ilk uygun adayın indeksi.
    public static func partner(of focused: CGRect, candidates: [CGRect], workArea: CGRect) -> Int? {
        guard isHalf(focused, in: workArea) else { return nil }
        let focusedLeft = focused.midX < workArea.midX
        return candidates.firstIndex { candidate in
            guard isHalf(candidate, in: workArea),
                  workArea.contains(CGPoint(x: candidate.midX, y: candidate.midY)),
                  (candidate.midX < workArea.midX) != focusedLeft
            else { return false }
            let vertical = min(focused.maxY, candidate.maxY) - max(focused.minY, candidate.minY)
            let horizontal = min(focused.maxX, candidate.maxX) - max(focused.minX, candidate.minX)
            return vertical >= 0.5 * min(focused.height, candidate.height)
                && horizontal <= 0.25 * min(focused.width, candidate.width)
        }
    }

    private static func isHalf(_ frame: CGRect, in workArea: CGRect) -> Bool {
        frame.width >= minimumSide && frame.height >= minimumSide
            && frame.width <= workArea.width * maximumWidthRatio
    }
}

/// Ekranın bir yarısında üst üste duran pencereler ("bölge"): yer değiştirmede birlikte taşınır,
/// katman geçişinde sırayla öne alınır.
public enum WindowRegion {
    /// Kesişim, küçük pencerenin alanının en az bu kadarı olmalı.
    public static let overlapRatio: CGFloat = 0.7
    /// Küçük pencere büyüğün en az bu kadarı olmalı (içteki iletişim kutuları ve paletler sayılmaz).
    public static let areaRatio: CGFloat = 0.6

    /// `frames` önden arkaya sıralı; `anchor` ile aynı bölgedekilerin indeksleri, aynı sırayla.
    public static func members(of anchor: CGRect, in frames: [CGRect]) -> [Int] {
        frames.indices.filter { belongs(frames[$0], to: anchor) }
    }

    public static func belongs(_ frame: CGRect, to anchor: CGRect) -> Bool {
        guard frame.width >= SideSwap.minimumSide, frame.height >= SideSwap.minimumSide else { return false }
        let a = area(frame), b = area(anchor)
        guard a > 0, b > 0, min(a, b) / max(a, b) >= areaRatio else { return false }
        return area(frame.intersection(anchor)) >= overlapRatio * min(a, b)
    }

    private static func area(_ rect: CGRect) -> CGFloat {
        rect.isNull || rect.isEmpty ? 0 : rect.width * rect.height
    }
}

/// Ekranda yan yana iki bölge ve aralarındaki bölme çizgisi (bölme tutamacı için).
public struct SplitLayout: Equatable, Sendable {
    /// Bölgelerin üstteki pencereleri.
    public let left: CGRect
    public let right: CGRect
    /// `frames` içindeki indeksler, önden arkaya.
    public let leftMembers: [Int]
    public let rightMembers: [Int]

    /// Bölme çizgisinin x'i (iki pencerenin arası).
    public var dividerX: CGFloat { ((left.maxX + right.minX) / 2).rounded() }
    /// İki bölgenin dikeyde ortak aralığı.
    public var verticalSpan: ClosedRange<CGFloat> {
        let top = max(left.minY, right.minY), bottom = min(left.maxY, right.maxY)
        return top...max(top, bottom)
    }

    /// En öndeki "yarım" pencere ve öbür yarıdaki eşi; yoksa nil.
    public static func detect(frames: [CGRect], workArea: CGRect) -> SplitLayout? {
        for (index, frame) in frames.enumerated() {
            guard workArea.contains(CGPoint(x: frame.midX, y: frame.midY)) else { continue }
            var others = frames
            others.remove(at: index)
            guard let found = SideSwap.partner(of: frame, candidates: others, workArea: workArea) else { continue }
            let partner = others[found]
            let (left, right) = frame.midX < partner.midX ? (frame, partner) : (partner, frame)
            let leftMembers = frames.indices.filter { WindowRegion.belongs(frames[$0], to: left) && !WindowRegion.belongs(frames[$0], to: right) }
            let rightMembers = frames.indices.filter { WindowRegion.belongs(frames[$0], to: right) && !WindowRegion.belongs(frames[$0], to: left) }
            return SplitLayout(left: left, right: right, leftMembers: leftMembers, rightMembers: rightMembers)
        }
        return nil
    }

    /// Bölgelerin en dar hali (pt).
    public static let minimumWidth: CGFloat = 320

    /// Çizgi `x`'e taşınınca iki bölgenin yeni kareleri; dış kenarlar yerinde kalır.
    public func resized(to x: CGFloat) -> (left: CGRect, right: CGRect) {
        let outerLeft = left.minX, outerRight = right.maxX
        let divider = min(max(x, outerLeft + Self.minimumWidth), outerRight - Self.minimumWidth).rounded()
        var newLeft = left, newRight = right
        newLeft.size.width = divider - outerLeft
        newRight.origin.x = divider
        newRight.size.width = outerRight - divider
        return (newLeft, newRight)
    }

    /// Ortadaki çizgi: iki bölge eşit.
    public var evenDivider: CGFloat { ((left.minX + right.maxX) / 2).rounded() }

    public init(left: CGRect, right: CGRect, leftMembers: [Int], rightMembers: [Int]) {
        self.left = left
        self.right = right
        self.leftMembers = leftMembers
        self.rightMembers = rightMembers
    }
}
