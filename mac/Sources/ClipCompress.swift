import AppKit
import ImageIO
import UniformTypeIdentifiers

/// 复制到剪贴板的图片太大时先压缩：转成 JPEG，必要时缩小尺寸，压到 limit 以内。
/// 只影响剪贴板里的那份，保存到文件夹里的原图不动。
enum ClipCompress {
    static let limit = 1_000_000

    /// 返回压缩后的 JPEG 数据和对应的图；不需要压缩或做不了时返回 nil。
    static func compress(_ url: URL) -> (jpeg: Data, image: CGImage)? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
              let w = props[kCGImagePropertyPixelWidth] as? Int, let h = props[kCGImagePropertyPixelHeight] as? Int
        else { return nil }
        // 长边最多 2560（粘贴到别的 App 时它们常会按像素重新编码，尺寸太大照样变大），再按需要往下缩
        var maxSide = min(max(w, h), 2560)
        var quality = 0.82
        for _ in 0..<12 {
            let opts: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,   // 按拍摄方向转正
                kCGImageSourceThumbnailMaxPixelSize: maxSide,
            ]
            guard let thumb = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary),
                  let flat = flatten(thumb),
                  let data = jpeg(flat, quality: quality) else { return nil }
            if data.count <= limit { return (data, flat) }
            // 先降质量到 0.6，还不够就缩尺寸
            if quality > 0.62 { quality -= 0.1 } else { maxSide = Int(Double(maxSide) * 0.8) }
            if maxSide < 320 { return (data, flat) }
        }
        return nil
    }

    /// 透明的地方铺白底（JPEG 没有透明，不铺会变黑）
    private static func flatten(_ img: CGImage) -> CGImage? {
        let w = img.width, h = img.height
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        return ctx.makeImage()
    }

    private static func jpeg(_ img: CGImage, quality: Double) -> Data? {
        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, img, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return out as Data
    }

    /// 把压缩后的 JPEG 存成文件（放剪贴板用），只留最近几个
    static func save(_ jpeg: Data, name: String) -> URL? {
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("TailSend/clipboard", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        if let old = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey]) {
            let sorted = old.sorted {
                (try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate ?? .distantPast) ?? .distantPast >
                (try? $1.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate ?? .distantPast) ?? .distantPast
            }
            for u in sorted.dropFirst(9) { try? FileManager.default.removeItem(at: u) }
        }
        let base = (name as NSString).deletingPathExtension
        let url = dir.appendingPathComponent((base.isEmpty ? "image" : base) + ".jpg")
        do { try jpeg.write(to: url) } catch { return nil }
        return url
    }

    static func mb(_ n: Int) -> String { String(format: "%.1f MB", Double(n) / 1_000_000) }
}
