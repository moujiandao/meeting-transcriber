// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MeetingTranscriber",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(
            name: "MeetingTranscriber",
            targets: ["MeetingTranscriber"]
        )
    ],
    dependencies: [
        .package(url: "https://github.com/FluidInference/FluidAudio.git", exact: "0.18.6")
    ],
    targets: [
        .target(
            name: "TranscriptPipeline",
            path: "Sources/TranscriptPipeline"
        ),
        .target(
            name: "AudioCapture",
            dependencies: ["TranscriptPipeline"],
            path: "Sources/AudioCapture"
        ),
        .target(
            name: "TranscriptionEngine",
            dependencies: [
                "TranscriptPipeline",
                .product(name: "FluidAudio", package: "FluidAudio")
            ],
            path: "Sources/TranscriptionEngine"
        ),
        .executableTarget(
            name: "MeetingTranscriber",
            dependencies: [
                "TranscriptPipeline",
                "AudioCapture",
                "TranscriptionEngine"
            ],
            path: "Sources/MeetingTranscriber"
        ),
        .testTarget(
            name: "MeetingTranscriberTests",
            dependencies: [
                "TranscriptPipeline",
                "AudioCapture",
                "TranscriptionEngine"
            ],
            path: "Tests/MeetingTranscriberTests"
        )
    ]
)
