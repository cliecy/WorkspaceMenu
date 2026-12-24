// The one part of Defi's configuration that its motion code reads, copied word for word.
// scripts/check_defi.py --upstream compares each marked block with the file it names.
import Foundation

// defi: Sources/DefiConfig/ConfigModels.swift
private extension KeyedDecodingContainer {
  func decode<T: Decodable>(_ key: Key, default fallback: T) throws -> T {
    try decodeIfPresent(T.self, forKey: key) ?? fallback
  }
}
// defi: end

// defi: Sources/DefiConfig/ConfigModels.swift
public struct AnimationConfig: Codable, Equatable, Sendable {
  public var enabled: Bool
  /// Spring stiffness for a unit mass: higher moves faster.
  public var stiffness: Double
  /// 1 is critically damped; below 1 the motion arrives sooner and overshoots slightly.
  public var dampingRatio: Double

  public init(enabled: Bool = true, stiffness: Double = 800, dampingRatio: Double = 0.9) {
    self.enabled = enabled
    self.stiffness = stiffness
    self.dampingRatio = dampingRatio
  }

  enum CodingKeys: String, CodingKey {
    case enabled
    case stiffness
    case dampingRatio = "damping_ratio"
  }

  public init(from decoder: Decoder) throws {
    let values = try decoder.container(keyedBy: CodingKeys.self)
    let d = AnimationConfig()
    enabled = try values.decode(.enabled, default: d.enabled)
    stiffness = try values.decode(.stiffness, default: d.stiffness)
    dampingRatio = try values.decode(.dampingRatio, default: d.dampingRatio)
  }
}
// defi: end
