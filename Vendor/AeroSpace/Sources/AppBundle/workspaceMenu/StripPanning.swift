import CoreGraphics

// WorkspaceMenu: a stub until claude/3.0-strip-pan is merged. Take that branch's file of this name instead.

public enum StripPanPhase: Sendable { case began, changed, ended, cancelled }

@MainActor @discardableResult
public func workspaceMenuStripPan(_ phase: StripPanPhase, translation: CGFloat, velocity: CGFloat, at pointer: CGPoint) -> Bool { false }
