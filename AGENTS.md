# MonitorRescanner

Utilidad residente para Windows en AutoHotkey v2. Recupera un monitor mal detectado
ejecutando `pnputil /scan-devices` mediante la tarea programada elevada `ScanPnP`.

## Cómo trabajar
- Respondé en español (voseo), breve y preciso.
- Antes de cambios grandes, mostrá el plan y esperá aprobación.
- No toques lo que no se pide. Si algo de AutoHotkey o Windows es incierto, decilo.
- No ejecutes el script, pnputil, schtasks ni cambies el registro: las pruebas las hago yo y te paso el log.
- Versionado MAYOR.MENOR.PARCHE: actualizá historial del encabezado, `static version` y `;@Ahk2Exe-SetVersion`.
- Mantené UTF-8 con BOM y fin de línea CRLF.
- Textos nuevos: Map ES y archivo .lang en inglés (función T con fallback).

## No romper (probado en hardware real)
- Éxito = cantidad esperada de monitores Y uno (no excluido) a la resolución objetivo con al menos MinResoluciones modos.
  La resolución actual sola no sirve. El ID (Default_Monitor) no es criterio de éxito.
- DPI: usar SetThreadDpiAwarenessContext(-4) solo al leer monitores y restaurar en try/finally.
- Proteger MonitorGet con try por monitor.
- No probar la detección cambiando la resolución.
- Tarea ScanPnP: ONEVENT con EventID inexistente, /rl HIGHEST, `conhost.exe --headless pnputil.exe /scan-devices`.
  Confirmación previa y un solo UAC; se quita con --desinstalar.
- Instancia única con mutex, no con #SingleInstance Force.
- Con todos los monitores presentes, esperar GraciaMs antes de reescanear; si el conteo baja, reescanear enseguida.
- Nunca reescanear un estado sano. Tope de intentos por episodio y sin bucles por WM_DISPLAYCHANGE.
- INI en ANSI sin acentos (IniRead no soporta UTF-8).
