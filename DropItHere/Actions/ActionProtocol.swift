import Foundation

struct ActionResult: Sendable {
    let producedURLs: [URL]
    let badgeText: String?
    let statusMessage: String
}

enum DropActionError: LocalizedError {
    case unsupportedInput(String)
    case processingFailed(String)

    var errorDescription: String? {
        switch self {
        case .unsupportedInput(let msg), .processingFailed(let msg):
            return msg
        }
    }
}

typealias ActionProgressHandler = @Sendable (Double, String?) -> Void

protocol DropAction: Sendable {
    var title: String { get }
    var iconName: String { get }
    func supports(urls: [URL]) -> Bool
    func execute(urls: [URL]) async throws -> ActionResult
    func execute(urls: [URL], onProgress: ActionProgressHandler?) async throws -> ActionResult
}

extension DropAction {
    func execute(urls: [URL], onProgress: ActionProgressHandler?) async throws -> ActionResult {
        try await execute(urls: urls)
    }
}
