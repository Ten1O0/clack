# Paridad con Klack y sonido realista — Plan de implementación

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Dejar Clack con una base equivalente a Klack 2.2 y con sonido grabado real (sin perfiles sintéticos), lista para revisar después las mejoras propias.

**Architecture:** Los perfiles pasan de un `enum` a packs de datos (`Recordings/<id>/pack.json` + WAV) con resolución de muestra por tecla exacta → categoría → fila → genérica, usando una tabla de posición física de cada keycode. Sobre eso, el motor añade variación de tono/ganancia, estéreo posicional y modo espacial. Las funciones de paridad (reposo, atajo, salida, disparadores, estadísticas, URL) se cuelgan del `TactoController` y se configuran en una ventana de Ajustes nueva; el popover de la barra de menús queda para lo rápido.

**Tech Stack:** Swift 6 (modo de lenguaje 6, concurrencia estricta), SwiftUI `MenuBarExtra` + `Settings`, AVFAudio (`AVAudioEngine`, `AVAudioEnvironmentNode`), CoreAudio, Quartz event taps, Carbon `RegisterEventHotKey`, ServiceManagement, Swift Charts, Swift Testing. Scripts de empaquetado en Python 3.10+ con FFmpeg.

**Spec:** [01-paridad-klack-spec.md](01-paridad-klack-spec.md)

## Global Constraints

- macOS 14 o posterior; binario universal arm64 + x86_64.
- Sin dependencias externas en esta fase (nada de SPM de terceros).
- `Packaging/build-app.sh` compila `Sources/Tacto/*.swift` sin recursión: **todos los archivos Swift nuevos van directamente en `Sources/Tacto/`**.
- Textos de interfaz en español, con el mismo tono que los actuales.
- Privacidad: nunca se persiste ni se registra qué tecla se ha pulsado. Las estadísticas son contadores agregados.
- Toda grabación incluida debe tener una licencia que permita su redistribución, registrada en `Sources/Tacto/Recordings/Creditos.txt` con URL de origen y SHA-256 del archivo fuente.
- Peso de `Sources/Tacto/Recordings/` ≤ 40 MB.
- Ajustes nuevos en `UserDefaults` con valores por defecto registrados en `TactoController.init` y saneados como los actuales (`setting(_:in:fallback:)`).
- Tests: `swift test` debe pasar al final de cada tarea.
- **Commits:** ningún implementador hace `git add`, `git commit` ni `git push`. Los pasos «commit» de cada tarea significan «dejar los cambios en el árbol de trabajo». Los commits se proponen al usuario (título convencional en español, descripción de 2-3 párrafos y lista de ficheros, cada fichero en un solo commit) y solo se hacen con su aprobación explícita. **Prohibida cualquier coautoría** o mención a Claude/Anthropic en commits y PR.
- **Sin ramas:** todo se trabaja sobre `main`.

## Review Focus

1. **Perfil guardado que ya no existe** (pack renombrado o eliminado en una actualización, o perfil sintético antiguo) → Clack arranca con `cream` sin fallar. Test en la tarea 2.
2. **Ráfagas de pulsaciones** (más de 16 voces solapadas, teclas mantenidas, dos manos a la vez) con variantes de tono → no hay saturación por encima de 1.0 ni sonidos cortados de forma audible. Test en la tarea 4.
3. **Primera pulsación tras el reposo del motor** → suena (aunque tarde unos ms más) y no se pierde. Test en la tarea 9.
4. **Dispositivo de salida guardado desconectado** (AirPods guardados en la funda) → Clack vuelve a "Sistema" y sigue sonando. Test en la tarea 12.
5. **Pack seleccionado expulsado de la caché** al previsualizar varios packs seguidos → el pack seleccionado nunca se descarga. Test en la tarea 2.

---

# Fase 0 — Preparación

### Task 0: Repositorio git y línea base

**Files:**
- Modify: `.gitignore` (añadir `*.xcuserstate`, `Packaging/__pycache__/`)

- [ ] **Step 1:** `git init` y repositorio privado en GitHub (`gh repo create clack --private`).
- [ ] **Step 2:** Proponer al usuario el commit inicial y subirlo a `main` solo con su aprobación.
- [ ] **Step 3:** Run: `swift test` → Expected: `Test run with 7 tests ... passed`

---

# Fase 1 — Sonido realista

### Task 1: Posición física de cada tecla

**Files:**
- Create: `Sources/Tacto/KeyLayout.swift`
- Test: `Tests/TactoTests/KeyLayoutTests.swift`

**Interfaces:**
- Produces:
  - `struct KeyPosition: Equatable, Sendable { let code: String; let row: Int; let x: Double }`
    - `code`: nombre `KeyboardEvent.code` del navegador, que es el que usa Mechvibes (`"KeyA"`, `"Digit1"`, `"Space"`, `"ShiftLeft"`, `"MetaRight"`, `"F1"`, `"ArrowLeft"`, `"Numpad0"`, `"NumpadEnter"`…).
    - `row`: 0 = Esc y teclas de función, 1 = números, 2 = Tab/QWERTY, 3 = Caps/fila base, 4 = Shift/ZXCV, 5 = Ctrl/Opt/Cmd/Espacio/flechas. El teclado numérico y el bloque de navegación usan la fila física en la que están.
    - `x`: centro de la tecla en unidades de un ANSI de 15u, dividido entre 15 y limitado a `0...1` (G/H quedan en el centro; navegación y numérico valen 1).
  - `enum KeyLayout { static func position(for keyCode: UInt16) -> KeyPosition? }` — tabla de `kVK_*` (Carbon `HIToolbox/Events.h`) de un teclado ANSI completo, incluidos F1–F20, flechas, navegación y numérico. Las teclas ISO (`kVK_ISO_Section`) y JIS se asignan a su posición física equivalente.

- [ ] **Step 1: Escribir el test que falla**

```swift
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
```

- [ ] **Step 2:** Run: `swift test --filter keyLayout` → Expected: FAIL (`KeyLayout` no existe)
- [ ] **Step 3:** Implementar `KeyLayout.position(for:)` como un `switch` o un diccionario estático con las posiciones descritas arriba.
- [ ] **Step 4:** Run: `swift test --filter keyLayout` → Expected: PASS
- [ ] **Step 5:** `git commit -am "feat: posición física de cada tecla"` (añadir los archivos nuevos con `git add`)

---

### Task 2: Packs como datos, resolución por tecla y fin de los perfiles sintéticos

**Files:**
- Create: `Sources/Tacto/SoundPack.swift` (sustituye a `RecordedSoundLibrary.swift`, que se elimina)
- Delete: `Sources/Tacto/SwitchProfile.swift`, `Sources/Tacto/RecordedSoundLibrary.swift`
- Create: `Sources/Tacto/Recordings/<id>/pack.json` para los 8 packs actuales
- Rename (con `git mv`, sin volver a descargar): en los 7 packs de KBSim, `down-standard-<n>.wav` → `down-row<n>-0.wav` (n = 0…4, que es la fila de origen `GENERIC_R<n>`)
- Modify: `Sources/Tacto/SoundLibrary.swift` (solo queda la síntesis de clics de ratón; se elimina la de teclas y `SynthesisProfile`)
- Modify: `Sources/Tacto/InputMonitor.swift`, `Sources/Tacto/AudioPlayer.swift`, `Sources/Tacto/TactoController.swift`, `Sources/Tacto/MenuView.swift`
- Test: `Tests/TactoTests/SoundPackTests.swift`; adaptar `PlaybackTests.swift`

**Interfaces:**
- Consumes: `KeyLayout.position(for:)`, `SoundKey(keyCode:)`, `Stroke`
- Produces:
  - `pack.json`: `{"id": "cream", "title": "Clack", "detail": "NovelKeys Cream · lineal brillante", "color": "CB7A41", "credit": "KBSim · MIT", "order": 0, "releases": true}`. Los textos y colores salen de los actuales en `SwitchProfile`.
  - `struct PackInfo: Codable, Hashable, Identifiable, Sendable { let id, title, detail, color, credit: String; let order: Int; let releases: Bool }`
  - `enum PackCatalog { static let bundled: [PackInfo]; static func info(_ id: String) -> PackInfo?; static func migrate(_ saved: String?) -> String }` — `bundled` está ordenado por `order`. `migrate` hace `linear→cream`, `tactile→mxbrown`, `clicky→boxnavy`, `deep→blackink`, devuelve el id si existe y `"cream"` en cualquier otro caso.
  - `struct SoundPack { let info: PackInfo; init?(folder: URL, format: AVAudioFormat); func buffers(keyCode: UInt16, stroke: Stroke) -> [AVAudioPCMBuffer] }`
    - Archivos: `<down|up>-<nombre>-<n>.wav`, con nombre ∈ {código de `KeyPosition`, `space`, `enter`, `delete`, `modifier`, `row0`…`row5`, `standard`}.
    - Resolución: código exacto → categoría de `SoundKey` (si no es `.standard`) → `row<fila>` (si falta, la fila disponible más cercana) → `standard`. Si no hay nada, devuelve `[]`.
  - `@MainActor final class SoundBank { init(format: AVAudioFormat); var selected: String; func pack(_ id: String) -> SoundPack? }` — carga perezosa; mantiene en memoria el pack `selected` y como mucho otro más (el último previsualizado).
  - `enum InputEvent: Equatable, Sendable { case key(code: UInt16, stroke: Stroke); case click(primary: Bool, stroke: Stroke) }` — sustituye a `(SoundKey, Stroke)` en `InputMonitor.onEvent`.
  - `AudioPlayer.play(_ event: InputEvent, pack: String) -> Bool` (con `@discardableResult`).
  - `TactoController.profile: String` (id del pack; la clave `"profile"` de `UserDefaults` no cambia y se lee con `PackCatalog.migrate`).

- [ ] **Step 1: Escribir los tests que fallan**

```swift
@Test func legacyAndUnknownProfilesMigrateToRecordedPacks() {
    #expect(PackCatalog.migrate("linear") == "cream")
    #expect(PackCatalog.migrate("deep") == "blackink")
    #expect(PackCatalog.migrate("holypanda") == "holypanda")
    #expect(PackCatalog.migrate("borrado") == "cream")
    #expect(PackCatalog.migrate(nil) == "cream")
    #expect(PackCatalog.bundled.count == 8)
}

@Test func kbsimPacksResolveByCategoryThenRow() throws {
    let pack = try #require(SoundPack(folder: recordings.appending(path: "cream"), format: format))
    let q = pack.buffers(keyCode: 12, stroke: .down)       // Q, fila 2
    let a = pack.buffers(keyCode: 0, stroke: .down)        // A, fila 3
    let space = pack.buffers(keyCode: 49, stroke: .down)
    let leftShift = pack.buffers(keyCode: 56, stroke: .down)  // sin "modifier" → row4
    #expect(q.first !== a.first)
    #expect(space.first !== pack.buffers(keyCode: 6, stroke: .down).first)  // Z (fila 4)
    #expect(leftShift.first === pack.buffers(keyCode: 6, stroke: .down).first)
    #expect(!pack.buffers(keyCode: 0, stroke: .up).isEmpty)
}

@MainActor
@Test func soundBankNeverEvictsTheSelectedPack() throws {
    let bank = SoundBank(format: format)
    bank.selected = "cream"
    let selected = try #require(bank.pack("cream"))
    for id in ["topre", "blackink", "boxnavy"] { _ = bank.pack(id) }
    #expect(bank.pack("cream")?.buffers(keyCode: 0, stroke: .down).first
            === selected.buffers(keyCode: 0, stroke: .down).first)
}
```

`recordings` y `format` son helpers del archivo de test (`Bundle.module`, `Recordings`; mono a 48 kHz). En `PlaybackTests.swift`, `recordedProfilesLoad…` pasa a recorrer `PackCatalog.bundled` usando `SoundPack`, y `everyProfileHasDistinct…` se reduce a comprobar los clics sintetizados.

- [ ] **Step 2:** Run: `swift test` → Expected: FAIL de compilación (`PackCatalog`, `SoundPack` no existen)
- [ ] **Step 3:** Crear los 8 `pack.json` y renombrar los WAV con `git mv`.
- [ ] **Step 4:** Implementar `PackInfo`, `PackCatalog`, `SoundPack` y `SoundBank`; cambiar `InputMonitor` para emitir `InputEvent`, `AudioPlayer` para resolver con `SoundBank` (los clics siguen viniendo de `SoundLibrary`) y `TactoController` para usar ids de pack. En `MenuView`, una sola sección "Switches" con `PackCatalog.bundled`, `Color(hex:)` a partir de `PackInfo.color` y la vista previa de `preview` reescrita con keycodes (`4, 14, 37, 37, 31, 49, 13, 31, 15, 37, 2, 51, 36`, con los mismos retardos de ahora).
- [ ] **Step 5:** Run: `swift test` → Expected: PASS
- [ ] **Step 6:** Run: `bash Packaging/build-app.sh`, abrir `dist/Clack.app` y comprobar que cada perfil suena y que la vista previa funciona.
- [ ] **Step 7:** `git add -A && git commit -m "feat: packs de sonido como datos y resolución por tecla; fuera los perfiles sintéticos"`

---

### Task 3: Importar los packs de Mechvibes con auditoría de liberaciones

**Files:**
- Modify: `Packaging/prepare-recordings.py`
- Create: `Packaging/test_prepare_recordings.py`
- Create: `Sources/Tacto/Recordings/{mxblack,mxblue,mxbrownpbt,mxred,crystalpurple,oreo,toprepurple}/` (WAV + `pack.json`)
- Modify: `Sources/Tacto/Recordings/Creditos.txt`, `README.md`
- Test: `Tests/TactoTests/SoundPackTests.swift`

**Interfaces:**
- Consumes: el formato de la tarea 2 (`down-<code>-<n>.wav`, `pack.json`).
- Produces (Python):
  - `release_has_transient(press: array, release: array) -> bool` — divide en ventanas RMS de 1 ms; `tail` = energía media de los últimos 5 ms de `press`; `peak` = energía máxima de los primeros 40 ms de `release`. Devuelve `True` si `peak ≥ 4 · tail` **y** `peak ≥ 0.02 ·` energía máxima de `press`.
  - `import_mechvibes(repo_tarball: Path)` — packs: `cherrymx-black-pbt→mxblack`, `cherrymx-blue-pbt→mxblue`, `cherrymx-brown-pbt→mxbrownpbt`, `cherrymx-red-abs→mxred`, `eg-crystal-purple→crystalpurple`, `eg-oreo→oreo` (no importar `eg-oreo-classic`, que es el mismo archivo), `topre-purple-hybrid-pbt→toprepurple`. Cada `timing[0]` es la pulsación y `timing[1]` la liberación.
  - Regla de liberaciones: si al menos el 70 % de las teclas del pack pasan `release_has_transient`, se escribe `up-<code>-0.wav` para las que pasan y `up-standard-0…4.wav` a partir de cinco liberaciones válidas de la fila base. Si no llegan al 70 %, no se escribe ningún `up-*` y `pack.json` lleva `"releases": false`.
  - Nivel: misma calibración que KBSim (`target_rms=0.065`); deduplicación por contenido como ahora.
  - Uso: `python3 Packaging/prepare-recordings.py --kbsim kbsim.tar.gz --silent-pink silent-pink.zip --mechvibes mechvibes.tar.gz`. KBSim escribe `down-row<n>-0.wav` directamente. Al terminar imprime el peso total y sale con error si supera 40 MB.
  - Las grabaciones de Mechvibes se fijan a un commit concreto de `hainguyents13/mechvibes` (licencia MIT, `LICENSE` copiado como `LICENSE-Mechvibes.txt`), con su URL y SHA-256 en `Creditos.txt`.

- [ ] **Step 1: Escribir el test de Python que falla**

```python
class ReleaseAuditTests(unittest.TestCase):
    def test_new_transient_counts_as_release(self):
        press = burst(peak=0.6, decay_ms=8) + silence(ms=30)
        release = silence(ms=5) + burst(peak=0.15, decay_ms=5)
        self.assertTrue(release_has_transient(press, release))

    def test_decaying_tail_is_not_a_release(self):
        clip = burst(peak=0.6, decay_ms=40)
        press, release = clip[:len(clip)//2], clip[len(clip)//2:]
        self.assertFalse(release_has_transient(press, release))
```

(`burst` y `silence` son helpers del test que generan `array("f")` a 48 kHz.)

- [ ] **Step 2:** Run: `python3 -m unittest Packaging/test_prepare_recordings.py` → Expected: FAIL (`release_has_transient` no existe)
- [ ] **Step 3:** Implementar `release_has_transient`, `import_mechvibes`, la escritura de `pack.json` y la nueva CLI.
- [ ] **Step 4:** Run: `python3 -m unittest Packaging/test_prepare_recordings.py` → Expected: PASS
- [ ] **Step 5:** Descargar las fuentes (URLs y SHA-256 de `Creditos.txt`), ejecutar el script y anotar en el mensaje de commit, para cada pack, el % de liberaciones válidas y si queda `releases: false`.
- [ ] **Step 6: Test Swift de los packs nuevos**

```swift
@Test func mechvibesPacksHavePerKeyPresses() throws {
    for id in ["mxblack", "mxblue", "mxbrownpbt", "mxred", "crystalpurple", "oreo", "toprepurple"] {
        let pack = try #require(SoundPack(folder: recordings.appending(path: id), format: format))
        let a = try #require(pack.buffers(keyCode: 0, stroke: .down).first)
        let l = try #require(pack.buffers(keyCode: 37, stroke: .down).first)
        #expect(a !== l)
    }
    #expect(PackCatalog.bundled.count == 15)
    #expect(try folderSize(recordings) <= 40_000_000)
}
```

- [ ] **Step 7:** Run: `swift test` → Expected: PASS. Escuchar cada pack nuevo en la app: si alguno suena peor que su equivalente de KBSim (por ejemplo `toprepurple` frente a `topre`), se deja con `order` al final, nunca se borra sin decidirlo con el usuario.
- [ ] **Step 8:** `git add -A && git commit -m "feat: 7 packs de Mechvibes con muestras por tecla"`

---

### Task 4: Variación natural (tono, ganancia, sin repeticiones)

**Files:**
- Create: `Sources/Tacto/SampleVariants.swift`
- Modify: `Sources/Tacto/SoundPack.swift` (genera variantes al cargar), `Sources/Tacto/AudioPlayer.swift`
- Test: `Tests/TactoTests/SampleVariantsTests.swift`

**Interfaces:**
- Consumes: `SoundPack.buffers(keyCode:stroke:)`
- Produces:
  - `enum SampleVariants { static let cents: [Double] = [-20, 0, 20]; static func pitched(_ buffer: AVAudioPCMBuffer, cents: Double) -> AVAudioPCMBuffer }` — remuestreo por interpolación cúbica (factor `2^(cents/1200)`); `cents == 0` devuelve el mismo buffer.
  - `struct VariationPicker { mutating func next(count: Int, slot: String, using rng: inout some RandomNumberGenerator) -> Int }` — nunca repite el último índice del mismo `slot` cuando `count > 1`. El slot es `"\(keyCode)-\(stroke)"`.
  - `struct SeededRandom: RandomNumberGenerator { init(seed: UInt64) }` (SplitMix64). En producción, `AudioPlayer` lo siembra con la hora.
  - `AudioGraph.play(_ buffer:, key:, stroke:, gainJitterDB: Float)` — jitter uniforme en `±0.8` dB multiplicado sobre `tuning.gain(for:stroke:)`.
  - `SoundPack.buffers` devuelve cada archivo × 3 variantes de tono (sustituye a `lastSample` en `AudioPlayer`).

- [ ] **Step 1: Escribir los tests que fallan**

```swift
@Test func pitchedVariantsChangeLengthByTheCentRatio() throws {
    let buffer = try #require(SoundPack(folder: recordings.appending(path: "cream"), format: format)?
        .buffers(keyCode: 0, stroke: .down).first)
    let up = SampleVariants.pitched(buffer, cents: 20)
    let expected = Double(buffer.frameLength) / pow(2, 20.0 / 1200)
    #expect(abs(Double(up.frameLength) - expected) <= 1)
    #expect(SampleVariants.pitched(buffer, cents: 0) === buffer)
}

@Test func pickerNeverRepeatsTheSameVariantTwiceInARow() {
    var picker = VariationPicker(), rng = SeededRandom(seed: 7), last = -1
    for _ in 0..<1_000 {
        let i = picker.next(count: 3, slot: "0-down", using: &rng)
        #expect(i != last && (0..<3).contains(i)); last = i
    }
    #expect(picker.next(count: 1, slot: "x", using: &rng) == 0)
}

@MainActor
@Test func burstsOfOverlappingStrokesNeverClip() throws {
    // Review Focus 2: 40 pulsaciones solapadas a volumen máximo y con estabilizadores a 0.
    let buffers = try (0..<40).map { _ in try #require(louderPackPress()) }
    #expect(peak(try render(buffers: buffers, volume: 1)) < 1)
}
```

- [ ] **Step 2:** Run: `swift test --filter "pitched|picker|bursts"` → Expected: FAIL
- [ ] **Step 3:** Implementar `SampleVariants`, `VariationPicker` y `SeededRandom`, generar las variantes en `SoundPack.init` y aplicar el jitter en `AudioGraph.play`. Si `burstsOfOverlappingStrokesNeverClip` falla, añadir un limitador (`AVAudioUnitEffect` con `kAudioUnitSubType_PeakLimiter`) entre `eq` y `mainMixerNode`.
- [ ] **Step 4:** Run: `swift test` → Expected: PASS
- [ ] **Step 5:** `git add -A && git commit -m "feat: variación natural de tono y ganancia por pulsación"`

---

### Task 5: Estéreo posicional y audio espacial

**Files:**
- Create: `Sources/Tacto/AudioDevices.swift`
- Modify: `Sources/Tacto/AudioPlayer.swift`, `Sources/Tacto/TactoController.swift`, `Sources/Tacto/MenuView.swift`
- Test: `Tests/TactoTests/SpatialTests.swift`

**Interfaces:**
- Consumes: `KeyLayout.position(for:)` (para `x`)
- Produces:
  - `enum SpatialMode: String, CaseIterable { case automatic, always, off }` (títulos: "Automático", "Siempre", "Nunca")
  - `AudioGraph.init(format: AVAudioFormat, spatial: Bool)` — con `spatial`, las voces de teclado van a un `AVAudioEnvironmentNode` (`renderingAlgorithm = .HRTFHQ`, oyente en el origen) en lugar de al `keyboardMixer`.
  - `AudioGraph.play(..., x: Double?)` — en estéreo, `voice.pan = Float((x * 2 - 1) * stereoWidth)`; en espacial, `voice.position = AVAudio3DPoint(x: Float((x - 0.5) * 0.6), y: -0.15, z: -0.45)`. Con `x == nil` (clics), centrado.
  - `AudioGraph.setStereoWidth(_ width: Double)`
  - `enum AudioDevices { static func defaultOutput() -> AudioDeviceID?; static func isHeadphones(_ id: AudioDeviceID) -> Bool }` — `isHeadphones` es verdadero si el transporte es Bluetooth o Bluetooth LE, o si la fuente de datos es `'hdpn'`.
  - Ajustes del controlador: `stereoWidth: Double` (clave `"stereoWidth"`, `0...1`, por defecto 0.4) y `spatialMode: SpatialMode` (clave `"spatialMode"`, por defecto `.automatic`). Un cambio de modo o de dispositivo reconstruye el grafo.
  - UI (sección de ajustes de sonido): slider "Amplitud estéreo" y picker "Audio espacial".

- [ ] **Step 1: Escribir los tests que fallan**

```swift
@MainActor
@Test func stereoPanFollowsKeyPosition() throws {
    let press = try #require(packPress("cream"))
    let left = try renderStereo(press, x: 0, width: 1)
    let center = try renderStereo(press, x: 0.5, width: 1)
    let mono = try renderStereo(press, x: 0, width: 0)
    #expect(energy(left.l) > 1.5 * energy(left.r))
    #expect(abs(energy(center.l) - energy(center.r)) < 0.05 * energy(center.l))
    #expect(abs(energy(mono.l) - energy(mono.r)) < 0.05 * energy(mono.l))
}

@MainActor
@Test func spatialGraphRendersAndLocalizesLeftKeys() throws {
    let out = try renderStereo(try #require(packPress("cream")), x: 0, width: 1, spatial: true)
    #expect(peak(out.l) > 0.01 && energy(out.l) > energy(out.r))
}
```

(`renderStereo` amplía el `render` actual para devolver los dos canales.)

- [ ] **Step 2:** Run: `swift test --filter "stereoPan|spatialGraph"` → Expected: FAIL
- [ ] **Step 3:** Implementar todo lo de **Interfaces**.
- [ ] **Step 4:** Run: `swift test` → Expected: PASS. Verificación manual: con AirPods, el modo Automático activa el espacial (lo indica el log `Spatial graph on`).
- [ ] **Step 5:** `git add -A && git commit -m "feat: estéreo según la posición de la tecla y audio espacial con auriculares"`

---

### Task 6: Latencia mínima

**Files:**
- Modify: `Sources/Tacto/AudioPlayer.swift`, `Sources/Tacto/AudioDevices.swift`
- Test: `Tests/TactoTests/SpatialTests.swift` (mismo archivo de audio)

**Interfaces:**
- Produces:
  - `AudioDevices.bufferFrameRange(_ id: AudioDeviceID) -> ClosedRange<UInt32>?`
  - `enum LatencyBuffer { static let preferred: UInt32 = 256; static func clamp(_ frames: UInt32, to range: ClosedRange<UInt32>?) -> UInt32 }`
  - `AudioGraph.start()` fija `kAudioDevicePropertyBufferFrameSize` en `engine.outputNode.audioUnit` (`kAudioUnitScope_Global`) con `clamp(preferred, to: rango del dispositivo)` antes de `engine.start()`, y registra el valor leído después con `Logger`.

- [ ] **Step 1:** Test: `#expect(LatencyBuffer.clamp(256, to: 512...4096) == 512)`, `#expect(LatencyBuffer.clamp(256, to: 14...4096) == 256)`, `#expect(LatencyBuffer.clamp(256, to: nil) == 256)`
- [ ] **Step 2:** Run: `swift test --filter latency` → Expected: FAIL
- [ ] **Step 3:** Implementar.
- [ ] **Step 4:** Run: `swift test` → Expected: PASS. Manual: `log stream --predicate 'subsystem == "local.tacto.keyboard"'` muestra `Output buffer 256 frames` con los altavoces integrados.
- [ ] **Step 5:** `git commit -am "perf: búfer de salida de 256 frames"`

---

### Task 7: Grabaciones propias (clics, scroll, ding) y adiós a la síntesis

**Files:**
- Create: `Packaging/record-pack.py`, `Packaging/test_record_pack.py`, `Packaging/layouts/teclado-ansi.txt`, `Packaging/layouts/extras.txt`
- Create: `Sources/Tacto/Recordings/extras/` (`click-primary-{down,up}-<n>.wav`, `click-secondary-{down,up}-<n>.wav`, `scroll-<n>.wav`, `ding-0.wav`)
- Delete: la síntesis de `Sources/Tacto/SoundLibrary.swift` (`SoundVoice`, `Resonance`, `SampleRandom`); el archivo queda con `SoundKey` y `Stroke`
- Modify: `Sources/Tacto/AudioPlayer.swift` (los clics salen de `extras`), `Creditos.txt`, `README.md` (sección "Grabar un pack")

**Interfaces:**
- Produces:
  - `python3 Packaging/record-pack.py <grabacion.wav> <layout.txt> <carpeta-salida> [--takes 3] [--id ID --title T --detail D --color RRGGBB]`
    - `layout.txt`: un nombre por línea (código de `KeyPosition` o nombre de extra) en el orden en que se pulsa. Cada uno se pulsa `--takes` veces, con al menos 400 ms entre pulsaciones.
    - Detección: inicio = primera ventana de 1 ms cuya energía supera 8 veces el ruido de fondo (mediana del 20 % de ventanas más silenciosas); liberación = siguiente inicio entre 40 y 400 ms después. Si el número de golpes detectados no coincide con `líneas × takes`, termina con error indicando cuántos se esperaban y cuántos ha encontrado.
    - Escribe `down-<nombre>-<n>.wav` / `up-<nombre>-<n>.wav` (mono, 48 kHz, 16 bits, con el mismo `trim` y la misma calibración que `prepare-recordings.py`, importados de ese módulo) y `pack.json`.
  - `SoundBank.extras: ExtrasPack?` (`nil` si falta la carpeta `extras`; hasta que exista, los clics no suenan) con `func clicks(primary: Bool, stroke: Stroke) -> [AVAudioPCMBuffer]`, `var scroll: [AVAudioPCMBuffer]` y `var ding: AVAudioPCMBuffer?`

- [ ] **Step 1: Test de Python que falla** — `test_detects_press_and_release_pairs` (señal sintética con 6 golpes y su liberación a 120 ms → 6 pares) y `test_count_mismatch_is_an_error` (5 golpes con un layout de 2 líneas × 3 tomas → `SystemExit` con "esperaba 6, encontré 5").
- [ ] **Step 2:** Run: `python3 -m unittest Packaging/test_record_pack.py` → Expected: FAIL
- [ ] **Step 3:** Implementar `record-pack.py`.
- [ ] **Step 4:** Run: `python3 -m unittest Packaging/test_record_pack.py` → Expected: PASS
- [ ] **Step 5: Obtener los extras (requiere al usuario).** Opción A: grabar un ratón real, la rueda de scroll y una campana de máquina de escribir siguiendo `layouts/extras.txt` (micrófono a unos 30 cm, habitación silenciosa, WAV de 48 kHz). Opción B: grabaciones CC0 de freesound.org; en `Creditos.txt` se apunta la URL de cada una y que su licencia es CC0. Generar `Recordings/extras/` con el script.
- [ ] **Step 6:** Cambiar `AudioPlayer` para usar `extras` en los clics, borrar la síntesis y sustituir el test de clics sintetizados por:

```swift
@Test func extrasProvideRecordedClicksScrollAndDing() throws {
    let extras = try #require(SoundBank(format: format).extras)
    #expect(!extras.clicks(primary: true, stroke: .down).isEmpty)
    #expect(!extras.clicks(primary: false, stroke: .up).isEmpty)
    #expect(!extras.scroll.isEmpty && extras.ding != nil)
}
```

- [ ] **Step 7:** Run: `swift test` → Expected: PASS
- [ ] **Step 8:** `git add -A && git commit -m "feat: clics, scroll y ding grabados; elimina la síntesis"`

---

# Fase 2 — Paridad funcional

### Task 8: Ventana de Ajustes

**Files:**
- Create: `Sources/Tacto/SettingsView.swift`
- Modify: `Sources/Tacto/TactoApp.swift`, `Sources/Tacto/MenuView.swift`

**Interfaces:**
- Produces:
  - Escena `Settings { SettingsView(model: delegate.controller) }` con `TabView` y cuatro pestañas: **General** (`gearshape`), **Sonido** (`slider.horizontal.3`), **Suspensión** (`moon.zzz`) y **Estadísticas** (`chart.bar`). Las tareas siguientes añaden sus controles a estas pestañas.
  - La pestaña Sonido contiene lo que ahora es `soundControls`. El popover mantiene volumen, lista de switches y un `SettingsLink` "Ajustes…" (⌘,) en el pie, y pierde el picker de vistas Perfiles/Ajustes de sonido.
  - Al abrir Ajustes se llama a `NSApp.activate()` para que la ventana pase delante (la app es `LSUIElement`).

- [ ] **Step 1:** Implementar.
- [ ] **Step 2:** Run: `swift test` → Expected: PASS (sin tests nuevos: tarea solo de UI)
- [ ] **Step 3:** Manual: `bash Packaging/build-app.sh`, abrir la app, pulsar "Ajustes…": la ventana sale delante con las 4 pestañas y la pestaña Sonido cambia el sonido igual que antes.
- [ ] **Step 4:** `git add -A && git commit -m "feat: ventana de Ajustes"`

---

### Task 9: Reposo del motor de audio

**Files:**
- Modify: `Sources/Tacto/AudioPlayer.swift`, `Sources/Tacto/TactoController.swift`
- Test: `Tests/TactoTests/IdleTests.swift`

**Interfaces:**
- Produces:
  - `AudioPlayer.init(idleTimeout: TimeInterval = 30, now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime })`
  - `AudioPlayer.sleepIfIdle()` — si pasaron más de `idleTimeout` segundos desde el último `play` y no hay vista previa, descarta el grafo y el observador de dispositivo. El siguiente `play` lo reconstruye (con `runningGraph()`).
  - `AudioPlayer.isAwake: Bool` (hay un grafo en marcha)
  - `TactoController.refreshInput()` deja de llamar a `audio.prepare()` al pasar a `.listening`. El temporizador de 3 s llama a `audio.sleepIfIdle()`.

- [ ] **Step 1: Escribir el test que falla** (se salta si el Mac no tiene salida de audio)

```swift
@MainActor
@Test(.enabled(if: AudioDevices.defaultOutput() != nil))
func engineSleepsWhenIdleAndWakesOnTheNextStroke() {
    var clock = 0.0
    let player = AudioPlayer(idleTimeout: 30, now: { clock })
    #expect(player.play(.key(code: 0, stroke: .down), pack: "cream"))
    clock = 29; player.sleepIfIdle(); #expect(player.isAwake)
    clock = 31; player.sleepIfIdle(); #expect(!player.isAwake)
    #expect(player.play(.key(code: 0, stroke: .down), pack: "cream"))   // Review Focus 3
    #expect(player.isAwake)
}
```

- [ ] **Step 2:** Run: `swift test --filter engineSleeps` → Expected: FAIL
- [ ] **Step 3:** Implementar.
- [ ] **Step 4:** Run: `swift test` → Expected: PASS
- [ ] **Step 5:** Manual: con la app abierta, escribir algo y esperar 35 s. `pmset -g assertions | grep -i audio` no debe mostrar ninguna aserción de `coreaudiod` atribuible a Clack.
- [ ] **Step 6:** `git commit -am "perf: el motor de audio reposa tras 30 s sin pulsaciones"`

---

### Task 10: Ignorar entradas sintéticas y modificadores opcionales

**Files:**
- Create: `Sources/Tacto/PlaybackGate.swift`
- Modify: `Sources/Tacto/InputMonitor.swift`, `Sources/Tacto/TactoController.swift`, `Sources/Tacto/SettingsView.swift` (General)
- Test: `Tests/TactoTests/PlaybackGateTests.swift`

**Interfaces:**
- Produces:
  - `InputMonitor.ignoresSynthetic: Bool` — si está activo, en `handle` se descartan los eventos de teclado y ratón cuyo `eventSourceStateID` no sea `CGEventSourceStateID.hidSystemState.rawValue`.
  - `enum InputFilter { static func isSynthetic(sourceStateID: Int64) -> Bool }`
  - `struct PlaybackGate { var modifierSounds = true; func allows(_ event: InputEvent) -> Bool }` — descarta `.key` cuyo `SoundKey(keyCode:)` es `.modifier` si `modifierSounds` está desactivado.
  - Ajustes: `ignoreSynthetic` (clave `"ignoreSynthetic"`, por defecto `true`) y `modifierSounds` (clave `"modifierSounds"`, por defecto `true`). UI: "Ignorar pulsaciones simuladas por otras apps" y "Sonido en teclas modificadoras".

- [ ] **Step 1:** Tests: `InputFilter.isSynthetic(sourceStateID: 1) == false`, `isSynthetic(sourceStateID: 0) == true`, `isSynthetic(sourceStateID: -1) == true`; `PlaybackGate(modifierSounds: false).allows(.key(code: 56, stroke: .down)) == false`, `allows(.key(code: 0, stroke: .down)) == true` y `allows(.click(primary: true, stroke: .down)) == true`.
- [ ] **Step 2:** Run: `swift test --filter "InputFilter|PlaybackGate"` → Expected: FAIL
- [ ] **Step 3:** Implementar.
- [ ] **Step 4:** Run: `swift test` → Expected: PASS. Manual: con el filtro activo, `osascript -e 'tell application "System Events" to keystroke "hola"'` no suena; al desactivarlo, sí.
- [ ] **Step 5:** `git add -A && git commit -m "feat: ignora pulsaciones sintéticas y hace opcionales los modificadores"`

---

### Task 11: Atajo global y abrir al iniciar sesión

**Files:**
- Create: `Sources/Tacto/GlobalHotkey.swift`, `Sources/Tacto/LoginItem.swift`
- Modify: `Sources/Tacto/TactoController.swift`, `Sources/Tacto/SettingsView.swift` (General)
- Test: `Tests/TactoTests/HotkeyTests.swift`

**Interfaces:**
- Produces:
  - `enum HotkeyChoice: String, CaseIterable { case none, controlOptionCommandK, controlCommandK, optionCommandK }` con `var title: String` ("Ninguno", "⌃⌥⌘K", "⌃⌘K", "⌥⌘K") y `var carbonModifiers: UInt32` (`controlKey | optionKey | cmdKey`…). La tecla es siempre `kVK_ANSI_K` (40).
  - `@MainActor final class GlobalHotkey { var onPress: (() -> Void)?; func register(_ choice: HotkeyChoice) -> Bool; func unregister() }` — usa `RegisterEventHotKey` + `InstallEventHandler`. Devuelve `false` si el sistema rechaza el atajo.
  - `enum LoginItem { static var isEnabled: Bool; static var needsApproval: Bool; static func set(_ enabled: Bool) throws; static func openSettings() }` sobre `SMAppService.mainApp`.
  - Controlador: `hotkey: HotkeyChoice` (clave `"hotkey"`, por defecto `.none`) y `hotkeyUnavailable: Bool`. El atajo alterna `enabled`.
  - UI: picker "Atajo para activar/desactivar" con el aviso "Ese atajo lo usa otra app" cuando falla; toggle "Abrir Clack al iniciar sesión", con "Apruébalo en Ajustes del Sistema → General → Ítems de inicio" y un botón cuando `needsApproval`.

- [ ] **Step 1:** Tests: `HotkeyChoice.controlOptionCommandK.carbonModifiers == UInt32(controlKey | optionKey | cmdKey)`, `HotkeyChoice.none.carbonModifiers == 0` y `HotkeyChoice.allCases.count == 4`.
- [ ] **Step 2:** Run: `swift test --filter Hotkey` → Expected: FAIL
- [ ] **Step 3:** Implementar.
- [ ] **Step 4:** Run: `swift test` → Expected: PASS. Manual con la app empaquetada: ⌃⌥⌘K alterna el estado; el toggle de inicio de sesión aparece en Ajustes del Sistema → Ítems de inicio.
- [ ] **Step 5:** `git add -A && git commit -m "feat: atajo global y apertura al iniciar sesión"`

---

### Task 12: Elegir la salida de audio

**Files:**
- Modify: `Sources/Tacto/AudioDevices.swift`, `Sources/Tacto/AudioPlayer.swift`, `Sources/Tacto/TactoController.swift`, `Sources/Tacto/SettingsView.swift` (Sonido)
- Test: `Tests/TactoTests/AudioDevicesTests.swift`

**Interfaces:**
- Consumes: `AudioDevices.defaultOutput()`, `isHeadphones(_:)` (tarea 5)
- Produces:
  - `struct OutputDevice: Identifiable, Hashable, Sendable { let id: AudioDeviceID; let uid: String; let name: String }`
  - `AudioDevices.outputs() -> [OutputDevice]` (dispositivos con canales de salida)
  - `AudioDevices.resolve(uid: String?, in: [OutputDevice]) -> OutputDevice?` — `nil` si `uid` es `nil` o ya no está en la lista (significa "Sistema").
  - `AudioGraph.start(device: AudioDeviceID?)` — si no es `nil`, fija `kAudioOutputUnitProperty_CurrentDevice` en `engine.outputNode.audioUnit` antes de arrancar.
  - `AudioPlayer` escucha `kAudioHardwarePropertyDevices` además del dispositivo por defecto y reconstruye el grafo cuando cambia la lista.
  - Controlador: `outputDeviceUID: String?` (clave `"outputDeviceUID"`). UI: picker "Salida" con "Sistema" + `outputs()`.

- [ ] **Step 1:** Tests de `resolve`: `uid` presente → ese dispositivo; `uid` ausente → `nil` (Review Focus 4); `uid == nil` → `nil`.
- [ ] **Step 2:** Run: `swift test --filter resolve` → Expected: FAIL
- [ ] **Step 3:** Implementar.
- [ ] **Step 4:** Run: `swift test` → Expected: PASS. Manual: elegir los altavoces integrados con los auriculares conectados → Clack suena por los altavoces y la música por los auriculares. Desconectar el dispositivo elegido → vuelve a "Sistema" sin cortes.
- [ ] **Step 5:** `git commit -am "feat: salida de audio seleccionable"`

---

### Task 13: Suspensión automática

**Files:**
- Create: `Sources/Tacto/SleepTriggers.swift`
- Modify: `Sources/Tacto/TactoController.swift`, `Sources/Tacto/MenuView.swift` (texto de estado), `Sources/Tacto/SettingsView.swift` (Suspensión), `Packaging/Info.plist` (solo si Focus lo exige)
- Test: `Tests/TactoTests/SleepTriggersTests.swift`

**Interfaces:**
- Produces:
  - `enum PauseReason: Hashable, Sendable { case systemSleep, sessionInactive, excludedApp(String), fullScreen, microphoneInUse, systemMuted, focus }` con `var title: String` ("reposo", "sesión inactiva", "<nombre de la app>", "pantalla completa", "micrófono en uso", "sonido del Mac silenciado", "modo Concentración").
  - `struct TriggerSettings: Codable, Equatable { var excludedApps: [String] = []; var fullScreen = false; var microphone = false; var muted = true; var focus = false }` (clave `"sleepTriggers"`)
  - `struct TriggerSnapshot { var frontmostBundleID: String?; var frontmostName: String?; var frontmostIsFullScreen: Bool; var microphoneInUse: Bool; var outputMuted: Bool; var focused: Bool }`
  - `enum SleepTriggers { static func reasons(_ s: TriggerSnapshot, settings: TriggerSettings) -> Set<PauseReason>; static func isFullScreen(windows: [CGRect], screen: CGRect) -> Bool }` — una ventana cubre la pantalla si su rectángulo contiene `screen` con 1 pt de tolerancia.
  - `@MainActor final class TriggerMonitor { var onChange: ((TriggerSnapshot) -> Void)?; func start(); func stop() }`. Fuentes:
    - App activa: `NSWorkspace.didActivateApplicationNotification`.
    - Pantalla completa: `CGWindowListCopyWindowInfo(.optionOnScreenOnly)`, ventanas de capa 0 del PID activo, comprobado al activar una app y en cada tic del temporizador de 3 s.
    - Micrófono: listener de `kAudioDevicePropertyDeviceIsRunningSomewhere` en la entrada por defecto.
    - Silencio: `kAudioDevicePropertyMute` o volumen `0` en la salida por defecto.
    - Focus: `INFocusStatusCenter`. **Si con firma ad hoc exige un entitlement que no podemos tener, se deja el toggle oculto, se apunta en la spec que pasa a la fase 3 y la tarea sigue con el resto.**
  - Controlador: `pauseReasons: Set<PauseReason>` (que absorbe los actuales `awake` y `sessionActive` como `.systemSleep` y `.sessionInactive`). Con razones activas no se reproduce (el monitor sigue escuchando salvo en reposo o sesión inactiva, como ahora). El estado muestra "En pausa · <motivo>".
  - UI (Suspensión): lista de apps excluidas con "+" (`NSOpenPanel` sobre `/Applications`) y "−", y toggles "En apps a pantalla completa", "Mientras el micrófono está en uso", "Cuando el Mac está silenciado" y "Con un modo de Concentración".

- [ ] **Step 1:** Tests de `reasons`: app excluida en primer plano → `[.excludedApp("Zoom")]`; micrófono en uso con el disparador desactivado → `[]`; silenciado + pantalla completa con ambos activos → dos razones. Tests de `isFullScreen`: ventana igual a la pantalla → `true`; ventana 1440×860 en pantalla 1440×900 → `false`; sin ventanas → `false`.
- [ ] **Step 2:** Run: `swift test --filter SleepTriggers` → Expected: FAIL
- [ ] **Step 3:** Implementar.
- [ ] **Step 4:** Run: `swift test` → Expected: PASS. Manual: excluir Terminal → al escribir en Terminal no suena y el estado muestra "En pausa · Terminal"; silenciar el Mac → "En pausa · sonido del Mac silenciado".
- [ ] **Step 5:** `git add -A && git commit -m "feat: suspensión automática por app, pantalla completa, micrófono, silencio y Concentración"`

---

### Task 14: Ding en Retorno y sonidos de scroll

**Files:**
- Modify: `Sources/Tacto/InputMonitor.swift`, `Sources/Tacto/AudioPlayer.swift`, `Sources/Tacto/TactoController.swift`, `Sources/Tacto/SettingsView.swift` (General)
- Test: `Tests/TactoTests/ScrollTickerTests.swift`

**Interfaces:**
- Consumes: `SoundBank.extras` (tarea 7)
- Produces:
  - `InputEvent.scroll` (caso nuevo)
  - `struct ScrollTicker { mutating func feed(deltaPoints: Double, momentum: Bool, at time: TimeInterval) -> Bool }` — acumula `|delta|` y emite un tick cuando el acumulado llega a 12 pt y han pasado al menos 35 ms desde el anterior (al emitir, resta 12). Ignora los eventos de inercia (`momentum == true`).
  - `InputMonitor.start(clicks: Bool, scroll: Bool)` — añade `.scrollWheel` a la máscara si `scroll` está activo. Lee `.scrollWheelEventPointDeltaAxis1` y `.scrollWheelEventMomentumPhase`. Después de crear el tap, la comprobación `hasKeyboardEvents()` sigue igual.
  - `AudioPlayer.playDing()` (a −6 dB) y la reproducción de `.scroll` con `extras.scroll` sin pan.
  - Ajustes: `returnDing` (clave `"returnDing"`, por defecto `false`) y `scrollSounds` (clave `"scrollSounds"`, por defecto `false`). El ding suena con `.key(code: 36 o 76, stroke: .down)` además del sonido del switch. UI: "Campanilla al pulsar Retorno" y "Sonido al desplazar".

- [ ] **Step 1:** Tests de `ScrollTicker`: 12 eventos de 1 pt separados 10 ms → 1 tick; 2 eventos de 24 pt separados 10 ms → 1 tick (el segundo cae dentro de 35 ms); eventos de inercia de 50 pt → 0 ticks; 3 eventos de 12 pt separados 40 ms → 3 ticks.
- [ ] **Step 2:** Run: `swift test --filter ScrollTicker` → Expected: FAIL
- [ ] **Step 3:** Implementar.
- [ ] **Step 4:** Run: `swift test` → Expected: PASS. Manual: con el scroll activado, el teclado sigue sonando (si deja de sonar, es el problema de Quartz descrito en `InputMonitor.hasKeyboardEvents`: probar un segundo tap solo para scroll).
- [ ] **Step 5:** `git add -A && git commit -m "feat: campanilla en Retorno y sonidos de scroll"`

---

### Task 15: Estadísticas

**Files:**
- Create: `Sources/Tacto/StatsStore.swift`, `Sources/Tacto/StatsView.swift`
- Modify: `Sources/Tacto/TactoController.swift`, `Sources/Tacto/SettingsView.swift` (Estadísticas), `Sources/Tacto/MenuView.swift`
- Test: `Tests/TactoTests/StatsStoreTests.swift`

**Interfaces:**
- Produces:
  - `enum StatKind { case key, click, ding, scroll }`
  - `struct DayStats: Codable, Equatable { var keys = 0, clicks = 0, dings = 0, scrolls = 0; var byPack: [String: Int] = [:] }` (`byPack` cuenta solo pulsaciones de tecla)
  - `@MainActor final class StatsStore { init(url: URL, now: @escaping () -> Date = Date.init, calendar: Calendar = .current); func record(_ kind: StatKind, pack: String?); var today: DayStats { get }; func lastDays(_ n: Int) -> [(day: Date, stats: DayStats)]; var total: DayStats { get }; var favoritePack: String? { get }; func flush() throws }`
    - Archivo: `~/Library/Application Support/Clack/stats.json` con `{"days": {"2026-11-30": DayStats}}`; guarda 90 días.
    - Solo cuenta los `.down` de teclas y clics. El controlador llama a `flush()` cada 30 s y en `stop()`.
  - UI: en la pestaña Estadísticas, "Hoy", "Total", gráfico de barras de 7 días con Swift Charts y "Switch favorito"; en el popover, bajo el título, "Hoy: 12.340 pulsaciones" cuando el estado es Activo.

- [ ] **Step 1: Escribir el test que falla**

```swift
@MainActor
@Test func statsAggregatePerDayAndNeverStoreKeys() throws {
    var now = date("2026-11-30T23:59:00")
    let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    let store = StatsStore(url: url, now: { now })
    store.record(.key, pack: "cream"); store.record(.key, pack: "cream"); store.record(.click, pack: nil)
    #expect(store.today == DayStats(keys: 2, clicks: 1, byPack: ["cream": 2]))
    now = date("2026-12-01T00:01:00")
    store.record(.key, pack: "topre")
    #expect(store.today.keys == 1 && store.total.keys == 3 && store.favoritePack == "cream")
    try store.flush()
    let json = try String(contentsOf: url, encoding: .utf8)
    #expect(!json.contains("keyCode") && StatsStore(url: url, now: { now }).total.keys == 3)
    now = date("2027-03-15T10:00:00"); store.record(.key, pack: "cream")
    #expect(store.lastDays(200).count <= 90)
}
```

- [ ] **Step 2:** Run: `swift test --filter stats` → Expected: FAIL
- [ ] **Step 3:** Implementar.
- [ ] **Step 4:** Run: `swift test` → Expected: PASS
- [ ] **Step 5:** `git add -A && git commit -m "feat: estadísticas diarias agregadas"`

---

### Task 16: Afinado por perfil

**Files:**
- Modify: `Sources/Tacto/TactoController.swift`, `Sources/Tacto/SettingsView.swift` (Sonido)
- Test: `Tests/TactoTests/TuningTests.swift`

**Interfaces:**
- Produces:
  - Controlador: `tuningByPack: [String: KeyboardTuning]` (clave `"keyboardTuningByPack"`). `tuning` pasa a ser una propiedad calculada (lee y escribe la entrada del perfil actual; si no hay, devuelve `KeyboardTuning()`). `applyTuningToAllPacks()`.
  - Migración: si existe la clave antigua `"keyboardTuning"` y no la nueva, ese valor se copia a todos los packs de `PackCatalog.bundled` y se borra la clave antigua.
  - `bass`, `treble` y `volume` siguen siendo globales.
  - UI: el pie "Ajustes de teclado compartidos" pasa a "Afinado de <perfil>", con los botones "Aplicar a todos" y "Restablecer".

- [ ] **Step 1:** Tests (con `UserDefaults(suiteName: UUID().uuidString)!`): cambiar `foam` en `cream`, cambiar a `topre` → `tuning == KeyboardTuning()`; volver a `cream` → `foam` se conserva; `applyTuningToAllPacks()` → `topre` tiene el mismo afinado; con la clave antigua guardada con `foam: 0.5`, un controlador nuevo → todos los packs tienen `foam == 0.5` y la clave antigua ya no existe.
- [ ] **Step 2:** Run: `swift test --filter Tuning` → Expected: FAIL
- [ ] **Step 3:** Implementar.
- [ ] **Step 4:** Run: `swift test` → Expected: PASS
- [ ] **Step 5:** `git commit -am "feat: afinado independiente por perfil"`

---

### Task 17: Barra de menús: presets de volumen, icono atenuado y háptica

**Files:**
- Modify: `Sources/Tacto/MenuView.swift`, `Sources/Tacto/TactoApp.swift`
- Test: `Tests/TactoTests/VolumePresetTests.swift`

**Interfaces:**
- Produces:
  - `enum VolumePreset: CaseIterable { case soft, balanced, loud }` con `var value: Double` (0.3 / 0.6 / 0.9), `var title: String` ("Suave", "Equilibrado", "Alto") y `static func matching(_ volume: Double) -> VolumePreset?` (tolerancia de 0.005).
  - Popover: botones segmentados de presets sobre el slider (el que coincide queda marcado). El slider da háptica `.alignment` al cruzar 0 %, 50 % y 100 % (`NSHapticFeedbackManager`).
  - Icono: `keyboard` al 100 % si está activo, al 40 % de opacidad (`NSImage` plantilla con alpha) si está desactivado o en pausa, y `keyboard.badge.ellipsis` si falta el permiso.

- [ ] **Step 1:** Tests: `VolumePreset.matching(0.6) == .balanced`, `matching(0.604) == .balanced`, `matching(0.62) == nil` y `VolumePreset.loud.value == 0.9`.
- [ ] **Step 2:** Run: `swift test --filter VolumePreset` → Expected: FAIL
- [ ] **Step 3:** Implementar.
- [ ] **Step 4:** Run: `swift test` → Expected: PASS. Manual: los presets mueven el slider; el icono se atenúa al desactivar.
- [ ] **Step 5:** `git commit -am "feat: presets de volumen, icono atenuado y háptica"`

---

### Task 18: Control por URL `clack://`

**Files:**
- Create: `Sources/Tacto/URLCommand.swift`
- Modify: `Sources/Tacto/TactoApp.swift` (`application(_:open:)` en `TactoDelegate`), `Packaging/Info.plist` (`CFBundleURLTypes` con el esquema `clack`), `README.md` (sección "Automatizar")
- Test: `Tests/TactoTests/URLCommandTests.swift`

**Interfaces:**
- Produces:
  - `enum URLCommand: Equatable { case on, off, toggle, profile(String), volume(Double); static func parse(_ url: URL) -> URLCommand? }`
    - Rutas: `clack://on`, `clack://off`, `clack://toggle`, `clack://profile/<id>` (solo ids de `PackCatalog.bundled`) y `clack://volume/<0-100>` (limitado a ese rango y convertido a `0...1`).
  - `TactoController.perform(_ command: URLCommand)`

- [ ] **Step 1:** Tests: `parse("clack://toggle") == .toggle`, `parse("clack://volume/150") == .volume(1)`, `parse("clack://volume/abc") == nil`, `parse("clack://profile/topre") == .profile("topre")`, `parse("clack://profile/nope") == nil` y `parse("https://toggle") == nil`.
- [ ] **Step 2:** Run: `swift test --filter URLCommand` → Expected: FAIL
- [ ] **Step 3:** Implementar.
- [ ] **Step 4:** Run: `swift test` → Expected: PASS. Manual con la app empaquetada: `open clack://toggle` alterna el estado; `open clack://volume/30` pone el volumen al 30 %.
- [ ] **Step 5:** `git add -A && git commit -m "feat: control por URL clack://"`

---

### Task 19: Bienvenida en el primer arranque

**Files:**
- Create: `Sources/Tacto/WelcomeView.swift`
- Modify: `Sources/Tacto/TactoApp.swift` (escena `Window("Bienvenida a Clack", id: "welcome")`), `Sources/Tacto/TactoController.swift`, `Sources/Tacto/SettingsView.swift` (General: botón "Mostrar bienvenida")

**Interfaces:**
- Produces:
  - Tres pasos con "Siguiente" y "Atrás": **1. Permiso** (estado en vivo de `inputStatus`, con los botones "Solicitar permiso" y "Abrir Ajustes" de siempre); **2. Elige tu switch** (los 6 primeros de `PackCatalog.bundled` con vista previa); **3. Atajo y arranque** (los controles de la tarea 11). El botón final "Empezar" guarda `welcomeShown = true`.
  - `TactoController.shouldShowWelcome: Bool` (clave `"welcomeShown"`). En `applicationDidFinishLaunching`, si es `true`, se abre la ventana y se llama a `NSApp.activate()`.

- [ ] **Step 1:** Implementar.
- [ ] **Step 2:** Run: `swift test` → Expected: PASS
- [ ] **Step 3:** Manual: `defaults delete local.tacto.keyboard welcomeShown`, abrir la app → aparece la bienvenida; completarla → no vuelve a salir al reabrir.
- [ ] **Step 4:** `git add -A && git commit -m "feat: bienvenida en el primer arranque"`

---

# Fase 3 — Distribución (pendiente de decisión, no detallada)

Requiere saber si hay cuenta de Apple Developer. Incluye: firma Developer ID y notarización en `build-app.sh`, Sparkle (obliga a pasar de `swiftc` a `swift build` o Xcode), nombre y bundle ID definitivos (cambiarlo obliga a volver a conceder el permiso), y el disparador de Focus si la tarea 13 lo pospuso. Se planifica junto con la revisión de mejoras.

## Verificación final de las fases 1 y 2

- [ ] `swift test` → todos los tests pasan.
- [ ] `python3 -m unittest discover Packaging` → pasan.
- [ ] `bash Packaging/build-app.sh` → genera `dist/Clack.app` firmado, de tamaño menor de 50 MB.
- [ ] Prueba manual de 10 minutos escribiendo con 3 packs distintos, con altavoces y con AirPods: sin cortes, sin la misma muestra repetida de forma audible y con el estéreo siguiendo la posición de la tecla.

## Registro

### Fase 1 — hecha el 2026-11-30 (pendiente de la escucha del usuario)

Tareas 1–4 implementadas y revisadas por un revisor independiente; tareas 5–7 solo implementadas, por decisión del usuario. Al cierre: 27 tests de Swift y 22 de Python en verde, `build-app.sh` correcto, `Recordings/` de 8,1 MB.

Cambios respecto al diseño:

- **Tarea 1:** en teclados ISO de Apple, macOS intercambia los keycodes 10 y 50 (º y `<`). La tabla guarda el significado físico y `InputMonitor` los intercambia al capturar según `KBGetLayoutType`.
- **Tarea 2:** las teclas sin posición conocida (Mission Control, Launchpad…) usan la fila más cercana a la 0. `SoundBank` precarga el pack seleccionado y recuerda los que fallan al cargar.
- **Tarea 3:** solo Oreo (100 %) y Topre Purple (88 %) superan la auditoría de liberaciones. Cherry MX Black/Blue/Brown PBT/Red y Crystal Purple quedan sin sonido al soltar (en la fuente no existe); el usuario decidió mantenerlos al final de la lista, con «sin sonido al soltar» en la descripción. Los cortes empiezan 25 ms antes de lo que marca Mechvibes (en Oreo la marca llega tarde). El importador acepta solo nombres de `KeyLayout`, verifica el SHA-256 de las fuentes y escribe cada pack de forma atómica.
- **Tarea 4:** hizo falta el limitador de picos (sin él, 40 pulsaciones solapadas llegaban a 5,5). El volumen se aplica antes del limitador.
- **Tarea 5:** el modo espacial lleva un ajuste de −0,8 dB para igualar su nivel al estéreo (±1,5 dB en todos los packs).
- **Tarea 6:** ataque del limitador a 1 ms (añade 1 ms de latencia en vez de 2). Búfer comprobado a 256 frames en el hardware del usuario. El control de amplitud estéreo se desactiva con el audio espacial activo.
- **Tarea 7:** dividida en 7a (herramienta y grabaciones) y 7b (integración). Extras CC0: clics y scroll de Freesound 565202 (khenshom, vista previa HQ con pérdida) y campanilla de Wikimedia Commons (_stubb, WAV sin pérdida). La grabación del ratón no indica qué clic es cada botón: el más suave se usa como izquierdo.

Pendiente y limitaciones conocidas:

- Escucha del usuario: los 15 packs, los clics y el modo espacial con AirPods.
- En Macs Intel con auriculares de cable, el modo espacial automático puede no activarse hasta el siguiente cambio de dispositivo (se trata en la tarea 12).
- El estado «espacial activo» del menú solo se actualiza cuando arranca el motor de audio.
- Al robar una voz (más de 16 sonidos a la vez) el sonido anterior se corta en seco.

### Fase 2 — reparto y mitad de Claude (hecha el 2026-11-30)

El usuario repartió la fase 2 entre dos sesiones que trabajan a la vez en el mismo árbol: Codex hace las tareas 8, 11, 15, 17, 18 y 19 (interfaz y carcasa de la app) y Claude las 9, 10, 12, 13, 14 y 16 (audio, entrada y controlador), cada una con sus ficheros. El contrato entre ambas mitades está en el código: `TactoController.onPlayed` (aviso de sonido reproducido, sin la tecla), `TactoController.pauseSummary` (motivo de la pausa automática) y las secciones de Ajustes de `SettingsSections.swift`. Antes de empezar se añadió `Packaging/create-signing-identity.sh`: una identidad de firma local estable («Clack Local») que hace que macOS conserve el permiso de monitorización entre compilaciones (comprobado).

Cambios respecto al diseño en las tareas de Claude:

- **Sin `@State` en las vistas:** con solo las Command Line Tools no está el plugin de macros de SwiftUI.
- **Tarea 16:** el afinado sin cambios no se guarda (un pack sin entrada usa el afinado por defecto). Los valores guardados se sanean al cargar.
- **Tarea 12:** un dispositivo guardado que se desconecta se conserva y Clack vuelve a él al reconectarse; mientras tanto usa la salida del sistema. Se escucha la fuente de datos del dispositivo en uso, así que el audio espacial automático detecta los auriculares de cable en Macs Intel (pendiente de la fase 1).
- **Tarea 9:** al empezar a escuchar solo se cargan las muestras; el motor arranca con el primer sonido. Un cambio de dispositivo no despierta un motor dormido.
- **Tarea 10:** se consideran físicos los eventos con estado de origen `hidSystemState`. Falta comprobarlo a mano con `osascript`.
- **Tarea 14:** clics y scroll van en un tap propio, separado del teclado, para que el fallo conocido de Quartz con eventos de ratón no pueda dejar mudo el teclado. La campanilla tiene una voz propia (−6 dB) para que los clics no la corten.
- **Tarea 13:** los disparadores solo bloquean la reproducción; el monitor sigue escuchando. «Silenciado» mira la salida del sistema (silencio o volumen 0). Concentración solo se puede activar si `Info.plist` tiene `NSFocusStatusUsageDescription` (fichero de Codex); si macOS lo deniega, el interruptor lo explica.

### Fase 2 — mitad de Codex (hecha el 2026-11-30, revisada por Claude)

Tareas 8, 11, 15, 17, 18 y 19 implementadas por Codex y revisadas por Claude: 55 tests de Swift y 22 de Python en verde, `build-app.sh` correcto y `clack://volume/37` comprobado en la app real.

Cambios respecto al diseño:

- **AppServices** (`AppServices.swift`) concentra el atajo, el inicio de sesión, las estadísticas, la bienvenida y los comandos URL, en lugar de añadir propiedades a `TactoController`.
- **Bienvenida:** se abre como una ventana AppKit (`NSWindow` + `NSHostingController`) en lugar de una escena `Window`. Para tener estado sin la macro `@State`, `WelcomeView` usa el property wrapper `SwiftUI.State` a través de un alias.
- **Estadísticas:** el «Total» abarca los 90 días que se guardan, y la interfaz lo indica.
- **Retoques de la revisión:** `NSFocusStatusUsageDescription` añadido a `Info.plist` (sin esa clave el disparador de Concentración no se puede activar), eliminada la propiedad `showsSoundSettings`, que ya no se usaba, y actualizado el apartado «Usarlo» del README.

Pendiente: prueba manual del atajo global, el inicio de sesión, la bienvenida, el disparador de Concentración, las pulsaciones simuladas con `osascript` y el resto de comprobaciones listadas en la mitad de Claude.

### Fase 2 — correcciones tras la revisión de Codex a la mitad de Claude

- **Micrófono en uso:** ya no se mira si el dispositivo de entrada está activo (lo está también cuando unos auriculares con micrófono solo reproducen música), sino si algún proceso distinto de Clack está capturando entrada (`kAudioProcessPropertyIsRunningInput`, macOS 14).
- **Salida elegida que no arranca:** se reintenta en la misma pulsación con la salida del sistema en lugar de perder el sonido.
- **Selector de salida:** la lista de dispositivos vive en el controlador y se actualiza al conectar o desconectar dispositivos, aunque Ajustes esté abierto.
- **Vista previa:** suena con el afinado del switch que se escucha y, al terminar, se restaura el del seleccionado.
