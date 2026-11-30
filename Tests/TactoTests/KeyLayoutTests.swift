import Testing
@testable import Tacto

@Test func keyLayoutPlacesKeysByPhysicalRowAndColumn() throws {
    let a = try #require(KeyLayout.position(for: 0))      // kVK_ANSI_A
    let l = try #require(KeyLayout.position(for: 37))     // kVK_ANSI_L
    let space = try #require(KeyLayout.position(for: 49))
    #expect(a.code == "KeyA" && a.row == 3)
    #expect(a.x < 0.5 && l.x > 0.5)
    #expect(abs(space.x - 0.5) < 0.05 && space.row == 5)
    #expect(KeyLayout.position(for: 122)?.row == 0)       // F1
    #expect(KeyLayout.position(for: 18)?.code == "Digit1")
    #expect(KeyLayout.position(for: 82)?.code == "Numpad0")
    #expect(KeyLayout.position(for: 82)?.x == 1)
    #expect(KeyLayout.position(for: 60)?.code == "ShiftRight")
    #expect(KeyLayout.position(for: 0xFF) == nil)
}

@Test func appleISOKeyboardsSwapTheSectionAndGraveKeys() {
    #expect(InputState.physicalKeyCode(10, isISO: true) == 50)
    #expect(InputState.physicalKeyCode(50, isISO: true) == 10)
    #expect(InputState.physicalKeyCode(10, isISO: false) == 10)
    #expect(InputState.physicalKeyCode(0, isISO: true) == 0)
    #expect(KeyLayout.position(for: 50)?.row == 1)
    #expect(KeyLayout.position(for: 10)?.row == 4)
}

@Test func everyKeyPositionIsInRangeWithAUniqueCode() {
    var codes: Set<String> = []
    for keyCode in UInt16(0)...127 {
        guard let position = KeyLayout.position(for: keyCode) else { continue }
        #expect((0...5).contains(position.row))
        #expect((0...1).contains(position.x))
        #expect(codes.insert(position.code).inserted, "\(position.code) repeated")
    }
}
