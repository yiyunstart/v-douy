import Foundation

/// 阶段一会话：按 IoU track 收集单视频多张脸的最佳头像裁切。
final class PortraitCacheSession {
    struct IngestResult: Sendable {
        let slotID: UUID
        let isNewSlot: Bool
        let shouldPublish: Bool
    }

    private struct Slot {
        let id: UUID
        var best: PortraitCachingPipeline.Candidate
        var hitCount: Int
    }

    let mediaItemID: String
    private var slots: [Slot] = []

    init(mediaItemID: String) {
        self.mediaItemID = mediaItemID
    }

    var slotCount: Int { slots.count }

    @discardableResult
    func ingest(_ candidate: PortraitCachingPipeline.Candidate) -> IngestResult {
        var bestIndex: Int?
        var bestIoU: CGFloat = 0

        for (index, slot) in slots.enumerated() {
            let iou = FaceQualityGate.intersectionOverUnion(
                slot.best.boundingBox.cgRect,
                candidate.boundingBox.cgRect
            )
            guard iou >= VideoIndexingPolicy.trackIoUMin, iou > bestIoU else { continue }
            bestIoU = iou
            bestIndex = index
        }

        if let bestIndex {
            var slot = slots[bestIndex]
            slot.hitCount += 1
            let upgraded = candidate.qualityComposite > slot.best.qualityComposite
            if upgraded {
                slot.best = candidate
            }
            slots[bestIndex] = slot
            return IngestResult(
                slotID: slot.id,
                isNewSlot: false,
                shouldPublish: upgraded || slot.hitCount == 1
            )
        }

        let slotID = UUID()
        slots.append(Slot(id: slotID, best: candidate, hitCount: 1))
        return IngestResult(slotID: slotID, isNewSlot: true, shouldPublish: true)
    }

    func allSlots() -> [(slotID: UUID, candidate: PortraitCachingPipeline.Candidate)] {
        slots.map { ($0.id, $0.best) }
    }

    func allCandidates() -> [PortraitCachingPipeline.Candidate] {
        slots.map(\.best)
    }

    func bestFallbackFrame() -> PortraitCachingPipeline.Candidate? {
        bestFallback
    }

    @discardableResult
    func ingestFallback(_ candidate: PortraitCachingPipeline.Candidate) -> IngestResult {
        let isFirst = bestFallback == nil
        if isFirst || candidate.qualityComposite > (bestFallback?.qualityComposite ?? 0) {
            bestFallback = candidate
            return IngestResult(
                slotID: PersonLibraryStore.fallbackFrameSlotID(for: mediaItemID),
                isNewSlot: isFirst,
                shouldPublish: true
            )
        }
        return IngestResult(
            slotID: PersonLibraryStore.fallbackFrameSlotID(for: mediaItemID),
            isNewSlot: false,
            shouldPublish: false
        )
    }

    private var bestFallback: PortraitCachingPipeline.Candidate?
}
