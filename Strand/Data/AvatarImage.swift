import SwiftUI
import Foundation
import UIKit
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

// MARK: - ProfileAvatarView
//
// The one reusable avatar element: renders the user's chosen on-device photo (Circle-cropped)
// if set, else the existing `person.crop.circle` SF Symbol fallback. Takes a `size` so the
// compact Today header and the large Settings row reuse the same view. Pure presentation — it's
// handed the stored JPEG bytes (`ProfileStore.avatarImageData`); it never touches storage.
//
// LOCAL APP STORAGE: the photo lives in UserDefaults and is excluded from `.noopbak` and Coach
// payloads. This view just draws whatever bytes it's given.

// MARK: - Avatar downscaling
//
// Shrinks a picked photo to a small square JPEG before it's persisted, so the UserDefaults blob
// stays tiny (a full-res phone photo would be megabytes). Built on ImageIO/CoreGraphics, which are
// identical across macOS and iOS — no UIKit/AppKit divergence in the resize path.

enum AvatarImage {
    /// Downscale `data` so its longest side is at most `maxDimension` points and re-encode as JPEG.
    /// Returns nil if the bytes can't be decoded (caller may fall back to the raw bytes).
    /// - `maxDimension`: the cap on the longest edge (default 256 — plenty for a circle-cropped avatar).
    /// - `quality`: JPEG quality 0...1.
    static func downscaledJPEG(from data: Data, maxDimension: CGFloat = 256, quality: CGFloat = 0.8) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,   // honour EXIF orientation
            kCGImageSourceThumbnailMaxPixelSize: Int(maxDimension),
        ]
        guard let thumb = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return nil
        }
        let out = NSMutableData()
        let type = UTType.jpeg.identifier as CFString
        guard let dest = CGImageDestinationCreateWithData(out, type, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, thumb, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return out as Data
    }
}

