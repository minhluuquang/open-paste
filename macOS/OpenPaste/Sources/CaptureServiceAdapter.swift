import OpenPasteCore

struct SystemCaptureServiceAdapter {
    static func makeService(deviceID: String) -> any ClipboardCapturing {
        SystemCaptureService(deviceID: deviceID)
    }
}
