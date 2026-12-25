import SwiftData
import SwiftUI
import UIKit
import ImageIO

enum ProgressPhotoImage {
    private static let previews: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.totalCostLimit = 20 * 1024 * 1024
        return cache
    }()

    private static func key(_ id: UUID, _ pixels: Int) -> NSString { "\(id.uuidString)/\(pixels)" as NSString }

    /// A picture that has already been decoded at this size.
    static func cached(_ id: UUID, pixels: Int) -> UIImage? {
        previews.object(forKey: key(id, pixels))
    }

    /// Reads and decodes a photo away from the main thread, so the screen keeps responding.
    /// A photo's image never changes, so its ID is enough to find it again in the cache.
    static func load(_ id: UUID, pixels: Int, from container: ModelContainer) async -> UIImage? {
        if let image = cached(id, pixels: pixels) { return image }
        return await Task.detached(priority: .userInitiated) { () -> UIImage? in
            autoreleasepool { () -> UIImage? in
                let context = ModelContext(container)
                var request = FetchDescriptor<ProgressPhoto>(predicate: #Predicate { $0.id == id })
                request.fetchLimit = 1
                guard let photo = try? context.fetch(request).first,
                      let image = thumbnail(photo.imageData, pixels: pixels) else { return nil }
                previews.setObject(image, forKey: key(id, pixels), cost: Int(image.size.width * image.size.height) * 4)
                return image
            }
        }.value
    }

    static func thumbnail(_ data: Data, pixels: Int) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let thumb = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: pixels
              ] as CFDictionary) else { return nil }
        return UIImage(cgImage: thumb)
    }

    static func captureDate(from data: Data) -> Date? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any],
              let exif = properties[kCGImagePropertyExifDictionary as String] as? [String: Any],
              let timestamp = exif[kCGImagePropertyExifDateTimeOriginal as String] as? String else { return nil }

        let offset = exif[kCGImagePropertyExifOffsetTimeOriginal as String] as? String
        return captureDate(timestamp: timestamp, offset: offset)
    }

    static func captureDate(timestamp: String, offset: String?) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = offset == nil ? "yyyy:MM:dd HH:mm:ss" : "yyyy:MM:dd HH:mm:ssXXXXX"
        return formatter.date(from: timestamp + (offset ?? ""))
    }

    static func jpeg(from data: Data) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceCreateThumbnailWithTransform: true,
                  kCGImageSourceThumbnailMaxPixelSize: 1600
              ] as CFDictionary) else { return nil }
        return UIImage(cgImage: image).jpegData(compressionQuality: 0.85)
    }

    static func jpeg(from image: UIImage) -> Data? {
        let ratio = min(1, 1600 / max(image.size.width, image.size.height))
        let size = CGSize(width: image.size.width * ratio, height: image.size.height * ratio)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }.jpegData(compressionQuality: 0.85)
    }
}

struct ProgressPhotoCamera: UIViewControllerRepresentable {
    let reference: UIImage?
    let completion: (UIImage?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(completion: completion) }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let camera = UIImagePickerController()
        camera.sourceType = .camera
        camera.mediaTypes = ["public.image"]
        camera.delegate = context.coordinator
        if let reference {
            let overlay = UIView(frame: camera.view.bounds)
            overlay.isUserInteractionEnabled = false
            overlay.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            let guide = UIImageView(image: reference)
            guide.contentMode = .scaleAspectFit
            guide.alpha = 0.25
            guide.translatesAutoresizingMaskIntoConstraints = false
            overlay.addSubview(guide)
            NSLayoutConstraint.activate([
                guide.leadingAnchor.constraint(equalTo: overlay.leadingAnchor),
                guide.trailingAnchor.constraint(equalTo: overlay.trailingAnchor),
                guide.topAnchor.constraint(equalTo: overlay.topAnchor),
                guide.heightAnchor.constraint(equalTo: overlay.heightAnchor, multiplier: 0.72)
            ])
            camera.cameraOverlayView = overlay
            context.coordinator.guide = guide
        }
        return camera
    }

    func updateUIViewController(_ camera: UIImagePickerController, context: Context) {
        context.coordinator.guide?.image = reference
        context.coordinator.completion = completion
    }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        var completion: (UIImage?) -> Void
        weak var guide: UIImageView?

        init(completion: @escaping (UIImage?) -> Void) { self.completion = completion }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            completion(nil)
        }

        func imagePickerController(_ picker: UIImagePickerController,
                                   didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            completion(info[.originalImage] as? UIImage)
        }
    }
}
