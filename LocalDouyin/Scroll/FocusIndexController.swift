import UIKit

protocol FocusIndexControllerDelegate: AnyObject {
    func focusIndexController(_ controller: FocusIndexController, didFocusOn index: Int)
}

final class FocusIndexController {
    weak var delegate: FocusIndexControllerDelegate?

    private(set) var focusedIndex: Int = 0

    var itemCountProvider: (() -> Int)?

    /// 滑动停稳后的目标页（四舍五入），支持一次滑过多条。
    func settledIndex(for scrollView: UIScrollView) -> Int {
        let pageHeight = max(scrollView.bounds.height, 1)
        let itemCount = itemCountProvider?() ?? 0
        guard itemCount > 0 else { return 0 }

        let raw = Int(round(scrollView.contentOffset.y / pageHeight))
        return min(max(raw, 0), itemCount - 1)
    }

    /// 滑动过程中的预测页（迟滞，避免边界抖动）。
    func dominantIndex(for scrollView: UIScrollView, anchoredTo currentFocus: Int? = nil) -> Int {
        let pageHeight = max(scrollView.bounds.height, 1)
        let itemCount = itemCountProvider?() ?? 0
        guard itemCount > 0 else { return 0 }

        let anchor = currentFocus ?? focusedIndex
        let pageOffset = scrollView.contentOffset.y / pageHeight
        let delta = pageOffset - CGFloat(anchor)

        if delta > 0.5 {
            return min(anchor + 1, itemCount - 1)
        }
        if delta < -0.5 {
            return max(anchor - 1, 0)
        }
        return anchor
    }

    @discardableResult
    func commitFocus(to index: Int) -> Bool {
        guard index != focusedIndex else { return false }
        focusedIndex = index
        delegate?.focusIndexController(self, didFocusOn: index)
        return true
    }

    @discardableResult
    func commitFocus(from scrollView: UIScrollView) -> Bool {
        let index = settledIndex(for: scrollView)
        guard index != focusedIndex else { return false }
        focusedIndex = index
        delegate?.focusIndexController(self, didFocusOn: index)
        return true
    }

    /// 首次加载或强制对齐到当前滚动位置。
    func commitFocus(from scrollView: UIScrollView, force: Bool) {
        let index = settledIndex(for: scrollView)
        guard force || index != focusedIndex else { return }
        focusedIndex = index
        delegate?.focusIndexController(self, didFocusOn: index)
    }

    func reset(to index: Int = 0) {
        focusedIndex = index
    }
}
