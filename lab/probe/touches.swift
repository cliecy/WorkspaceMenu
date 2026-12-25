// Can a gesture with fingers be posted, as the trackpad makes it? Only for a hosted Mac: it posts events.
// AppKit reads fingers from an event only if it names a multitouch device that macOS knows.
import AppKit
guard ProcessInfo.processInfo.environment["RUNNER_ENVIRONMENT"] == "github-hosted" else { print("Only for a hosted Mac"); exit(1) }
setvbuf(stdout, nil, _IOLBF, 0)
typealias MakeHand = @convention(c) (CFAllocator?, UInt64, UInt32, UInt32, UInt32, UInt32, UInt32, Double, Double, Double, Double, Double, Bool, Bool, UInt32) -> Unmanaged<CFTypeRef>?
typealias MakeFinger = @convention(c) (CFAllocator?, UInt64, UInt32, UInt32, UInt32, Double, Double, Double, Double, Double, Bool, Bool, UInt32) -> Unmanaged<CFTypeRef>?
typealias Append = @convention(c) (CFTypeRef, CFTypeRef, UInt32) -> Void
typealias SetHID = @convention(c) (CGEvent, CFTypeRef) -> Void
typealias CopyHID = @convention(c) (CGEvent) -> Unmanaged<CFTypeRef>?
let sl = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_NOW), io = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_NOW)
func f<T>(_ h: UnsafeMutableRawPointer?, _ n: String, _ t: T.Type) -> T { unsafeBitCast(dlsym(h, n)!, to: t) }
let hand = f(io, "IOHIDEventCreateDigitizerEvent", MakeHand.self), finger = f(io, "IOHIDEventCreateDigitizerFingerEvent", MakeFinger.self)
let append = f(io, "IOHIDEventAppendEvent", Append.self), setHID = f(sl, "SLEventSetIOHIDEvent", SetHID.self), copyHID = f(sl, "SLEventCopyIOHIDEvent", CopyHID.self)

import IOKit
let mt = dlopen("/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport", RTLD_NOW)
typealias List = @convention(c) () -> Unmanaged<CFArray>?
typealias Service = @convention(c) (CFTypeRef) -> io_service_t
let all = f(mt, "MTDeviceCreateList", List.self)()?.takeRetainedValue() as [AnyObject]? ?? []
print("multitouch devices", all.count)
var ids: [UInt64] = []
for d in all { var id: UInt64 = 0; let e = IORegistryEntryGetRegistryEntryID(f(mt, "MTDeviceGetService", Service.self)(d), &id); print("  registry", e, id != 0); ids.append(id) }
typealias SetInt = @convention(c) (CFTypeRef, UInt32, Int) -> Void
typealias Sender = @convention(c) (CFTypeRef, UInt64) -> Void
let sender = f(io, "IOHIDEventSetSenderID", Sender.self)
typealias Vendor = @convention(c) (CFAllocator?, UInt64, UInt32, UInt32, UInt32, UnsafePointer<UInt8>, Int, UInt32) -> Unmanaged<CFTypeRef>?
let vendor = f(io, "IOHIDEventCreateVendorDefinedEvent", Vendor.self), setInt = f(io, "IOHIDEventSetIntegerValue", SetInt.self)
typealias DevID = @convention(c) (UInt64) -> UInt64
let devID = f(mt, "_mthid_getDeviceIDForRegistryEntryID", DevID.self)
func event(_ places: [(Double, Double)], _ mask: UInt32, down: Bool, _ id: UInt64) -> CGEvent {
  let t = mach_absolute_time(), h = hand(nil, t, 3, 0, 0, mask, 0, 0.5, 0.5, 0, 0, 0, down, down, 0)!.takeRetainedValue()
  sender(h, id)
  for (i, p) in places.enumerated() { let c = finger(nil, t, UInt32(i + 1), UInt32(i + 2), mask, p.0, p.1, 0, 0.5, 0, down, down, 0)!.takeRetainedValue(); sender(c, id); append(h, c, 0) }
  setInt(h, 0xB0016, 1)
  var number = id > 12345 ? devID(id) : UInt64(4711)
  withUnsafeBytes(of: &number) { append(h, vendor(nil, t, 0xFF00, 0x1777, 1, $0.bindMemory(to: UInt8.self).baseAddress!, 8, 0)!.takeRetainedValue(), 0) }
  let e = CGEvent(source: nil)!; e.type = CGEventType(rawValue: 29)!; e.timestamp = t
  setHID(e, h); e.setIntegerValueField(CGEventField(rawValue: 87)!, value: Int64(bitPattern: id))
  return e
}

final class Heard { nonisolated(unsafe) static var rows: [String] = [] }
let callback: CGEventTapCallBack = { _, type, event, _ in
  if let n = NSEvent(cgEvent: event), n.type == .gesture {
    let t = n.allTouches()
    var row = "\(t.count) touches"
    if let one = t.first {
      row += " type \(one.type.rawValue) phase \(one.phase.rawValue)"
      if one.type == .indirect { row += " at \(one.normalizedPosition)" }
    }
    Heard.rows.append(row)
  }
  return Unmanaged.passUnretained(event)
}
for (place, name) in [(CGEventTapLocation.cghidEventTap, "HID"), (.cgSessionEventTap, "session")] {
  guard let tap = CGEvent.tapCreate(tap: place, place: .headInsertEventTap, options: .listenOnly, eventsOfInterest: CGEventMask(NSEvent.EventTypeMask.gesture.rawValue), callback: callback, userInfo: nil) else { print("tap", name, "refused"); continue }
  CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(nil, tap, 0), .commonModes)
  for id in ids + [12345] {
    for (to, where_) in [(CGEventTapLocation.cghidEventTap, "HID"), (.cgSessionEventTap, "session")] {
      Heard.rows = []
      func fingers(_ from: Double) -> [(Double, Double)] { [(from, 0.5), (from + 0.1, 0.5), (from + 0.2, 0.5)] }
      for i in 0..<10 { event(fingers(0.3 + 0.02 * Double(i)), 7, down: true, id).post(tap: to); CFRunLoopRunInMode(.defaultMode, 0.016, false) }
      event(fingers(0.5), 7, down: false, id).post(tap: to)
      CFRunLoopRunInMode(.defaultMode, 0.3, false)
      print("tap", name, "posted to", where_, id == 12345 ? "without a device" : "with a device", "heard", Heard.rows.count, Heard.rows.first ?? "", "...", Heard.rows.last ?? "")
    }
  }
  CFMachPortInvalidate(tap)
}
