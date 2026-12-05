import UIKit

/// Ad privacy choices, in a build that never asked for consent. Nothing calls these; the shape is
/// here so the shared code compiles.
enum AdPrivacy {

    static func refresh(completion: @escaping (Bool) -> Void) {
        completion(false)
    }

    static var optionsAvailable: Bool { false }

    static func presentOptions(from viewController: UIViewController, completion: @escaping (Bool) -> Void) {
        completion(false)
    }

    static func gatherConsent(from viewController: UIViewController, completion: @escaping () -> Void) {
        completion()
    }

    static var isBusy: Bool { false }

    static var askedThisLaunch: Bool { false }

    static func whenIdle(_ block: @escaping () -> Void) {
        block()
    }
}
