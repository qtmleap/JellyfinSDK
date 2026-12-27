/// The inputs of the sign-in flow.
enum JellyfinLoginField: Hashable {
    case server
    case username
    case password
}

/// A submission that failed. Two failures are never equal, so that repeating the same mistake is noticed as well.
struct JellyfinLoginFailure: Equatable {
    let number: Int
    let message: String
    /// Where the user most likely corrects it.
    let field: JellyfinLoginField
}
