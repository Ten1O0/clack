import Foundation

enum KeycapWeight: Int, CaseIterable, Codable {
    case light = -1, original = 0, thick = 1

    var title: String {
        switch self {
        case .light: "Ligeras"
        case .original: "Originales"
        case .thick: "Gruesas"
        }
    }
}

enum PlateMount: String, CaseIterable, Codable {
    case original, gasket, rigid

    var title: String {
        switch self {
        case .original: "Original"
        case .gasket: "Con juntas (gasket)"
        case .rigid: "Rígido"
        }
    }
}

struct KeyboardTuning: Codable, Equatable {
    var keycaps: KeycapWeight = .original
    var mount: PlateMount = .original
    var foam = 0.0
    var tape = false
    var stops = 0.0
    var stabilizers = 0.0

    var bodyGain: Float {
        Float(keycaps.rawValue) * 3.2 + (mount == .gasket ? 1.8 : 0)
    }

    var cavityGain: Float {
        Float(-7.5 * foam) + (mount == .rigid ? 2.2 : 0)
    }

    var edgeGain: Float {
        let mountGain = mount == .rigid ? 2.6 : mount == .gasket ? -2.5 : 0
        return Float(-Double(keycaps.rawValue) * 2.8 - foam * 4.5 + mountGain)
    }

    var tapeGain: Float { tape ? 3.5 : 0 }

    func gain(for key: SoundKey, stroke: Stroke) -> Float {
        guard !key.isClick else { return 1 }
        let mountLoss = mount == .gasket ? 1.5 : 0
        let strikeLoss = stroke == .down ? 11 * stops : 0
        let rattleLoss = key == .space || key == .enter || key == .delete ? 9 * stabilizers : 0
        return Float(pow(10, (-2.4 * foam - mountLoss - strikeLoss - rattleLoss) / 20))
    }
}
