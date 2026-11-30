import Carbon.HIToolbox
import Testing
@testable import Tacto

@Test func hotkeyChoicesMapToCarbonModifiers() {
    #expect(HotkeyChoice.allCases.count == 4)
    #expect(HotkeyChoice.none.carbonModifiers == 0)
    #expect(HotkeyChoice.controlOptionCommandK.carbonModifiers == UInt32(controlKey | optionKey | cmdKey))
    #expect(HotkeyChoice.controlCommandK.carbonModifiers == UInt32(controlKey | cmdKey))
    #expect(HotkeyChoice.optionCommandK.carbonModifiers == UInt32(optionKey | cmdKey))
}
