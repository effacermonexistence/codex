import Foundation

/// The one model-name rule of the host (moved from Sources/OS1/main.swift's
/// `isSafeModelIdentifier` in release 3c fix F6, body unchanged), so the
/// OS1Context fixtures check native rows with exactly the production rule:
/// 1-128 of [0-9A-Za-z.:_-]. A `[...]` context suffix is not a name.
public enum ModelIdentifier {
    public static func isSafe(_ value: String) -> Bool {
        guard !value.isEmpty, value.count <= 128 else { return false }
        return value.unicodeScalars.allSatisfy { scalar in
            switch scalar.value {
            case 48...57, 65...90, 97...122, 45, 46, 58, 95: return true
            default: return false
            }
        }
    }
}
