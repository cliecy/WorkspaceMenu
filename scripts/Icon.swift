// Encode standard 1x and 2x PNG representations in an ICNS container.
// The build only uses system frameworks and does not need a GUI session.
import Foundation
import ImageIO
import UniformTypeIdentifiers

enum IconError: Error { case input, thumbnail(Int), output(Int), invalidIcon }

func length(_ value: Int) -> Data {
    var bytes = UInt32(value).bigEndian
    return withUnsafeBytes(of: &bytes) { Data($0) }
}

let args = CommandLine.arguments
guard args.count == 3,
    let input = CGImageSourceCreateWithURL(URL(fileURLWithPath: args[1]) as CFURL, nil)
else { throw IconError.input }

let sizes = [
    ("icp4", 16), ("ic11", 32), ("icp5", 32), ("ic12", 64), ("ic07", 128),
    ("ic13", 256), ("ic08", 256), ("ic14", 512), ("ic09", 512), ("ic10", 1024),
]
var data = Data()
for (kind, pixels) in sizes {
    let options: [CFString: Any] = [
        kCGImageSourceCreateThumbnailFromImageAlways: true,
        kCGImageSourceThumbnailMaxPixelSize: pixels,
    ]
    guard let image = CGImageSourceCreateThumbnailAtIndex(input, 0, options as CFDictionary),
        image.width == pixels, image.height == pixels
    else { throw IconError.thumbnail(pixels) }
    let png = NSMutableData()
    guard let dest = CGImageDestinationCreateWithData(png, UTType.png.identifier as CFString, 1, nil)
    else { throw IconError.output(pixels) }
    CGImageDestinationAddImage(dest, image, nil)
    guard CGImageDestinationFinalize(dest) else { throw IconError.output(pixels) }
    data.append(Data(kind.utf8))
    data.append(length(png.length + 8))
    data.append(png as Data)
}

let icon = Data("icns".utf8) + length(data.count + 8) + data
guard let decoded = CGImageSourceCreateWithData(icon as CFData, nil),
    CGImageSourceGetCount(decoded) == sizes.count,
    (0..<sizes.count).allSatisfy({ CGImageSourceCreateImageAtIndex(decoded, $0, nil) != nil })
else { throw IconError.invalidIcon }
try icon.write(to: URL(fileURLWithPath: args[2]), options: .atomic)
