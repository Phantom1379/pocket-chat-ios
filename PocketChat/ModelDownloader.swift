import Foundation

@MainActor
final class ModelDownloader: NSObject, ObservableObject, @preconcurrency URLSessionDownloadDelegate {
    @Published var progress: [String: Double] = [:]
    @Published var finished: [String: String] = [:]
    private var session: URLSession!
    private var destinations: [Int: URL] = [:]
    private var ids: [Int: String] = [:]
    var onDone: ((String, URL) -> Void)?

    override init() {
        super.init()
        session = URLSession(configuration: .default, delegate: self, delegateQueue: nil)
    }

    func start(_ entry: ModelEntry, to dest: URL) {
        progress[entry.id] = 0
        let task = session.downloadTask(with: entry.url)
        destinations[task.taskIdentifier] = dest
        ids[task.taskIdentifier] = entry.id
        task.resume()
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didWriteData bytesWritten: Int64, totalBytesWritten: Int64,
                    totalBytesExpectedToWrite: Int64) {
        guard let id = ids[downloadTask.taskIdentifier], totalBytesExpectedToWrite > 0 else { return }
        Task { @MainActor in self.progress[id] = Double(totalBytesWritten) / Double(totalBytesExpectedToWrite) }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didFinishDownloadingTo location: URL) {
        guard let id = ids[downloadTask.taskIdentifier],
              let dest = destinations[downloadTask.taskIdentifier] else { return }
        try? FileManager.default.removeItem(at: dest)
        do {
            try FileManager.default.moveItem(at: location, to: dest)
            Task { @MainActor in
                self.progress[id] = nil
                self.finished[id] = dest.lastPathComponent
                self.onDone?(id, dest)
            }
        } catch {
            Task { @MainActor in
                self.progress[id] = nil
                self.finished[id] = "error: \(error.localizedDescription)"
            }
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error, let id = ids[task.taskIdentifier] else { return }
        Task { @MainActor in
            self.progress[id] = nil
            self.finished[id] = "error: \(error.localizedDescription)"
        }
    }
}
