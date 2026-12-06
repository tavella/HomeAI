import UIKit

public enum ImageProcessingHelper {
    public static let maxDimension: CGFloat = 1568
    public static let defaultQuality: CGFloat = 0.8
    public static let targetMaxBytes: Int = 1_000_000 // 1 MB target
    
    /// Downsamples a UIImage so its longest edge is max 1568px and compresses it to JPEG (0.8 quality, targeting under 1MB).
    /// Returns the compressed JPEG data and the processed UIImage.
    public static func processImage(
        _ image: UIImage,
        maxDimension: CGFloat = maxDimension,
        quality: CGFloat = defaultQuality
    ) -> (data: Data, image: UIImage)? {
        let downsampled = downsample(image, maxDimension: maxDimension)
        
        var currentQuality = quality
        guard var jpegData = downsampled.jpegData(compressionQuality: currentQuality) else {
            return nil
        }
        
        // Iteratively reduce quality if exceeding 1MB
        while jpegData.count > targetMaxBytes && currentQuality > 0.35 {
            currentQuality -= 0.1
            if let smallerData = downsampled.jpegData(compressionQuality: currentQuality) {
                jpegData = smallerData
            }
        }
        
        let finalImage = UIImage(data: jpegData) ?? downsampled
        return (jpegData, finalImage)
    }
    
    /// Convenience helper returning only the compressed Data.
    public static func processImageData(
        _ image: UIImage,
        maxDimension: CGFloat = maxDimension,
        quality: CGFloat = defaultQuality
    ) -> Data? {
        processImage(image, maxDimension: maxDimension, quality: quality)?.data
    }
    
    /// Downsamples a UIImage so its width and height do not exceed `maxDimension`.
    public static func downsample(_ image: UIImage, maxDimension: CGFloat = 1568) -> UIImage {
        let size = image.size
        guard size.width > 0, size.height > 0 else { return image }
        
        if size.width <= maxDimension && size.height <= maxDimension {
            return image
        }
        
        let widthRatio = maxDimension / size.width
        let heightRatio = maxDimension / size.height
        let ratio = min(widthRatio, heightRatio)
        
        let targetSize = CGSize(width: round(size.width * ratio), height: round(size.height * ratio))
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1.0 // 1:1 pixel coordinate rasterization
        let renderer = UIGraphicsImageRenderer(size: targetSize, format: format)
        return renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: targetSize))
        }
    }
}
