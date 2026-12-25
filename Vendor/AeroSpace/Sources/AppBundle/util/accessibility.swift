import AppKit
import Common
import PrivateApi

@MainActor
func waitForAccessibilityPermission_nonCancellable() async {
    let promptOptions = axTrustedCheckOptions(prompt: true)
    let pollOptions = axTrustedCheckOptions(prompt: false)
    while true {
        let prompt = TrayMenuModel.shared.axPermissionStatus == .waitingWithPrompt
        if AXIsProcessTrustedWithOptions(prompt ? promptOptions : pollOptions) {
            TrayMenuModel.shared.axPermissionStatus = .granted
            break
        }
        TrayMenuModel.shared.axPermissionStatus = .waiting
        try? await Task.sleep(for: .seconds(1))
    }
}

func axTrustedCheckOptions(prompt: Bool) -> CFDictionary {
    var options: [String: Any] = [axTrustedCheckOptionPrompt: prompt]
    if #available(macOS 27.3, *) {
        // #macos27 Resolve the 27.3 constants at runtime for builds made with older SDKs
        func constant(_ name: String) -> String? {
            guard let bundle = CFBundleGetBundleWithIdentifier("com.apple.ApplicationServices" as CFString) else { return nil }
            guard let address = unsafe CFBundleGetDataPointerForName(bundle, name as CFString) else { return nil }
            return unsafe address.load(as: CFString.self) as String
        }
        if let key = constant("kAXTrustedCheckOptionTargetBundleIdentifier"),
           let value = constant("kAXTrustedCheckTargetAllApplications")
        {
            options[key] = value
        }
    }
    return options as CFDictionary
}

protocol ReadableAttr: Sendable {
    associatedtype T
    var getter: @Sendable (AnyObject) -> T? { get }
    var key: String { get }
}

protocol WritableAttr: ReadableAttr, Sendable {
    var setter: @Sendable (T) -> CFTypeRef? { get }
}

// Quick reference:
//
// // informational attributes
// kAXRoleAttribute
// kAXSubroleAttribute
// kAXRoleDescriptionAttribute
// kAXTitleAttribute
// kAXDescriptionAttribute
// kAXHelpAttribute
//
// // hierarchy or relationship attributes
// kAXParentAttribute
// kAXChildrenAttribute
// kAXSelectedChildrenAttribute
// kAXVisibleChildrenAttribute
// kAXWindowAttribute
// kAXTopLevelUIElementAttribute
// kAXTitleUIElementAttribute
// kAXServesAsTitleForUIElementsAttribute
// kAXLinkedUIElementsAttribute
// kAXSharedFocusElementsAttribute
//
// // visual state attributes
// kAXEnabledAttribute
// kAXFocusedAttribute
// kAXPositionAttribute
// kAXSizeAttribute
//
// // value attributes
// kAXValueAttribute
// kAXValueDescriptionAttribute
// kAXMinValueAttribute
// kAXMaxValueAttribute
// kAXValueIncrementAttribute
// kAXValueWrapsAttribute
// kAXAllowedValuesAttribute
//
// // text-specific attributes
// kAXSelectedTextAttribute
// kAXSelectedTextRangeAttribute
// kAXSelectedTextRangesAttribute
// kAXVisibleCharacterRangeAttribute
// kAXNumberOfCharactersAttribute
// kAXSharedTextUIElementsAttribute
// kAXSharedCharacterRangeAttribute
//
// // window, sheet, or drawer-specific attributes
// kAXMainAttribute
// kAXMinimizedAttribute
// kAXCloseButtonAttribute
// kAXZoomButtonAttribute
// kAXMinimizeButtonAttribute
// kAXToolbarButtonAttribute
// kAXProxyAttribute
// kAXGrowAreaAttribute
// kAXModalAttribute
// kAXDefaultButtonAttribute
// kAXCancelButtonAttribute
//
// // menu or menu item-specific attributes
// kAXMenuItemCmdCharAttribute
// kAXMenuItemCmdVirtualKeyAttribute
// kAXMenuItemCmdGlyphAttribute
// kAXMenuItemCmdModifiersAttribute
// kAXMenuItemMarkCharAttribute
// kAXMenuItemPrimaryUIElementAttribute
//
// // application element-specific attributes
// kAXMenuBarAttribute
// kAXWindowsAttribute
// kAXFrontmostAttribute
// kAXHiddenAttribute
// kAXMainWindowAttribute
// kAXFocusedWindowAttribute
// kAXFocusedUIElementAttribute
// kAXExtrasMenuBarAttribute
//
// // date/time-specific attributes
// kAXHourFieldAttribute
// kAXMinuteFieldAttribute
// kAXSecondFieldAttribute
// kAXAMPMFieldAttribute
// kAXDayFieldAttribute
// kAXMonthFieldAttribute
// kAXYearFieldAttribute
//
// // table, outline, or browser-specific attributes
// kAXRowsAttribute
// kAXVisibleRowsAttribute
// kAXSelectedRowsAttribute
// kAXColumnsAttribute
// kAXVisibleColumnsAttribute
// kAXSelectedColumnsAttribute
// kAXSortDirectionAttribute
// kAXColumnHeaderUIElementsAttribute
// kAXIndexAttribute
// kAXDisclosingAttribute
// kAXDisclosedRowsAttribute
// kAXDisclosedByRowAttribute
//
// // matte-specific attributes
// kAXMatteHoleAttribute
// kAXMatteContentUIElementAttribute
//
// // ruler-specific attributes
// kAXMarkerUIElementsAttribute
// kAXUnitsAttribute
// kAXUnitDescriptionAttribute
// kAXMarkerTypeAttribute
// kAXMarkerTypeDescriptionAttribute
//
// // miscellaneous or role-specific attributes
// kAXHorizontalScrollBarAttribute
// kAXVerticalScrollBarAttribute
// kAXOrientationAttribute
// kAXHeaderAttribute
// kAXEditedAttribute
// kAXTabsAttribute
// kAXOverflowButtonAttribute
// kAXFilenameAttribute
// kAXExpandedAttribute
// kAXSelectedAttribute
// kAXSplittersAttribute
// kAXContentsAttribute
// kAXNextContentsAttribute
// kAXPreviousContentsAttribute
// kAXDocumentAttribute
// kAXIncrementorAttribute
// kAXDecrementButtonAttribute
// kAXIncrementButtonAttribute
// kAXColumnTitleAttribute
// kAXURLAttribute
// kAXLabelUIElementsAttribute
// kAXLabelValueAttribute
// kAXShownMenuUIElementAttribute
// kAXIsApplicationRunningAttribute
// kAXFocusedApplicationAttribute
// kAXElementBusyAttribute
// kAXAlternateUIVisibleAttribute
enum Ax {
    struct ReadableAttrImpl<T>: ReadableAttr {
        var key: String
        var getter: @Sendable (AnyObject) -> T?
    }

    struct WritableAttrImpl<T>: WritableAttr {
        var key: String
        var getter: @Sendable (AnyObject) -> T?
        var setter: @Sendable (T) -> CFTypeRef?
    }

    static let parentWindowRecursive = ReadableAttrImpl<AXUIElement>(
        key: kAXWindowAttribute,
        getter: { ($0 as! AXUIElement) },
    )
    static let titleAttr = WritableAttrImpl<String>(
        key: kAXTitleAttribute,
        getter: { $0 as? String },
        setter: { $0 as CFTypeRef },
    )
    static let roleAttr = WritableAttrImpl<String>(
        key: kAXRoleAttribute,
        getter: { $0 as? String },
        setter: { $0 as CFTypeRef },
    )
    static let subroleAttr = WritableAttrImpl<String>(
        key: kAXSubroleAttribute,
        getter: { $0 as? String },
        setter: { $0 as CFTypeRef },
    )
    static let identifierAttr = ReadableAttrImpl<String>(
        key: kAXIdentifierAttribute,
        getter: { $0 as? String },
    )
    // static let modalAttr = ReadableAttrImpl<Bool>(
    //     key: kAXModalAttribute,
    //     getter: { $0 as? Bool },
    // )
    static let enabledAttr = ReadableAttrImpl<Bool>(
        key: kAXEnabledAttribute,
        getter: { $0 as? Bool },
    )
    static let enhancedUserInterfaceAttr = WritableAttrImpl<Bool>(
        key: "AXEnhancedUserInterface",
        getter: { $0 as? Bool },
        setter: { $0 as CFTypeRef },
    )
    static let minimizedAttr = WritableAttrImpl<Bool>(
        key: kAXMinimizedAttribute,
        getter: { $0 as? Bool },
        setter: { $0 as CFTypeRef },
    )
    //static let minimizedAttr = ReadableAttrImpl<Bool>(
    //    key: kAXMinimizedAttribute,
    //    getter: { $0 as? Bool }
    //)
    static let isFullscreenAttr = WritableAttrImpl<Bool>(
        key: "AXFullScreen",
        getter: { $0 as? Bool },
        setter: { $0 as CFTypeRef },
    )
    static let isFocused = ReadableAttrImpl<Bool>(
        key: kAXFocusedAttribute,
        getter: { $0 as? Bool },
    )
    static let isMainAttr = WritableAttrImpl<Bool>(
        key: kAXMainAttribute,
        getter: { $0 as? Bool },
        setter: { $0 as CFTypeRef },
    )
    static let sizeAttr = WritableAttrImpl<CGSize>(
        key: kAXSizeAttribute,
        getter: {
            var raw: CGSize = .zero
            check(unsafe AXValueGetValue($0 as! AXValue, .cgSize, &raw))
            return raw
        },
        setter: {
            var size = $0
            return unsafe AXValueCreate(.cgSize, &size) as CFTypeRef
        },
    )
    static let topLeftCornerAttr = WritableAttrImpl<Point>(
        key: kAXPositionAttribute,
        getter: {
            var raw: CGPoint = .zero
            check(unsafe AXValueGetValue($0 as! AXValue, .cgPoint, &raw))
            return raw.asMyPoint
        },
        setter: {
            var size = $0.asCGPoint
            return unsafe AXValueCreate(.cgPoint, &size) as CFTypeRef
        },
    )
    /// Returns windows visible on all monitors
    /// If some windows are located on not active macOS Spaces then they won't be returned
    /// WorkspaceMenu: kCGNullWindowID if the app didn't say in time which window it is
    static let windowsAttr = ReadableAttrImpl<[WindowIdAndAxUiElement]>(
        key: kAXWindowsAttribute,
        getter: { ($0 as? NSArray)?.compactMap { windowOrNil($0, orElse: kCGNullWindowID) }.map { ($0.windowId, $0.ax.cast) } ?? [] },
    )
    // WorkspaceMenu
    static let childrenAttr = ReadableAttrImpl<[AXUIElement]>(
        key: kAXChildrenAttribute,
        getter: { ($0 as? NSArray)?.compactMap { CFGetTypeID($0 as CFTypeRef) == AXUIElementGetTypeID() ? ($0 as! AXUIElement) : nil } ?? [] },
    )
    /// How many tabs a tab bar has. Anything else has no such attribute.
    static let tabsAttr = ReadableAttrImpl<Int>(
        key: kAXTabsAttribute,
        getter: { ($0 as? NSArray)?.count },
    )
    static let focusedWindowAttr = ReadableAttrImpl<WindowIdAndAxUiElementMock>(
        key: kAXFocusedWindowAttribute,
        getter: { windowOrNil($0) },
    )
    //static let mainWindowAttr = ReadableAttrImpl<AXUIElement>(
    //    key: kAXMainWindowAttribute,
    //    getter: tryGetWindow
    //)
    static let closeButtonAttr = ReadableAttrImpl<any AxUiElementMock>(
        key: kAXCloseButtonAttribute,
        getter: castToAxUiElementMock,
    )
    // Note! fullscreen is not the same as "zoom" (green plus)
    static let fullscreenButtonAttr = ReadableAttrImpl<any AxUiElementMock>(
        key: kAXFullScreenButtonAttribute,
        getter: castToAxUiElementMock,
    )
    // green plus
    static let zoomButtonAttr = ReadableAttrImpl<any AxUiElementMock>(
        key: kAXZoomButtonAttribute,
        getter: castToAxUiElementMock,
    )
    static let minimizeButtonAttr = ReadableAttrImpl<any AxUiElementMock>(
        key: kAXMinimizeButtonAttribute,
        getter: castToAxUiElementMock,
    )
    //static let growAreaAttr = ReadableAttrImpl<AXUIElement>(
    //    key: kAXGrowAreaAttribute,
    //    getter: { ($0 as! AXUIElement) }
    //)
}

let kAXAeroSynthetic = "Aero.synthetic"

private func castToAxUiElementMock(_ a: AnyObject) -> AxUiElementMock {
    if isUnitTest, CFGetTypeID(a) != AXUIElementGetTypeID() { // WorkspaceMenu: a real one is never a mock
        if let str = a as? String, let commaIndex = str.firstIndex(of: ",") {
            let windowId = UInt32.init(String(str.prefix(upTo: commaIndex)).removePrefix("AXUIElement(windowId_native="))
            if let windowId {
                return castToAxUiElementMock([
                    "Aero.windowId_native": Json.int(windowId),
                    kAXAeroSynthetic: Json.bool(true),
                ] as AnyObject)
            }
        }
        if let dict = a as? [String: Json] { // Convert from _SwiftDeferredNSDictionary<String, Json>
            return dict as? AxUiElementMock ?? dieT("Cannot cast \(type(of: a)) to AxUiElementMock")
        }
        die("Can't convert \(a) to AxUiElementMock")
    }
    return a as! AXUIElement
}

typealias WindowIdAndAxUiElement = (windowId: UInt32, ax: AXUIElement)
typealias WindowIdAndAxUiElementMock = (windowId: UInt32, ax: AxUiElementMock)

private func windowOrNil(_ any: Any?, orElse unknown: UInt32? = nil) -> WindowIdAndAxUiElementMock? {
    guard let any else { return nil }
    let potentialWindow = castToAxUiElementMock(any as AnyObject)
    // Filter out non-window objects (e.g. Finder's desktop)
    return switch potentialWindow.containingNativeWindowId() {
        case .succ(let windowId): (windowId, potentialWindow)
        case .fail: nil
        case .timeout: unknown.map { ($0, potentialWindow) }
    }
}

extension AXUIElement: AxUiElementMock {
    func getIndividual<Attr: ReadableAttr>(_ attr: Attr) -> AxResult<Attr.T> {
        let state = signposter.beginInterval(#function, "attr: \(attr.key) axTaskLocalAppThreadToken: \(axTaskLocalAppThreadToken?.idForDebug)")
        defer { signposter.endInterval(#function, state) }
        var raw: AnyObject?
        return switch unsafe AXUIElementCopyAttributeValue(self, attr.key as CFString, &raw) {
            case .success: raw.flatMap(attr.getter).map(AxResult.succ) ?? .fail
            case let error: .init(error)
        }
    }

    func getMultiple<each Attr: ReadableAttr>(_ attr: repeat each Attr) -> (repeat AxResult<(each Attr).T>) {
        var keys: [CFString] = []
        for attr in repeat each attr { keys.append(attr.key as CFString) }
        let state = signposter.beginInterval(#function, "attrs: \(keys) axTaskLocalAppThreadToken: \(axTaskLocalAppThreadToken?.idForDebug)")
        defer { signposter.endInterval(#function, state) }
        var raw: CFArray?
        let error = unsafe AXUIElementCopyMultipleAttributeValues(self, keys as CFArray, [], &raw)
        let values: [AnyObject] = error == .success ? raw as [AnyObject]? ?? [] : []
        let axValueTypeId = AXValueGetTypeID()
        let nullType = CFNullGetTypeID()
        var index = 0
        func value<A: ReadableAttr>(_ attr: A) -> AxResult<A.T> {
            defer { index += 1 }
            if error != .success { return .init(error) }
            guard let value = values.getOrNil(atIndex: index) else { return .fail }
            let type = CFGetTypeID(value)
            if type == nullType { return .fail } // For confidence
            // See AXUIElementCopyMultipleAttributeValues docs
            if type == axValueTypeId && AXValueGetType(value as! AXValue).rawValue == kAXValueAXErrorType {
                var attrError: AXError = .failure
                return unsafe AXValueGetValue(value as! AXValue, .axError, &attrError) ? .init(attrError) : .fail
            }
            return attr.getter(value).map(AxResult.succ) ?? .fail
        }
        return (repeat value(each attr))
    }

    @discardableResult func set<Attr: WritableAttr>(_ attr: Attr, _ value: Attr.T) -> Bool {
        setAndGetError(attr, value) == .success
    }

    @discardableResult func setAndGetError<Attr: WritableAttr>(_ attr: Attr, _ value: Attr.T) -> AXError {
        if serverArgs.isReadOnly { return .failure }
        let state = signposter.beginInterval(#function, "attr: \(attr.key) axTaskLocalAppThreadToken: \(axTaskLocalAppThreadToken?.idForDebug)")
        defer { signposter.endInterval(#function, state) }
        guard let value = attr.setter(value) else { return .failure }
        return AXUIElementSetAttributeValue(self, attr.key as CFString, value)
    }

    func containingNativeWindowId() -> AxResult<CGWindowID> {
        let state = signposter.beginInterval(#function, "axTaskLocalAppThreadToken: \(axTaskLocalAppThreadToken?.idForDebug)")
        defer { signposter.endInterval(#function, state) }
        var cgWindowId = CGWindowID()
        return switch unsafe _AXUIElementGetWindow(self, &cgWindowId) {
            case .success: cgWindowId != kCGNullWindowID ? .succ(cgWindowId) : .fail
            case let error: .init(error)
        }
    }
}

extension AXError {
    /// AXUIElementSetMessagingTimeout docs: "If the timeout is exceeded, kAXErrorCannotComplete is returned"
    /// WorkspaceMenu: without the permission, no app was asked at all. That says nothing about its windows either.
    var isNoAnswer: Bool { self == .cannotComplete || self == .apiDisabled }
}

enum AxResult<T> {
    case succ(T)
    case fail
    case timeout

    init(_ error: AXError) {
        switch error { // WorkspaceMenu
            case .apiDisabled: RefusedApps.shared.refused()
            case .cannotComplete: RefusedApps.shared.silent()
            default: break
        }
        self = error.isNoAnswer ? .timeout : .fail
    }

    var valueOrNil: T? {
        switch self {
            case .succ(let value): value
            case .fail, .timeout: nil
        }
    }

    var asResOrTimeout: ResOrTimeout<T?> {
        switch self {
            case .succ(let value): .succ(value)
            case .fail: .succ(nil)
            case .timeout: .timeout
        }
    }
}

enum ResOrTimeout<T> {
    case succ(T)
    case timeout

    var valueOrNilIfTimeout: T? {
        switch self {
            case .succ(let value): value
            case .timeout: nil
        }
    }
}

extension ResOrTimeout {
    func map<R>(_ transform: (T) -> R) -> ResOrTimeout<R> {
        switch self {
            case .succ(let value): .succ(transform(value))
            case .timeout: .timeout
        }
    }

    func flatMap<R>(_ transform: (T) -> ResOrTimeout<R>) -> ResOrTimeout<R> {
        switch self {
            case .succ(let value): transform(value)
            case .timeout: .timeout
        }
    }
}

extension ResOrTimeout<Bool> {
    func or(_ other: () -> ResOrTimeout<Bool>) -> ResOrTimeout<Bool> {
        switch self {
            case .succ(true), .timeout: self
            case .succ(false): other()
        }
    }

    func and(_ other: () -> ResOrTimeout<Bool>) -> ResOrTimeout<Bool> {
        switch self {
            case .succ(false), .timeout: self
            case .succ(true): other()
        }
    }
}

extension ResOrTimeout: Sendable where T: Sendable {}
extension ResOrTimeout: Equatable where T: Equatable {}

extension AXObserver {
    static func new(_ pid: pid_t, _ handler: AXObserverCallback) -> AXObserver? {
        var observer: AXObserver? = nil
        return unsafe AXObserverCreate(pid, handler, &observer) == .success ? observer : nil
    }
}
