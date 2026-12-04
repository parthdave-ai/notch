import Foundation
import CryptoKit

// This helper receives a catalog identifier and a private staging directory. It only downloads public weights.
final class Download: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    let asset: SpeechModelAsset
    let stage: URL
    private var lastPercent = -1
    private var installed = false
    init(asset: SpeechModelAsset, stage: URL) { self.asset = asset; self.stage = stage }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(request.url?.scheme == "https" ? request : nil)
    }
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        if totalBytesWritten > asset.bytes { downloadTask.cancel(); return }
        let percent = Int(totalBytesWritten * 100 / asset.bytes)
        if percent != lastPercent {
            lastPercent = percent
            try? String(percent).write(to: stage.appending(path: "progress"), atomically: true, encoding: .utf8)
        }
    }
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        do {
            guard (downloadTask.response as? HTTPURLResponse)?.statusCode == 200,
                  try location.resourceValues(forKeys: [.fileSizeKey]).fileSize == Int(asset.bytes) else {
                throw CocoaError(.fileReadCorruptFile)
            }
            let file = try FileHandle(forReadingFrom: location)
            defer { try? file.close() }
            var hash = SHA256()
            while let part = try file.read(upToCount: 1 << 20), !part.isEmpty { hash.update(data: part) }
            guard hash.finalize().map({ String(format: "%02x", $0) }).joined() == asset.digest else { throw CocoaError(.fileReadCorruptFile) }
            try FileManager.default.moveItem(at: location, to: stage.appending(path: asset.filename))
            installed = true
        } catch { FileHandle.standardError.write(Data("Could not verify or save the model. Check free space and retry.\n".utf8)) }
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error { FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8)) }
        exit(error == nil && installed ? 0 : 1)
    }
}

let args = CommandLine.arguments
guard args.count == 3, let asset = SpeechModelAsset(rawValue: args[1]) else { exit(2) }
let repo = asset == .whisper ? "ggerganov/whisper.cpp/resolve/5359861c739e955e79d9a303bcbc70fb988958b1" : "ggml-org/parakeet-GGUF/resolve/35156454d1a39de06863303dd209fd2bed6ee079"
let address = URL(string: "https://huggingface.co/" + repo + "/" + asset.filename)!
let delegate = Download(asset: asset, stage: URL(filePath: args[2]))
let configuration = URLSessionConfiguration.ephemeral
configuration.timeoutIntervalForRequest = 45
configuration.timeoutIntervalForResource = 3600
URLSession(configuration: configuration, delegate: delegate, delegateQueue: nil).downloadTask(with: address).resume()
dispatchMain()
