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

        let itemCount = collectionView.numberOfItems(inSection: 0)
        let targetPage = FeedScrollTuning.snapTargetPage(
            currentOffsetY: collectionView.contentOffset.y,
            pageHeight: pageHeight,
            velocityY: velocity.y,
            itemCount: itemCount
        )
        return CGPoint(x: 0, y: CGFloat(targetPage) * pageHeight)
    }
}
