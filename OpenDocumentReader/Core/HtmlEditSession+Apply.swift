import Foundation
import OdrCore
import OdrCoreObjC

extension HtmlEditSession {

    /// The operations odrcore cannot take back. A payload it refuses after one of them would leave
    /// the document half changed.
    private static let lastingOperations: Set = ["deleteRows", "deleteColumns", "setListStart"]

    /// Applies the operations of `payload`, and answers whether all went in. A session takes a
    /// payload whole or not at all, so after a refusal they go in one by one. A refused operation
    /// that only sets a property or a cell is left out alone. After any other, the rest could land
    /// in the wrong place, so it is left out too.
    func applyWhatFits(of payload: String) throws -> Bool {
        let content = try JSONSerialization.jsonObject(with: Data(payload.utf8)) as? [String: Any]
        let operations = content?["ops"] as? [[String: Any]] ?? []
        let names = operations.map { $0["op"] as? String ?? "" }

        if Self.lastingOperations.isDisjoint(with: names) {
            do {
                _ = try apply(payload)

                return true
            } catch {
                // half of it is in, and must not go in a second time
                let isHalfDone = error.localizedDescription.contains("could not be taken back")
                guard !operations.isEmpty, !isHalfDone else { throw error }

                CrashManager.shared.log(error)
            }
        }

        var isComplete = true
        for (name, operation) in zip(names, operations) {
            var single = content ?? [:]
            single["ops"] = [operation]
            let payload = try JSONSerialization.data(withJSONObject: single)
            do {
                _ = try apply(String(decoding: payload, as: UTF8.self))
            } catch {
                CrashManager.shared.log(error)
                isComplete = false
                guard name.hasPrefix("set"), name != "setText" else { break }
            }
        }

        return isComplete
    }
}
