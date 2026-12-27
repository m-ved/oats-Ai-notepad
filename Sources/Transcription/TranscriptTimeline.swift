import Foundation

struct TranscriptSnapshot: Equatable, Codable, Sendable {
    let meetingID: UUID
    let segments: [TranscriptionSegment]
    let discontinuities: [AudioDiscontinuityReference]
    let revisionCount: Int
}

/// Canonical transcript store supporting partial replacement, final commitment, retroactive revisions,
/// overlapping multi-stream speech, chronological ordering, duplicate prevention, discontinuity
/// tracking, and future confirmed speaker corrections.
actor TranscriptTimeline {
    let meetingID: UUID

    private var committedByID: [UUID: TranscriptionSegment] = [:]
    private var partialsByID: [UUID: TranscriptionSegment] = [:]
    private var discontinuities: [AudioDiscontinuityReference] = []
    private var totalRevisions = 0

    init(meetingID: UUID) {
        self.meetingID = meetingID
    }

    @discardableResult
    func ingest(_ event: TranscriptionEvent) -> TranscriptionSegment? {
        switch event {
        case .partial(let segment):
            return upsertPartial(segment)
        case .final(let segment):
            return commitFinal(segment)
        case .revision(let segment):
            return applyRevision(segment)
        case .retractPartial(let id):
            if partialsByID.removeValue(forKey: id) != nil { totalRevisions += 1 }
            return nil
        case .completed:
            return nil
        }
    }

    /// Replaces an in-progress partial segment for the same ID, incrementing revision.
    /// Does not overwrite an already-committed final segment with a stale partial.
    @discardableResult
    func upsertPartial(_ segment: TranscriptionSegment) -> TranscriptionSegment? {
        guard segment.meetingID == meetingID else { return nil }
        if committedByID[segment.id] != nil {
            return nil
        }
        var updated = segment
        updated.isFinal = false
        if let existing = partialsByID[segment.id] {
            updated.revision = max(existing.revision + 1, segment.revision)
            updated.discontinuityReferences = mergeDiscontinuities(existing.discontinuityReferences,
                                                                   segment.discontinuityReferences)
        }
        recordUniqueDiscontinuities(updated.discontinuityReferences)
        partialsByID[segment.id] = updated
        totalRevisions += 1
        return updated
    }

    /// Commits a final segment, replacing any matching partial and preventing duplicate commits.
    @discardableResult
    func commitFinal(_ segment: TranscriptionSegment) -> TranscriptionSegment? {
        guard segment.meetingID == meetingID else { return nil }
        let priorPartial = partialsByID.removeValue(forKey: segment.id)
        var committed = segment
        committed.isFinal = true

        // Prevent exact duplicate final commitments (same stream, timing within 1 ms, identical text)
        // when emitted under a different ID by a retry or windowed decoder overlap.
        if committedByID[segment.id] == nil,
           let duplicate = findDuplicateCommitted(matching: committed) {
            return duplicate
        }

        if let existing = committedByID[segment.id] {
            // Identical re-delivery of the same final segment is a no-op.
            if existing.text == committed.text
                && abs(existing.startTime - committed.startTime) < 1e-4
                && abs(existing.endTime - committed.endTime) < 1e-4
                && existing.speakerAttribution == committed.speakerAttribution {
                return existing
            }
            committed.revision = max(existing.revision + 1, segment.revision)
            committed.discontinuityReferences = mergeDiscontinuities(existing.discontinuityReferences,
                                                                     segment.discontinuityReferences)
        } else if let priorPartial {
            committed.revision = max(priorPartial.revision + 1, segment.revision)
            committed.discontinuityReferences = mergeDiscontinuities(priorPartial.discontinuityReferences,
                                                                     segment.discontinuityReferences)
        }

        recordUniqueDiscontinuities(committed.discontinuityReferences)
        committedByID[committed.id] = committed
        totalRevisions += 1
        return committed
    }

    /// Applies a retroactive revision to an existing partial or committed segment.
    @discardableResult
    func applyRevision(_ segment: TranscriptionSegment) -> TranscriptionSegment? {
        guard segment.meetingID == meetingID else { return nil }
        if var existing = committedByID[segment.id] {
            let nextRevision = max(existing.revision + 1, segment.revision)
            existing.startTime = segment.startTime
            existing.endTime = segment.endTime
            existing.sourceHostTime = segment.sourceHostTime ?? existing.sourceHostTime
            existing.text = segment.text
            existing.confidence = segment.confidence ?? existing.confidence
            existing.detectedLanguage = segment.detectedLanguage ?? existing.detectedLanguage
            existing.words = segment.words ?? existing.words
            existing.revision = nextRevision
            existing.discontinuityReferences = mergeDiscontinuities(existing.discontinuityReferences,
                                                                    segment.discontinuityReferences)
            if case .confirmed = segment.speakerAttribution {
                existing.speakerAttribution = segment.speakerAttribution
                existing.speakerID = segment.speakerID
                existing.speakerDisplayName = segment.speakerDisplayName
            }
            recordUniqueDiscontinuities(existing.discontinuityReferences)
            committedByID[segment.id] = existing
            totalRevisions += 1
            return existing
        }
        return segment.isFinal ? commitFinal(segment) : upsertPartial(segment)
    }

    /// Applies an explicit user-confirmed speaker identity to selected segments without altering
    /// their underlying audio source stream.
    @discardableResult
    func confirmSpeaker(segmentIDs: Set<UUID>, speakerID: String, displayName: String) -> Int {
        var updatedCount = 0
        let attribution = SpeakerAttribution.confirmed(speakerID: speakerID, displayName: displayName)
        for id in segmentIDs {
            if var segment = committedByID[id] {
                segment.speakerAttribution = attribution
                segment.speakerID = speakerID
                segment.speakerDisplayName = displayName
                segment.revision += 1
                committedByID[id] = segment
                totalRevisions += 1
                updatedCount += 1
            }
        }
        return updatedCount
    }

    func recordDiscontinuity(_ reference: AudioDiscontinuityReference) {
        recordUniqueDiscontinuities([reference])
    }

    func segments(for stream: TranscriptionSourceStream? = nil,
                  includePartials: Bool = true) -> [TranscriptionSegment] {
        var combined = Array(committedByID.values)
        if includePartials {
            combined.append(contentsOf: partialsByID.values)
        }
        if let stream {
            combined = combined.filter { $0.sourceStream == stream }
        }
        return combined.sorted(by: Self.chronologicalOrder)
    }

    func allDiscontinuities() -> [AudioDiscontinuityReference] {
        discontinuities.sorted { lhs, rhs in
            if lhs.timestampSeconds != rhs.timestampSeconds {
                return lhs.timestampSeconds < rhs.timestampSeconds
            }
            return lhs.id.uuidString < rhs.id.uuidString
        }
    }

    func snapshot(ifChangedSince revision: Int) -> TranscriptSnapshot? {
        totalRevisions == revision ? nil : snapshot()
    }

    func snapshot(includePartials: Bool = true) -> TranscriptSnapshot {
        TranscriptSnapshot(
            meetingID: meetingID,
            segments: segments(includePartials: includePartials),
            discontinuities: allDiscontinuities(),
            revisionCount: totalRevisions
        )
    }

    func clear() {
        committedByID.removeAll(keepingCapacity: false)
        partialsByID.removeAll(keepingCapacity: false)
        discontinuities.removeAll(keepingCapacity: false)
        totalRevisions = 0
    }

    private func findDuplicateCommitted(matching candidate: TranscriptionSegment) -> TranscriptionSegment? {
        let normalizedText = candidate.text.trimmingCharacters(in: .whitespacesAndNewlines)
        return committedByID.values.first { existing in
            existing.sourceStream == candidate.sourceStream
                && existing.text.trimmingCharacters(in: .whitespacesAndNewlines) == normalizedText
                && abs(existing.startTime - candidate.startTime) < 0.001
                && abs(existing.endTime - candidate.endTime) < 0.001
        }
    }

    private func mergeDiscontinuities(_ a: [AudioDiscontinuityReference],
                                      _ b: [AudioDiscontinuityReference]) -> [AudioDiscontinuityReference] {
        var seen = Set<UUID>()
        var merged: [AudioDiscontinuityReference] = []
        for item in a + b where seen.insert(item.id).inserted {
            merged.append(item)
        }
        return merged
    }

    private func recordUniqueDiscontinuities(_ items: [AudioDiscontinuityReference]) {
        guard !items.isEmpty else { return }
        var seen = Set(discontinuities.map(\.id))
        for item in items where seen.insert(item.id).inserted {
            discontinuities.append(item)
            totalRevisions += 1
        }
    }

    private static func chronologicalOrder(_ lhs: TranscriptionSegment, _ rhs: TranscriptionSegment) -> Bool {
        if lhs.startTime != rhs.startTime { return lhs.startTime < rhs.startTime }
        if lhs.endTime != rhs.endTime { return lhs.endTime < rhs.endTime }
        if lhs.sourceStream.rawValue != rhs.sourceStream.rawValue {
            return lhs.sourceStream.rawValue < rhs.sourceStream.rawValue
        }
        return lhs.id.uuidString < rhs.id.uuidString
    }
}
