import Foundation
import ImageIO
import CoreGraphics

// Normalize compiled home-screen icons only. Flatten against the launch background.
for path in CommandLine.arguments.dropFirst() {
    let url = URL(fileURLWithPath: path)
    guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
          let image = CGImageSourceCreateImageAtIndex(src, 0, nil),
          let ctx = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
            bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
    else { fatalError("Missing icon") }
    let area = CGRect(x: 0, y: 0, width: CGFloat(image.width), height: CGFloat(image.height))
    ctx.setFillColor(CGColor(gray: 0.07, alpha: 1))
    ctx.fill(area)
    ctx.draw(image, in: area)
    let bytes = NSMutableData()
    guard let result = ctx.makeImage(),
          let dest = CGImageDestinationCreateWithData(bytes, "public.png" as CFString, 1, nil)
    else { fatalError("Failed to encode") }
    CGImageDestinationAddImage(dest, result, nil)
    precondition(CGImageDestinationFinalize(dest))
    try (bytes as Data).write(to: url, options: .atomic)
}
