Migración de plataforma de financiación — Fase 1

## Ficheros cambiados

- `README.md`: badge BMC en inglés, con URL nueva y texto de la plantilla.
- `README.es.md`: badge BMC con el texto español de `i18n.json`.
- `README.de.md`: badge BMC con el texto alemán de `i18n.json`.
- `README.fr.md`: badge BMC con el texto francés de `i18n.json`.
- `README.it.md`: badge BMC con el texto italiano de `i18n.json`.
- `README.pt.md`: badge BMC con el texto portugués de `i18n.json`.

Se mantuvieron la posición y orden de los badges, el resto del contenido localizado y la URL exacta `https://buymeacoffee.com/danielmf.dev`. No hay cambios en otras rutas.

## Coincidencias restantes

Auditoría ejecutada con la búsqueda solicitada en Git.

No quedan coincidencias. Clasificación: FASE 2: ninguna; LEGAL/HISTÓRICO: ninguna; TERCERO: ninguna; TEST NEGATIVO: ninguna.

## Gemelo

No se inspeccionó otro repo. Los ficheros de este worktree que contienen la migración y que habría que contrastar con el gemelo público son los seis README enumerados arriba; la comparación de contenido con el gemelo queda pendiente.

## Comprobaciones

- `git diff --check`: correcto.
- `git diff --stat`: 6 ficheros, 6 inserciones y 6 eliminaciones (badges solamente; el informe es un archivo nuevo sin seguimiento y no aparece en el diff).
- `python C:/Users/dferr/wt-bmc-agents/skills/readme-app/scripts/check_readme.py <repo>`: OK; aviso de longitud existente en `README.md` (1428 palabras; objetivo 450–650).
- Búsqueda en README, docs y web: seis URLs BMC exactas; no quedan menciones ni enlaces de la plataforma anterior.
- No se ejecutaron tests, analyze ni builds; el cambio solo afecta badges de documentación.

## Dudas

Ninguna.
