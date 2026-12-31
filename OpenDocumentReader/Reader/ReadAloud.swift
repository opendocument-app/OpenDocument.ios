import AVFoundation
import UIKit

/// Speaks what the page's `odr.readAloud` sends, and tells it where the voice is.
final class ReadAloud: NSObject, AVSpeechSynthesizerDelegate {

    /// One block of the page, by the name the page gave it.
    private final class Utterance: AVSpeechUtterance {
        var id = ""
        var language: String?
    }

    /// Where reading is, in Android's words.
    enum Status: String {
        case initializing, reading, paused, finished, failed

        var hasSession: Bool { self != .finished && self != .failed }

        var text: String {
            NSLocalizedString("tts_status_\(rawValue)", comment: "")
        }
    }

    /// Done, the status, and the buttons; hidden while nothing is read.
    let bar = UIStackView()
    let playButton = UIButton(type: .system)
    private let statusLabel = UILabel()
    private let previous = UIButton(type: .system)
    private let next = UIButton(type: .system)

    private(set) var status = Status.initializing {
        didSet {
            statusLabel.text = status.text
            isPlaying = status == .initializing || status == .reading
            // At the end odrcore has dropped the session. Only Play can start another one.
            previous.isEnabled = status.hasSession
            next.isEnabled = status.hasSession
        }
    }

    private let page: DocumentPage
    private let synthesizer = AVSpeechSynthesizer()
    /// Where the voice is told what to do: finding one can take a minute on a new phone.
    private let speech = DispatchQueue(label: "read-aloud", qos: .userInitiated)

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

    init(page: DocumentPage) {
        self.page = page

        super.init()

        synthesizer.delegate = self
        isPlaying = false
        setUpBar()

        NotificationCenter.default.addObserver(
            self, selector: #selector(leftApp), name: UIApplication.didEnterBackgroundNotification, object: nil)
        NotificationCenter.default.addObserver(
            self, selector: #selector(interrupted(_:)), name: AVAudioSession.interruptionNotification, object: nil)
    }

    private func setUpBar() {
        var doneConfiguration = UIButton.Configuration.plain()
        doneConfiguration.title = NSLocalizedString("read_aloud_done", comment: "")
        let done = UIButton(configuration: doneConfiguration, primaryAction: UIAction { [weak self] _ in self?.stop() })
        done.setContentHuggingPriority(.required, for: .horizontal)

        statusLabel.font = .preferredFont(forTextStyle: .footnote)
        statusLabel.adjustsFontForContentSizeCategory = true
        statusLabel.textColor = .secondaryLabel
        // "Reading aloud is not available" runs long in some languages; the strip has room for two
        statusLabel.numberOfLines = 2
        statusLabel.accessibilityTraits = .updatesFrequently

        previous.setImage(UIImage(systemName: "backward.end.fill"), for: .normal)
        previous.accessibilityLabel = NSLocalizedString("read_aloud_previous", comment: "")
        previous.addAction(UIAction { [weak self] _ in self?.skip(to: .previous) }, for: .touchUpInside)

        playButton.addAction(
            UIAction { [weak self] _ in
                guard let self else { return }
                self.isPlaying ? self.pause() : self.play()
            }, for: .touchUpInside)

        next.setImage(UIImage(systemName: "forward.end.fill"), for: .normal)
        next.accessibilityLabel = NSLocalizedString("read_aloud_next", comment: "")
        next.addAction(UIAction { [weak self] _ in self?.skip(to: .next) }, for: .touchUpInside)

        bar.addArrangedSubview(done)
        bar.addArrangedSubview(statusLabel)
        for button in [previous, playButton, next] {
            button.widthAnchor.constraint(equalToConstant: 44).isActive = true
            bar.addArrangedSubview(button)
        }
        bar.spacing = 8
        bar.isLayoutMarginsRelativeArrangement = true
        bar.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 0, leading: 4, bottom: 0, trailing: 8)
        bar.isHidden = true
        bar.heightAnchor.constraint(equalToConstant: 44).isActive = true
    }

    /// Reads from the selection, or else from what is in view, to the end.
    func start() {
        // heard with the phone on silent; speaking activates the session
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)

        bar.isHidden = false
        status = .initializing

        page.readAloud(.start) { [weak self] started in
            if !started {
                self?.status = .failed
            }
        }
    }

    func stop() {
        guard !bar.isHidden else { return }

        bar.isHidden = true
        isPlaying = false
        silence()
        page.readAloud(.stop)

        // lets other audio go on
        speech.async {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }

    /// The next block, or nil once the page has none left.
    func receive(_ block: PageMessage.Block?) {
        guard !bar.isHidden else { return }

        // nothing left: the bar stays, and says so
        guard let block else {
            status = .finished

            return
        }

        if block.interrupts {
            silence()
        }

        let utterance = Utterance(string: block.text)
        utterance.id = block.id
        utterance.language = block.language

        if isPlaying {
            speak(utterance)
        } else {
            waiting.append(utterance)
        }
    }

    private func speak(_ utterance: Utterance) {
        speech.async { [synthesizer] in
            utterance.voice = utterance.language.flatMap(AVSpeechSynthesisVoice.init(language:))
            synthesizer.speak(utterance)
        }
    }

    private func play() {
        guard status.hasSession else {
            start()

            return
        }

        status = .reading
        speech.async { [synthesizer] in _ = synthesizer.continueSpeaking() }
        waiting.forEach(speak)
        waiting = []
    }

    /// Leaving the app ends reading, as leaving the document does.
    @objc private func leftApp() {
        stop()
    }

    private func pause() {
        guard isPlaying else { return }

        status = .paused
        speech.async { [synthesizer] in _ = synthesizer.pauseSpeaking(at: .immediate) }
    }

    private func skip(to step: DocumentPage.ReadingStep) {
        guard status.hasSession else { return }

        silence()
        status = .reading
        page.readAloud(step)
    }

    private func silence() {
        waiting = []
        speech.async { [synthesizer] in _ = synthesizer.stopSpeaking(at: .immediate) }
    }

    @objc private func interrupted(_ notification: Notification) {
        let type = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt

        if type == AVAudioSession.InterruptionType.began.rawValue {
            DispatchQueue.main.async { self.pause() }
        }
    }

    // MARK: - AVSpeechSynthesizerDelegate

    func speechSynthesizer(
        _ synthesizer: AVSpeechSynthesizer, willSpeakRangeOfSpeechString characterRange: NSRange,
        utterance: AVSpeechUtterance
    ) {
        guard let id = (utterance as? Utterance)?.id else { return }

        DispatchQueue.main.async {
            // the voice is ready once it speaks
            if self.isPlaying, self.status == .initializing {
                self.status = .reading
            }
            self.page.readAloud(.speaking(block: id, characterRange))
        }
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        guard let id = (utterance as? Utterance)?.id else { return }

        DispatchQueue.main.async { self.page.readAloud(.spoken(block: id)) }
    }
}
