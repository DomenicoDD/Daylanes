import Foundation

@main
struct PolarLicenseChecks {
    static func main() {
        let typed404 = "ResourceNotFound"
        precondition(PolarLicenseAPI.rejectsStoredKey(status: 404, code: typed404, detail: "License key is no longer active."))
        precondition(PolarLicenseAPI.rejectsStoredKey(status: 404, code: typed404, detail: "License key has expired."))
        precondition(!PolarLicenseAPI.rejectsStoredKey(status: 404, code: nil, detail: "Not Found"))
        precondition(!PolarLicenseAPI.rejectsStoredKey(status: 404, code: typed404, detail: "Not found"))
        precondition(!PolarLicenseAPI.rejectsStoredKey(status: 404, code: nil, detail: "License key is no longer active."))
        precondition(!PolarLicenseAPI.rejectsStoredKey(status: 503, code: typed404, detail: "License key is no longer active."))
        precondition(PolarLicenseAPI.missingResource(status: 404, code: typed404, detail: "Not found"))
        precondition(!PolarLicenseAPI.missingResource(status: 404, code: nil, detail: "Not Found"))
        precondition(PolarLicenseAPI.isVersionMissing(status: 404, code: nil, detail: "Not Found", responseVersion: nil))
        precondition(!PolarLicenseAPI.isVersionMissing(status: 404, code: nil, detail: "Not Found", responseVersion: "2026-10"))
        precondition(!PolarLicenseAPI.isVersionMissing(status: 404, code: typed404, detail: "Not found", responseVersion: nil))
        precondition(!PolarLicenseAPI.isVersionMissing(status: 404, code: nil, detail: "HTTP 404", responseVersion: nil))
        precondition(!PolarLicenseAPI.isVersionMissing(status: 429, code: nil, detail: "Not Found", responseVersion: nil))
        precondition(PolarLicenseAPI.confirmsInactive(status: "revoked"))
        precondition(PolarLicenseAPI.confirmsInactive(status: "disabled"))
        precondition(!PolarLicenseAPI.confirmsInactive(status: "granted"))
        precondition(!PolarLicenseAPI.confirmsInactive(status: nil))
        print("Polar licence response checks passed")
    }
}
