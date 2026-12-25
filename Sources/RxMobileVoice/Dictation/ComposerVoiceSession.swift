import Foundation
import Observation

/// Drives the iMessage-style composer voice dictation flow: idle text field -> live recording -> review before sending.
@MainActor @Observable
public final class ComposerVoiceSession {
    private static weak var recordingSession: ComposerVoiceSession?

    public static func interruptForCall() {
        recordingSession?.showingSettings = false
        recordingSession?.interrupt()
        recordingSession = nil
    }

    public enum Mode: Sendable, Equatable { case idle, recording, review }

    public let speech: ComposerSpeechRecognizer
    private let canRecord: () -> Bool
    public let buttonTap: () -> Void
    private let didReview: () -> Void

    public init(
        speech: ComposerSpeechRecognizer,
        canRecord: @escaping () -> Bool = { true },
        buttonTap: @escaping () -> Void = {},
        didReview: @escaping () -> Void = {}
    ) {
        self.speech = speech
        self.canRecord = canRecord
        self.buttonTap = buttonTap
        self.didReview = didReview
    }

    public private(set) var mode: Mode = .idle
    public var showingSettings = false
    public private(set) var startedAt = Date()
    public private(set) var duration: TimeInterval = 0
    public private(set) var recordedLevels: [Float] = []
    private var originalDraft = ""
    @ObservationIgnored private var pausedAt: Date?
    @ObservationIgnored private var startTask: Task<Void, Never>?

    public var isPresented: Bool { mode != .idle }

    public var draft: String {
        guard !speech.transcript.isEmpty else { return originalDraft }
        let separator = originalDraft.isEmpty || originalDraft.last?.isWhitespace == true ? "" : "\n"
        return originalDraft + separator + speech.transcript
    }

    public var hasDraft: Bool { !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    public func begin(draft: String, locale: String) {
        guard canRecord() else { return }
        buttonTap()
        originalDraft = draft
        speech.transcript = ""
        speech.resetHistory()
        recordedLevels = []
        duration = 0
        startedAt = .now
        pausedAt = nil
        mode = .recording
        resume(locale: locale)
    }

    public func resume(locale: String) {
        guard canRecord() else { return }
        if Self.recordingSession !== self { Self.interruptForCall() }
        Self.recordingSession = self
        if let pausedAt {
            startedAt += Date.now.timeIntervalSince(pausedAt)
            self.pausedAt = nil
        }
        startTask = Task { [weak self, speech] in
            await speech.start(localeIdentifier: locale)
            if !Task.isCancelled { self?.captureEnded() }
        }
    }

    public func openSettings() {
        buttonTap()
        showingSettings = true
        guard mode == .recording else { return }
        pausedAt = .now
        startTask?.cancel()
        speech.cancel()
        speech.errorMessage = nil
    }

    public func stop() {
        buttonTap()
        duration = Date.now.timeIntervalSince(startedAt)
        if speech.phase == .recording {
            speech.finish()
        } else {
            startTask?.cancel()
            speech.cancel()
            captureEnded()
        }
    }

    public func captureEnded() {
        guard mode == .recording, !showingSettings, speech.phase == .idle else { return }
        if Self.recordingSession === self { Self.recordingSession = nil }
        if duration == 0 { duration = Date.now.timeIntervalSince(startedAt) }
        if speech.errorMessage != nil && speech.transcript.isEmpty {
            mode = .idle
            return
        }
        recordedLevels = Self.downsample(speech.history, to: 32)
        mode = .review
        didReview()
    }

    @discardableResult
    public func discard() -> String {
        if Self.recordingSession === self { Self.recordingSession = nil }
        startTask?.cancel()
        startTask = nil
        speech.cancel()
        speech.transcript = ""
        speech.resetHistory()
        speech.errorMessage = nil
        recordedLevels = []
        duration = 0
        pausedAt = nil
        mode = .idle
        let restored = originalDraft
        originalDraft = ""
        return restored
    }

    public func endReview() {
        if Self.recordingSession === self { Self.recordingSession = nil }
        speech.transcript = ""
        speech.resetHistory()
        recordedLevels = []
        duration = 0
        pausedAt = nil
        originalDraft = ""
        mode = .idle
    }

    public func interrupt() {
        guard mode == .recording else { return }
        stop()
    }

    private static func downsample(_ samples: [Float], to count: Int) -> [Float] {
        guard !samples.isEmpty else { return Array(repeating: 0.1, count: count) }
        guard samples.count > count else {
            return samples + Array(repeating: 0.1, count: count - samples.count)
        }
        let step = Double(samples.count) / Double(count)
        return (0..<count).map { bucket in
            let start = Int(Double(bucket) * step)
            let end = max(start + 1, min(samples.count, Int(Double(bucket + 1) * step)))
            let slice = samples[start..<end]
            return slice.max() ?? 0.1
        }
    }
}
