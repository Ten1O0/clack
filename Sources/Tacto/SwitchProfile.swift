enum SwitchProfile: String, CaseIterable {
    case cream, blackInk = "blackink", holyPanda = "holypanda", boxNavy = "boxnavy"
    case topre, silentPink = "silentpink", mxBrown = "mxbrown", buckling
    case linear, tactile, clicky, deep

    var title: String {
        switch self {
        case .cream: "Clack"
        case .blackInk: "Thock"
        case .holyPanda: "Pop táctil"
        case .boxNavy: "Clic de barra"
        case .topre: "Domo suave"
        case .silentPink: "Amortiguado"
        case .mxBrown: "Táctil ligero"
        case .buckling: "Resorte clásico"
        case .linear: "Lineal suave"
        case .tactile: "Táctil seco"
        case .clicky: "Clic marcado"
        case .deep: "Grave redondo"
        }
    }

    var detail: String {
        switch self {
        case .cream: "NovelKeys Cream · lineal brillante"
        case .blackInk: "Gateron Black Ink · lineal grave"
        case .holyPanda: "Holy Panda · golpe firme y redondo"
        case .boxNavy: "Kailh BOX Navy · clic nítido"
        case .topre: "Topre · domo electrocapacitivo"
        case .silentPink: "UHK60 v2 · Silent Pink"
        case .mxBrown: "Cherry MX Brown · golpe contenido"
        case .buckling: "Buckling Spring · resonancia metálica"
        case .linear: "Deslizamiento suave y golpe corto"
        case .tactile: "Golpe firme con poca resonancia"
        case .clicky: "Clic agudo seguido de un golpe"
        case .deep: "Golpe bajo con más resonancia"
        }
    }

    var color: UInt32 {
        switch self {
        case .linear, .silentPink: 0x4C9E92
        case .tactile, .cream: 0xCB7A41
        case .clicky, .boxNavy: 0x8A70B9
        case .deep, .blackInk: 0x4C80B4
        case .holyPanda: 0xC56C78
        case .topre: 0x778E54
        case .mxBrown: 0xA8824D
        case .buckling: 0x748695
        }
    }

    var isRecorded: Bool {
        switch self {
        case .linear, .tactile, .clicky, .deep: false
        default: true
        }
    }

    var synthesis: SynthesisProfile {
        switch self {
        case .linear, .silentPink: .linear
        case .tactile, .cream, .mxBrown, .holyPanda: .tactile
        case .clicky, .boxNavy, .buckling: .clicky
        case .deep, .blackInk, .topre: .deep
        }
    }
}

enum SynthesisProfile: CaseIterable {
    case linear, tactile, clicky, deep
}
