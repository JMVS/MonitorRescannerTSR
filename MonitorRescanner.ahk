#Requires AutoHotkey v2.0
#SingleInstance Off   ; la instancia única se controla con un mutex (ver UnicaInstancia)

; MonitorRescanner
; Versionado MAYOR.MENOR.PARCHE (MAYOR: cambios incompatibles, p. ej. formato del INI; MENOR: funciones nuevas;
; PARCHE: correcciones). Al subir de versión, actualizar la directiva SetVersion y "static version" (deben coincidir).
;
; Historial:
;   1.0.0  Primera versión estable: tarea elevada autoinstalable (con confirmación) y desinstalable, detección por
;          cantidad de monitores y de resoluciones disponibles, configuración en INI, traducciones, log, --force,
;          --listar, --help y --version.
;   1.1.0  Modo residente (predeterminado) con ícono en la bandeja, configuración, "Acerca de", chequeo periódico,
;          tras reanudar y ante cambios de pantalla, arranque con Windows y log con tamaño máximo.
;          --una-vez conserva el comportamiento anterior. El INI 1.0.0 sigue siendo compatible.
;   1.1.1  Correcciones en residente: sin doble espera de GraciaMs, cancelación persistente al pausar y reanudar
;          (también en EsperarTareaTerminada), actualización de fallidos antes de liberar ocupado, GuardarConfig sin
;          pisar estado en curso y cancelando temporizadores desactivados, y try por monitor en GetActualPrimaryMonitor.
;@Ahk2Exe-SetName MonitorRescanner
;@Ahk2Exe-SetDescription MonitorRescanner - recupera monitores no detectados
;@Ahk2Exe-SetVersion 1.1.1

class MonitorRescanner {
    static version := "1.1.1"

    ; --- VALORES POR DEFECTO (se sobreescriben con lo que diga MonitorRescanner.ini) ---
    static idioma := "es"
    static monitoresEsperados := 3
    static targetW := 1366
    static targetH := 768
    static excluirPrimario := false ; si es true, el monitor principal no cuenta al buscar la resolución objetivo
    static minResoluciones := 5     ; mínimo de resoluciones distintas que debe ofrecer el monitor objetivo (0 = no comprobar)
    static idsGenericos := []       ; opcional: fragmentos de ID de monitor sin EDID (p. ej. "Default_Monitor"); el ID puede tardar en actualizarse
    static maxIntentos := 10
    static timeoutMs := 90000
    static esperaPostScanMs := 6000
    static graciaMs := 8000         ; con todos los monitores presentes pero sin recuperar el objetivo, tiempo para que asiente antes de reescanear
    static esperaTareaMs := 10000   ; máximo que se espera a que termine la tarea de escaneo
    static pollMs := 250
    static nombreTarea := "ScanPnP"
    static logActivo := true
    static logPath := A_Temp "\MonitorRescanner.log"
    static iniPath := ""
    static forzar := false          ; se activa con --force
    static mutex := 0
    static intervaloS := 300          ; chequeo periódico en segundos (0 = desactivado)
    static alDespertar := true
    static retardoDespertarS := 15
    static vigilarCambios := true     ; WM_DISPLAYCHANGE
    static enfriamientoMs := 30000    ; mínimo entre el fin de un episodio y el siguiente automático
    static logMaxKB := 512            ; solo en modo residente
    static tituloResidente := "MonitorRescanner_Residente"
    static claveRun := "HKCU\Software\Microsoft\Windows\CurrentVersion\Run"
    static maxEpisodiosFallidos := 3

    ; --- TEXTOS (español integrado = idioma por defecto). Otros idiomas: archivo MonitorRescanner.<codigo>.lang ---
    static textos := Map()          ; traducciones cargadas del archivo de idioma
    static ES := Map(
        "consent_titulo", "MonitorRescanner: permisos de administrador",
        "consent_texto", "Para recuperar los monitores hace falta ejecutar 'pnputil /scan-devices', y Windows solo lo permite con privilegios de administrador.`n`nSe creará una tarea programada llamada '{1}' con privilegios elevados que ejecuta únicamente ese comando, y solo cuando este programa se lo pida. Windows mostrará su confirmación (UAC) una sola vez.`n`nPodés quitarla cuando quieras con el parámetro --desinstalar.`n`n¿Crear la tarea ahora?",
        "instalacion_cancelada", "Instalación cancelada: sin la tarea no se puede escanear.",
        "permiso_cancelado", "Se canceló el permiso inicial para registrar la tarea.",
        "tarea_no_registrada", "No se pudo registrar la tarea '{1}'.",
        "tarea_no_existe", "La tarea '{1}' no existe: no hay nada que eliminar.",
        "eliminar_cancelado", "Se canceló el permiso: la tarea '{1}' no se eliminó.",
        "tarea_no_eliminada", "No se pudo eliminar la tarea '{1}'.",
        "tarea_eliminada", "Tarea '{1}' eliminada.",
        "monitores_ok", "Monitores OK ({1} activos, {2}x{3})",
        "monitor_fijado", "Monitor fijado a {1}x{2} (intento {3})",
        "sin_exito", "Sin éxito tras {1} intentos. {2}",
        "error_schtasks", "Error schtasks: {1}",
        "escaneando", "{1} — Escaneando ({2}/{3})...",
        "detectados", "Detectados: {1}/{2}",
        "monitor_presente", "Monitor a {1}x{2} presente",
        "monitor_sin_edid", "Monitor a {1}x{2} detectado sin EDID ({3})",
        "monitor_pocos_modos", "Monitor a {1}x{2} con solo {3} resoluciones disponibles (mínimo {4})",
        "sin_monitor", "Sin monitor a {1}x{2} ({3})",
        "principal_excluido", "principal, excluido",
        "lista_vacia", "No se detectaron monitores activos.",
        "lista_titulo", "Monitores activos",
        "lista_modos", "{1} resoluciones disponibles",
        "log_desactivado", "desactivado",
        "ayuda_titulo", "Ayuda de MonitorRescanner",
        "ayuda_texto", "MonitorRescanner {1}`n`nRecupera un monitor que Windows no detecta bien, ejecutando un escaneo de dispositivos con una tarea programada elevada.`n`nUso:`n  MonitorRescanner [opciones] [maxIntentos] [timeoutMs] [monitoresEsperados]`n`nSin opciones queda residente en la bandeja del sistema (si ya lo está, abre la configuración).`n`nOpciones:`n  --una-vez: comprueba, recupera si hace falta y sale.`n  --force: escanea aunque ya esté todo bien. Sin residente, escanea una vez y sale.`n  --listar: muestra los monitores activos (nombre, resolución, ID y cantidad de resoluciones disponibles).`n  --desinstalar: elimina la tarea programada y el arranque con Windows (pide permisos de administrador) y cierra la residente.`n  --version: muestra la versión.`n  --help, -h, /?: muestra esta ayuda.`n`nLos tres números son opcionales, van en ese orden y tienen prioridad sobre el archivo de configuración.`n`nConfiguración: {2}`nRegistro (log): {3}",
        "menu_escanear", "Escanear ahora",
        "menu_pausar", "Pausar vigilancia",
        "menu_reanudar", "Reanudar vigilancia",
        "menu_config", "Configuración...",
        "menu_log", "Ver log",
        "menu_acerca", "Acerca de...",
        "menu_salir", "Salir",
        "estado_ok", "Monitores OK",
        "estado_pausa", "Vigilancia en pausa",
        "estado_escaneando", "Recuperando monitores...",
        "estado_iniciando", "Comprobando...",
        "cfg_titulo", "MonitorRescanner: configuración",
        "cfg_esperados", "Monitores esperados",
        "cfg_ancho", "Ancho objetivo",
        "cfg_alto", "Alto objetivo",
        "cfg_minres", "Mínimo de resoluciones (0 = no comprobar)",
        "cfg_excluir", "Excluir el monitor primario",
        "cfg_idioma", "Idioma",
        "cfg_intervalo", "Chequeo periódico, segundos (0 = no)",
        "cfg_despertar", "Chequear tras reanudar",
        "cfg_retardo", "Retardo tras reanudar, segundos",
        "cfg_cambios", "Chequear ante cambios de pantalla",
        "cfg_log", "Escribir log",
        "cfg_arranque", "Iniciar con Windows",
        "cfg_guardar", "Guardar",
        "cfg_cancelar", "Cancelar",
        "cfg_error", "No se pudo guardar la configuración: {1}",
        "acerca_titulo", "Acerca de MonitorRescanner",
        "acerca_desc", "Recupera monitores que Windows no detecta bien.",
        "acerca_ini", "Configuración",
        "acerca_log", "Registro (log)",
        "sin_log", "Todavía no hay log.",
        "tarea_falta", "La tarea '{1}' no existe. Reiniciá MonitorRescanner para instalarla."
    )

    toastGui := ""
    logListo := false
    residente := false
    pausado := false
    ocupado := false        ; episodio de recuperación en curso
    pausaSeq := 0           ; se incrementa en cada pausa para cancelar el episodio en curso aunque se reanude enseguida
    epPausaSeq := 0
    despertando := false
    maloDesde := 0
    finEpisodio := 0
    fallidos := 0           ; episodios fallidos desde el último estado OK / reinicio
    totalFallo := -1
    ultimoChequeo := ""
    estadoCorto := ""
    nums := []
    gConfig := ""
    gAcerca := ""

    ; Argumentos: [maxIntentos] [timeoutMs] [monitoresEsperados] --force --listar --desinstalar --version --help
    __New() {
        this.CargarConfig()

        ; Información (no requieren nada más)
        if this.TieneArg("--version") {
            MsgBox("MonitorRescanner v" MonitorRescanner.version, "MonitorRescanner")
            ExitApp()
        }
        if (this.TieneArg("--help") || this.TieneArg("-h") || this.TieneArg("/?")) {
            this.MostrarAyuda()
            ExitApp()
        }

        ; Modo diagnóstico: muestra los monitores activos con su ID
        if (A_Args.Length >= 1 && A_Args[1] = "--listar") {
            this.MostrarLista()
            ExitApp()
        }

        ; Modos internos (proceso elevado, se ejecutan con UAC): agregan al log de la instancia que los lanzó
        if (A_Args.Length >= 1 && A_Args[1] = "--instalar-tarea") {
            this.logListo := MonitorRescanner.logActivo
            this.RegistrarTareaElevada()
            ExitApp()
        }
        if (A_Args.Length >= 1 && A_Args[1] = "--desinstalar-tarea") {
            this.logListo := MonitorRescanner.logActivo
            this.EliminarTareaElevada()
            ExitApp()
        }

        this.fnCerrarToast := ObjBindMethod(this, "CerrarToast")
        forzar := this.TieneArg("--force")

        ; Ya hay otra instancia: las acciones se le delegan sin cerrarla
        if !this.UnicaInstancia() {
            if this.TieneArg("--desinstalar") {
                this.logListo := MonitorRescanner.logActivo   ; agrega al log sin borrarlo
                this.DesinstalarTarea()
            } else {
                this.EnviarAResidente(forzar ? 2 : this.TieneArg("--una-vez") ? 1 : 3)
            }
            ExitApp()
        }

        this.residente := !(forzar || this.TieneArg("--una-vez") || this.TieneArg("--desinstalar"))

        ; Modo de una vez: log nuevo (salvo el relanzamiento tras instalar). Residente: se agrega, con tope de tamaño
        if (this.residente || this.TieneArg("--post-instalacion"))
            this.logListo := true
        else
            this.IniciarLog()

        ; Desinstalación: elimina la tarea programada y termina
        if this.TieneArg("--desinstalar") {
            this.DesinstalarTarea()
            ExitApp()
        }

        ; Si la tarea aún no existe en este equipo, la crea (previa confirmación) y relanza
        if !this.TareaExiste() {
            this.Log("La tarea '" MonitorRescanner.nombreTarea "' no existe: se instala (requiere confirmación y permisos de administrador)")
            this.InstalarTarea()
            ExitApp()
        }

        ; Argumentos (tienen prioridad sobre el INI): --force en cualquier posición;
        ; números en orden: [maxIntentos] [timeoutMs] [monitoresEsperados]
        MonitorRescanner.forzar := forzar
        for a in A_Args {
            if IsInteger(a)
                this.nums.Push(Integer(a))
        }
        this.AplicarNumeros()

        if this.residente
            this.IniciarResidente()
        else
            this.Ejecutar()
    }

    AplicarNumeros() {
        C := MonitorRescanner
        if (this.nums.Length >= 1)
            C.maxIntentos := this.nums[1]
        if (this.nums.Length >= 2)
            C.timeoutMs := this.nums[2]
        if (this.nums.Length >= 3)
            C.monitoresEsperados := this.nums[3]
    }

    TieneArg(nombre) {
        for a in A_Args {
            if (a = nombre)
                return true
        }
        return false
    }

    MostrarAyuda() {
        C := MonitorRescanner
        MsgBox(this.T("ayuda_texto", "v" C.version, C.iniPath, C.logActivo ? C.logPath : this.T("log_desactivado"))
            , this.T("ayuda_titulo"))
    }

    ; ---------------- TEXTOS / IDIOMA ----------------

    ; Devuelve el texto de la clave en el idioma elegido (o en español si falta), insertando los valores {1}, {2}...
    T(clave, args*) {
        C := MonitorRescanner
        txt := C.textos.Has(clave) ? C.textos[clave] : (C.ES.Has(clave) ? C.ES[clave] : clave)
        if (args.Length) {
            try return Format(txt, args*)
        }
        return txt
    }

    ; Carga MonitorRescanner.<idioma>.lang (UTF-8, formato clave=valor). Si no existe y el idioma no es "es",
    ; lo crea con los textos en español para que se pueda traducir.
    CargarIdioma() {
        C := MonitorRescanner
        C.textos := Map()

        if !RegExMatch(C.idioma, "^[A-Za-z]{2,3}([-_][A-Za-z0-9]{2,8})?$") {
            C.idioma := "es"
            return
        }

        SplitPath(A_ScriptFullPath, , &dir, , &nombre)
        ruta := dir "\" nombre "." C.idioma ".lang"

        if !FileExist(ruta) {
            if (StrLower(C.idioma) != "es")
                this.CrearIdioma(ruta)
            return
        }

        try texto := FileRead(ruta, "UTF-8")
        catch
            return

        loop parse texto, "`n", "`r" {
            linea := Trim(A_LoopField)
            if (linea = "" || SubStr(linea, 1, 1) = ";" || SubStr(linea, 1, 1) = "[")
                continue
            pos := InStr(linea, "=")
            if (pos < 2)
                continue
            clave := Trim(SubStr(linea, 1, pos - 1))
            valor := Trim(SubStr(linea, pos + 1))
            if (valor != "" && C.ES.Has(clave))
                C.textos[clave] := StrReplace(valor, "\n", "`n")
        }
    }

    ; Crea un archivo de idioma con los textos en español como punto de partida para traducir
    CrearIdioma(ruta) {
        texto := "; MonitorRescanner - archivo de idioma (" MonitorRescanner.idioma ")`n"
        texto .= "; Traduzca el texto a la derecha de cada signo igual y guarde el archivo como UTF-8.`n"
        texto .= "; {1}, {2}... son valores que el programa inserta (no los borre). \n es un salto de linea.`n"
        texto .= "; Si una clave falta o queda vacia, se usa el texto en espanol.`n`n[Textos]`n"
        for clave, valor in MonitorRescanner.ES
            texto .= clave "=" StrReplace(valor, "`n", "\n") "`n"
        try {
            f := FileOpen(ruta, "w", "UTF-8")
            f.Write(StrReplace(texto, "`n", "`r`n"))
            f.Close()
        }
    }

    ; ---------------- INSTANCIA ÚNICA ----------------

    ; Devuelve false si ya hay otra instancia ejecutándose.
    ; El mutex se crea sin propiedad inicial: basta con cerrar el handle para liberarlo.
    UnicaInstancia() {
        h := DllCall("CreateMutexW", "ptr", 0, "int", 0, "str", "Local\MonitorRescanner_UnaInstancia", "ptr")
        if (A_LastError = 183) {   ; ERROR_ALREADY_EXISTS
            if h
                DllCall("CloseHandle", "ptr", h)
            return false
        }
        MonitorRescanner.mutex := h
        return true
    }

    LiberarMutex() {
        if MonitorRescanner.mutex {
            DllCall("CloseHandle", "ptr", MonitorRescanner.mutex)
            MonitorRescanner.mutex := 0
        }
    }

    ; ---------------- CONFIGURACIÓN (INI) ----------------

    CargarConfig() {
        C := MonitorRescanner
        SplitPath(A_ScriptFullPath, , &dir, , &nombre)
        C.iniPath := dir "\" nombre ".ini"

        if !FileExist(C.iniPath)
            this.CrearIni()

        C.idioma := Trim(this.LeerTexto("General", "Idioma", C.idioma))
        if (C.idioma = "")
            C.idioma := "es"

        C.monitoresEsperados := Max(1, this.LeerEntero("Monitores", "Esperados", C.monitoresEsperados))
        C.targetW := Max(1, this.LeerEntero("Monitores", "Ancho", C.targetW))
        C.targetH := Max(1, this.LeerEntero("Monitores", "Alto", C.targetH))
        C.excluirPrimario := this.LeerEntero("Monitores", "ExcluirPrimario", 0) != 0
        C.minResoluciones := Max(0, this.LeerEntero("Monitores", "MinResoluciones", C.minResoluciones))

        ; Fragmentos separados por coma; vacío = no comprobar el ID
        C.idsGenericos := []
        for frag in StrSplit(this.LeerTexto("Monitores", "IdsGenericos", ""), ",", " `t") {
            if (frag != "")
                C.idsGenericos.Push(frag)
        }

        C.maxIntentos := Max(1, this.LeerEntero("Escaneo", "MaxIntentos", C.maxIntentos))
        C.timeoutMs := Max(1000, this.LeerEntero("Escaneo", "TimeoutMs", C.timeoutMs))
        C.esperaPostScanMs := Max(0, this.LeerEntero("Escaneo", "EsperaPostScanMs", C.esperaPostScanMs))
        C.graciaMs := Max(0, this.LeerEntero("Escaneo", "GraciaMs", C.graciaMs))
        C.esperaTareaMs := Max(0, this.LeerEntero("Escaneo", "EsperaTareaMs", C.esperaTareaMs))
        C.pollMs := Max(50, this.LeerEntero("Escaneo", "PollMs", C.pollMs))

        tarea := Trim(this.LeerTexto("Escaneo", "Tarea", ""))
        if (tarea != "")
            C.nombreTarea := tarea

        C.intervaloS := Min(86400, Max(0, this.LeerEntero("Residente", "IntervaloS", 300)))
        if (C.intervaloS > 0)
            C.intervaloS := Max(10, C.intervaloS)
        C.alDespertar := this.LeerEntero("Residente", "AlDespertar", 1) != 0
        C.retardoDespertarS := Min(600, Max(1, this.LeerEntero("Residente", "RetardoDespertarS", 15)))
        C.vigilarCambios := this.LeerEntero("Residente", "VigilarCambios", 1) != 0
        C.enfriamientoMs := Max(5000, this.LeerEntero("Residente", "EnfriamientoMs", 30000))
        C.logMaxKB := Max(16, this.LeerEntero("Log", "MaxKB", 512))

        C.logActivo := this.LeerEntero("Log", "Activo", 1) != 0
        ruta := Trim(this.LeerTexto("Log", "Ruta", ""))
        if (ruta != "")
            C.logPath := ruta

        this.CargarIdioma()
    }

    LeerTexto(seccion, clave, defecto) {
        try return IniRead(MonitorRescanner.iniPath, seccion, clave, defecto)
        return defecto
    }

    LeerEntero(seccion, clave, defecto) {
        valor := Trim(this.LeerTexto(seccion, clave, defecto))
        return IsInteger(valor) ? Integer(valor) : defecto
    }

    ; Crea el INI con los valores por defecto. Archivo ANSI sin acentos para que cualquier editor lo respete.
    CrearIni() {
        C := MonitorRescanner
        ids := ""
        for f in C.idsGenericos
            ids .= (ids = "" ? "" : ",") f

        plantilla := "
        (
        ; MonitorRescanner - configuracion
        ; Los comentarios van en su propia linea (un ; al final de un valor no funciona).
        ; Los argumentos por linea de comandos tienen prioridad sobre este archivo.

        [General]
        ; Idioma de los mensajes. es = integrado. Otro codigo (en, pt, fr...) usa el archivo
        ; MonitorRescanner.<codigo>.lang junto al programa; si no existe, se crea con el texto en espanol para traducir.
        Idioma={1}

        [Monitores]
        ; Cantidad de monitores que deben estar activos
        Esperados={2}
        ; Resolucion que debe tener alguno de ellos
        Ancho={3}
        Alto={4}
        ; 1 = ignora el monitor principal al buscar esa resolucion (util si el principal ya la tiene, p. ej. una laptop)
        ExcluirPrimario={5}
        ; Minimo de resoluciones distintas que Windows debe ofrecer para el monitor objetivo.
        ; Es la senal principal de que quedo bien detectado: sin leer su EDID, Windows ofrece pocas (p. ej. 4)
        ; y con EDID bastantes mas (p. ej. 13). 0 = no comprobar. Use --listar para ver cuantas ofrece cada monitor.
        MinResoluciones={6}
        ; Opcional: fragmentos de ID (separados por coma) con los que Windows registra un monitor sin EDID, p. ej. Default_Monitor.
        ; Si el monitor objetivo aparece asi, no se da por recuperado. Desactivado por defecto: Windows tarda en
        ; actualizar el ID y puede mostrar uno generico con el monitor ya funcionando bien. Vacio = no comprobar.
        IdsGenericos={7}

        [Escaneo]
        ; Maximo de escaneos antes de rendirse
        MaxIntentos={8}
        ; Tiempo total maximo (ms)
        TimeoutMs={9}
        ; Espera tras cada escaneo para ver si el estado queda bien (ms)
        EsperaPostScanMs={10}
        ; Con todos los monitores presentes pero sin recuperar el objetivo, espera antes de reescanear (ms)
        GraciaMs={11}
        ; Maximo que se espera a que termine la tarea de escaneo (ms)
        EsperaTareaMs={12}
        ; Frecuencia de chequeo (ms)
        PollMs={13}
        ; Nombre de la tarea programada elevada
        Tarea={14}

        [Residente]
        ; Chequeo periodico en segundos (0 = desactivado)
        IntervaloS=300
        ; 1 = chequear tras reanudar de suspension, luego del retardo indicado
        AlDespertar=1
        RetardoDespertarS=15
        ; 1 = chequear cuando Windows avisa un cambio de pantalla
        VigilarCambios=1
        ; Tiempo minimo entre dos recuperaciones automaticas (ms)
        EnfriamientoMs=30000

        [Log]
        ; 1 = escribe el log, 0 = no escribe. Residente: agrega hasta MaxKB y rota a .1; una vez: se sobreescribe.
        Activo=1
        ; Vacio = %TEMP%\MonitorRescanner.log
        Ruta=
        MaxKB=512
        )"

        texto := Format(plantilla, C.idioma, C.monitoresEsperados, C.targetW, C.targetH, C.excluirPrimario ? 1 : 0
            , C.minResoluciones, ids, C.maxIntentos, C.timeoutMs, C.esperaPostScanMs, C.graciaMs
            , C.esperaTareaMs, C.pollMs, C.nombreTarea)

        try {
            f := FileOpen(C.iniPath, "w", "CP0")
            f.Write(StrReplace(texto, "`n", "`r`n"))
            f.Close()
        }
    }

    ; ---------------- LOG ----------------

    ; Borra el log anterior y empieza uno nuevo (solo si está activo)
    IniciarLog() {
        if !MonitorRescanner.logActivo
            return
        try FileDelete(MonitorRescanner.logPath)
        this.logListo := true
    }

    Log(texto) {
        if !MonitorRescanner.logActivo || !this.logListo
            return
        if this.residente {
            try {
                if (FileExist(MonitorRescanner.logPath) && FileGetSize(MonitorRescanner.logPath) > MonitorRescanner.logMaxKB * 1024)
                    FileMove(MonitorRescanner.logPath, MonitorRescanner.logPath ".1", true)
            }
        }
        try FileAppend(FormatTime(, "yyyy-MM-dd HH:mm:ss") " | " texto "`n", MonitorRescanner.logPath, "UTF-8")
    }

    Salir(mensaje, ms := 2000) {
        this.Log("FIN: " mensaje)
        this.MostrarToast(mensaje, ms)
        ExitApp()
    }

    ; ---------------- DPI ----------------

    ; Pone el hilo en modo DPI físico (per-monitor v2) y devuelve el contexto anterior
    DpiFisicoOn() {
        return DllCall("SetThreadDpiAwarenessContext", "ptr", -4, "ptr")
    }

    DpiRestaurar(previo) {
        if previo
            DllCall("SetThreadDpiAwarenessContext", "ptr", previo, "ptr")
    }

    ; ---------------- TAREA PROGRAMADA ----------------

    TareaExiste() {
        return (RunWait('schtasks.exe /query /tn "' MonitorRescanner.nombreTarea '"', , "Hide") = 0)
    }

    ; Estados del Programador de tareas: 2 = en cola, 4 = en ejecución
    TareaOcupada(tarea) {
        try {
            estado := tarea.State
            return (estado = 2 || estado = 4)
        }
        return false
    }

    ; Espera en tres fases: (1) que la tarea arranque, (2) que termine, (3) informa el resultado en el log.
    ; Devuelve true solo si se confirmó que arrancó y terminó dentro del plazo.
    EsperarTareaTerminada(ms) {
        try {
            svc := ComObject("Schedule.Service")
            svc.Connect()
            tarea := svc.GetFolder("\").GetTask(MonitorRescanner.nombreTarea)
        } catch {
            this.Log("Espera de tarea: no se pudo consultar su estado; se continúa sin confirmar")
            return false
        }

        ; Fase 1: esperar hasta 2 s a que la tarea arranque (una tarea muy rápida puede no llegar a verse)
        t0 := A_TickCount
        arranco := false
        while ((A_TickCount - t0) < 2000) {
            if this.Cancelado() {
                this.Log("Espera de tarea: cancelada")
                return false
            }
            if this.TareaOcupada(tarea) {
                arranco := true
                break
            }
            Sleep(100)
        }
        if !arranco {
            this.Log("Espera de tarea: no se la vio en ejecución en 2 s (puede haber terminado muy rápido o no haber arrancado)")
            return false
        }

        ; Fase 2: esperar a que termine
        t1 := A_TickCount
        while this.TareaOcupada(tarea) {
            if this.Cancelado() {
                this.Log("Espera de tarea: cancelada")
                return false
            }
            if ((A_TickCount - t1) >= ms) {
                this.Log("Espera de tarea: SIGUE en ejecución tras " ms " ms; se continúa sin confirmar")
                return false
            }
            Sleep(250)
        }
        this.Log("Espera de tarea: terminó tras " (A_TickCount - t1) " ms")
        return true
    }

    ; Ejecuta este mismo programa con permisos de administrador (UAC) y espera a que termine.
    ; Lanza excepción si el usuario cancela el permiso.
    LanzarElevado(argumento) {
        if A_IsCompiled
            RunWait('*RunAs "' A_ScriptFullPath '" ' argumento)
        else
            RunWait('*RunAs "' A_AhkPath '" "' A_ScriptFullPath '" ' argumento)
    }

    ; Pregunta al usuario (explicando el motivo) antes de pedir permisos de administrador
    InstalarTarea() {
        this.Log("Se pide confirmación al usuario antes de solicitar permisos de administrador")
        respuesta := MsgBox(this.T("consent_texto", MonitorRescanner.nombreTarea), this.T("consent_titulo"), "YesNo Iconi")
        if (respuesta != "Yes") {
            this.Log("El usuario rechazó crear la tarea")
            this.Salir(this.T("instalacion_cancelada"), 3000)
        }
        this.Log("El usuario aceptó crear la tarea")

        try {
            this.Log("Solicitando permisos para registrar la tarea")
            this.LanzarElevado("--instalar-tarea")
        } catch {
            this.Salir(this.T("permiso_cancelado"), 3000)
        }

        existe := this.TareaExiste()
        this.Log("Tras la instalación, la tarea " (existe ? "existe" : "NO existe"))
        if !existe
            this.Salir(this.T("tarea_no_registrada", MonitorRescanner.nombreTarea), 3500)

        ; Se libera el mutex para que la instancia relanzada pueda arrancar
        this.Log("Relanzando en modo normal")
        this.LiberarMutex()
        this.Relanzar()
    }

    ; Elimina la tarea programada (pide UAC) y deja el evento en el log
    DesinstalarTarea() {
        nombre := MonitorRescanner.nombreTarea
        this.Log("Desinstalación solicitada (--desinstalar) | tarea=" nombre)

        if !this.TareaExiste()
            this.Salir(this.T("tarea_no_existe", nombre), 2500)

        try {
            this.Log("Solicitando permisos para eliminar la tarea")
            this.LanzarElevado("--desinstalar-tarea")
        } catch {
            this.Salir(this.T("eliminar_cancelado", nombre), 3000)
        }

        existe := this.TareaExiste()
        this.Log("Tras la desinstalación, la tarea " (existe ? "SIGUE existiendo" : "ya no existe"))
        if existe
            this.Salir(this.T("tarea_no_eliminada", nombre), 3500)
        this.ConfigurarArranque(false)
        this.EnviarAResidente(4)
        this.Salir(this.T("tarea_eliminada", nombre), 2500)
    }

    ; Relanza en modo normal (sin admin) conservando los argumentos originales
    Relanzar() {
        args := ' "--post-instalacion"'
        for a in A_Args
            args .= ' "' a '"'
        if A_IsCompiled
            Run('"' A_ScriptFullPath '"' args)
        else
            Run('"' A_AhkPath '" "' A_ScriptFullPath '"' args)
    }

    RegistrarTareaElevada() {
        ; ONEVENT con un EventID inexistente: nunca se dispara sola, solo bajo demanda.
        ; conhost --headless ejecuta pnputil sin abrir ventana de consola.
        cmd := 'schtasks.exe /create /tn "' MonitorRescanner.nombreTarea '" /tr "conhost.exe --headless pnputil.exe /scan-devices" /sc ONEVENT /ec System /mo "*[System[EventID=99999]]" /rl HIGHEST /f'
        codigo := RunWait(cmd, , "Hide")
        this.Log("schtasks /create devolvió " codigo " (proceso elevado)")
    }

    EliminarTareaElevada() {
        codigo := RunWait('schtasks.exe /delete /tn "' MonitorRescanner.nombreTarea '" /f', , "Hide")
        this.Log("schtasks /delete devolvió " codigo " (proceso elevado)")
    }

    ; ---------------- LÓGICA PRINCIPAL ----------------

    ; Modo de una vez
    Ejecutar() {
        C := MonitorRescanner
        this.LogConfig()
        this.Log("INICIO" (C.forzar ? " (--force)" : "") " | " this.DiagnosticoLog())
        r := this.Episodio(C.forzar)
        this.Salir(r.msg, r.estado = "ok" ? 1800 : r.estado = "fijado" ? 2200 : 3500)
    }

    LogConfig() {
        C := MonitorRescanner
        ids := ""
        for f in C.idsGenericos
            ids .= (ids = "" ? "" : ",") f
        this.Log("MonitorRescanner v" C.version " | Config: " C.iniPath " | idioma=" C.idioma " (" C.textos.Count " textos traducidos) | esperados=" C.monitoresEsperados
            " objetivo=" C.targetW "x" C.targetH " excluirPrimario=" (C.excluirPrimario ? 1 : 0)
            " minResoluciones=" C.minResoluciones " idsGenericos=" ids
            " maxIntentos=" C.maxIntentos " timeoutMs=" C.timeoutMs " postScanMs=" C.esperaPostScanMs
            " graciaMs=" C.graciaMs " tarea=" C.nombreTarea)
    }

    Cancelado() {
        return (this.pausaSeq != this.epPausaSeq)
    }

    ; Un episodio de recuperación. Devuelve {estado: ok|fijado|fallo|cancelado|error, msg}
    Episodio(forzar, graciaInicial := true) {
        C := MonitorRescanner
        ; Salvo --force: si ya está todo bien (o con todos los monitores presentes y asentando), no se escanea
        if !forzar && this.EsperarEstadoOK(0, graciaInicial)
            return {estado: "ok", msg: this.T("monitores_ok", C.monitoresEsperados, C.targetW, C.targetH)}

        inicio := A_TickCount
        intento := 0

        while (intento < C.maxIntentos) && ((A_TickCount - inicio) < C.timeoutMs) && !this.Cancelado() {
            intento++
            this.Log("Intento " intento "/" C.maxIntentos " | " this.DiagnosticoLog())
            this.MostrarToast(this.T("escaneando", this.Diagnostico(), intento, C.maxIntentos))

            ; Un código distinto de 0 suele indicar que la tarea del intento anterior aún corre: se sigue esperando
            try codigo := RunWait('schtasks.exe /run /tn "' C.nombreTarea '"', , "Hide")
            catch Error as e
                return {estado: "error", msg: this.T("error_schtasks", e.Message)}
            this.Log("schtasks /run devolvió " codigo)

            ; No se vuelve a escanear hasta que termine la tarea y Windows tenga tiempo de asentar el estado
            this.EsperarTareaTerminada(C.esperaTareaMs)
            if this.Cancelado()
                break

            if this.EsperarEstadoOK(C.esperaPostScanMs)
                return {estado: "fijado", msg: this.T("monitor_fijado", C.targetW, C.targetH, intento)}
        }

        if this.Cancelado()
            return {estado: "cancelado", msg: ""}
        return {estado: "fallo", msg: this.T("sin_exito", intento, this.Diagnostico())}
    }

    ; Sondea cada pollMs (al menos una vez) hasta que el estado sea OK o venza el plazo.
    ; Si ya están todos los monitores pero el objetivo no está recuperado, extiende la espera
    ; hasta graciaMs para que asiente (por ejemplo, que Windows lea el EDID), sin reescanear.
    ; Si el conteo vuelve a bajar tras haber estado completo, devuelve false enseguida.
    EsperarEstadoOK(ms, usarGracia := true) {
        C := MonitorRescanner
        limite := A_TickCount + ms
        ultimo := ""
        completoDesde := 0
        loop {
            ev := this.Evaluar()
            estado := this.DiagnosticoLog(ev)
            if (estado != ultimo) {
                this.Log("Estado: " estado)
                ultimo := estado
            }

            if ev.ok
                return true
            if this.Cancelado()
                return false

            if (usarGracia && ev.total = C.monitoresEsperados) {
                if !completoDesde
                    completoDesde := A_TickCount
                limite := Max(limite, completoDesde + C.graciaMs)
            } else if (usarGracia && completoDesde) {
                this.Log("El conteo volvió a bajar; se reescaneará")
                return false
            }

            if (A_TickCount >= limite)
                return false
            Sleep(C.pollMs)
        }
    }

    ; ---------------- MONITORES ----------------

    ; Lista los monitores activos: nombre de pantalla, ID de hardware, resolución física y si es el principal (p).
    ; Si un monitor aparece o desaparece durante la consulta, se lo saltea.
    ListarMonitores() {
        primarioNombre := ""
        if MonitorRescanner.excluirPrimario {
            try primarioNombre := MonitorGetName(this.GetActualPrimaryMonitor())
        }

        lista := []
        critico := A_IsCritical
        Critical("On")
        previo := this.DpiFisicoOn()
        try {
            resoluciones := Map()
            loop MonitorGetCount() {
                i := A_Index
                try {
                    MonitorGet(i, &l, &t, &r, &b)
                    resoluciones[MonitorGetName(i)] := {w: r - l, h: b - t}
                }
            }

            adaptador := 0
            loop {
                dd := Buffer(840, 0)                ; DISPLAY_DEVICE (WCHAR)
                NumPut("uint", 840, dd, 0)
                if !DllCall("EnumDisplayDevicesW", "ptr", 0, "uint", adaptador, "ptr", dd, "uint", 0)
                    break
                adaptador++

                if !(NumGet(dd, 324, "uint") & 1)   ; DISPLAY_DEVICE_ATTACHED_TO_DESKTOP
                    continue

                nombre := StrGet(dd.Ptr + 4, 32)

                ; Segundo nivel: el monitor conectado a ese adaptador (flag 1 = ruta de interfaz, única por puerto)
                mon := Buffer(840, 0)
                NumPut("uint", 840, mon, 0)
                if !DllCall("EnumDisplayDevicesW", "str", nombre, "uint", 0, "ptr", mon, "uint", 1)
                    continue

                res := resoluciones.Has(nombre) ? resoluciones[nombre] : {w: 0, h: 0}
                lista.Push({nombre: nombre, id: StrGet(mon.Ptr + 328, 128), w: res.w, h: res.h
                    , p: (primarioNombre != "" && nombre = primarioNombre)})
            }
        } finally {
            this.DpiRestaurar(previo)
            Critical(critico)
        }
        return lista
    }

    ; Cantidad de resoluciones distintas (ancho x alto) que Windows ofrece para esa pantalla.
    ; Sin EDID suelen ser muy pocas; con EDID, bastantes más.
    ContarResoluciones(nombrePantalla) {
        dm := Buffer(220, 0)                ; DEVMODEW
        NumPut("ushort", 220, dm, 68)       ; dmSize
        vistos := Map()
        i := 0
        while DllCall("EnumDisplaySettingsW", "str", nombrePantalla, "uint", i, "ptr", dm) {
            vistos[NumGet(dm, 172, "uint") "x" NumGet(dm, 176, "uint")] := true   ; dmPelsWidth x dmPelsHeight
            i++
            if (i > 3000)
                break
        }
        return vistos.Count
    }

    ; Devuelve el fragmento genérico que contiene el ID (p. ej. "Default_Monitor"), o "" si no hay coincidencia
    ; o la comprobación está desactivada
    IdGenerico(id) {
        for frag in MonitorRescanner.idsGenericos {
            if (frag != "" && InStr(id, frag))
                return frag
        }
        return ""
    }

    ; Fotografía y evaluación del estado. Devuelve {ok, texto, total, lista}.
    ; OK = cantidad de monitores esperada y un monitor (no excluido) con la resolución objetivo que ofrezca al menos
    ; minResoluciones resoluciones y, si se configuró idsGenericos, cuyo ID no sea genérico.
    Evaluar() {
        C := MonitorRescanner
        lista := this.ListarMonitores()
        ev := {ok: false, texto: "", total: MonitorGetCount(), lista: lista}

        if (ev.total != C.monitoresEsperados) {
            ev.texto := this.T("detectados", ev.total, C.monitoresEsperados)
            return ev
        }

        razon := ""
        resumen := ""
        for m in lista {
            enResolucion := (m.w = C.targetW && m.h = C.targetH)
            excluido := (C.excluirPrimario && m.p)
            resumen .= (resumen = "" ? "" : ", ") m.w "x" m.h (excluido ? " (" this.T("principal_excluido") ")" : "")
            if (!enResolucion || excluido)
                continue

            m.modos := this.ContarResoluciones(m.nombre)
            generico := this.IdGenerico(m.id)
            if (C.minResoluciones > 0 && m.modos < C.minResoluciones) {
                razon := this.T("monitor_pocos_modos", m.w, m.h, m.modos, C.minResoluciones)
            } else if (generico != "") {
                razon := this.T("monitor_sin_edid", m.w, m.h, generico)
            } else {
                ev.ok := true
                ev.texto := this.T("monitor_presente", m.w, m.h)
                return ev
            }
        }

        ev.texto := (razon != "") ? razon : this.T("sin_monitor", C.targetW, C.targetH, resumen)
        return ev
    }

    Diagnostico() {
        return this.Evaluar().texto
    }

    ; Versión para el log: agrega la lista completa con nombre, resolución, ID y, si se contó, cantidad de resoluciones
    DiagnosticoLog(ev := "") {
        if !MonitorRescanner.logActivo
            return ""
        if !IsObject(ev)
            ev := this.Evaluar()
        detalle := ""
        for m in ev.lista
            detalle .= " [" m.nombre " " m.w "x" m.h " " SubStr(m.id, 1, 28) (m.HasProp("modos") ? " modos=" m.modos : "") "]"
        return ev.texto " | total=" ev.total "/" MonitorRescanner.monitoresEsperados " |" detalle
    }

    MostrarLista() {
        texto := ""
        for m in this.ListarMonitores()
            texto .= m.nombre "  " m.w "x" m.h "  (" this.T("lista_modos", this.ContarResoluciones(m.nombre)) ")`n" m.id "`n`n"
        MsgBox(texto = "" ? this.T("lista_vacia") : texto, this.T("lista_titulo"))
    }

    GetActualPrimaryMonitor() {
        try {
            taskbarHwnd := WinExist("ahk_class Shell_TrayWnd")
            if taskbarHwnd {
                WinGetPos(&taskbarX, &taskbarY, , , taskbarHwnd)
                loop MonitorGetCount() {
                    try {
                        MonitorGet(A_Index, &left, &top, &right, &bottom)
                        if (taskbarX >= left - 10 && taskbarX <= right + 10
                            && taskbarY >= top - 10 && taskbarY <= bottom + 10)
                            return A_Index
                    }
                }
            }
        }
        return MonitorGetPrimary()
    }

    ; ---------------- TOAST ----------------

    ; Cada mensaje crea una ventana nueva cuyo alto se ajusta al texto; luego se cierra la anterior.
    MostrarToast(mensaje, cerrarEnMs := 0) {
        SetTimer(this.fnCerrarToast, 0)
        anterior := this.toastGui

        g := Gui("+AlwaysOnTop +ToolWindow -Caption +Border")
        g.BackColor := "1E1E1E"
        g.SetFont("s10 cWhite", "Segoe UI")
        g.MarginX := 10
        g.MarginY := 12
        g.Add("Text", "w380 Center", mensaje)

        ; Se crea oculta para conocer el tamaño real y centrar con esos valores
        g.Show("Hide")
        g.GetPos(, , &anchoReal, &altoReal)

        primario := this.GetActualPrimaryMonitor()
        MonitorGetWorkArea(primario, &mLeft, &mTop, &mRight, &mBottom)
        xPos := mLeft + ((mRight - mLeft) - anchoReal) // 2
        yPos := mTop + ((mBottom - mTop) - altoReal) // 2
        g.Show("x" xPos " y" yPos " NoActivate")

        this.toastGui := g
        if IsObject(anterior)
            anterior.Destroy()

        if (cerrarEnMs > 0) {
            Sleep(cerrarEnMs)
            g.Destroy()
            this.toastGui := ""
        }
    }

    CerrarToast() {
        if IsObject(this.toastGui)
            this.toastGui.Destroy()
        this.toastGui := ""
    }

    ; Muestra un toast que se cierra solo, sin bloquear
    Avisar(mensaje, ms := 3000) {
        this.MostrarToast(mensaje)
        SetTimer(this.fnCerrarToast, -ms)
    }

    ; ---------------- RESIDENTE ----------------

    IniciarResidente() {
        C := MonitorRescanner
        this.fnPeriodico := ObjBindMethod(this, "Chequeo", "periódico")
        this.fnRecheck := ObjBindMethod(this, "Chequeo", "verificación")
        this.fnCambio := ObjBindMethod(this, "Chequeo", "cambio de pantalla")
        this.fnDespertar := ObjBindMethod(this, "Despertar")
        this.fnForzar := ObjBindMethod(this, "Recuperar", true, "manual")

        this.estadoCorto := this.T("estado_iniciando")
        this.ConstruirMenu()
        OnMessage(0x218, ObjBindMethod(this, "AlEnergia"))     ; WM_POWERBROADCAST
        OnMessage(0x7E, ObjBindMethod(this, "AlCambiar"))      ; WM_DISPLAYCHANGE
        OnMessage(this.MensajeIPC(), ObjBindMethod(this, "AlComando"))
        WinSetTitle(C.tituloResidente, A_ScriptHwnd)
        Persistent()

        this.LogConfig()
        this.Log("RESIDENTE iniciado | intervaloS=" C.intervaloS " alDespertar=" (C.alDespertar ? 1 : 0)
            " retardoS=" C.retardoDespertarS " vigilarCambios=" (C.vigilarCambios ? 1 : 0) " enfriamientoMs=" C.enfriamientoMs)
        this.ProgramarPeriodico()
        SetTimer(this.fnRecheck, -1000)
    }

    ProgramarPeriodico() {
        ms := MonitorRescanner.intervaloS * 1000
        SetTimer(this.fnPeriodico, (ms && !this.pausado) ? ms : 0)
    }

    ; Solo mira el estado. Actúa si es malo y persiste al menos graciaMs.
    Chequeo(origen) {
        C := MonitorRescanner
        if (this.pausado || this.ocupado || this.despertando)
            return
        ev := this.Evaluar()
        estado := this.DiagnosticoLog(ev)
        if (estado != this.ultimoChequeo) {
            this.Log("Chequeo (" origen "): " estado)
            this.ultimoChequeo := estado
        }
        this.PonerEstado(ev.ok ? this.T("estado_ok") : ev.texto)

        if ev.ok {
            this.maloDesde := 0
            this.fallidos := 0
            SetTimer(this.fnRecheck, 0)
            return
        }
        ; Tras un fallo no se insiste mientras nada cambie (ni más de N veces seguidas)
        if (this.fallidos >= C.maxEpisodiosFallidos || (this.fallidos && ev.total = this.totalFallo))
            return
        if !this.maloDesde {
            this.maloDesde := A_TickCount
            SetTimer(this.fnRecheck, -(C.graciaMs + 250))
            return
        }
        falta := this.maloDesde + C.graciaMs - A_TickCount
        if this.finEpisodio
            falta := Max(falta, this.finEpisodio + C.enfriamientoMs - A_TickCount)
        if (falta > 0) {
            SetTimer(this.fnRecheck, -(falta + 100))
            return
        }
        this.Recuperar(false, origen)
    }

    Recuperar(forzar, motivo) {
        if this.ocupado {
            this.Log("Pedido ignorado (" motivo "): ya hay una recuperación en curso")
            return
        }
        this.ocupado := true
        this.epPausaSeq := this.pausaSeq
        SetTimer(this.fnRecheck, 0)
        if forzar
            this.fallidos := 0
        r := {estado: "error", msg: ""}
        try {
            this.PonerEstado(this.T("estado_escaneando"))
            this.Log("EPISODIO (" motivo (forzar ? ", forzado" : "") ") | " this.DiagnosticoLog())
            if this.TareaExiste()
                r := this.Episodio(forzar, false)
            else
                r.msg := this.T("tarea_falta", MonitorRescanner.nombreTarea)
        } catch Error as e {
            r.msg := e.Message
        } finally {
            if (r.estado = "fallo" || r.estado = "error") {
                this.fallidos++
                try this.totalFallo := MonitorGetCount()
            } else if (r.estado != "cancelado") {
                this.fallidos := 0
            }
            this.finEpisodio := A_TickCount
            this.maloDesde := 0
            this.ocupado := false
        }
        this.Log("FIN EPISODIO: " r.estado " " r.msg)

        if (r.estado = "cancelado") {
            this.CerrarToast()
            this.PonerEstado(this.T(this.pausado ? "estado_pausa" : "estado_iniciando"))
            if !this.pausado
                SetTimer(this.fnRecheck, -100)
            return
        }
        if (r.estado != "ok")
            this.Avisar(r.msg, r.estado = "fijado" ? 2500 : 4000)
        if this.pausado
            this.PonerEstado(this.T("estado_pausa"))
        else if (r.estado = "ok" || r.estado = "fijado")
            this.PonerEstado(this.T("estado_ok"))
        else
            this.PonerEstado(r.msg)
    }

    ; ---------------- EVENTOS ----------------

    AlEnergia(wParam, *) {
        this.Log("WM_POWERBROADCAST wParam=" Format("0x{:X}", wParam))
        if (wParam = 0x4) {     ; PBT_APMSUSPEND
            this.maloDesde := 0
        } else if ((wParam = 0x12 || wParam = 0x7) && MonitorRescanner.alDespertar) {
            this.despertando := true      ; 0x12 y 0x07 pueden llegar juntos: el temporizador se rearma
            SetTimer(this.fnRecheck, 0)
            SetTimer(this.fnCambio, 0)
            SetTimer(this.fnDespertar, -MonitorRescanner.retardoDespertarS * 1000)
        }
        return true
    }

    Despertar() {
        if this.ocupado {
            SetTimer(this.fnDespertar, -2000)
            return
        }
        this.despertando := false
        this.fallidos := 0
        this.maloDesde := 0
        this.finEpisodio := 0
        this.ultimoChequeo := ""
        this.Chequeo("reanudación")
    }

    AlCambiar(*) {
        ; Los cambios que provoca el propio escaneo se ignoran (ocupado)
        if (MonitorRescanner.vigilarCambios && !this.ocupado && !this.pausado && !this.despertando)
            SetTimer(this.fnCambio, -3000)     ; debounce
    }

    ; ---------------- COMUNICACIÓN ENTRE INSTANCIAS ----------------

    MensajeIPC() {
        return DllCall("RegisterWindowMessageW", "str", "MonitorRescanner_Comando", "uint")
    }

    ; 1 = chequear, 2 = forzar, 3 = configuración, 4 = salir
    EnviarAResidente(comando) {
        DetectHiddenWindows(true)
        SetTitleMatchMode(3)
        loop 10 {
            if (hwnd := WinExist(MonitorRescanner.tituloResidente " ahk_class AutoHotkey")) {
                try PostMessage(this.MensajeIPC(), comando, 0, , hwnd)
                return
            }
            Sleep(200)
        }
    }

    AlComando(comando, *) {
        if (comando = 1)
            SetTimer(this.fnRecheck, -10)
        else if (comando = 2)
            SetTimer(this.fnForzar, -10)
        else if (comando = 3)
            SetTimer(ObjBindMethod(this, "MostrarConfig"), -10)
        else if (comando = 4)
            SetTimer(() => ExitApp(), -10)
        return true
    }

    ; ---------------- BANDEJA ----------------

    ConstruirMenu() {
        m := A_TrayMenu
        m.Delete()
        m.Add(this.T("estado_iniciando"), (*) => 0)
        m.Disable("1&")
        m.Add()
        m.Add(this.T("menu_escanear"), (*) => SetTimer(this.fnForzar, -10))
        m.Add(this.T(this.pausado ? "menu_reanudar" : "menu_pausar"), (*) => this.AlternarPausa())
        m.Add(this.T("menu_config"), (*) => this.MostrarConfig())
        m.Add(this.T("menu_log"), (*) => this.VerLog())
        m.Add(this.T("menu_acerca"), (*) => this.MostrarAcerca())
        m.Add()
        m.Add(this.T("menu_salir"), (*) => ExitApp())
        m.Default := this.T("menu_config")
        m.ClickCount := 2
        this.PonerEstado(this.estadoCorto)
    }

    PonerEstado(texto) {
        this.estadoCorto := texto
        A_IconTip := SubStr("MonitorRescanner`n" texto, 1, 127)
        try A_TrayMenu.Rename("1&", SubStr(StrReplace(texto, "&", "&&"), 1, 100))
        try A_TrayMenu.Disable("1&")
    }

    AlternarPausa() {
        this.pausado := !this.pausado
        this.Log(this.pausado ? "Vigilancia en pausa" : "Vigilancia reanudada")
        if this.pausado {
            this.pausaSeq++
            SetTimer(this.fnRecheck, 0)
            SetTimer(this.fnCambio, 0)
            this.estadoCorto := this.T("estado_pausa")
        } else {
            this.fallidos := 0
            this.maloDesde := 0
            this.ultimoChequeo := ""
            this.estadoCorto := this.T("estado_iniciando")
            SetTimer(this.fnRecheck, -100)
        }
        this.ProgramarPeriodico()
        this.ConstruirMenu()
    }

    VerLog() {
        if FileExist(MonitorRescanner.logPath) {
            try Run('notepad.exe "' MonitorRescanner.logPath '"')
        } else {
            this.Avisar(this.T("sin_log"), 2000)
        }
    }

    ; ---------------- CONFIGURACIÓN (VENTANA) ----------------

    MostrarConfig() {
        if IsObject(this.gConfig) {
            this.gConfig.Show()
            return
        }
        K := MonitorRescanner
        g := Gui("-MinimizeBox", this.T("cfg_titulo"))
        g.SetFont("s9", "Segoe UI")
        g.OnEvent("Close", (*) => this.CerrarConfig())
        g.OnEvent("Escape", (*) => this.CerrarConfig())
        ctl := Map()

        idiomas := ["es"]
        SplitPath(A_ScriptFullPath, , &dir, , &nombre)
        loop files dir "\" nombre ".*.lang" {
            codigo := SubStr(A_LoopFileName, StrLen(nombre) + 2, -5)
            if (codigo != "es")
                idiomas.Push(codigo)
        }
        g.Add("Text", "xm w240", this.T("cfg_idioma"))
        ctl["idioma"] := g.Add("ComboBox", "x+10 yp-3 w90", idiomas)
        ctl["idioma"].Text := K.idioma

        for f in [["esperados", K.monitoresEsperados], ["ancho", K.targetW], ["alto", K.targetH], ["minres", K.minResoluciones]
            , ["intervalo", K.intervaloS], ["retardo", K.retardoDespertarS]] {
            g.Add("Text", "xm y+12 w240", this.T("cfg_" f[1]))
            ctl[f[1]] := g.Add("Edit", "x+10 yp-3 w90 Number", f[2])
        }
        for f in [["excluir", K.excluirPrimario], ["despertar", K.alDespertar], ["cambios", K.vigilarCambios]
            , ["log", K.logActivo], ["arranque", this.ArranqueActivo()]]
            ctl[f[1]] := g.Add("Checkbox", "xm y+10 w340 Checked" (f[2] ? 1 : 0), this.T("cfg_" f[1]))

        g.Add("Button", "xm y+16 w100 Default", this.T("cfg_guardar")).OnEvent("Click", (*) => this.GuardarConfig(ctl))
        g.Add("Button", "x+10 w100", this.T("cfg_cancelar")).OnEvent("Click", (*) => this.CerrarConfig())
        this.gConfig := g
        g.Show()
    }

    CerrarConfig() {
        if IsObject(this.gConfig)
            this.gConfig.Destroy()
        this.gConfig := ""
    }

    GuardarConfig(ctl) {
        C_ := MonitorRescanner
        try {
            idioma := Trim(ctl["idioma"].Text)
            IniWrite(idioma = "" ? "es" : idioma, C_.iniPath, "General", "Idioma")
            for d in [["Monitores", "Esperados", "esperados"], ["Monitores", "Ancho", "ancho"], ["Monitores", "Alto", "alto"]
                , ["Monitores", "MinResoluciones", "minres"], ["Residente", "IntervaloS", "intervalo"]
                , ["Residente", "RetardoDespertarS", "retardo"]] {
                if IsInteger(ctl[d[3]].Value)      ; vacío = no se cambia
                    IniWrite(ctl[d[3]].Value, C_.iniPath, d[1], d[2])
            }
            for d in [["Monitores", "ExcluirPrimario", "excluir"], ["Residente", "AlDespertar", "despertar"]
                , ["Residente", "VigilarCambios", "cambios"], ["Log", "Activo", "log"]]
                IniWrite(ctl[d[3]].Value, C_.iniPath, d[1], d[2])
            this.ConfigurarArranque(ctl["arranque"].Value)
        } catch Error as e {
            MsgBox(this.T("cfg_error", e.Message), "MonitorRescanner", "Icon!")
            return
        }
        this.CerrarConfig()

        ; Aplica sin reiniciar. Lo guardado reemplaza a los números de la línea de comandos
        this.nums := []
        this.CargarConfig()
        if !MonitorRescanner.vigilarCambios
            SetTimer(this.fnCambio, 0)
        if !MonitorRescanner.alDespertar {
            SetTimer(this.fnDespertar, 0)
            this.despertando := false
        }
        if !this.ocupado {
            this.fallidos := 0
            this.maloDesde := 0
            this.ultimoChequeo := ""
            this.estadoCorto := this.T(this.pausado ? "estado_pausa" : "estado_iniciando")
        }
        this.Log("Configuración guardada y aplicada")
        this.LogConfig()
        this.ConstruirMenu()
        this.ProgramarPeriodico()
        if (!this.ocupado && !this.pausado)
            SetTimer(this.fnRecheck, -500)
    }

    ArranqueActivo() {
        try return RegRead(MonitorRescanner.claveRun, "MonitorRescanner") != ""
        return false
    }

    ConfigurarArranque(activar) {
        if activar {
            cmd := A_IsCompiled ? '"' A_ScriptFullPath '"' : '"' A_AhkPath '" "' A_ScriptFullPath '"'
            RegWrite(cmd, "REG_SZ", MonitorRescanner.claveRun, "MonitorRescanner")
        } else {
            try RegDelete(MonitorRescanner.claveRun, "MonitorRescanner")
        }
    }

    ; Es una Gui y no un MsgBox para no frenar un episodio en curso
    MostrarAcerca() {
        if IsObject(this.gAcerca)
            this.gAcerca.Destroy()
        C := MonitorRescanner
        g := Gui("-MinimizeBox", this.T("acerca_titulo"))
        g.SetFont("s9", "Segoe UI")
        g.Add("Text", "w420", "MonitorRescanner v" C.version "`n" this.T("acerca_desc"))
        g.Add("Text", "y+12", this.T("acerca_ini"))
        g.Add("Edit", "w420 ReadOnly -Tabstop", C.iniPath)
        g.Add("Text", "y+8", this.T("acerca_log"))
        g.Add("Edit", "w420 ReadOnly -Tabstop", C.logActivo ? C.logPath : this.T("log_desactivado"))
        g.OnEvent("Escape", (*) => g.Hide())
        this.gAcerca := g
        g.Show()
    }
}

app := MonitorRescanner()