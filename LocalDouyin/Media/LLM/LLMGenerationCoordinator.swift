import Foundation

final class LLMGenerationCoordinator {
    static let shared = LLMGenerationCoordinator()

    private let jobQueue = LLMJobQueue()

    private init() {}

    @discardableResult
    func enqueuePersonProfile(personID: UUID) async -> Bool {
        guard LocalLLMPreferences.shouldRunGeneration else { return false }
        await jobQueue.enqueue {
            await self.generatePersonProfile(personID: personID)
        }
        return true
    }

    @discardableResult
    func scheduleAfterMediaIndexed(_ mediaItem: MediaItem) async -> Bool {
        guard LocalLLMPreferences.shouldRunGeneration else { return false }

        if LocalLLMPreferences.teaserEnabled {
            await jobQueue.enqueue {
                await self.generateVideoTeaser(for: mediaItem)
            }
        }

        guard LocalLLMPreferences.danmakuEnabled else { return true }

        let store = PersonLibraryStore.shared
        let personIDs = (try? store.personIDs(forMediaItemID: mediaItem.id)) ?? []
        for personID in personIDs {
            await jobQueue.enqueue {
                await self.generateDanmakuPool(personID: personID, mediaItem: mediaItem)
            }
        }
        return true
    }

    @discardableResult
    func enqueueDanmakuPool(personID: UUID, mediaItem: MediaItem) async -> Bool {
        guard LocalLLMPreferences.shouldRunGeneration, LocalLLMPreferences.danmakuEnabled else {
            return false
        }
        await jobQueue.enqueue {
            await self.generateDanmakuPool(personID: personID, mediaItem: mediaItem)
        }
        return true
    }

    func regeneratePerson(personID: UUID) {
        LLMTextCache.shared.removeAll(forPersonID: personID)
        Task {
            await enqueuePersonProfile(personID: personID)
            let mediaItemIDs = (try? PersonLibraryStore.shared.mediaItemIDs(forPersonID: personID)) ?? []
            for mediaItemID in mediaItemIDs {
                guard let item = ContentCatalog.shared.playlist.items.first(where: { $0.id == mediaItemID }) else {
                    continue
                }
                await enqueueDanmakuPool(personID: personID, mediaItem: item)
            }
        }
    }

    func resumeWhenForeground() async {
        await resumeWhenIdle()
    }

    func resumeWhenIdle() async {
        await jobQueue.resumeIfNeeded()
    }

    func setPlaybackActive(_ active: Bool) {
        Task { @MainActor in
            LLMRuntimeGate.shared.setPlaybackActive(active)
        }
    }

    private func generatePersonProfile(personID: UUID) async {
        let store = PersonLibraryStore.shared
        do {
            guard let person = try store.fetchPerson(id: personID) else { return }
            let appearances = try store.mediaItemIDs(forPersonID: personID)
            let appearanceCount = appearances.reduce(0) { partial, mediaItemID in
                partial + ((try? store.appearanceCount(personID: personID, mediaItemID: mediaItemID)) ?? 0)
            }
            let videoCount = appearances.count

            guard PersonPersonalityPolicy.shouldGeneratePersonality(
                videoCount: videoCount,
                appearanceCount: appearanceCount
            ) else { return }

            let name = store.displayName(for: person)
            let prompt = LlamaPromptBuilder.personalityPrompt(
                personName: name,
                videoCount: videoCount,
                appearanceCount: appearanceCount
            )
            let hash = LlamaPromptBuilder.promptHash(prompt)

            if let existing = LLMTextCache.shared.entry(kind: .personPersonality, personID: personID),
               existing.promptHash == hash,
               existing.modelRevision == LocalLLMPreferences.modelRevision {
                return
            }

            let response = try await LlamaInferenceEngine.shared.generate(prompt: prompt, maxTokens: 256)
            guard var profile = LlamaPromptBuilder.parsePersonalityJSON(from: response) else { return }

            if profile.suggestedName == nil, PersonLibraryPreferences.aiNicknameEnabled {
                profile.suggestedName = PlaceholderNameGenerator.name(for: personID)
            }
            if profile.suggestedBio == nil, PersonLibraryPreferences.aiBioEnabled {
                profile.suggestedBio = PersonAISuggestionService.ruleBasedBio(
                    videoCount: videoCount,
                    appearanceCount: appearanceCount
                )
            }

            LLMTextCache.shared.store(
                LLMTextEntry(
                    kind: .personPersonality,
                    personID: personID,
                    text: response,
                    modelRevision: LocalLLMPreferences.modelRevision,
                    promptHash: hash
                )
            )

            try store.applyGeneratedAIProfile(profile, personID: personID)
        } catch {
            PersonLibraryLog.logger.error("LLM profile failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func generateDanmakuPool(personID: UUID, mediaItem: MediaItem) async {
        let store = PersonLibraryStore.shared
        do {
            guard let person = try store.fetchPerson(id: personID) else { return }
            let name = store.displayName(for: person)
            let bio = store.bio(for: person)
            let appearanceCount = try store.appearanceCount(personID: personID, mediaItemID: mediaItem.id)
            let context = PersonDanmakuContext(
                personID: personID,
                personName: name,
                mediaItemID: mediaItem.id,
                bio: bio
            )
            let prompt = LlamaPromptBuilder.danmakuBatchPrompt(
                context: context,
                profile: person.aiProfile,
                appearanceCount: max(1, appearanceCount)
            )
            let hash = LlamaPromptBuilder.promptHash(prompt)

            if let existing = LLMTextCache.shared.entry(
                kind: .personDanmakuPool,
                personID: personID,
                mediaItemID: mediaItem.id
            ),
               existing.promptHash == hash,
               existing.modelRevision == LocalLLMPreferences.modelRevision {
                return
            }

            let response = try await LlamaInferenceEngine.shared.generate(prompt: prompt, maxTokens: 160)
            let lines = LlamaPromptBuilder.parseDanmakuLines(from: response)
            guard !lines.isEmpty else { return }

            let payload = (try? String(data: JSONEncoder().encode(lines), encoding: .utf8))
                ?? lines.joined(separator: "\n")
            LLMTextCache.shared.store(
                LLMTextEntry(
                    kind: .personDanmakuPool,
                    personID: personID,
                    mediaItemID: mediaItem.id,
                    text: payload,
                    modelRevision: LocalLLMPreferences.modelRevision,
                    promptHash: hash
                )
            )
        } catch {
            PersonLibraryLog.logger.error("LLM danmaku failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func generateVideoTeaser(for mediaItem: MediaItem) async {
        let prompt = LlamaPromptBuilder.videoTeaserPrompt(
            displayName: mediaItem.displayName ?? mediaItem.id,
            duration: mediaItem.duration
        )
        let hash = LlamaPromptBuilder.promptHash(prompt)

        if let existing = LLMTextCache.shared.entry(kind: .videoTeaser, mediaItemID: mediaItem.id),
           existing.promptHash == hash,
           existing.modelRevision == LocalLLMPreferences.modelRevision {
            return
        }

        do {
            let response = try await LlamaInferenceEngine.shared.generate(prompt: prompt, maxTokens: 48)
            let teaser = LlamaPromptBuilder.sanitizeLine(response, maxLength: 18)
            guard !teaser.isEmpty else { return }
            LLMTextCache.shared.store(
                LLMTextEntry(
                    kind: .videoTeaser,
                    mediaItemID: mediaItem.id,
                    text: teaser,
                    modelRevision: LocalLLMPreferences.modelRevision,
                    promptHash: hash
                )
            )
        } catch {
            PersonLibraryLog.logger.error("LLM teaser failed: \(error.localizedDescription, privacy: .public)")
        }
    }
}

private actor LLMJobQueue {
    private var pending: [@Sendable () async -> Void] = []
    private var isRunning = false

    func enqueue(_ job: @escaping @Sendable () async -> Void) {
        pending.append(job)
        drainIfNeeded()
    }

    func resumeIfNeeded() {
        drainIfNeeded()
    }

    private func drainIfNeeded() {
        guard !isRunning, !pending.isEmpty else { return }
        isRunning = true
        let job = pending.removeFirst()
        Task(priority: .utility) {
            await LLMRuntimeGate.shared.waitUntilInferenceAllowed()
            guard await LLMRuntimeGate.shared.allowsInference else {
                requeueFront(job)
                return
            }
            await job()
            await Task.yield()
            markJobFinished()
        }
    }

    private func requeueFront(_ job: @escaping @Sendable () async -> Void) {
        pending.insert(job, at: 0)
        isRunning = false
    }

    private func markJobFinished() {
        isRunning = false
        drainIfNeeded()
    }
}
