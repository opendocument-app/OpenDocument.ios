//  Copyright © 2019 Thomas Taschauer. All rights reserved.

import Foundation

enum Constants {
    /// Which of the house ad's rotations comes next.
    static let key_house_ad_index = "houseAdIndex"

    /// Documents opened with a banner request allowed, for the house ad's turn.
    static let key_house_ad_documents = "houseAdDocuments"

    /// The house ad takes the first banner of every fifth document.
    static let houseAdEvery = 5

    /// The address the "file will not open" message names.
    static let supportEmail = "support@opendocument.app"

    /// ODR Pro on the App Store. This is the *paid* app: on iOS that is `at.tomtasche.reader`,
    /// while on Android the same bundle id names the free one.
    static let proAppStoreId = 1_452_061_743
}
