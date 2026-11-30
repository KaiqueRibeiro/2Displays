import Foundation

/// The sender connects only to the receiver the owner picked by name. Never by itself to whatever
/// is announced: until the pairing (#10), anyone on the network can announce a receiver.
public enum ReceiverSelection {
    /// The receiver named `chosen`, if exactly one has that name. Nothing chosen, no match or two
    /// receivers with the same name: no target.
    public static func target<Item>(among found: [Item], name: (Item) -> String, chosen: String?) -> Item? {
        guard let chosen, !chosen.isEmpty else { return nil }
        let matches = found.filter { name($0) == chosen }
        return matches.count == 1 ? matches[0] : nil
    }

    public enum Action: Equatable, Sendable {
        case pair
        case connect
    }

    /// What the sender's main button does for the chosen receiver (#10).
    /// - Parameters:
    ///   - receiverID: the receiver's identifier, from Bonjour.
    ///   - pairedID: the receiver this MacBook keeps a key for.
    ///   - pairingOpen: the owner opened the pairing on that receiver (P).
    ///   - justPaired: the receiver this MacBook just paired with, whose pairing listener is still
    ///     leaving Bonjour.
    public static func action(receiverID: String?, pairedID: String?, pairingOpen: Bool, justPaired: String?) -> Action {
        guard let receiverID else { return .pair }
        if pairingOpen && receiverID != justPaired { return .pair }
        return receiverID == pairedID ? .connect : .pair
    }
}
