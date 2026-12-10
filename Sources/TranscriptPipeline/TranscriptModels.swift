import Foundation

public enum SpeakerTrack: String, Codable, Sendable {
    case input
    case output
}

public struct TranscriptSegment: Equatable, Sendable {
    public let startTime: TimeInterval
    public let endTime: TimeInterval
    public let text: String
    public let track: SpeakerTrack
    public let rms: Float?

    public init(
        startTime: TimeInterval,
        endTime: TimeInterval,
        text: String,
        track: SpeakerTrack,
        rms: Float? = nil
    ) {
        self.startTime = max(0, startTime)
        self.endTime = max(self.startTime, endTime)
        self.text = text
        self.track = track
        self.rms = rms
    }
}

public struct TranscriptMetadata: Equatable, Sendable {
    public let title: String
    public let date: Date
    public let durationSeconds: TimeInterval
    public let inputModel: String
    public let outputModel: String
    public let inputDevice: String
    public let inputSpeakerLabel: String
    public let outputSpeakerLabel: String

    public init(
        title: String,
        date: Date = Date(),
        durationSeconds: TimeInterval,
        inputModel: String,
        outputModel: String,
        inputDevice: String,
        inputSpeakerLabel: String = "Me",
        outputSpeakerLabel: String = "Them"
    ) {
        self.title = title
        self.date = date
        self.durationSeconds = max(0, durationSeconds)
        self.inputModel = inputModel
        self.outputModel = outputModel
        self.inputDevice = inputDevice
        self.inputSpeakerLabel = inputSpeakerLabel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Me" : inputSpeakerLabel
        self.outputSpeakerLabel = outputSpeakerLabel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Them" : outputSpeakerLabel
    }
}
