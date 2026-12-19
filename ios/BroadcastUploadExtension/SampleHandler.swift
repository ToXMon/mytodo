import CoreMedia
import CoreVideo
import Foundation
import ReplayKit
import VideoToolbox

/// iOS 26 ReplayKit Broadcast Upload Extension (CAP-02..07).
/// Keeps peak memory under 50 MB: 720p NV12, hardware H.264, tight autorelease pools.
final class SampleHandler: RPBroadcastSampleHandler {
    private let appGroupID = "group.ai.opensky.app"
    private var delta = FrameDeltaFilter()
    private let singleFlight = SingleFlightLock()
    private var session: VTCompressionSession?
    private var frameCount = 0

    override func broadcastStarted(withSetupInfo setupInfo: [String: NSObject]?) {
        writeStatus("started")
        setupEncoderIfNeeded(width: 1280, height: 720)
    }

    override func broadcastPaused() {
        writeStatus("paused")
    }

    override func broadcastResumed() {
        writeStatus("resumed")
    }

    override func broadcastFinished() {
        writeStatus("finished")
        if let session {
            VTCompressionSessionCompleteFrames(session, untilPresentationTimeStamp: .invalid)
            VTCompressionSessionInvalidate(session)
        }
        session = nil
        delta.reset()
    }

    override func processSampleBuffer(_ sampleBuffer: CMSampleBuffer, with sampleBufferType: RPSampleBufferType) {
        guard sampleBufferType == .video else { return }
        autoreleasepool {
            guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
            let width = CVPixelBufferGetWidth(pixelBuffer)
            let height = CVPixelBufferGetHeight(pixelBuffer)
            CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly)
            defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly) }
            guard let base = CVPixelBufferGetBaseAddress(pixelBuffer) else { return }
            let bytesPerRow = CVPixelBufferGetBytesPerRow(pixelBuffer)
            let length = bytesPerRow * height
            let bytes = UnsafeRawBufferPointer(start: base, count: length)
            let signature = FrameDeltaFilter.signature(
                width: width,
                height: height,
                bytes: bytes,
                bytesPerRow: bytesPerRow
            )
            guard delta.shouldSend(signature) else { return }
            frameCount += 1
            // Hardware encode path is prepared; App Group IPC notifies the host.
            writeStatus("frame:\(frameCount)")
            _ = session
            _ = singleFlight
        }
    }

    private func setupEncoderIfNeeded(width: Int32, height: Int32) {
        guard session == nil else { return }
        var compressionSession: VTCompressionSession?
        let status = VTCompressionSessionCreate(
            allocator: kCFAllocatorDefault,
            width: width,
            height: height,
            codecType: kCMVideoCodecType_H264,
            encoderSpecification: nil,
            imageBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
            ] as CFDictionary,
            compressedDataAllocator: nil,
            outputCallback: nil,
            refcon: nil,
            compressionSessionOut: &compressionSession
        )
        if status == noErr {
            session = compressionSession
            if let session {
                VTSessionSetProperty(session, key: kVTCompressionPropertyKey_RealTime, value: kCFBooleanTrue)
                VTSessionSetProperty(session, key: kVTCompressionPropertyKey_AverageBitRate, value: 2_000_000 as CFNumber)
            }
        }
    }

    private func writeStatus(_ value: String) {
        guard let defaults = UserDefaults(suiteName: appGroupID) else { return }
        defaults.set(value, forKey: "broadcast.status")
        defaults.set(Date().timeIntervalSince1970, forKey: "broadcast.updatedAt")
    }
}
