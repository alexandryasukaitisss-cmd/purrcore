import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import PurrCoreCore

final class PetAnimationStoreTests: XCTestCase {
    private var root: URL!
    private var store: PetAnimationStore!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        store = PetAnimationStore(applicationSupportDirectory: root)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: root)
    }

    func testImportsAllEightFramesInOrderAndPreservesAlpha() throws {
        let frames = try store.importAnimation(from: fixture(width: 1_024, height: 128))
        XCTAssertEqual(frames.count, 8)
        var previousRed = -1
        for frame in frames {
            XCTAssertEqual(frame.width, 128)
            XCTAssertEqual(frame.height, 128)
            let pixel = try centerPixel(frame)
            XCTAssertGreaterThan(Int(pixel[0]), previousRed)
            previousRed = Int(pixel[0])
            XCTAssertEqual(Double(pixel[3]), 127.5, accuracy: 1)
        }
        XCTAssertEqual(try centerPixel(frames[0])[0], 0)
        XCTAssertEqual(Double(try centerPixel(frames[7])[0]), 127.5, accuracy: 1)
    }

    func testOddWidthIncludesEveryColumn() throws {
        let frames = try store.importAnimation(from: fixture(width: 513, height: 64))
        XCTAssertEqual(frames.reduce(0) { $0 + $1.width }, 513)
        XCTAssertEqual(frames.map(\.width), [64, 64, 64, 64, 64, 64, 64, 65])
    }

    func testLargeStripIsBoundedAndPersistsWithoutMetadata() throws {
        let frames = try store.importAnimation(from: fixture(width: 6_144, height: 384))
        XCTAssertEqual(frames.map(\.width), Array(repeating: 384, count: 8))
        let reopened = PetAnimationStore(applicationSupportDirectory: root)
        XCTAssertEqual(try XCTUnwrap(reopened.load()).count, 8)
        let url = root.appendingPathComponent("Pet/animation.png")
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
        let properties = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any])
        XCTAssertNil(properties[kCGImagePropertyTIFFDictionary as String])
    }

    func testInvalidReplacementKeepsPreviousAnimation() throws {
        _ = try store.importAnimation(from: fixture(width: 1_024, height: 128))
        XCTAssertThrowsError(try store.importAnimation(from: fixture(width: 64, height: 128)))
        let corrupt = root.appendingPathComponent("broken.png")
        try Data("broken".utf8).write(to: corrupt)
        XCTAssertThrowsError(try store.importAnimation(from: corrupt))
        XCTAssertEqual(try XCTUnwrap(store.load()).count, 8)
    }

    func testResetOnlyRemovesAnimation() throws {
        let photo = root.appendingPathComponent("Pet/photo.png")
        _ = try store.importAnimation(from: fixture(width: 1_024, height: 128))
        try Data("reference fixture".utf8).write(to: photo)
        try store.reset()
        try store.reset()
        XCTAssertNil(try store.load())
        XCTAssertEqual(try Data(contentsOf: photo), Data("reference fixture".utf8))
    }

    func testSharedTransparentMarginsAreRemovedWithoutRescalingIndividualFrames() throws {
        let context = try XCTUnwrap(CGContext(
            data: nil, width: 1_024, height: 128, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))
        for index in 0..<8 {
            // Different poses share a baseline and must keep one common crop.
            let width = index == 0 ? 64 : 32
            context.fill(CGRect(x: index * 128 + 24, y: 20, width: width, height: 32))
        }
        let image = try XCTUnwrap(context.makeImage())
        let url = root.appendingPathComponent("padded-strip.png")
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        let frames = try store.importAnimation(from: url)
        XCTAssertEqual(frames.map(\.width), Array(repeating: 64, count: 8))
        XCTAssertEqual(frames.map(\.height), Array(repeating: 32, count: 8))
        let reopened = try XCTUnwrap(store.load())
        XCTAssertEqual(reopened.map(\.width), frames.map(\.width))
        XCTAssertEqual(reopened.map(\.height), frames.map(\.height))
        // The smaller pose still occupies half the shared canvas, not the full width.
        XCTAssertEqual(Double(try centerPixel(frames[0])[3]), 255, accuracy: 1)
        XCTAssertEqual(Double(try centerPixel(frames[1])[3]), 127.5, accuracy: 5)
    }

    func testFaintNoisePixelsDoNotExpandSharedTrimBounds() throws {
        let context = try XCTUnwrap(CGContext(
            data: nil, width: 1_024, height: 128, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        // Paint a single faint alpha=3 stray pixel in the top-left corner of frame 0
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 3.0 / 255.0))
        context.fill(CGRect(x: 0, y: 0, width: 1, height: 1))
        // Paint actual opaque pet sprites centered in each frame
        context.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))
        for index in 0..<8 {
            context.fill(CGRect(x: index * 128 + 32, y: 32, width: 64, height: 40))
        }
        let image = try XCTUnwrap(context.makeImage())
        let url = root.appendingPathComponent("noisy-strip.png")
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        let frames = try store.importAnimation(from: url)
        XCTAssertEqual(frames.map(\.width), Array(repeating: 64, count: 8))
        XCTAssertEqual(frames.map(\.height), Array(repeating: 40, count: 8))
    }

    func testImports4x2JPEGWithSolidWhiteBackgroundAndPreservesWhiteInteriorFur() throws {
        // 4 columns x 2 rows = 800 x 400 JPEG (2:1 aspect, opaque white background)
        let width = 800, height = 400
        let context = try XCTUnwrap(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))

        for row in 0..<2 {
            for col in 0..<4 {
                let cx = col * 200 + 50
                let cy = row * 200 + 50
                // Dark cat silhouette outline
                context.setFillColor(CGColor(red: 0.1, green: 0.1, blue: 0.12, alpha: 1))
                context.fill(CGRect(x: cx, y: cy, width: 100, height: 100))
                // White tuxedo belly strictly inside the silhouette (must NOT be erased!)
                context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
                context.fill(CGRect(x: cx + 30, y: cy + 30, width: 40, height: 40))
            }
        }

        let image = try XCTUnwrap(context.makeImage())
        let url = root.appendingPathComponent("tuxedo-4x2.jpg")
        let dest = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(dest, image, nil)
        XCTAssertTrue(CGImageDestinationFinalize(dest))

        let processed = try store.importProcessedAnimation(from: url)
        XCTAssertEqual(processed.columns, 4)
        XCTAssertEqual(processed.rows, 2)
        XCTAssertEqual(processed.frames.count, 8)
        XCTAssertTrue(processed.removedBackground)

        // Center pixel of frame 0 must still be opaque white (preserved interior fur!).
        let center = try exactCenterPixel(processed.frames[0])
        XCTAssertGreaterThan(center[3], 240)
        XCTAssertGreaterThan(center[0], 235)

        let reloaded = try XCTUnwrap(store.load())
        XCTAssertEqual(reloaded.count, 8)
    }

    func testRemovesFakeCheckerboardBackgroundFromEdges() throws {
        let width = 400, height = 100
        let context = try XCTUnwrap(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        // Paint fake 2-color gray/white checkerboard background across entire sheet
        for y in stride(from: 0, to: height, by: 10) {
            for x in stride(from: 0, to: width, by: 10) {
                let isLight = ((x / 10) + (y / 10)).isMultiple(of: 2)
                context.setFillColor(CGColor(gray: isLight ? 1.0 : 0.80, alpha: 1.0))
                context.fill(CGRect(x: x, y: y, width: 10, height: 10))
            }
        }
        // Paint 4 orange pets (1 per cell in 4x1 strip)
        context.setFillColor(CGColor(red: 0.9, green: 0.45, blue: 0.1, alpha: 1.0))
        for col in 0..<4 {
            context.fill(CGRect(x: col * 100 + 25, y: 20, width: 50, height: 50))
        }
        let image = try XCTUnwrap(context.makeImage())
        let url = root.appendingPathComponent("checkerboard-4x1.png")
        let dest = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(dest, image, nil)
        XCTAssertTrue(CGImageDestinationFinalize(dest))

        let options = PetImportOptions(gridPreset: .strip4x1, backgroundMode: .auto)
        let processed = try store.importProcessedAnimation(from: url, options: options)
        XCTAssertEqual(processed.frames.count, 4)
        XCTAssertTrue(processed.removedBackground)
        // Trimmed frame should roughly match the 50x50 pet, not the 100x100 checkerboard cell.
        XCTAssertLessThanOrEqual(processed.frames[0].width, 56)
        XCTAssertLessThanOrEqual(processed.frames[0].height, 56)

        let reloaded = try XCTUnwrap(store.load())
        XCTAssertEqual(reloaded.count, 4)
    }

    func testSinglePhotoAnimatedProducesEightFramesAndAnimatedGIFExtractsFrames() throws {
        // 1) Single opaque photo -> 8 gentle bounce frames
        let ctx = try XCTUnwrap(CGContext(
            data: nil, width: 160, height: 160, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: 160, height: 160))
        ctx.setFillColor(CGColor(red: 0.25, green: 0.2, blue: 0.15, alpha: 1))
        ctx.fill(CGRect(x: 40, y: 40, width: 80, height: 80))
        let singleImg = try XCTUnwrap(ctx.makeImage())
        let photoURL = root.appendingPathComponent("single-pet.jpg")
        let jpegDest = try XCTUnwrap(CGImageDestinationCreateWithURL(photoURL as CFURL, UTType.jpeg.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(jpegDest, singleImg, nil)
        XCTAssertTrue(CGImageDestinationFinalize(jpegDest))

        let singleOptions = PetImportOptions(gridPreset: .singlePhotoAnimated, backgroundMode: .auto)
        let singleProcessed = try store.importProcessedAnimation(from: photoURL, options: singleOptions)
        XCTAssertEqual(singleProcessed.frames.count, 8)
        XCTAssertEqual(try XCTUnwrap(store.load()).count, 8)

        // 2) Animated 6-frame GIF
        let gifURL = root.appendingPathComponent("running.gif")
        let gifDest = try XCTUnwrap(CGImageDestinationCreateWithURL(gifURL as CFURL, UTType.gif.identifier as CFString, 6, nil))
        for i in 0..<6 {
            let fctx = try XCTUnwrap(CGContext(
                data: nil, width: 64, height: 64, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ))
            fctx.setFillColor(CGColor(red: Double(i) / 6.0, green: 0.3, blue: 0.8, alpha: 1))
            fctx.fill(CGRect(x: 10 + i * 2, y: 10, width: 24, height: 24))
            CGImageDestinationAddImage(gifDest, try XCTUnwrap(fctx.makeImage()), nil)
        }
        XCTAssertTrue(CGImageDestinationFinalize(gifDest))

        let gifProcessed = try store.importProcessedAnimation(from: gifURL)
        XCTAssertTrue(gifProcessed.sourceWasAnimated)
        XCTAssertEqual(gifProcessed.frames.count, 6)
        XCTAssertEqual(try XCTUnwrap(store.load()).count, 6)
    }

    func testSkipsEmptyTrailingCellIn3x3GridWithEightFrames() throws {
        let width = 300, height = 300
        let ctx = try XCTUnwrap(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        ctx.setFillColor(CGColor(red: 0.2, green: 0.6, blue: 0.9, alpha: 1))
        for idx in 0..<8 {
            let col = idx % 3
            let row = idx / 3
            ctx.fill(CGRect(x: col * 100 + 25, y: height - (row + 1) * 100 + 25, width: 50, height: 50))
        }
        let img = try XCTUnwrap(ctx.makeImage())
        let url = root.appendingPathComponent("grid-3x3-eight.png")
        let dest = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(dest, img, nil)
        XCTAssertTrue(CGImageDestinationFinalize(dest))

        let options = PetImportOptions(gridPreset: .grid3x3, skipEmptyTrailingFrames: true)
        let processed = try store.importProcessedAnimation(from: url, options: options)
        XCTAssertEqual(processed.frames.count, 8)
    }

    private func fixture(width: Int, height: Int) throws -> URL {
        let context = try XCTUnwrap(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        for index in 0..<8 {
            context.setFillColor(CGColor(red: Double(index) / 7, green: 0.4, blue: 0.2, alpha: 0.5))
            let start = index * width / 8
            let end = (index + 1) * width / 8
            context.fill(CGRect(x: start, y: 0, width: end - start, height: height))
        }
        let image = try XCTUnwrap(context.makeImage())
        let url = root.appendingPathComponent(UUID().uuidString + ".png")
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, [kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFArtist: "Private fixture"]] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return url
    }

    private func exactCenterPixel(_ image: CGImage) throws -> [UInt8] {
        let w = image.width, h = image.height
        let context = try XCTUnwrap(CGContext(
            data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        ))
        context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        let data = try XCTUnwrap(context.data).assumingMemoryBound(to: UInt8.self)
        let off = ((h / 2) * w + (w / 2)) * 4
        return [data[off], data[off + 1], data[off + 2], data[off + 3]]
    }

    private func centerPixel(_ image: CGImage) throws -> [UInt8] {
        let context = try XCTUnwrap(CGContext(
            data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        ))
        context.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        let data = try XCTUnwrap(context.data).assumingMemoryBound(to: UInt8.self)
        return Array(UnsafeBufferPointer(start: data, count: 4))
    }
}
