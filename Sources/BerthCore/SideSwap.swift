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
