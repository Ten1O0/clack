# Paridad con Klack y sonido realista — Especificación

Fecha: 2026-11-30 · Referencia: Klack 2.2.0 (changelog de tryklack.com, julio 2026)

## Objetivo

Llevar Clack a una base funcional equivalente a Klack 2.2 y sustituir el sonido sintético por grabaciones reales reproducidas con técnicas que eviten la sensación de "sample repetido". Las mejoras propias (packs importables, etc.) se revisan después, sobre esta base.

## Requisitos de sonido

- S1. Ningún perfil seleccionable puede ser sintético. Los cuatro perfiles sintetizados (`linear`, `tactile`, `clicky`, `deep`) salen de la interfaz; las preferencias guardadas con ellos migran a un perfil grabado.
- S2. Cada tecla suena con la muestra más específica disponible: tecla exacta → categoría (espacio, retorno, borrar, modificador) → fila física → genérica. La categoría va antes que la fila para que Espacio o Retorno no caigan en la muestra genérica de su fila.
- S3. Los packs de KBSim usan `GENERIC_R0…R4` como **filas** (R0 fila de funciones, R1 números, R2 QWERTY, R3 fila base, R4 inferior y resto), como hace KBSim, no como variantes aleatorias.
- S4. Se importan los packs de teclado de Mechvibes (MIT): Cherry MX Black, Blue, Brown (PBT) y Red (ABS), Everglide Crystal Purple, Everglide Oreo y Topre Purple Hybrid (PBT). Antes se mide si la mitad de "liberación" contiene un transitorio real (regla en el plan, tarea 3).
- S5. Cada pulsación varía de forma natural: tono aleatorio entre variantes de −20, 0 y +20 cents, ganancia aleatoria de ±0,8 dB, sin repetir la misma variante dos veces seguidas en la misma tecla.
- S6. Estéreo según la posición de la tecla (amplitud ajustable, por defecto 0,4). Con auriculares se puede usar audio espacial 3D (HRTF): Automático / Siempre / Nunca.
- S7. Latencia: búfer de E/S de 256 frames en el dispositivo de salida cuando el dispositivo lo admita.
- S8. Proceso reproducible para grabar packs propios (teclado o ratón) desde una grabación larga: así se generan los clics de ratón, el tick de scroll y la campana del "ding".
- S9. Peso total de `Recordings/` ≤ 40 MB. En memoria solo se carga el pack seleccionado y el que se está previsualizando.

## Requisitos de paridad funcional (Klack → Clack)

- P1. Reposo del motor de audio tras 30 s sin pulsaciones (Klack 1.7 "idle mode"). Se reanuda con la primera pulsación.
- P2. Abrir al iniciar sesión.
- P3. Atajo global para activar/desactivar, elegible entre opciones fijas (por defecto: ninguno).
- P4. Ignorar eventos sintéticos (Klack 2.2 "ignore synthetic inputs"), activado por defecto.
- P5. Sonidos de modificadores opcionales (activados por defecto).
- P6. Elegir salida de audio: "Sistema" o un dispositivo concreto; si desaparece, volver a "Sistema".
- P7. Suspensión automática: app excluida en primer plano, app a pantalla completa, micrófono en uso, sistema silenciado y Focus activo. Cada disparador se puede activar por separado. El estado muestra el motivo de la pausa.
- P8. "Ding" opcional al pulsar Retorno.
- P9. Estadísticas agregadas por día (pulsaciones, clics, dings, uso por perfil). Nunca se guarda qué tecla se pulsa.
- P10. Afinado por perfil (equivalente al Tone Pad), con opción de aplicar el afinado a todos los perfiles.
- P11. Presets de volumen Suave 30 % / Equilibrado 60 % / Alto 90 % junto al slider. Icono de barra de menús atenuado al desactivar.
- P12. Control externo por URL `clack://` (on, off, toggle, profile, volume), utilizable desde Raycast o Atajos.
- P13. Sonidos de scroll (Klack 2.2), opcionales, desactivados por defecto.
- P14. Ventana de bienvenida en el primer arranque (permiso, elegir sonido, atajo).

## Fuera de alcance de esta fase

- Disparadores de "media reproduciéndose" y "pantalla compartida": no hay API pública fiable en macOS. Calendario (EventKit): se valora en la revisión de mejoras.
- Actualizador (Sparkle), firma Developer ID y notarización: dependen de tener cuenta de Apple Developer (fase 3, decisión pendiente).
- Renombrar el bundle ID `local.tacto.keyboard`: obliga a volver a conceder el permiso; se decide junto con la distribución.

## Decisiones

- Los perfiles pasan a ser datos (`pack.json` dentro de cada carpeta de `Recordings/`), no un `enum`.
- Las variantes de tono se generan al cargar el pack (remuestreo offline), no con nodos de varispeed por voz.
- Migración de perfiles sintéticos: `linear` → `cream`, `tactile` → `mxbrown`, `clicky` → `boxnavy`, `deep` → `blackink`.
