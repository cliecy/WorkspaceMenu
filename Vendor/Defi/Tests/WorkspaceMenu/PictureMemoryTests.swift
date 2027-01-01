import CoreGraphics
import CoreVideo
import Darwin
import DefiModel
import Testing
import VideoToolbox
@testable import DefiMacOS

/// Regions of IOSurfaces in our memory. macOS counts them as resident, even those it may take back.
private func surfaceRegions() -> Int {
    var address: mach_vm_address_t = 0, count = 0
    while true {
        var size: mach_vm_size_t = 0, depth: natural_t = 1000
        var info = vm_region_submap_info_64()
        var words = mach_msg_type_number_t(MemoryLayout<vm_region_submap_info_64>.size / MemoryLayout<Int32>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: Int32.self, capacity: Int(words)) {
                mach_vm_region_recurse(mach_task_self_, &address, &size, &depth, $0, &words)
            }
        }
        guard result == KERN_SUCCESS else { return count }
        if info.user_tag == UInt32(VM_MEMORY_IOSURFACE) { count += 1 }
        address += size
    }
}

private let bgra = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue

/// A picture of a window: see-through corners, a few colours, some of them half see-through.
private func image(_ width: Int, _ height: Int, _ space: CGColorSpace, floats: Bool = false) -> CGImage {
    let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: floats ? 16 : 8, bytesPerRow: 0, space: space,
        bitmapInfo: floats ? CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.floatComponents.rawValue
            | CGBitmapInfo.byteOrder16Little.rawValue : bgra)!
    context.addPath(CGPath(roundedRect: CGRect(x: 0, y: 0, width: width, height: height), cornerWidth: 12, cornerHeight: 12, transform: nil))
    context.clip()
    for step in 0..<8 {
        let part = CGFloat(step) / 8
        context.setFillColor(CGColor(colorSpace: space, components: [part, 1 - part, 0.37, step % 3 == 0 ? 0.6 : 1])!)
        context.fill(CGRect(x: part * CGFloat(width), y: 0, width: CGFloat(width) / 8, height: CGFloat(height)))
    }
    return context.makeImage()!
}

private func bytes(_ image: CGImage, _ space: CGColorSpace) -> [UInt8] {
    var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
    bytes.withUnsafeMutableBytes {
        let context = CGContext(data: $0.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8,
            bytesPerRow: image.width * 4, space: space, bitmapInfo: bgra)!
        context.setBlendMode(.copy)
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    }
    return bytes
}

private func picture(_ image: CGImage) -> WindowPicture {
    WindowPicture(contents: image, size: CGSize(width: image.width, height: image.height), capturedAt: 1)
}

private func refresh(_ id: UInt64) -> RibbonProxyRefresh {
    RibbonProxyRefresh(id: WindowID(rawValue: id), appID: "app", processID: 1, frame: Rect(x: 0, y: 0, width: 1, height: 1), distance: 0)
}

@Suite(.serialized) struct PictureMemoryTests {
    /// Every size was a surface of its own that stayed: 342 of them and 4.6 GB after ten minutes of switching.
    /// What macOS keeps for itself differs: 5 surfaces on macOS 27, and 69 to 107 after 500 pictures on GitHub's Macs with
    /// macOS 26. So this counts how many more there are after another 1000 pictures, each of a size of its own.
    @Test func picturesLeaveNoSurfacesBehind() throws {
        let space = CGColorSpace(name: CGColorSpace.displayP3)!, before = surfaceRegions()
        var left: [Int] = []
        for step in 0..<1_500 {
            try autoreleasepool {
                let reduced = try #require(picture(image(1_100 + step, 40 + step % 90, space)).reduced())
                _ = try #require(reduced.restored())
            }
            if step % 500 == 499 { left.append(surfaceRegions() - before) }
        }
        print("PictureMemoryTests: surfaces after 500, 1000 and 1500 pictures: \(left)")
        #expect(left[2] - left[0] < 50 && left[2] < 250, "after 500, 1000 and 1500 pictures: \(left)")
    }

    @Test(arguments: [CGColorSpace.sRGB as String, CGColorSpace.displayP3 as String, CGColorSpace.itur_2020 as String])
    func aPictureComesBackByteForByte(_ name: String) throws {
        let space = CGColorSpace(name: name as CFString)!, original = image(1_403, 211, space)
        let reduced = try #require(picture(original).reduced())
        let restored = try #require(reduced.restored()?.image)
        #expect(restored.colorSpace == space && reduced.image?.colorSpace == space)
        #expect(bytes(restored, space) == bytes(original, space))
    }

    /// Such a space has no 8 bit surface.
    @Test(arguments: [CGColorSpace.extendedSRGB as String, CGColorSpace.extendedLinearDisplayP3 as String])
    func anHDRPictureKeepsItsColours(_ name: String) throws {
        let original = image(1_200, 60, CGColorSpace(name: name as CFString)!, floats: true), sRGB = CGColorSpace(name: CGColorSpace.sRGB)!
        let restored = try #require(picture(original).reduced()?.restored()?.image)
        #expect(zip(bytes(restored, sRGB), bytes(original, sRGB)).allSatisfy { abs(Int($0) - Int($1)) <= 1 })
    }

    /// One pass over 40 windows: it need not end for the pictures to come down.
    @Test func aLongPassStaysNearTheCap() {
        let one = image(1_200, 400, CGColorSpace(name: CGColorSpace.sRGB)!), size = one.bytesPerRow * one.height
        let store = WindowCaptureStore(byteLimit: 5 * size, isMoving: { false })
        for id in 1...40 {
            store.setPicture(picture(one), for: refresh(UInt64(id)), enforcingBudget: false)
            store.waitForPixelWork()
            #expect(store.fullByteCount <= 10 * size)
        }
        store.enforceBudgetOnce()
        store.waitForPixelWork()
        #expect(store.fullByteCount <= 5 * size && store.count == 40)
        store.retainPictures([WindowID(rawValue: 1)])
        #expect(store.count == 1)
        store.clear()
        #expect(store.byteCount == 0)
    }
}

/// Reading for a while and then typing on: the picture of that window must not stay the one from before the pause.
@MainActor @Test func picturesAreRenewedAgainAfterAPause() async {
    var isIdle = [false, true, true, false, false], round = 0, worked: [Int] = []
    await ribbonProxyKeepWarm(isOn: { round <= 5 }, isIdle: { isIdle.removeFirst() }, pause: { round += 1 }) { worked.append(round) }
    #expect(worked == [1, 4, 5])
}
