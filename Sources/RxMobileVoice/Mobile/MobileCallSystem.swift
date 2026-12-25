#if os(iOS)
import AVFAudio
import CallKit
import Foundation
@preconcurrency import WebRTC

public enum MobileCallAudioRoute: Equatable, Sendable {
    case speaker
    /// The `uid` of one of the session's available inputs.
    case input(String)
}

@MainActor
public protocol MobileCallReporting: AnyObject {
    var coordinator: MobileCallCoordinator? { get set }
    func request(_ action: CXCallAction, completion: @escaping @MainActor @Sendable (Error?) -> Void)
    func reportIncoming(_ id: UUID, title: String, completion: @escaping @MainActor @Sendable (Error?) -> Void)
    func connecting(_ id: UUID, title: String)
    func connected(_ id: UUID)
    func ended(_ id: UUID, reason: VoiceCallEndReason)
}

@MainActor
public final class MobileCallSystem: NSObject, MobileCallReporting, @preconcurrency CXProviderDelegate {
    private let provider: CXProvider
    private let controller = CXCallController()
    public weak var coordinator: MobileCallCoordinator?
    private var audioOwner: UUID?
    private var activeAudioOwner: UUID?

    public override init() {
        let config = CXProviderConfiguration()
        config.supportsVideo = false
        config.maximumCallGroups = 1
        config.maximumCallsPerCallGroup = 1
        config.supportedHandleTypes = [.generic]
        provider = CXProvider(configuration: config)
        super.init()
        provider.setDelegate(self, queue: .main)
    }

    public func request(_ action: CXCallAction, completion: @escaping @MainActor @Sendable (Error?) -> Void) {
        controller.request(CXTransaction(action: action)) { error in Task { @MainActor in completion(error) } }
    }

    private func update(_ title: String) -> CXCallUpdate {
        let update = CXCallUpdate()
        update.localizedCallerName = title
        update.remoteHandle = CXHandle(type: .generic, value: title)
        update.hasVideo = false
        update.supportsDTMF = false
        update.supportsHolding = false
        update.supportsGrouping = false
        update.supportsUngrouping = false
        return update
    }

    public func reportIncoming(_ id: UUID, title: String, completion: @escaping @MainActor @Sendable (Error?) -> Void) {
        provider.reportNewIncomingCall(with: id, update: update(title)) { error in Task { @MainActor in completion(error) } }
    }

    public func connecting(_ id: UUID, title: String) {
        provider.reportCall(with: id, updated: update(title))
        provider.reportOutgoingCall(with: id, startedConnectingAt: .now)
    }

    public func connected(_ id: UUID) {
        provider.reportOutgoingCall(with: id, connectedAt: .now)
    }

    public func ended(_ id: UUID, reason: VoiceCallEndReason) {
        if audioOwner == id { audioOwner = nil }
        let result: CXCallEndedReason
        switch reason {
        case .answeredElsewhere: result = .answeredElsewhere
        case .declined: result = .declinedElsewhere
        case .expired: result = .unanswered
        case .failed, .unpaired, .busy: result = .failed
        case .cancelled, .hungUp: result = .remoteEnded
        }
        provider.reportCall(with: id, endedAt: .now, reason: result)
    }

    public func providerDidReset(_ provider: CXProvider) {
        audioOwner = nil
        activeAudioOwner = nil
        coordinator?.reset()
    }

    public func provider(_ provider: CXProvider, perform action: CXStartCallAction) {
        guard let coordinator else { action.fail(); return }
        coordinator.performStart(action.callUUID) { [weak self] ok in
            if ok { self?.audioOwner = action.callUUID; action.fulfill() } else { action.fail() }
        }
    }

    public func provider(_ provider: CXProvider, perform action: CXAnswerCallAction) {
        guard let coordinator else { action.fail(); return }
        coordinator.performAnswer(action.callUUID) { [weak self] ok in
            if ok { self?.audioOwner = action.callUUID; action.fulfill() } else { action.fail() }
        }
    }

    public func provider(_ provider: CXProvider, perform action: CXEndCallAction) {
        guard coordinator?.current?.id == action.callUUID else { action.fail(); return }
        coordinator?.performEnd(action.callUUID)
        action.fulfill()
    }

    public func provider(_ provider: CXProvider, perform action: CXSetMutedCallAction) {
        guard coordinator?.setMuted(action.isMuted, for: action.callUUID) == true else { action.fail(); return }
        action.fulfill()
    }

    public func provider(_ provider: CXProvider, timedOutPerforming action: CXAction) {
        if let action = action as? CXCallAction { coordinator?.timedOut(action.callUUID) }
    }

    public func provider(_ provider: CXProvider, didActivate audioSession: AVAudioSession) {
        guard let id = audioOwner, coordinator?.current?.id == id,
              controller.callObserver.calls.contains(where: { $0.uuid == id && !$0.hasEnded }) else { return }
        activeAudioOwner = id
        RTCAudioSession.sharedInstance().audioSessionDidActivate(audioSession)
        coordinator?.activated(true, id: id)
    }

    public func provider(_ provider: CXProvider, didDeactivate audioSession: AVAudioSession) {
        guard let id = activeAudioOwner else { return }
        activeAudioOwner = nil
        coordinator?.activated(false, id: id)
        RTCAudioSession.sharedInstance().audioSessionDidDeactivate(audioSession)
    }
}

@MainActor
public protocol MobileCallAudio: AnyObject {
    var sessionConfigured: (() -> Void)? { get set }
    var isOnSpeaker: Bool { get }
    func permission() async -> Bool
    func prepare() throws
    func enable(_ active: Bool)
    func apply(_ route: MobileCallAudioRoute) async throws
}

@MainActor
public final class MobileWebRTCAudio: NSObject, MobileCallAudio, RTCAudioSessionDelegate {
    private let rtc = RTCAudioSession.sharedInstance()
    public var sessionConfigured: (() -> Void)?

    public var isOnSpeaker: Bool {
        AVAudioSession.sharedInstance().currentRoute.outputs.contains { $0.portType == .builtInSpeaker }
    }

    public override init() {
        super.init()
        rtc.useManualAudio = true
        rtc.isAudioEnabled = false
        rtc.add(self)
    }

    public func permission() async -> Bool { await AVAudioApplication.requestRecordPermission() }

    public func prepare() throws {
        let config = RTCAudioSessionConfiguration.webRTC()
        config.category = AVAudioSession.Category.playAndRecord.rawValue
        config.mode = AVAudioSession.Mode.voiceChat.rawValue
        config.categoryOptions = [.allowBluetoothHFP]
        RTCAudioSessionConfiguration.setWebRTC(config)
        rtc.lockForConfiguration()
        defer { rtc.unlockForConfiguration() }
        try rtc.setConfiguration(config)
    }

    public func enable(_ active: Bool) { rtc.isAudioEnabled = active }
    public func apply(_ route: MobileCallAudioRoute) async throws { try await Self.setRoute(route) }

    @concurrent private static func setRoute(_ route: MobileCallAudioRoute) async throws {
        let rtc = RTCAudioSession.sharedInstance()
        rtc.lockForConfiguration()
        defer { rtc.unlockForConfiguration() }
        let session = AVAudioSession.sharedInstance()
        switch route {
        case .speaker:
            if session.preferredInput != nil { try session.setPreferredInput(nil) }
            try session.overrideOutputAudioPort(.speaker)
        case .input(let uid):
            guard let input = session.availableInputs?.first(where: { $0.uid == uid }) else { return }
            try session.setPreferredInput(input)
            try session.overrideOutputAudioPort(.none)
        }
    }

    public nonisolated func audioSession(_ audioSession: RTCAudioSession, didSetActive active: Bool) {
        guard active else { return }
        Task { @MainActor in self.sessionConfigured?() }
    }
}

@MainActor
public protocol MobileConnectionTone: AnyObject {
    func start()
    func playConnected()
    func stop()
}

private actor ConnectionTonePlayer {
    private var player: AVAudioPlayer?

    func play(_ url: URL?, loops: Int, volume: Float) -> Bool {
        guard let url else { return false }
        player = try? AVAudioPlayer(contentsOf: url)
        player?.volume = volume
        player?.numberOfLoops = loops
        return player?.play() == true
    }

    func stop() {
        player?.stop()
        player = nil
    }
}

@MainActor
public final class MobileSoundConnectionTone: MobileConnectionTone {
    private let player = ConnectionTonePlayer()
    private let connectingURL: URL?
    private let connectedURL: URL?
    private var pairingID: UUID?
    private var activation: Task<Void, Error>?

    public init(connectingURL: URL? = nil, connectedURL: URL? = nil) {
        self.connectingURL = connectingURL
        self.connectedURL = connectedURL
    }

    public func startPairing() {
        stop()
        let id = UUID()
        pairingID = id
        let activation = MobileAudioSession.shared.activate(for: id, category: .playback, mode: .default, options: .mixWithOthers)
        self.activation = activation
        MobileAudioSession.shared.enqueue { [self] in
            let result = await activation.result
            guard pairingID == id else { return }
            if case .success = result, await player.play(connectingURL, loops: -1, volume: 0.25) { return }
            if pairingID == id { stop() }
        }
    }

    public func start() {
        play(connectingURL, loops: -1, volume: 0.25)
    }

    public func playConnected() {
        play(connectedURL, loops: 0, volume: 1)
    }

    private func play(_ url: URL?, loops: Int, volume: Float) {
        MobileAudioSession.shared.enqueue { [player] in
            _ = await player.play(url, loops: loops, volume: volume)
        }
    }

    public func stop() {
        MobileAudioSession.shared.enqueue { [player] in await player.stop() }
        activation?.cancel()
        activation = nil
        if let pairingID {
            MobileAudioSession.shared.release(pairingID)
            self.pairingID = nil
        }
    }
}

#if DEBUG && targetEnvironment(simulator)
@MainActor
public final class SimulatedCallAudio: MobileCallAudio {
    public var sessionConfigured: (() -> Void)?
    public var isOnSpeaker = false
    public init() {}
    public func permission() async -> Bool { true }
    public func prepare() throws { sessionConfigured?() }
    public func enable(_ active: Bool) {}
    public func apply(_ route: MobileCallAudioRoute) async throws { isOnSpeaker = route == .speaker }
}

@MainActor
public final class SimulatedCallProvider: MobileCallReporting {
    public weak var coordinator: MobileCallCoordinator?
    public init() {}
    public func request(_ action: CXCallAction, completion: @escaping @MainActor @Sendable (Error?) -> Void) {
        guard let coordinator else { completion(CancellationError()); return }
        switch action {
        case is CXStartCallAction:
            coordinator.performStart(action.callUUID) { completion($0 ? nil : CancellationError()) }
        case is CXEndCallAction:
            coordinator.performEnd(action.callUUID)
            completion(nil)
        case let mute as CXSetMutedCallAction:
            completion(coordinator.setMuted(mute.isMuted, for: action.callUUID) ? nil : CancellationError())
        default: completion(CancellationError())
        }
    }
    public func reportIncoming(_ id: UUID, title: String, completion: @escaping @MainActor @Sendable (Error?) -> Void) { completion(nil) }
    public func connecting(_ id: UUID, title: String) {}
    public func connected(_ id: UUID) {}
    public func ended(_ id: UUID, reason: VoiceCallEndReason) {}
}
#endif
#endif
