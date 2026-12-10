import Foundation

public enum RebuildReason: String, Equatable, Sendable {
    case stalledIOProc = "stalled IOProc"
    case silentSystemTap = "silent system tap while audio playing"
}

/// Pure state machine that detects stalled Core Audio IOProcs and silent system taps
/// with exponential backoff so rebuilds do not thrash.
public struct SilenceWatch: Sendable {
    public let stallThreshold: TimeInterval
    public let silentTapThreshold: TimeInterval
    public let quietPeakCeiling: Float
    public let backoffSchedule: [TimeInterval]

    private(set) public var silentSince: TimeInterval?
    private(set) public var nextRebuildAllowedAt: TimeInterval = 0
    private(set) public var backoffIndex: Int = 0
    private(set) public var rebuildCount: Int = 0

    public init(
        stallThreshold: TimeInterval = 10.0,
        silentTapThreshold: TimeInterval = 20.0,
        quietPeakCeiling: Float = 0.003,
        backoffSchedule: [TimeInterval] = [20, 40, 80, 160, 300]
    ) {
        self.stallThreshold = stallThreshold
        self.silentTapThreshold = silentTapThreshold
        self.quietPeakCeiling = quietPeakCeiling
        self.backoffSchedule = backoffSchedule.isEmpty ? [20] : backoffSchedule
    }

    public mutating func evaluate(
        now: TimeInterval,
        lastDataAt: TimeInterval?,
        trackStartedAt: TimeInterval,
        peakRecent: Float,
        othersPlayingOutput: Bool,
        checkSilentTap: Bool
    ) -> RebuildReason? {
        if peakRecent >= quietPeakCeiling {
            silentSince = nil
            backoffIndex = 0
        }

        let referenceTime = lastDataAt ?? trackStartedAt
        if (now - referenceTime) >= stallThreshold {
            return triggerRebuild(.stalledIOProc, now: now)
        }

        if checkSilentTap && othersPlayingOutput && peakRecent < quietPeakCeiling {
            if silentSince == nil {
                silentSince = now
            }
            if let since = silentSince, (now - since) >= silentTapThreshold {
                return triggerRebuild(.silentSystemTap, now: now)
            }
        } else if !othersPlayingOutput {
            silentSince = nil
        }

        return nil
    }

    public mutating func resetForRebuild(now: TimeInterval) {
        silentSince = nil
        let delay = backoffSchedule[min(backoffIndex, backoffSchedule.count - 1)]
        nextRebuildAllowedAt = now + delay
    }

    private mutating func triggerRebuild(_ reason: RebuildReason, now: TimeInterval) -> RebuildReason? {
        guard now >= nextRebuildAllowedAt else { return nil }
        let delay = backoffSchedule[min(backoffIndex, backoffSchedule.count - 1)]
        nextRebuildAllowedAt = now + delay
        backoffIndex = min(backoffIndex + 1, backoffSchedule.count - 1)
        rebuildCount += 1
        silentSince = nil
        return reason
    }
}
