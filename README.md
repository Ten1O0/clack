# Clack

Clack añade sonidos de teclado mecánico mientras escribes en macOS. Requiere macOS 14 o posterior y funciona en Apple Silicon e Intel.

## Usarlo

1. Abre `dist/Clack.app` y pulsa el icono del teclado en la barra de menús.
2. Pulsa **Solicitar permiso** y activa **Clack** en **Ajustes del Sistema → Privacidad y seguridad → Monitorización de entrada**. Usa **Abrir Ajustes** para volver directamente a esa pantalla. Si macOS pide salir y abrir de nuevo, vuelve a abrir `Clack.app`.
3. En el menú, pulsa reproducir para comparar los switches y selecciona el que prefieras. Elige un nivel de volumen o ajústalo con el control deslizante.
4. En **Ajustes…** (⌘,) tienes el resto: en **Sonido**, la salida, la mezcla, el audio espacial y el afinado del teclado virtual, que cada switch guarda por separado; en **General**, los modificadores, la campanilla de Retorno, los clics, el scroll, el atajo y el arranque al iniciar sesión; en **Suspensión**, cuándo se pausa Clack solo; y en **Estadísticas**, tu actividad diaria.

Los audios se reproducen localmente. Clack guarda tus preferencias de sonido y procesa las pulsaciones en memoria para reproducirlas al momento.

## Qué cambia el sonido

**Clack**, **thock** y **pop** describen timbres. Un clack tiene un ataque brillante, un thock concentra más cuerpo en frecuencias bajas y el pop recuerda a un golpe breve y redondo. **Lineal**, **táctil** y **clicky** describen el mecanismo. Un switch clicky puede añadir un chasquido a los golpes de fin de recorrido, mientras que uno silencioso puede amortiguar los golpes de ida y de vuelta. La misma combinación de switches puede sonar diferente al cambiar la placa, el montaje, la caja o las teclas. [Cherry MX](https://www.cherry.de/en-gb/company/news/cherry-blog/article/cherry-mx-original-overview) · [RTINGS](https://www.rtings.com/keyboard/tests/typing-noise) · [Comparativa del Wind X65 de Keybored](https://www.youtube.com/watch?v=_N8k0u75eLQ)

| Ajuste | En un teclado físico | En Clack |
| --- | --- | --- |
| Keycaps | La altura, el grosor y el material cambian cómo resuena la tecla. | Las gruesas refuerzan el cuerpo. Las ligeras resaltan el ataque. |
| Montaje y placa | Las juntas cambian cómo se transmite la vibración a la caja. El material y la rigidez de la placa también influyen. | El montaje con juntas suaviza el golpe. El rígido realza medios y agudos. |
| Espuma | Puede atenuar el eco de la caja y los tintineos. La posición y el material importan. | Reduce resonancias medias y agudas y baja el nivel. |
| Cinta en la PCB | Puede cambiar la resonancia de la placa electrónica. El resultado depende del montaje y del teclado. | Realza una banda de medios para dar más presencia al golpe. |
| Topes de goma | Los anillos bajo las teclas amortiguan el impacto al final de la pulsación. | Baja el nivel al pulsar y conserva el de liberación. |
| Estabilizadores | Ajustarlos o lubricarlos puede reducir el traqueteo de las teclas grandes. Lubricar los switches también cambia el roce. | Atenúa Espacio, Retorno y Borrar por separado del resto. |

Son aproximaciones acústicas. Los niveles de Clack se basan en las grabaciones y en el volumen de tu Mac. Los cambios de volumen en un teclado físico dependen de la construcción y de la forma de teclear. [Guía de Keychron](https://www.keychron.com/blogs/news/how-to-choose-a-custom-mechanical-keyboard) · [Comparativa de cintas y espumas](https://www.youtube.com/watch?v=QUolxC_6xGE) · [Diseño y amortiguación de teclados mecánicos](https://theses.cz/id/7t72mn/dp_2023_andrej_pillar.pdf)

Clack incluye 15 perfiles grabados: siete de KBSim, Silent Pink de Button Sounds y siete packs de teclado de Mechvibes (Cherry MX Black, Blue, Brown y Red, Everglide Crystal Purple y Oreo, y Topre Purple Hybrid) con una muestra por tecla. Las grabaciones de los packs tienen licencia MIT; los clics, el scroll y la campana de `extras` son CC0. Todas se distribuyen con sus [créditos y licencias](Sources/Tacto/Recordings/Creditos.txt). Las fuentes, sus SHA-256 y el proceso para regenerar las muestras están detallados en ese archivo. Con Python 3.10 o posterior y FFmpeg, descarga los tres archivos de origen y ejecuta `python3 Packaging/prepare-recordings.py --kbsim kbsim.tar.gz --silent-pink silent-pink.zip --mechvibes mechvibes.tar.gz`.

## Grabar un pack

`Packaging/record-pack.py` convierte una grabación larga en un pack. Necesita Python 3.10 o posterior y FFmpeg.

1. Prepara un layout: un nombre por línea, en el orden en que vas a pulsar. Puede ser el código de una tecla (`KeyA`, `Space`, `Numpad0`…) o un extra (`click-primary`, `click-secondary`, `scroll`, `ding`). [`teclado-ansi.txt`](Packaging/layouts/teclado-ansi.txt) recorre un teclado ANSI completo y [`extras.txt`](Packaging/layouts/extras.txt) el ratón, la rueda y la campana.
2. Graba en una habitación silenciosa, con el micrófono a unos 30 cm, en WAV de 48 kHz. Pulsa y suelta cada nombre tantas veces como indique `--takes`, dejando al menos 400 ms entre una pulsación y la siguiente.
3. Ejecuta `python3 Packaging/record-pack.py grabacion.wav Packaging/layouts/teclado-ansi.txt Sources/Tacto/Recordings/mipack --takes 3 --title "Mi teclado" --detail "Switch y teclas" --color 4C80B4`.

El script detecta cada pulsación y su liberación, recorta los clips, los calibra como los demás perfiles y escribe `down-<tecla>-<n>.wav`, `up-<tecla>-<n>.wav` y `pack.json`. El nombre de la carpeta es el id del pack. Si el número de golpes no coincide con las líneas del layout multiplicadas por las tomas, se detiene e indica cuántos esperaba y cuántos ha encontrado. Con un layout de extras escribe `click-primary-down-<n>.wav`, `scroll-<n>.wav`, `ding-0.wav`… sin `pack.json`, como en la carpeta `extras`. Los extras incluidos se generan con `Packaging/prepare-extras.py` a partir de grabaciones CC0 que se detallan en los [créditos](Sources/Tacto/Recordings/Creditos.txt).

## Compilar

Con Swift 6 y las herramientas de línea de comandos de Xcode instaladas, ejecuta `bash Packaging/build-app.sh`. El script compila el binario universal y genera `dist/Clack.app` con una firma local ad hoc.

Con la firma ad hoc, macOS trata cada compilación como una app distinta y retira el permiso de monitorización aunque en Ajustes siga apareciendo activado. Para evitarlo, ejecuta una vez `bash Packaging/create-signing-identity.sh`: crea en tu llavero de inicio de sesión una identidad de firma autofirmada llamada «Clack Local» (macOS pedirá tu contraseña para confiar en ella) y `build-app.sh` la usará a partir de entonces. Tras la primera compilación firmada con ella hay que conceder el permiso una última vez. Si dispones de una identidad de firma de Apple, indícala con `CLACK_SIGN_IDENTITY`, que tiene prioridad.

Si el permiso aparece activado pero Clack no suena, quita Clack de la lista con «−» en Ajustes del Sistema → Privacidad y seguridad → Monitorización de entrada, vuelve a abrir la app y pulsa «Solicitar permiso».

## Automatizar

Una vez abierta la app `Clack.app`, puedes enviarle comandos desde Terminal, Raycast o la acción **Abrir URL** de Atajos.

```sh
open 'clack://on'             # Activar
open 'clack://off'            # Desactivar
open 'clack://toggle'         # Alternar
open 'clack://profile/topre'  # Elegir el perfil Topre
open 'clack://volume/30'      # Ajustar el volumen al 30 %
```

Para elegir un perfil, usa el nombre de su carpeta en `Sources/Tacto/Recordings/`, por ejemplo `cream` o `topre`. Clack limita el volumen al intervalo de 0 a 100 %.
