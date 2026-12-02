import CoreMedia

/// Presentation times for frames the writer accepted. Compare in file time, since
/// frames after a pause have that interval removed before they enter the movie.
struct RecordingFrameOrder {
    private var last = CMTime.negativeInfinity
    var hasPicture: Bool { last.isNumeric }

    func canWrite(_ captureTime: CMTime, removing gap: CMTime) -> Bool {
        captureTime.isNumeric && captureTime - gap > last
    }

    mutating func didWrite(at fileTime: CMTime) { last = fileTime }
}
