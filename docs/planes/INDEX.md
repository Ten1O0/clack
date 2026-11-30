# Planes de Clack

Cada plan vive en esta carpeta con el prefijo `NN-` en orden de creación: `NN-nombre.md` es el plan de implementación y `NN-nombre-spec.md`, si existe, su especificación.

Convenciones:

- Todo se trabaja sobre `main`, sin ramas.
- Ningún commit se hace sin aprobación explícita. Al cerrar cada fase se propone la agrupación de commits: título convencional en español, descripción de 2-3 párrafos y lista de ficheros, con cada fichero en un solo commit. Sin coautoría.
- Un plan no está hecho hasta que `swift test` pasa y su verificación manual está registrada.

Estados: pendiente · en curso · hecho · descartado.

| # | Plan | Estado | Depende de |
|---|------|--------|------------|
| 01 | [Paridad con Klack y sonido realista](01-paridad-klack.md) · [spec](01-paridad-klack-spec.md) | en curso: fases 1 y 2 hechas (pendientes de prueba manual), fase 3 pendiente de decisión | — |
