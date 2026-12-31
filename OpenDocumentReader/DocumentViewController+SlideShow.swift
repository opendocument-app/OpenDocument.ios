import UIKit

/// The slide show, in landscape and without the bar.
extension DocumentViewController {

    /// The page plays the slides with their transitions and builds, in landscape: the bar, the
    /// strip and the search go.
    func startPresenting() {
        guard document != nil, !isPresenting else { return }

        AnalyticsManager.shared.report("menu_present")

        readAloud.stop()
        search.close()
        view.endEditing(true)
        closeOverview()
        whatsNewHint?.removeFromSuperview()
        coverPage(with: .black)
        showPresenting(true)
        // the show fills the window, not the part a zoomed page shows
        webview.scrollView.setZoomScale(webview.scrollView.minimumZoomScale, animated: false)
        startSlideShow()
    }

    /// Starts at the slide on screen, and uncovers the page once the show says it runs. A page
    /// still loading has no show yet, and starts one when it is there.
    func startSlideShow() {
        page.startPresenting { [weak self] started in
            if started == false {
                self?.stopPresenting()
            }
        }
    }

    /// The page stays at the slide shown last.
    @objc func stopPresenting() {
        guard document != nil, isPresenting else { return }

        showPresenting(false)
        page.stopPresenting()
        cover.fade()
        trialScreenMayBeDue()
    }

    /// The show started, moved on, or ended by itself, as Escape does in the page.
    func slideShowChanged(slide: Int?) {
        presentedSlide = slide
        guard isPresenting else { return }

        if slide != nil {
            cover.fade()
        } else {
            stopPresenting()
        }
    }

    func showPresenting(_ presenting: Bool) {
        isPresenting = presenting

        if presenting {
            NSLayoutConstraint.deactivate(readingConstraints + topTabConstraints + bottomTabConstraints)
            NSLayoutConstraint.activate(presentingConstraints)
        } else {
            NSLayoutConstraint.deactivate(presentingConstraints)
            NSLayoutConstraint.activate(readingConstraints)
            placeTabs()
        }

        barStack.isHidden = presenting
        stopPresentingButton.isHidden = !presenting
        updateHistoryGestures()
        view.backgroundColor = presenting ? .black : readingBackground

        setNeedsStatusBarAppearanceUpdate()
        documents?.layOut()
        documents?.updateSystemBars()
        setNeedsUpdateOfHomeIndicatorAutoHidden()
        presentingViewController?.setNeedsUpdateOfHomeIndicatorAutoHidden()
        if #available(iOS 16.0, *) {
            setNeedsUpdateOfSupportedInterfaceOrientations()
            presentingViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
            if presenting {
                view.window?.windowScene?.requestGeometryUpdate(.iOS(interfaceOrientations: .landscape))
            } else if UIDevice.current.orientation.isPortrait {
                view.window?.windowScene?.requestGeometryUpdate(.iOS(interfaceOrientations: .portrait))
            }
        } else {
            UIViewController.attemptRotationToDeviceOrientation()
        }
    }
}
