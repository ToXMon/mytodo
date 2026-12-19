import Foundation

/// Perceptual changed-frame filter (CAP-08). A frame whose signature matches
/// the last accepted frame is dropped.
public struct FrameDeltaFilter: Sendable {
    public struct Signature: Hashable, Sendable {
        public let width: Int
        public let height: Int
        /// Coarse average luminance bucket (0...255 reduced).
        public let luminanceBucket: Int
        /// Sampled checksum of a downsampled grid.
        public let checksum: UInt64

        public init(width: Int, height: Int, luminanceBucket: Int, checksum: UInt64) {
            self.width = width
            self.height = height
            self.luminanceBucket = luminanceBucket
            self.checksum = checksum
        }
    }

    private var lastAccepted: Signature?

    public init() {}

    /// Returns true when the frame should be sent (changed enough).
    public mutating func shouldSend(_ signature: Signature) -> Bool {
        if let last = lastAccepted, last == signature {
            return false
        }
        lastAccepted = signature
        return true
    }

    public mutating func reset() {
        lastAccepted = nil
    }

    /// Builds a signature from raw grayscale (or first-plane) bytes.
    public static func signature(
        width: Int,
        height: Int,
        bytes: UnsafeRawBufferPointer,
        bytesPerRow: Int
    ) -> Signature {
        precondition(width > 0 && height > 0)
        let sampleCols = min(8, width)
        let sampleRows = min(8, height)
        var sum: UInt64 = 0
        var checksum: UInt64 = 0
        var count = 0
        for row in 0..<sampleRows {
            let y = row * (height - 1) / max(sampleRows - 1, 1)
            for col in 0..<sampleCols {
                let x = col * (width - 1) / max(sampleCols - 1, 1)
                let offset = y * bytesPerRow + x
                guard offset < bytes.count else { continue }
                let value = UInt64(bytes[offset])
                sum += value
                checksum = checksum &* 1_099_511_628_211 &+ value &+ UInt64(x) &+ UInt64(y) &* 31
                count += 1
            }
        }
        let avg = count == 0 ? 0 : Int(sum / UInt64(count))
        let bucket = (avg / 8) * 8
        return Signature(width: width, height: height, luminanceBucket: bucket, checksum: checksum)
    }
}
