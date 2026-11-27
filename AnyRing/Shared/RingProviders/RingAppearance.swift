//
//  RingAppearance.swift
//  AnyRing
//
//  Created by Dmitriy Loktev on 30.12.2020.
//

import Foundation

struct RingAppearance: Codable, Sendable {
    var mainColor: CodableColor
    var gradient: Bool = false
    var secondaryColor: CodableColor? = nil
    var outerGlow: Bool = true
    var innerGlow: Bool = false
    // Missing in existing archives: preserve their original rendering and explicit switches.
    var glowStyle: RingGlowStyle? = nil
}
