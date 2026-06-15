import Foundation

enum HighlightExcerptPicker {
    static func selectWindow(for item: MediaItem, profile: AudioAnalysisProfile?) -> HighlightExcerptWindow {
        guard let profile, profile.duration > 0 else {
            return HighlightExcerptWindow(start: 0, end: HighlightExcerptPreferences.excerptDuration)
        }

        if !HighlightExcerptPreferences.multiSegmentEnabled {
            return profile.bestHighlightWindow(
                duration: HighlightExcerptPreferences.excerptDuration,
                strategy: HighlightExcerptPreferences.selectionStrategy
            )
        }

        let candidates = profile.candidateHighlightWindows(
            duration: HighlightExcerptPreferences.excerptDuration,
            strategy: HighlightExcerptPreferences.selectionStrategy,
            maxCount: HighlightExcerptPreferences.maxCandidates,
            minGap: HighlightExcerptPreferences.minGap,
            minScoreRatio: HighlightExcerptPreferences.minScoreRatio
        )

        guard let picked = pickRandomUnplayed(
            mediaItemID: item.id,
            candidates: candidates,
            profile: profile
        ) else {
            return profile.bestHighlightWindow(
                duration: HighlightExcerptPreferences.excerptDuration,
                strategy: HighlightExcerptPreferences.selectionStrategy
            )
        }
        return picked.highlightWindow
    }

    static func selectScoredWindow(for item: MediaItem, profile: AudioAnalysisProfile?) -> ScoredHighlightWindow? {
        guard let profile, profile.duration > 0 else { return nil }

        if !HighlightExcerptPreferences.multiSegmentEnabled {
            let window = profile.bestHighlightWindow(
                duration: HighlightExcerptPreferences.excerptDuration,
                strategy: HighlightExcerptPreferences.selectionStrategy
            )
            return ScoredHighlightWindow(
                windowID: ScoredHighlightWindow.windowID(start: window.start, end: window.end),
                start: window.start,
                end: window.end,
                score: 1
            )
        }

        let candidates = profile.candidateHighlightWindows(
            duration: HighlightExcerptPreferences.excerptDuration,
            strategy: HighlightExcerptPreferences.selectionStrategy,
            maxCount: HighlightExcerptPreferences.maxCandidates,
            minGap: HighlightExcerptPreferences.minGap,
            minScoreRatio: HighlightExcerptPreferences.minScoreRatio
        )
        return pickRandomUnplayed(mediaItemID: item.id, candidates: candidates, profile: profile)
    }

    private static func pickRandomUnplayed(
        mediaItemID: String,
        candidates: [ScoredHighlightWindow],
        profile: AudioAnalysisProfile
    ) -> ScoredHighlightWindow? {
        guard !candidates.isEmpty else { return nil }

        let played = HighlightExcerptSegmentStore.shared.playedWindowIDs(for: mediaItemID)
        var pool = candidates.filter { !played.contains($0.windowID) }

        if pool.isEmpty {
            switch HighlightExcerptPreferences.exhaustPolicy {
            case .resetAndRandom:
                HighlightExcerptSegmentStore.shared.clear(for: mediaItemID)
                pool = candidates
            case .pickBestRemaining:
                return candidates.first
            case .playFromStart:
                let end = min(profile.duration, HighlightExcerptPreferences.excerptDuration)
                return ScoredHighlightWindow(
                    windowID: ScoredHighlightWindow.windowID(start: 0, end: end),
                    start: 0,
                    end: end,
                    score: 0
                )
            }
        }

        guard !pool.isEmpty else { return candidates.first }

        let total = pool.reduce(Float(0)) { $0 + max($1.score, 0.001) }
        var roll = Float.random(in: 0..<total)
        for candidate in pool {
            roll -= max(candidate.score, 0.001)
            if roll <= 0 { return candidate }
        }
        return pool.last
    }
}
