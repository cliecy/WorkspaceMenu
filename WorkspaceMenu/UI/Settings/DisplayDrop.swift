import AppKit
import SwiftUI
import UniformTypeIdentifiers

// Drag a workspace onto a display to keep it there (§4.5, §4.10). Every drop goes through
// model.requestPin, so a drop that would drop or reorder an existing display entry asks first [R3].

/// Remembers which view started the pending pin request, so its InlineChoice shows in exactly that place,
/// and which workspace is being dragged, so drop targets can name it.
@MainActor
final class PinAnchors {
    static let shared = PinAnchors()

    private var owners: [UUID: String] = [:]
    /// The workspace being dragged with `workspaceDraggable`, if any.
    var dragging: String?

    /// Records that `anchor` asked for `request`. Only the newest request is kept.
    func claim(_ request: PinRequest, for anchor: String) {
        owners = [request.id: anchor]
    }

    func owns(_ anchor: String, _ request: PinRequest) -> Bool { owners[request.id] == anchor }

    /// True when a view shows this request inline. The status bar shows the others.
    func isAnchored(_ request: PinRequest) -> Bool { owners[request.id] != nil }

    /// Asks for a pin and, when that leaves a question pending, anchors it in the asking view.
    func requestPin(_ model: AppModel, _ workspace: String, _ choice: MonitorChoice, anchor: String, dropped: Bool = false) {
        let before = model.pinRequest?.id
        model.requestPin(workspace, choice, origin: .window, dropped: dropped)
        if let request = model.pinRequest, request.id != before, request.workspace == workspace {
            claim(request, for: anchor)
        }
    }
}

/// The question for a pending pin request, with its options and Cancel. Return picks the default option and
/// Esc cancels; nothing is written until the user picks.
struct PinChoiceView: View {
    @ObservedObject var model: AppModel
    let request: PinRequest

    var body: some View {
        let choice = model.choice(for: request)
        InlineChoice(title: choice.title, caption: choice.caption, options: choice.options,
                     defaultIndex: choice.defaultIndex) { model.resolvePin(nil) }
    }
}

extension View {
    /// Makes a display card (or a not-connected card) a drop target for workspaces. `name` is the display's
    /// name as the target label shows it. A pending question shows under the target, unless `anchor` is
    /// given: then the caller shows it where `PinAnchors.shared.owns(anchor, request)`, for example under a
    /// map whose cards have fixed positions.
    func workspaceDropTarget(model: AppModel, choice: MonitorChoice, name: String? = nil, anchor: String? = nil) -> some View {
        modifier(WorkspaceDropTarget(model: model, choice: choice, name: name ?? choice.title, sharedAnchor: anchor))
    }

    /// The "Any display" zone: dropping a workspace here removes its display pins, asking first when it has
    /// more than one entry or one that is not connected.
    func anyDisplayDropTarget(model: AppModel, anchor: String? = nil) -> some View {
        modifier(WorkspaceDropTarget(model: model, choice: MonitorChoice(patterns: [], title: L.anyDisplay, detail: ""),
                                     name: L.anyDisplay, sharedAnchor: anchor))
    }

    /// Drags a workspace by name, so drop targets can say which workspace they will keep.
    func workspaceDraggable(_ name: String) -> some View {
        onDrag {
            PinAnchors.shared.dragging = name
            return NSItemProvider(object: name as NSString)
        }
    }
}

private struct WorkspaceDropTarget: ViewModifier {
    @ObservedObject var model: AppModel
    let choice: MonitorChoice
    let name: String
    let sharedAnchor: String?
    @State private var targeted = false
    @State private var ownAnchor = UUID().uuidString

    private var anchor: String { sharedAnchor ?? ownAnchor }

    func body(content: Content) -> some View {
        VStack(alignment: .leading, spacing: DS.Space.s) {
            content
                .overlay {
                    RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous)
                        .strokeBorder(DS.text, lineWidth: 1.5)
                        .opacity(targeted ? 1 : 0)
                        .allowsHitTesting(false)
                }
                .overlay(alignment: .bottom) {
                    if targeted {
                        Text(label)
                            .font(DS.Font.caption.weight(.medium))
                            .foregroundStyle(DS.onPrimary)
                            .lineLimit(1)
                            .padding(.horizontal, DS.Space.s)
                            .frame(height: DS.Height.statusPill)
                            .background(Capsule().fill(DS.primary))
                            .padding(.bottom, DS.Space.s)
                            .allowsHitTesting(false)
                    }
                }
                .onDrop(of: [.text], delegate: PinDropDelegate(targeted: $targeted) { workspace in
                    PinAnchors.shared.dragging = nil
                    guard let workspace, !workspace.isEmpty else { return }
                    PinAnchors.shared.requestPin(model, workspace, choice, anchor: anchor, dropped: true)
                })
                .accessibilityHint(L.keepOnDisplay)
            if sharedAnchor == nil, let request = model.pinRequest, PinAnchors.shared.owns(anchor, request) {
                PinChoiceView(model: model, request: request)
                    .transition(.opacity)
            }
        }
    }

    private var label: String {
        guard let workspace = PinAnchors.shared.dragging else { return L.keepOnDisplay + ": " + name }
        if choice.patterns.isEmpty {
            return tr("Let workspace \(workspace) open on any display", "让工作区 \(workspace) 可在任意显示器上打开")
        }
        return L.keepOn(workspace, name)
    }
}

/// Accepts a dragged workspace name.
private struct PinDropDelegate: DropDelegate {
    @Binding var targeted: Bool
    let perform: (String?) -> Void

    func validateDrop(info: DropInfo) -> Bool { info.hasItemsConforming(to: [.text]) }

    func dropEntered(info: DropInfo) { withDSAnimation(DS.Motion.quick) { targeted = true } }

    func dropExited(info: DropInfo) { withDSAnimation(DS.Motion.quick) { targeted = false } }

    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }

    func performDrop(info: DropInfo) -> Bool {
        targeted = false
        guard let provider = info.itemProviders(for: [.text]).first else { return false }
        let perform = perform
        _ = provider.loadObject(ofClass: NSString.self) { object, _ in
            let name = (object as? NSString).map { String($0) }?.trimmingCharacters(in: .whitespacesAndNewlines)
            DispatchQueue.main.async { perform(name) }
        }
        return true
    }
}
