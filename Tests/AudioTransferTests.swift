import XCTest
@testable import hkotuner

final class AudioTransferTests: XCTestCase {
    private final class AudioServer: URLProtocol {
        static let size = ChunkedDownload.chunk * 5 + 231
        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        override func stopLoading() {}

        override func startLoading() {
            let url = request.url!
            var start = 0
            var end = Self.size - 1
            var headers = [String: String]()
            let ranged = url.path == "/ranges"
            if ranged {
                let values = request.value(forHTTPHeaderField: "Range")!.dropFirst(6).split(separator: "-")
                start = Int(values[0])!
                end = min(end, Int(values[1])!)
                headers["Content-Range"] = "bytes \(start)-\(end)/\(Self.size)"
            } else if request.value(forHTTPHeaderField: "Range") != "bytes=0-1048575" {
                XCTFail("The first complete response should be saved immediately")
            }
            let response = HTTPURLResponse(url: url, statusCode: ranged ? 206 : 200,
                                           httpVersion: nil, headerFields: headers)!
            let data = Data((start...end).map { UInt8(truncatingIfNeeded: $0 / ChunkedDownload.chunk) })
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        }
    }

    func testRangeAndWholeResponsesProduceTheSameCompleteAudio() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [AudioServer.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        var files: [Data] = []
        for path in ["ranges", "whole"] {
            let target = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: target) }
            try await ChunkedDownload.fetch(URL(string: "https://audio.test/\(path)")!, length: nil,
                                            userAgent: "test", to: target, session: session)
            files.append(try Data(contentsOf: target))
        }
        XCTAssertEqual(files[0].count, AudioServer.size)
        XCTAssertEqual(files[0], files[1])
    }
}
