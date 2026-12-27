import AVFoundation

struct PermissionManager {
    var status: () -> AVAuthorizationStatus = { AVCaptureDevice.authorizationStatus(for: .audio) }
    var request: () async -> Bool = { await AVCaptureDevice.requestAccess(for: .audio) }

    func authorizeMicrophone() async -> Bool {
        switch status() {
        case .authorized: return true
        case .notDetermined: return await request()
        default: return false
        }
    }
}
