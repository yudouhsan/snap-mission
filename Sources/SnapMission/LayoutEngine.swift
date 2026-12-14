import CoreGraphics
import Foundation

/// ウィンドウ群を画面サイズ・アスペクト比に応じて最適なグリッド矩形へ配置する計算エンジン
enum LayoutEngine {
    static let topBarReservedHeight: CGFloat = 76
    static let outerPadding: CGFloat = 32
    static let cellSpacing: CGFloat = 24
    static let labelFooterHeight: CGFloat = 42

    /// 各ウィンドウの targetGridRect（オーバーレイローカル左上原点）を計算して返す
    static func computeLayout(for items: [WindowItem], in screenSize: CGSize) -> [WindowItem] {
        guard !items.isEmpty else { return [] }

        let usableRect = CGRect(
            x: outerPadding,
            y: topBarReservedHeight + 12,
            width: max(320, screenSize.width - outerPadding * 2),
            height: max(220, screenSize.height - topBarReservedHeight - outerPadding - 12)
        )

        let count = items.count
        let (cols, rows) = optimalGridDimensions(count: count, usableSize: usableRect.size)

        let totalSpacingX = cellSpacing * CGFloat(max(0, cols - 1))
        let totalSpacingY = cellSpacing * CGFloat(max(0, rows - 1))
        let cellWidth = (usableRect.width - totalSpacingX) / CGFloat(cols)
        let cellHeight = (usableRect.height - totalSpacingY) / CGFloat(rows)

        var updated = items

        for row in 0..<rows {
            let startIdx = row * cols
            let endIdx = min(count, startIdx + cols)
            let itemsInRow = endIdx - startIdx
            guard itemsInRow > 0 else { break }

            // 最終行が満杯でない場合は中央寄せにする
            let rowContentWidth = CGFloat(itemsInRow) * cellWidth + CGFloat(max(0, itemsInRow - 1)) * cellSpacing
            let rowStartX = usableRect.minX + (usableRect.width - rowContentWidth) / 2.0
            let rowStartY = usableRect.minY + CGFloat(row) * (cellHeight + cellSpacing)

            for colOffset in 0..<itemsInRow {
                let idx = startIdx + colOffset
                let cellX = rowStartX + CGFloat(colOffset) * (cellWidth + cellSpacing)
                let cellRect = CGRect(x: cellX, y: rowStartY, width: cellWidth, height: cellHeight)

                let fitted = fitWindowRect(
                    originalSize: items[idx].originalLocalRect.size,
                    inside: cellRect,
                    isSingleWindow: count == 1
                )
                updated[idx].targetGridRect = fitted
            }
        }

        return updated
    }

    private static func optimalGridDimensions(count: Int, usableSize: CGSize) -> (cols: Int, rows: Int) {
        switch count {
        case 1: return (1, 1)
        case 2: return (2, 1)
        case 3, 4: return (2, 2)
        case 5, 6: return (3, 2)
        case 7, 8, 9: return (3, 3)
        case 10, 11, 12: return (4, 3)
        default:
            let aspect = max(1.0, usableSize.width / max(1.0, usableSize.height))
            let cols = max(3, Int(ceil(sqrt(Double(count) * aspect))))
            let rows = max(1, Int(ceil(Double(count) / Double(cols))))
            return (cols, rows)
        }
    }

    private static func fitWindowRect(originalSize: CGSize, inside cellRect: CGRect, isSingleWindow: Bool) -> CGRect {
        let previewAreaHeight = max(80, cellRect.height - labelFooterHeight)
        let previewAreaWidth = cellRect.width

        let maxScaleFactor: CGFloat = isSingleWindow ? 0.78 : 0.96
        let availW = previewAreaWidth * maxScaleFactor
        let availH = previewAreaHeight * maxScaleFactor

        let srcW = max(120, originalSize.width)
        let srcH = max(90, originalSize.height)
        let aspect = srcW / srcH

        var fittedW: CGFloat
        var fittedH: CGFloat

        if availW / availH > aspect {
            fittedH = availH
            fittedW = fittedH * aspect
        } else {
            fittedW = availW
            fittedH = fittedW / aspect
        }

        // 極端に細長い・小さいウィンドウでもカードとして見やすい下限幅を確保
        fittedW = max(min(availW, 200), fittedW)
        fittedH = max(min(availH, 130), fittedH)

        let totalCardHeight = fittedH + labelFooterHeight
        let originX = cellRect.minX + (cellRect.width - fittedW) / 2.0
        let originY = cellRect.minY + (cellRect.height - totalCardHeight) / 2.0

        return CGRect(x: originX, y: originY, width: fittedW, height: totalCardHeight)
    }
}
