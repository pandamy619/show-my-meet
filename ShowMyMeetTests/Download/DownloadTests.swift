import Foundation
import Synchronization
import Testing

@testable import ShowMyMeet

/// The network process's download against a server that this test plays.
@Suite(.serialized)
struct DownloadTests {
    private static let content = Data((0..<300_000).map { UInt8(truncatingIfNeeded: $0 &* 31) })
    private static let place = "https://huggingface.co/a/resolve/b/c.gguf"

    /// - Returns: what is in the file, and how it ended.
    private func download(
        _ answer: FakeServer.Answer, had: Data = Data(), from place: String = place, stopsAt: Int64? = nil
    ) async throws -> (file: Data, failure: DownloadFailure?) {
        FakeServer.answer.withLock { $0 = answer }
        FakeServer.asked.withLock { $0 = [] }
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).part")
        try had.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let file = try FileHandle(forWritingTo: url)
        let running = Mutex<Download?>(nil)
        let failure = await withCheckedContinuation { continuation in
            let download = Download(
                URL(string: place) ?? url, bytes: Int64(Self.content.count), into: file, from: Int64(had.count),
                network: FakeServer.self,
                progress: { bytes in
                    if let stopsAt, bytes >= stopsAt {
                        running.withLock { $0 }?.stop()
                    }
                },
                done: { continuation.resume(returning: $0) })
            running.withLock { $0 = download }
            download.start()
        }
        try file.close()
        return (try #require(FileManager.default.contents(atPath: url.path)), failure)
    }

    @Test func getsAllOfTheFile() async throws {
        let (file, failure) = try await download(.file(Self.content))
        #expect(failure == nil)
        #expect(file == Self.content)
        let request = try #require(FakeServer.asked.withLock { $0.first })
        #expect(request.value(forHTTPHeaderField: "User-Agent") == "ShowMyMeet")
        #expect(request.value(forHTTPHeaderField: "Range") == nil)
        #expect(request.value(forHTTPHeaderField: "Cookie") == nil)
    }

    @Test func goesOnWhereItStopped() async throws {
        let (file, failure) = try await download(.file(Self.content), had: Self.content.prefix(120_000))
        #expect(failure == nil)
        #expect(file == Self.content)
        #expect(FakeServer.asked.withLock { $0.first?.value(forHTTPHeaderField: "Range") } == "bytes=120000-")
        let all = try await download(.file(Self.content), had: Self.content)
        #expect(all.failure == nil)
        #expect(FakeServer.asked.withLock { $0.isEmpty }, "nothing is missing, so nobody is asked")
    }

    @Test func beginsAgainWhenTheServerCannotGoOn() async throws {
        let (file, failure) = try await download(.wholeOnly(Self.content), had: Data(count: 1000))
        #expect(failure == nil)
        #expect(file == Self.content)
    }

    @Test func keepsWhatCameBeforeTheConnectionBroke() async throws {
        let (file, failure) = try await download(.breaksAfter(Self.content, 100_000))
        #expect(failure == .noConnection)
        #expect(file == Self.content.prefix(100_000))
    }

    @Test func canBeStopped() async throws {
        let (file, failure) = try await download(.slowly(Self.content), stopsAt: 1)
        #expect(failure == .stopped)
        #expect(file.count < Self.content.count)
        #expect(file == Self.content.prefix(file.count))
    }

    @Test func refusesAnythingElse() async throws {
        #expect(try await download(.status(404)).failure == .refused)
        #expect(try await download(.file(Self.content + [1])).failure == .refused, "another file")
        #expect(try await download(.file(Self.content.dropLast())).failure == .refused)
        let elsewhere = try await download(.redirect("https://example.com/c.gguf"))
        #expect(elsewhere.failure == .refused)
        #expect(elsewhere.file.isEmpty)
        #expect(try await download(.file(Self.content), from: "https://example.com/c.gguf").failure == .refused)
    }

    @Test func followsTheServerToItsFiles() async throws {
        let (file, failure) = try await download(
            .redirect("https://us.aws.cdn.hf.co/x/y?z=1", then: Self.content), had: Self.content.prefix(5000))
        #expect(failure == nil)
        #expect(file == Self.content)
        #expect(
            FakeServer.asked.withLock { $0.last?.value(forHTTPHeaderField: "Range") } == "bytes=5000-",
            "the second server is asked for the rest too")
    }

    @Test func theCatalogueIsWhole() throws {
        #expect(Set(CatalogueModel.all.map(\.id)).count == CatalogueModel.all.count)
        for model in CatalogueModel.all {
            #expect(CatalogueModel.isAllowed(model.url))
            #expect(model.revision.count == 40)
            #expect(model.sha256.count == 64)
            #expect(model.title != model.id)
        }
        for bad in [
            "http://huggingface.co/a", "https://huggingface.co.example.com/a", "https://user@huggingface.co/a",
            "https://huggingface.co:8443/a", "https://nothf.co/a", "file:///a",
        ] {
            #expect(!CatalogueModel.isAllowed(URL(string: bad)), "\(bad)")
        }
        #expect(!CatalogueModel.isAllowed(nil))
    }
}

/// Answers instead of the network.
private final class FakeServer: URLProtocol, @unchecked Sendable {
    enum Answer {
        case file(Data)
        /// Knows nothing of parts.
        case wholeOnly(Data)
        case breaksAfter(Data, Int)
        case slowly(Data)
        case status(Int)
        case redirect(String, then: Data = Data())
    }

    static let answer = Mutex(Answer.status(500))
    static let asked = Mutex<[URLRequest]>([])
    private let isStopped = Mutex(false)

    override static func canInit(with request: URLRequest) -> Bool { true }
    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.asked.withLock { $0.append(request) }
        switch Self.answer.withLock({ $0 }) {
        case .file(let data):
            send(data)
        case .wholeOnly(let data):
            respond(200, ["Content-Length": "\(data.count)"])
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        case .breaksAfter(let data, let count):
            respond(200, ["Content-Length": "\(data.count)"])
            client?.urlProtocol(self, didLoad: data.prefix(count))
            // Otherwise the error overtakes the data.
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.2) { [self] in
                client?.urlProtocol(self, didFailWithError: URLError(.networkConnectionLost))
            }
        case .slowly(let data):
            respond(200, ["Content-Length": "\(data.count)"])
            sendSlowly(data)
        case .status(let code):
            respond(code, [:])
            client?.urlProtocolDidFinishLoading(self)
        case .redirect(let place, let data):
            guard let url = URL(string: place), request.url != url else {
                send(data)
                return
            }
            var next = request
            next.url = url
            if let response = response(302, ["Location": place]) {
                client?.urlProtocol(self, wasRedirectedTo: next, redirectResponse: response)
            }
        }
    }

    override func stopLoading() {
        isStopped.withLock { $0 = true }
    }

    /// The whole file or the part that is asked for.
    private func send(_ data: Data) {
        let range = request.value(forHTTPHeaderField: "Range")
        let start = range.flatMap { Int($0.dropFirst("bytes=".count).dropLast()) } ?? 0
        let rest = data.dropFirst(start)
        var headers = ["Content-Length": "\(rest.count)"]
        if range != nil {
            headers["Content-Range"] = "bytes \(start)-\(data.count - 1)/\(data.count)"
        }
        respond(range == nil ? 200 : 206, headers)
        client?.urlProtocol(self, didLoad: Data(rest))
        client?.urlProtocolDidFinishLoading(self)
    }

    private func sendSlowly(_ data: Data) {
        guard !data.isEmpty, !isStopped.withLock({ $0 }) else {
            return
        }
        client?.urlProtocol(self, didLoad: data.prefix(5000))
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.05) { [self] in
            sendSlowly(Data(data.dropFirst(5000)))
        }
    }

    private func respond(_ code: Int, _ headers: [String: String]) {
        if let response = response(code, headers) {
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        }
    }

    private func response(_ code: Int, _ headers: [String: String]) -> HTTPURLResponse? {
        request.url.flatMap {
            HTTPURLResponse(url: $0, statusCode: code, httpVersion: "HTTP/1.1", headerFields: headers)
        }
    }
}
