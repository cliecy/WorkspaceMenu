// The helpers that Defi's Motion and Capture files call in parts of Defi we did not take.
// Every marked block is copied word for word; scripts/check_defi.py --upstream compares it with
// the file it names. Only what stands outside the blocks is ours: it closes types cut short.
import AppKit
import Darwin
import DefiConfig
import DefiCore
import DefiModel

/// Defi takes a picture through ScreenCaptureKit when its direct capture gives none. That lights the
/// recording indicator, so WorkspaceMenu goes without the picture instead (patches/01).
let windowCaptureUsesScreenCaptureKit = false

// defi: Sources/DefiMacOS/Platform/Platform.swift
func cgWindowInfoList(
  options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements],
  relativeTo windowID: CGWindowID = kCGNullWindowID
) -> [NSDictionary]? {
  // NSDictionary rows: bridging every entry to [String: Any] costs more than the copy.
  CGWindowListCopyWindowInfo(options, windowID) as? [NSDictionary]
}
// defi: end

// defi: Sources/DefiMacOS/Platform/Platform.swift
func cgWindowDescriptions(_ windowIDs: [CGWindowID]) -> [NSDictionary]? {
  guard !windowIDs.isEmpty else { return [] }
  // Raw window numbers, not boxed objects: bridging `as CFArray` matches no window.
  let pointers = windowIDs.map { UnsafeRawPointer(bitPattern: Int($0)) }
  return pointers.withUnsafeBufferPointer { buffer in
    guard let baseAddress = buffer.baseAddress,
      let array = CFArrayCreate(
        nil, UnsafeMutablePointer(mutating: baseAddress), buffer.count, nil
      )
    else { return nil }
    return CGWindowListCreateDescriptionFromArray(array) as? [NSDictionary]
  }
}
// defi: end

// defi: Sources/DefiMacOS/Platform/Platform.swift
extension NSDictionary {
  var cgWindowID: CGWindowID? { (self[kCGWindowNumber as String] as? NSNumber)?.uint32Value }
  var cgWindowNumber: WindowID? { (self[kCGWindowNumber as String] as? NSNumber).map { WindowID(rawValue: $0.uint64Value) } }
  var cgWindowOwnerPID: pid_t? { (self[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value }
  var cgWindowLayer: Int? { (self[kCGWindowLayer as String] as? NSNumber)?.intValue }
  var cgWindowAlpha: Double { (self[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 1 }
  var cgWindowIsOnscreen: Bool { (self[kCGWindowIsOnscreen as String] as? NSNumber)?.boolValue ?? false }
  var cgWindowBounds: CGRect? {
    (self[kCGWindowBounds as String] as? NSDictionary).flatMap(CGRect.init(dictionaryRepresentation:))
  }
  var cgWindowRect: Rect? {
    cgWindowBounds.map { Rect(x: $0.minX, y: $0.minY, width: $0.width, height: $0.height) }
  }
}
// defi: end

// defi: Sources/DefiMacOS/Platform/Platform.swift
func srgbCGColor(argb: UInt32, alpha: CGFloat? = nil) -> CGColor {
  CGColor(
    srgbRed: CGFloat((argb >> 16) & 0xff) / 255,
    green: CGFloat((argb >> 8) & 0xff) / 255,
    blue: CGFloat(argb & 0xff) / 255,
    alpha: alpha ?? CGFloat((argb >> 24) & 0xff) / 255
  )
}
// defi: end

// defi: Sources/DefiMacOS/Platform/Platform.swift
@MainActor
func makeOverlayPanel(
  frame: CGRect = .zero,
  styleMask: NSWindow.StyleMask = [.borderless, .nonactivatingPanel],
  level: NSWindow.Level = .normal,
  ignoresMouseEvents: Bool = true,
  sharingType: NSWindow.SharingType = .readOnly,
  collectionBehavior: NSWindow.CollectionBehavior = [.ignoresCycle, .stationary, .transient]
) -> NSPanel {
  let panel = NSPanel(contentRect: frame, styleMask: styleMask, backing: .buffered, defer: false)
  panel.isOpaque = false
  panel.backgroundColor = .clear
  panel.hasShadow = false
  panel.ignoresMouseEvents = ignoresMouseEvents
  panel.level = level
  panel.sharingType = sharingType
  panel.collectionBehavior = collectionBehavior
  panel.animationBehavior = .none
  panel.hidesOnDeactivate = false
  panel.isReleasedWhenClosed = false
  panel.isExcludedFromWindowsMenu = true
  return panel
}
// defi: end

// Without the parts that read or watch minimized windows.
// defi: Sources/DefiMacOS/Borders/WindowBorderPrivateProviders.swift
enum SkyLight {
  typealias MainConnectionIDFunc = @convention(c) () -> Int32
  private typealias WindowQueryFunc =
    @convention(c) (Int32, UnsafeRawPointer?, UInt32) -> UnsafeMutableRawPointer?
  private typealias QueryCopyWindowsFunc =
    @convention(c) (UnsafeRawPointer?) -> UnsafeMutableRawPointer?
// defi: end

// defi: Sources/DefiMacOS/Borders/WindowBorderPrivateProviders.swift
  private typealias IteratorAdvanceFunc = @convention(c) (UnsafeRawPointer?) -> Bool
// defi: end

// defi: Sources/DefiMacOS/Borders/WindowBorderPrivateProviders.swift
  nonisolated(unsafe) static let handle: UnsafeMutableRawPointer? = dlopen(
    "/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight",
    RTLD_LAZY | RTLD_LOCAL
  )

  static func symbol<T>(_ names: String..., as _: T.Type = T.self) -> T? {
    guard let handle, let pointer = names.lazy.compactMap({ dlsym(handle, $0) }).first else { return nil }
    return unsafeBitCast(pointer, to: T.self)
  }

  static let mainConnectionID: MainConnectionIDFunc? = symbol("SLSMainConnectionID", "CGSMainConnectionID")
  private static let windowQuery: WindowQueryFunc? = symbol("SLSWindowQueryWindows")
  private static let queryCopyWindows: QueryCopyWindowsFunc? = symbol("SLSWindowQueryResultCopyWindows")
// defi: end

// defi: Sources/DefiMacOS/Borders/WindowBorderPrivateProviders.swift
  private static let iteratorAdvance: IteratorAdvanceFunc? = symbol("SLSWindowIteratorAdvance")
// defi: end

// defi: Sources/DefiMacOS/Borders/WindowBorderPrivateProviders.swift
  private typealias IteratorIDFunc = @convention(c) (UnsafeRawPointer?) -> UInt32
  private static let iteratorWindowID: IteratorIDFunc? = symbol("SLSWindowIteratorGetWindowID")
  private static let iteratorParentID: IteratorIDFunc? = symbol("SLSWindowIteratorGetParentID")

  /// Each window's parent, for those that have one: sheets and child windows, which macOS
  /// moves with their parent. Empty when the symbols are missing.
  static func parentIDs(of rawWindowIDs: [UInt32]) -> [UInt32: UInt32] {
    guard !rawWindowIDs.isEmpty, let mainConnectionID, let windowQuery, let queryCopyWindows,
      let iteratorAdvance, let iteratorWindowID, let iteratorParentID
    else { return [:] }
    let windowIDs = rawWindowIDs.map { NSNumber(value: $0) } as NSArray
    guard let query = windowQuery(mainConnectionID(), Unmanaged.passUnretained(windowIDs).toOpaque(), 0)
    else { return [:] }
    defer { Unmanaged<AnyObject>.fromOpaque(query).release() }
    guard let iterator = queryCopyWindows(query) else { return [:] }
    defer { Unmanaged<AnyObject>.fromOpaque(iterator).release() }
    var parents: [UInt32: UInt32] = [:]
    while iteratorAdvance(iterator) {
      let parent = iteratorParentID(iterator)
      if parent != 0 { parents[iteratorWindowID(iterator)] = parent }
    }
    return parents
  }
}
// defi: end

// defi: Sources/DefiMacOS/Borders/WindowBorderStacking.swift
/// Just above every normal window: an app brought forward cannot cover a dim there, and
/// floating windows and the motion overlay stay above it.
let elevatedWindowDimLevel = NSWindow.Level.normal.rawValue + 1
// defi: end

// defi: Sources/DefiMacOS/Borders/WindowBorderGeometry.swift
package enum WindowBorderPlacement: Equatable, Sendable {
  /// The stroke hugs the window edge from the inside; segments overlap the
  /// first band of window content.
  case inside
  /// The stroke hugs the window edge from the outside; segments sit past the
  /// real window bounds and may be clipped by adjacent windows.
  case outside

  init(configValue: String) {
    self = configValue == "outside" ? .outside : .inside
  }
}
// defi: end

// Without the initializer that reads Defi's configuration.
// defi: Sources/DefiMacOS/Borders/WindowBorderPlanning.swift
package struct WindowBorderStyle: Equatable, Sendable {
  package let enabled: Bool
  package let width: Double
  package let activeColor: UInt32
  /// The focused floating window's ring; defaults to `activeColor`.
  package let floatingColor: UInt32
  package let inactiveEnabled: Bool
  package let inactiveColor: UInt32
  /// Opacity of the black laid over unfocused tiled windows; 0 draws nothing.
  package let inactiveDim: Float
  package let captureEnabled: Bool
  package let placement: WindowBorderPlacement

  package init(
    enabled: Bool,
    width: Double,
    activeColor: UInt32,
    floatingColor: UInt32? = nil,
    inactiveEnabled: Bool,
    inactiveColor: UInt32,
    inactiveDim: Float = 0,
    captureEnabled: Bool,
    placement: WindowBorderPlacement = .inside
  ) {
    self.enabled = enabled
    self.width = width
    self.activeColor = activeColor
    self.floatingColor = floatingColor ?? activeColor
    self.inactiveEnabled = inactiveEnabled
    self.inactiveColor = inactiveColor
    self.inactiveDim = inactiveDim
    self.captureEnabled = captureEnabled
    self.placement = placement
  }
// defi: end
}

extension WindowBorderStyle {
// defi: Sources/DefiMacOS/Borders/WindowBorderPlanning.swift
  func activeColor(floating: Bool) -> UInt32 {
    floating ? floatingColor : activeColor
  }
// defi: end
}

// defi: Sources/DefiMacOS/Borders/WindowBorderPlanning.swift
package func windowBorderAlpha(of color: UInt32) -> UInt8 {
  UInt8((color >> 24) & 0xff)
}
// defi: end

// defi: Sources/DefiMacOS/Borders/WindowBorderPlanning.swift
package func overviewWindowBorderAppearance(
  isSelected: Bool,
  isFloating: Bool = false,
  style: WindowBorderStyle,
  scale: Double
) -> (color: UInt32, width: Double)? {
  let width = style.width * scale
  guard style.enabled, width > 0 else { return nil }
  if isSelected {
    let color = style.activeColor(floating: isFloating)
    if windowBorderAlpha(of: color) > 0 {
      return (color, width)
    }
    if isFloating { return nil }
  }
  guard style.inactiveEnabled, windowBorderAlpha(of: style.inactiveColor) > 0 else {
    return nil
  }
  return (style.inactiveColor, width)
}
// defi: end

// defi: Sources/DefiMacOS/Borders/WindowBorderPlanning.swift
/// A window's corner radius when macOS does not say: borders and the ribbon's cards agree on it.
package let defaultWindowCornerRadius = 12.0
// defi: end

// defi: Sources/DefiMacOS/Borders/WindowBorderOverlay.swift
let windowDimFadeDuration: CFTimeInterval = 0.15
// defi: end

// defi: Sources/DefiMacOS/Input/ScrollGesture.swift
@MainActor func playAlignmentHaptic() {
  NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
}
// defi: end

// defi: Sources/DefiMacOS/Platform/MacOSPlatform+FrameApplication.swift
func windowProxyVisibleOverlap(_ frame: Rect, _ area: Rect) -> Double {
  guard frame.y < area.y + area.height, area.y < frame.y + frame.height else { return 0 }
  return max(min(frame.x + frame.width, area.x + area.width) - max(frame.x, area.x), 0)
}
// defi: end

// Not called by Motion or Capture: plans the start and end of each picture (see MotionHost in the pull request).
// defi: Sources/DefiMacOS/Platform/MacOSPlatform+FrameApplication.swift
/// Plans each proxy from what is on screen to its target. Windows without a
/// known start (entering from parking) travel with the shared motion.
func windowProxyMotion(ribbonTargets: [WindowID: Rect], otherTargets: [WindowID: Rect],
  previousLogical: [WindowID: Rect], observed: [WindowID: Rect], verticalShift: Double? = nil,
  settled: [WindowID: RibbonProxySettle] = [:], dropped: WindowID? = nil, opened: Set<WindowID> = [],
  movedFloats: Set<WindowID> = [], viewport: Rect? = nil) -> [(id: WindowID, from: Rect, to: Rect)] {
  let targets = otherTargets.merging(ribbonTargets) { _, ribbon in ribbon }
  let shared = verticalShift.map { CGPoint(x: 0, y: $0) } ?? targets.lazy.compactMap { id, to in
    previousLogical[id].map { CGPoint(x: to.x - $0.x, y: to.y - $0.y) }
  }.first ?? .zero
  // The pointer, not the app, placed the dropped window: it settles where its
  // neighbours on this display do (a notched display clamps them all alike).
  let siblingClamps = dropped == nil ? [] : ribbonTargets.compactMap { id, to -> Double? in
    guard id != dropped, let native = observed[id], let previous = previousLogical[id],
      abs(native.height - to.height) < 40, abs(native.y - previous.y) < 40 else { return nil }
    return (native.y - previous.y).rounded()
  }
  let siblingClamp = Dictionary(grouping: siblingClamps) { $0 }
    .max { ($0.value.count, -abs($0.key), $0.key) < ($1.value.count, -abs($1.key), $1.key) }?.key ?? 0
  // A window entering the ribbon rides the scroll of the column on its left, as in Niri:
  // columns on its right also moved aside to make room for it.
  func ribbonShift(_ target: Rect) -> CGPoint {
    guard verticalShift == nil else { return shared }
    let left = ribbonTargets.filter { id, to in previousLogical[id] != nil && to.x + to.width <= target.x + 1 }
      .max { ($0.value.x, $0.key.rawValue) < ($1.value.x, $1.key.rawValue) }
    return left.flatMap { id, to in previousLogical[id].map { CGPoint(x: to.x - $0.x, y: to.y - $0.y) } }
      ?? shared
  }
  return targets.compactMap { id, target in
    guard let native = observed[id] else { return nil }
    if movedFloats.contains(id) {
      return (id, native, settled[id].flatMap { $0.matches(target) ? $0.apply(to: target) : nil } ?? target)
    }
    // In a vertical switch, leaving windows slide off with the shift on the overlay,
    // wherever their native windows park: from their ribbon place, or else from where
    // they are (no ribbon history must not send them sideways to their parking).
    // A floating window is off the ribbon too, but its target in view says it arrives: sent
    // off with the others, the landing then waited for a window that never left.
    let arrives = verticalShift != nil && ribbonTargets[id] == nil
      && viewport.map { windowProxyVisibleOverlap(target, $0) > 2 } ?? false
    let leavingFrom = verticalShift != nil && ribbonTargets[id] == nil && !arrives ? previousLogical[id] ?? native : nil
    let logicalTo = leavingFrom.map { Rect(x: $0.x, y: $0.y + shared.y, width: $0.width, height: $0.height) }
      ?? target
    // Native clamping (a few points) owns the vertical extent; a real height change,
    // like stacking into a column, takes the layout's.
    // A window just opened is as tall as macOS spawned it (Ghostty: 12 pt under the window
    // it opened over), which says nothing of the app's clamp.
    let clamped = !opened.contains(id) && abs(native.height - logicalTo.height) < 40
    // Only a small offset is an app's own clamp; a large one is where the pointer
    // dropped the window.
    let offset = id == dropped ? siblingClamp : previousLogical[id].map { native.y - $0.y } ?? 0
    let clamp = clamped && abs(offset) < 40 ? offset : 0
    // Off the ribbon without history (another workspace's window re-parked): it stays
    // put. Shifted with the ribbon, it crossed the screen into its parking corner.
    let shift = ribbonTargets[id] == nil && !arrives ? .zero : ribbonShift(logicalTo)
    let start = leavingFrom ?? (arrives ? nil : previousLogical[id])
      ?? Rect(x: logicalTo.x - shift.x, y: logicalTo.y - shift.y, width: logicalTo.width, height: logicalTo.height)
    // Start from the window's actual clamped y/height even when the target height changes
    // (stacking, unstacking, or height resize), so frame 1 does not jump vertically.
    let startClamped = !opened.contains(id) && id != dropped && previousLogical[id] != nil
      && abs(native.height - start.height) < 40 && abs(native.y - start.y) < 40
    let from = startClamped
      ? Rect(x: start.x, y: native.y, width: start.width, height: native.height)
      : Rect(x: start.x, y: start.y + clamp, width: start.width, height: clamped ? native.height : start.height)
    // Where this app really put the window last time it had this size (its own cell
    // grid or clamp): the picture lands exactly on the window, not a few points off.
    if let settle = settled[id], settle.matches(logicalTo) {
      let settledFrom = settle.matches(start) ? settle.apply(to: start) : from
      return (id, settledFrom, settle.apply(to: logicalTo))
    }
    return (id, from,
      Rect(x: logicalTo.x, y: logicalTo.y + clamp, width: logicalTo.width,
        height: clamped ? native.height : logicalTo.height))
  }
}
// defi: end
