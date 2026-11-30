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
}
