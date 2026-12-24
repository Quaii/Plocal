import ImageIO
import Observation
import SwiftUI
import UniformTypeIdentifiers

/// The user's own picture. It stays in the app's folder.
@MainActor @Observable
final class ProfilePhoto {
    static let shared = ProfilePhoto()
    private(set) var image: CGImage?
    @ObservationIgnored private let file = AppFolder.url.appending(path: "Profile.jpg")
    @ObservationIgnored private let original = AppFolder.url.appending(path: "Profile-whole.jpg")

    init() { image = CGImageSourceCreateWithURL(file as CFURL, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) } }

    /// The whole photo it was cut from, so it can be cropped again.
    var whole: CGImage? { CGImageSourceCreateWithURL(original as CFURL, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) } }

    /// Reads a photo, upright and not larger than needed. Nil when the data isn't a picture.
    static func read(_ data: Data) -> CGImage? {
        let options = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 2_000] as CFDictionary
        return CGImageSourceCreateWithData(data as CFData, nil).flatMap { CGImageSourceCreateThumbnailAtIndex($0, 0, options) }
    }

    /// Keeps the square that was chosen from a photo.
    func set(_ square: CGRect, of photo: CGImage) {
        let side = min(512, Int(square.width))
        guard side > 0, let part = photo.cropping(to: square),
              let canvas = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return }
        canvas.interpolationQuality = .high
        canvas.draw(part, in: CGRect(x: 0, y: 0, width: side, height: side))
        guard let small = canvas.makeImage() else { return }
        try? FileManager.default.createDirectory(at: AppFolder.url, withIntermediateDirectories: true)
        Self.write(small, to: file)
        Self.write(photo, to: original)
        image = small
    }

    private static func write(_ image: CGImage, to file: URL) {
        guard let target = CGImageDestinationCreateWithURL(file as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else { return }
        CGImageDestinationAddImage(target, image, nil)
        CGImageDestinationFinalize(target)
    }

    func remove() { for file in [file, original] { try? FileManager.default.removeItem(at: file) }; image = nil }
}

/// Where a photo lies behind the round frame it is cropped with.
struct PhotoCrop: Equatable {
    let photo: CGSize, frame: CGFloat
    var zoom: CGFloat = 1, offset = CGSize.zero

    /// Points on the screen for each pixel. At a zoom of 1 the photo just fills the frame.
    var scale: CGFloat { frame / min(photo.width, photo.height) * zoom }
    /// Never larger than allowed, and never with an empty edge inside the frame.
    var settled: PhotoCrop {
        var new = self
        new.zoom = min(max(zoom, 1), 6)
        let x = (photo.width * new.scale - frame) / 2, y = (photo.height * new.scale - frame) / 2
        new.offset = CGSize(width: min(max(offset.width, -x), x), height: min(max(offset.height, -y), y))
        return new
    }
    /// The chosen part of the photo, in pixels.
    var square: CGRect {
        let side = frame / scale
        return CGRect(x: photo.width / 2 - offset.width / scale - side / 2, y: photo.height / 2 - offset.height / scale - side / 2, width: side, height: side)
            .integral.intersection(CGRect(origin: .zero, size: photo))
    }
}
