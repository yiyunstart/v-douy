import UIKit

/// 竖向全屏分页：零间距 + 速度感知吸附，保证一屏一条、滑动手感跟抖音一致。
final class FeedLayout: UICollectionViewFlowLayout {
    override func prepare() {
        super.prepare()
        scrollDirection = .vertical
        minimumLineSpacing = 0
        minimumInteritemSpacing = 0
    }

    override func shouldInvalidateLayout(forBoundsChange newBounds: CGRect) -> Bool {
        true
    }

    override func targetContentOffset(
        forProposedContentOffset proposedContentOffset: CGPoint,
        withScrollingVelocity velocity: CGPoint
    ) -> CGPoint {
        guard let collectionView else { return proposedContentOffset }

        let pageHeight = collectionView.bounds.height
        guard pageHeight > 0 else { return proposedContentOffset }

        let currentOffset = collectionView.contentOffset.y
        let approximatePage = currentOffset / pageHeight

        let targetPage: CGFloat
        if abs(velocity.y) < 0.25 {
            targetPage = round(approximatePage)
        } else if velocity.y > 0 {
            targetPage = ceil(approximatePage)
        } else {
            targetPage = floor(approximatePage)
        }

        let maxPage = max(CGFloat(collectionView.numberOfItems(inSection: 0) - 1), 0)
        let clampedPage = min(max(targetPage, 0), maxPage)
        return CGPoint(x: 0, y: clampedPage * pageHeight)
    }
}
