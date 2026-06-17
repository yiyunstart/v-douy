import CoreGraphics
import UIKit

/// 竖滑 Feed 的统一调参入口：分页吸附、焦点切换、预加载窗口。
enum FeedScrollTuning {
    /// 慢滑与快滑的速度分界；低于此值按「就近吸附」，高于则按方向进/退一页。
    static let pagingVelocityThreshold: CGFloat = 0.25

    /// 滑动超过半屏才切换焦点，避免边界抖动。
    static let focusDominantThreshold: CGFloat = 0.5

    /// PlayerPool 槽位数：当前 + 上下各一。
    static let playerPoolSize = 3

    /// PrewarmPipeline 调度半径（metadata / prepare / play 三阶段）。
    static let prewarmRadius = 3

    /// 封面预取半径（ThumbnailPipeline）。
    static let thumbnailPrefetchRadius = 2

    static func snapTargetPage(
        currentOffsetY: CGFloat,
        pageHeight: CGFloat,
        velocityY: CGFloat,
        itemCount: Int
    ) -> Int {
        guard pageHeight > 0, itemCount > 0 else { return 0 }

        let approximatePage = currentOffsetY / pageHeight
        let targetPage: CGFloat
        if abs(velocityY) < pagingVelocityThreshold {
            targetPage = approximatePage.rounded()
        } else if velocityY > 0 {
            targetPage = ceil(approximatePage)
        } else {
            targetPage = floor(approximatePage)
        }

        let maxPage = max(itemCount - 1, 0)
        return Int(min(max(targetPage, 0), CGFloat(maxPage)))
    }

    static func dominantIndex(
        pageOffset: CGFloat,
        anchoredTo anchor: Int,
        itemCount: Int
    ) -> Int {
        guard itemCount > 0 else { return 0 }

        let delta = pageOffset - CGFloat(anchor)
        if delta > focusDominantThreshold {
            return min(anchor + 1, itemCount - 1)
        }
        if delta < -focusDominantThreshold {
            return max(anchor - 1, 0)
        }
        return anchor
    }

    static func settledIndex(pageOffset: CGFloat, itemCount: Int) -> Int {
        guard itemCount > 0 else { return 0 }
        return Int(min(max(pageOffset.rounded(), 0), CGFloat(itemCount - 1)))
    }
}
