import AVFoundation
import UIKit
import WebKit

/// Speaks what the page's `odr.readAloud` sends, and tells it where the voice is.
final class ReadAloud: NSObject, AVSpeechSynthesizerDelegate {

    /// One block of the page, by the name the page gave it.
    private final class Utterance: AVSpeechUtterance {
        var id = ""
    }

    /// The buttons, hidden while nothing is read.
    let bar = UIStackView()
    let playButton = UIButton(type: .system)

    private weak var webview: WKWebView?
    private let synthesizer = AVSpeechSynthesizer()

    /// The document's language, for a page that names none.
    private var locale: String?
    /// What the page sent while paused.
    private var waiting: [Utterance] = []

    private(set) var isPlaying = false {
        didSet {
            playButton.setImage(UIImage(systemName: isPlaying ? "pause.fill" : "play.fill"), for: .normal)
            playButton.accessibilityLabel = NSLocalizedString(
                isPlaying ? "read_aloud_pause" : "read_aloud_play", comment: "")
            // a locked phone would stop the voice
            UIApplication.shared.isIdleTimerDisabled = isPlaying
        }
    }

    init(webview: WKWebView) {
        self.webview = webview

        super.init()

        synthesizer.delegate = self
        isPlaying = false
        setUpBar()

        NotificationCenter.default.addObserver(
            self, selector: #selector(pause), name: UIApplication.didEnterBackgroundNotification, object: nil)
        NotificationCenter.default.addObserver(
            self, selector: #selector(interrupted(_:)), name: AVAudioSession.interruptionNotification, object: nil)
    }

    private func setUpBar() {
        let previous = UIButton(type: .system)
        previous.setImage(UIImage(systemName: "backward.end.fill"), for: .normal)
        previous.accessibilityLabel = NSLocalizedString("read_aloud_previous", comment: "")
        previous.addAction(UIAction { [weak self] _ in self?.skip("previous()") }, for: .touchUpInside)

        playButton.addAction(
            UIAction { [weak self] _ in
                guard let self else { return }
                self.isPlaying ? self.pause() : self.play()
            }, for: .touchUpInside)

        let next = UIButton(type: .system)
        next.setImage(UIImage(systemName: "forward.end.fill"), for: .normal)
        next.accessibilityLabel = NSLocalizedString("read_aloud_next", comment: "")
        next.addAction(UIAction { [weak self] _ in self?.skip("next()") }, for: .touchUpInside)

        let close = UIButton(type: .close)
        close.addAction(UIAction { [weak self] _ in self?.stop() }, for: .touchUpInside)

        for button in [previous, playButton, next, close] {
            bar.addArrangedSubview(button)
        }
        bar.distribution = .fillEqually
        bar.isHidden = true
        bar.heightAnchor.constraint(equalToConstant: 44).isActive = true
    }

    /// Reads from the selection, or else from what is in view, to the end.
    func start(locale: String?) {
        self.locale = locale

        // heard with the phone on silent; speaking activates the session
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)

        bar.isHidden = false
        isPlaying = true

        call("start('selection', { continuous: true })") { [weak self] started in
            if !started {
                self?.stop()
            }
        }
    }

    func stop() {
        guard !bar.isHidden else { return }

        bar.isHidden = true
        isPlaying = false
        silence()
        call("stop()")

        // lets other audio go on; may block, so not on the main thread
        DispatchQueue.global().async {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }

    /// The page's `readAloud` message: the next block, or nothing once it has none left.
    func receive(_ detail: [String: Any]) {
        guard !bar.isHidden else { return }

        guard let id = detail["id"] as? String, let text = detail["text"] as? String else {
            stop()

            return
        }

        if detail["flush"] as? Bool == true {
            silence()
        }

        let utterance = Utterance(string: text)
        utterance.id = id
        utterance.voice = (detail["lang"] as? String ?? locale).flatMap(AVSpeechSynthesisVoice.init(language:))

        if isPlaying {
            synthesizer.speak(utterance)
        } else {
            waiting.append(utterance)
        }
    }

    private func play() {
        isPlaying = true
        synthesizer.continueSpeaking()
        waiting.forEach(synthesizer.speak)
        waiting = []
    }

    @objc private func pause() {
        guard isPlaying else { return }

        isPlaying = false
        synthesizer.pauseSpeaking(at: .immediate)
    }

    private func skip(_ script: String) {
        silence()
        isPlaying = true
        call(script)
    }

    private func silence() {
        waiting = []
        synthesizer.stopSpeaking(at: .immediate)
    }

    @objc private func interrupted(_ notification: Notification) {
        let type = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt

        if type == AVAudioSession.InterruptionType.began.rawValue {
            DispatchQueue.main.async { self.pause() }
        }
    }

    private func call(_ script: String, then finish: ((Bool) -> Void)? = nil) {
        webview?.evaluateJavaScript("!!(window.odr && odr.readAloud && odr.readAloud.\(script))") { result, _ in
            finish?(result as? Bool ?? false)
        }
    }

    // MARK: - AVSpeechSynthesizerDelegate

    func speechSynthesizer(
        _ synthesizer: AVSpeechSynthesizer, willSpeakRangeOfSpeechString characterRange: NSRange,
        utterance: AVSpeechUtterance
    ) {
        guard let id = (utterance as? Utterance)?.id else { return }

        DispatchQueue.main.async {
            self.call("progress('\(id)', \(characterRange.lowerBound), \(characterRange.upperBound))")
        }
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        guard let id = (utterance as? Utterance)?.id else { return }

        DispatchQueue.main.async { self.call("done('\(id)')") }
    }
}
