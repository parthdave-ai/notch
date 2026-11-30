import AVFoundation

extension AVAssetWriter {
    /// inputReceiver adds the track immediately. AVFoundation raises an Objective-C exception
    /// for an incompatible track, so validate the settings and container before calling it.
    func checkedReceiver(for input: AVAssetWriterInput) throws -> AVAssetWriterInput.SampleBufferReceiver {
        guard canApply(outputSettings: input.outputSettings, forMediaType: input.mediaType),
              canAdd(input) else { throw AVError(.encoderNotFound) }
        return inputReceiver(for: input)
    }
}
