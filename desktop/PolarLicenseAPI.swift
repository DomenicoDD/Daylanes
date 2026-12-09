import Foundation

/// Polar's version router can return the same HTTP status as its licence endpoints.
enum PolarLicenseAPI {
    static let version = "2026-10"

    static func rejectsStoredKey(status: Int?, code: String?, detail: String?) -> Bool {
        guard status == 404, code == "ResourceNotFound" else { return false }
        return detail == "License key is no longer active." || detail == "License key has expired."
    }

    static func missingResource(status: Int?, code: String?, detail: String?) -> Bool {
        status == 404 && code == "ResourceNotFound" && detail == "Not found"
    }

    static func isVersionMissing(status: Int?, code: String?, detail: String?, responseVersion: String?) -> Bool {
        // The sandbox router returns this shape for an unsupported version. Do not retry
        // typed licence errors or proxy/HTML responses, especially on activation writes.
        status == 404 && code == nil && detail == "Not Found" && responseVersion == nil
    }

    static func confirmsInactive(status: String?) -> Bool {
        status == "revoked" || status == "disabled"
    }
}
