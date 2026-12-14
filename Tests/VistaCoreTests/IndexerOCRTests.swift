import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import VistaCore

final class IndexerOCRTests: XCTestCase {
    func testScreenshotStaysSearchableAfterVisionRejectsIt() async throws {
        // The indexer compares paths reported by the directory enumerator.
        let directory = URL(fileURLWithPath: "/private/tmp", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let screenshots = directory.appendingPathComponent("screenshots", isDirectory: true)
        try FileManager.default.createDirectory(at: screenshots, withIntermediateDirectories: true)
        defer {
            do { try FileManager.default.removeItem(at: directory) }
            catch { XCTFail("Could not remove test directory: \(error)") }
        }

        let store = try ScreenshotStore(url: directory.appendingPathComponent("index.sqlite"))
        let recognizer = OCRRecognizer(level: .fast)
        let indexer = Indexer(store: store, ocr: recognizer, watchedFolders: [screenshots])
        let screenshot = screenshots.appendingPathComponent("receipt.png")
        let context = try XCTUnwrap(CGContext(
            data: nil, width: 2, height: 128, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        let image = try XCTUnwrap(context.makeImage())
        try writePNG(image, to: screenshot)

        do {
            _ = try await recognizer.recognize(at: screenshot)
            XCTFail("Expected Vision to reject the two-pixel-wide screenshot")
        } catch {
            XCTAssertEqual((error as NSError).domain, "com.apple.Vision")
        }

        // Maintenance uses this same rescan path to catch up while Vista is running.
        await indexer.rescanAll()

        let indexed = try XCTUnwrap(store.recent().first)
        XCTAssertEqual(indexed.path.path, screenshot.path)
        XCTAssertNil(indexed.ocrText)
        XCTAssertEqual(try store.search(QueryParser.parse("receipt")).map(\.id), [indexed.id])

        await indexer.setOCRRecognizer(OCRRecognizer(level: .off))
        await indexer.rescanAll()

        let retried = try XCTUnwrap(store.recent().first)
        XCTAssertEqual(retried.id, indexed.id)
        XCTAssertEqual(retried.ocrText, "")

        let recognizable = screenshots.appendingPathComponent("searchable.png")
        let recognizableImage = try OCRRecognizerTests.renderText(
            "vista invoice 2024", size: CGSize(width: 800, height: 160)
        )
        try writePNG(recognizableImage, to: recognizable)
        await indexer.setOCRRecognizer(OCRRecognizer(level: .accurate))
        await indexer.rescanAll()

        let textMatches = try store.search(QueryParser.parse("text:invoice"))
        XCTAssertEqual(textMatches.map(\.path.path), [recognizable.path])
    }

    private func writePNG(_ image: CGImage, to url: URL) throws {
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(
            url as CFURL, UTType.png.identifier as CFString, 1, nil
        ))
        CGImageDestinationAddImage(destination, image, nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
    }
}
