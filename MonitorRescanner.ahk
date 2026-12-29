#Requires AutoHotkey v2.0
#SingleInstance Off   ; single instance is enforced via a mutex (see SingleInstance)

; MonitorRescanner
; Versioning MAJOR.MINOR.PATCH (MAJOR: breaking changes, e.g. INI or CLI format; MINOR: new features;
; PATCH: fixes). When bumping the version, update the SetVersion directive and "static version" (must match).
;
; History:
;   1.0.0  First stable release: self-installing elevated task (with confirmation) and uninstaller, detection by
;          monitor count and available resolution count, INI configuration, translations, log, --force,
;          --list, --help and --version.
;   1.1.0  Resident mode (default) with tray icon, settings window, "About", periodic check, check after resume
;          and on display changes, start with Windows, and log with max size.
;          --once keeps the previous behavior. The 1.0.0 INI remained compatible.
;   1.1.1  Resident fixes: no double GraceMs wait, persistent cancellation on quick pause and resume
;          (also in WaitTaskFinished), update failed/failTotal before clearing busy, SaveConfig does not
;          overwrite in-progress status and cancels disabled timers, and per-monitor try in GetActualPrimaryMonitor.
;   2.0.0  Full translation to English (English built in as default; Spanish moved to MonitorRescanner.es.lang).
;          BREAKING: renamed CLI flags, INI sections/keys, and language keys. No compatibility with 1.x flags or INI.
;          Task name (ScanPnP) and Run registry entry (MonitorRescanner) remain unchanged.
;   2.1.0  Allow cancelling an in-progress scan safely with Esc (temporary $Escape hotkey during RunEpisode).
;   2.2.0  Settings window with Tab3 tabs exposing all 23 options and native tooltips; remove per-option
;          comments from the generated INI (keeping the 3-line header).
;   2.2.1  Fix Save/Cancel button position below Tab3 (bottom-right) and replace Win32 tooltips with AHK ToolTip().
;@Ahk2Exe-SetName MonitorRescanner
;@Ahk2Exe-SetDescription MonitorRescanner - recovers undetected monitors
;@Ahk2Exe-SetMainIcon MonitorRescanner.ico
;@Ahk2Exe-SetVersion 2.2.1

if !A_IsCompiled && FileExist(A_ScriptDir "\MonitorRescanner.ico")
    TraySetIcon(A_ScriptDir "\MonitorRescanner.ico")

class MonitorRescanner {
    static version := "2.2.1"

    ; --- DEFAULT VALUES (overridden by MonitorRescanner.ini) ---
    static language := "en"
    static expectedMonitors := 3
    static targetW := 1366
    static targetH := 768
    static excludePrimary := false  ; if true, the primary monitor is skipped when searching for the target resolution
    static minResolutions := 5      ; minimum distinct resolutions the target monitor must offer (0 = do not check)
    static genericIds := []         ; optional: monitor ID fragments without EDID (e.g. "Default_Monitor"); the ID may lag behind
    static maxAttempts := 10
    static timeoutMs := 90000
    static postScanWaitMs := 6000
    static graceMs := 8000          ; with all monitors present but target not recovered, wait to settle before rescanning
    static taskWaitMs := 10000      ; maximum wait for the scan task to finish
    static pollMs := 250
    static taskName := "ScanPnP"
    static logEnabled := true
    static logPath := A_Temp "\MonitorRescanner.log"
    static iniPath := ""
    static force := false           ; enabled with --force
    static mutex := 0
    static intervalSec := 300       ; periodic check in seconds (0 = disabled)
    static onResume := true
    static resumeDelaySec := 15
    static watchChanges := true     ; WM_DISPLAYCHANGE
    static cooldownMs := 30000      ; minimum time between the end of one episode and the next automatic one
    static logMaxKB := 512          ; resident mode only
    static residentTitle := "MonitorRescanner_Resident"
    static runKey := "HKCU\Software\Microsoft\Windows\CurrentVersion\Run"
    static maxFailedEpisodes := 3

    ; --- TEXTS (built-in English = default language). Other languages: MonitorRescanner.<code>.lang ---
    static texts := Map()           ; translations loaded from the language file
    static EN := Map(
        "consent_title", "MonitorRescanner: administrator permission",
        "consent_text", "Recovering the monitors requires running 'pnputil /scan-devices', and Windows only allows it with administrator privileges.`n`nA scheduled task named '{1}' will be created with elevated privileges. It runs only that command, and only when this program asks for it. Windows will show its confirmation (UAC) just once.`n`nYou can remove it at any time with the --uninstall parameter.`n`nCreate the task now?",
        "install_cancelled", "Installation cancelled: scanning is not possible without the task.",
        "permission_cancelled", "The initial permission to register the task was cancelled.",
        "task_register_failed", "Could not register the task '{1}'.",
        "task_not_found", "The task '{1}' does not exist: there is nothing to remove.",
        "delete_cancelled", "Permission cancelled: the task '{1}' was not removed.",
        "task_delete_failed", "Could not remove the task '{1}'.",
        "task_deleted", "Task '{1}' removed.",
        "monitors_ok", "Monitors OK ({1} active, {2}x{3})",
        "monitor_fixed", "Monitor set to {1}x{2} (attempt {3})",
        "failed", "Failed after {1} attempts. {2}",
        "schtasks_error", "schtasks error: {1}",
        "scanning", "{1} — Scanning ({2}/{3})... (Esc to cancel)",
        "scan_cancelled", "Scan cancelled by user",
        "detected", "Detected: {1}/{2}",
        "monitor_present", "{1}x{2} monitor present",
        "monitor_no_edid", "{1}x{2} monitor detected without EDID ({3})",
        "monitor_few_modes", "{1}x{2} monitor with only {3} available resolutions (minimum {4})",
        "no_monitor", "No {1}x{2} monitor ({3})",
        "primary_excluded", "primary, excluded",
        "list_empty", "No active monitors detected.",
        "list_title", "Active monitors",
        "list_modes", "{1} available resolutions",
        "log_disabled", "disabled",
        "help_title", "MonitorRescanner help",
        "help_text", "MonitorRescanner {1}`n`nRecovers a monitor that Windows does not detect properly by running a device scan through an elevated scheduled task.`n`nUsage:`n  MonitorRescanner [options] [maxAttempts] [timeoutMs] [expectedMonitors]`n`nWithout options it stays in the system tray (if already there, it opens the settings).`n`nOptions:`n  --once: check, recover if needed and exit.`n  --force: scan even if everything is fine. Without a resident instance, scan once and exit.`n  --list: show active monitors (name, resolution, ID and number of available resolutions).`n  --uninstall: remove the scheduled task and the Windows startup entry (asks for administrator permission) and close the resident instance.`n  --version: show the version.`n  --help, -h, /?: show this help.`n`nThe three numbers are optional, go in that order and override the configuration file.`n`nConfiguration: {2}`nLog: {3}",
        "menu_scan", "Scan now",
        "menu_pause", "Pause monitoring",
        "menu_resume", "Resume monitoring",
        "menu_settings", "Settings...",
        "menu_log", "View log",
        "menu_about", "About...",
        "menu_exit", "Exit",
        "status_ok", "Monitors OK",
        "status_paused", "Monitoring paused",
        "status_scanning", "Recovering monitors...",
        "status_checking", "Checking...",
        "cfg_title", "MonitorRescanner: settings",
        "cfg_expected", "Expected monitors",
        "cfg_width", "Target width",
        "cfg_height", "Target height",
        "cfg_minres", "Minimum resolutions (0 = don't check)",
        "cfg_exclude", "Exclude the primary monitor",
        "cfg_language", "Language",
        "cfg_interval", "Periodic check, seconds (0 = off)",
        "cfg_resume", "Check after resume",
        "cfg_resume_delay", "Delay after resume, seconds",
        "cfg_changes", "Check on display changes",
        "cfg_log", "Write log",
        "cfg_startup", "Start with Windows",
        "tab_general", "General & Monitors",
        "tab_scan", "Scan",
        "tab_resident", "Resident",
        "tab_log", "Log",
        "cfg_generic_ids", "Generic ID fragments (comma-sep.)",
        "cfg_max_attempts", "Maximum scan attempts",
        "cfg_timeout_ms", "Total timeout (ms)",
        "cfg_post_scan_ms", "Post-scan wait (ms)",
        "cfg_grace_ms", "Grace period (ms)",
        "cfg_task_wait_ms", "Task wait timeout (ms)",
        "cfg_poll_ms", "Polling interval (ms)",
        "cfg_task", "Scheduled task name",
        "cfg_cooldown_ms", "Cooldown between episodes (ms)",
        "cfg_log_path", "Log file path (empty = default)",
        "cfg_log_max_kb", "Max log size (KB)",
        "tip_language", "Interface language. 'en' is built in. Other codes (e.g. es, pt, fr) use MonitorRescanner.<code>.lang next to the script.",
        "tip_expected", "Number of active monitors that must be detected.",
        "tip_width", "Target horizontal resolution (in pixels) that one monitor must have.",
        "tip_height", "Target vertical resolution (in pixels) that one monitor must have.",
        "tip_minres", "Minimum distinct resolutions Windows must offer for the target monitor. Without EDID Windows offers few (e.g. 4); with EDID more (e.g. 13). 0 = do not check.",
        "tip_generic_ids", "Optional comma-separated ID fragments Windows assigns without EDID (e.g. Default_Monitor). Empty = do not check. Windows may lag when updating the ID.",
        "tip_exclude", "Ignore the primary monitor when searching for the target resolution (useful on laptops whose built-in screen already matches).",
        "tip_max_attempts", "Maximum number of device scans per recovery episode before giving up.",
        "tip_timeout_ms", "Maximum total duration of a recovery episode, in milliseconds.",
        "tip_post_scan_ms", "Time to wait after each scan for Windows to settle into a healthy state, in milliseconds.",
        "tip_grace_ms", "When all expected monitors are present but the target is not recovered yet, wait this long before rescanning (ms).",
        "tip_task_wait_ms", "Maximum time to wait for the elevated scan task to finish running, in milliseconds.",
        "tip_poll_ms", "How often monitor state is polled while waiting, in milliseconds (minimum 50).",
        "tip_task", "Name of the elevated scheduled task (default: ScanPnP). Changing it does not rename the existing task; if the new name does not exist, restarting will offer to create it.",
        "tip_interval", "Interval between periodic checks in seconds (0 = disabled, minimum 10 when enabled).",
        "tip_resume", "Check monitor state automatically after resuming from sleep.",
        "tip_resume_delay", "Seconds to wait after resuming from sleep before checking (1 to 600).",
        "tip_changes", "Check monitor state when Windows notifies a display change (WM_DISPLAYCHANGE).",
        "tip_cooldown_ms", "Minimum time between the end of one recovery episode and the start of the next automatic one (ms, minimum 5000).",
        "tip_startup", "Start MonitorRescanner automatically when signing in to Windows (HKCU Run entry).",
        "tip_log", "Enable writing diagnostic events to the log file.",
        "tip_log_path", "Custom log file path. Leave empty to use %TEMP%\MonitorRescanner.log.",
        "tip_log_max_kb", "Maximum log size in KB in resident mode before rotating to .1 (minimum 16).",
        "cfg_save", "Save",
        "cfg_cancel", "Cancel",
        "cfg_error", "Could not save the settings: {1}",
        "about_title", "About MonitorRescanner",
        "about_desc", "Recovers monitors that Windows does not detect properly.",
        "about_ini", "Configuration",
        "about_log", "Log",
        "no_log", "There is no log yet.",
        "task_missing", "The task '{1}' does not exist. Restart MonitorRescanner to install it."
    )

    toastGui := ""
    logReady := false
    resident := false
    paused := false
    busy := false           ; recovery episode in progress
    pauseSeq := 0           ; incremented on each pause so an in-progress episode stays cancelled even after a quick resume
    epPauseSeq := 0
    escCancelled := false
    resuming := false
    badSince := 0
    episodeEnd := 0
    failed := 0             ; failed episodes since the last OK state / reset
    failTotal := -1
    lastCheck := ""
    shortStatus := ""
    nums := []
    cfgGui := ""
    cfgTips := Map()
    cfgTipHwnd := 0
    aboutGui := ""

    ; Arguments: [maxAttempts] [timeoutMs] [expectedMonitors] --once --force --list --uninstall --version --help
    __New() {
        this.LoadConfig()

        ; Informational modes (require nothing else)
        if this.HasArg("--version") {
            MsgBox("MonitorRescanner v" MonitorRescanner.version, "MonitorRescanner")
            ExitApp()
        }
        if (this.HasArg("--help") || this.HasArg("-h") || this.HasArg("/?")) {
            this.ShowHelp()
            ExitApp()
        }

        ; Diagnostic mode: lists active monitors with their ID
        if (A_Args.Length >= 1 && A_Args[1] = "--list") {
            this.ShowList()
            ExitApp()
        }

        ; Internal modes (elevated process, launched with UAC): append to the launching instance's log
        if (A_Args.Length >= 1 && A_Args[1] = "--install-task") {
            this.logReady := MonitorRescanner.logEnabled
            this.RegisterTaskElevated()
            ExitApp()
        }
        if (A_Args.Length >= 1 && A_Args[1] = "--uninstall-task") {
            this.logReady := MonitorRescanner.logEnabled
            this.DeleteTaskElevated()
            ExitApp()
        }

        this.fnCloseToast := ObjBindMethod(this, "CloseToast")
        this.fnCancelScan := ObjBindMethod(this, "CancelByEsc")
        this.fnCfgTip := ObjBindMethod(this, "UpdateConfigTip")
        force := this.HasArg("--force")

        ; Another instance is already running: delegate actions without closing it
        if !this.SingleInstance() {
            if this.HasArg("--uninstall") {
                this.logReady := MonitorRescanner.logEnabled   ; append to the log without clearing it
                this.UninstallTask()
            } else {
                this.SendToResident(force ? 2 : this.HasArg("--once") ? 1 : 3)
            }
            ExitApp()
        }

        this.resident := !(force || this.HasArg("--once") || this.HasArg("--uninstall"))

        ; Once mode: fresh log (except on relaunch after install). Resident: append, with max size rotation
        if (this.resident || this.HasArg("--post-install"))
            this.logReady := true
        else
            this.InitLog()

        ; Uninstall: remove the scheduled task and exit
        if this.HasArg("--uninstall") {
            this.UninstallTask()
            ExitApp()
        }

        ; If the task does not exist on this machine yet, create it (after confirmation) and relaunch
        if !this.TaskExists() {
            this.Log("Task '" MonitorRescanner.taskName "' does not exist: installing (requires confirmation and administrator permission)")
            this.InstallTask()
            ExitApp()
        }

        ; Arguments (override the INI): --force anywhere;
        ; numbers in order: [maxAttempts] [timeoutMs] [expectedMonitors]
        MonitorRescanner.force := force
        for a in A_Args {
            if IsInteger(a)
                this.nums.Push(Integer(a))
        }
        this.ApplyNumbers()

        if this.resident
            this.StartResident()
        else
            this.RunOnce()
    }

    ApplyNumbers() {
        C := MonitorRescanner
        if (this.nums.Length >= 1)
            C.maxAttempts := this.nums[1]
        if (this.nums.Length >= 2)
            C.timeoutMs := this.nums[2]
        if (this.nums.Length >= 3)
            C.expectedMonitors := this.nums[3]
    }

    HasArg(name) {
        for a in A_Args {
            if (a = name)
                return true
        }
        return false
    }

    ShowHelp() {
        C := MonitorRescanner
        MsgBox(this.T("help_text", "v" C.version, C.iniPath, C.logEnabled ? C.logPath : this.T("log_disabled"))
            , this.T("help_title"))
    }

    ; ---------------- TEXTS / LANGUAGE ----------------

    ; Returns the text for the key in the selected language (or English if missing), inserting {1}, {2}...
    T(key, args*) {
        C := MonitorRescanner
        text := C.texts.Has(key) ? C.texts[key] : (C.EN.Has(key) ? C.EN[key] : key)
        if (args.Length) {
            try return Format(text, args*)
        }
        return text
    }

    ; Loads MonitorRescanner.<language>.lang (UTF-8, key=value format). If missing and language is not "en",
    ; creates it with the English texts as a starting point for translation.
    LoadLanguage() {
        C := MonitorRescanner
        C.texts := Map()

        if !RegExMatch(C.language, "^[A-Za-z]{2,3}([-_][A-Za-z0-9]{2,8})?$") {
            C.language := "en"
            return
        }

        SplitPath(A_ScriptFullPath, , &dir, , &name)
        path := dir "\" name "." C.language ".lang"

        if !FileExist(path) {
            if (StrLower(C.language) != "en")
                this.CreateLanguageFile(path)
            return
        }

        try content := FileRead(path, "UTF-8")
        catch
            return

        loop parse content, "`n", "`r" {
            line := Trim(A_LoopField)
            if (line = "" || SubStr(line, 1, 1) = ";" || SubStr(line, 1, 1) = "[")
                continue
            pos := InStr(line, "=")
            if (pos < 2)
                continue
            key := Trim(SubStr(line, 1, pos - 1))
            value := Trim(SubStr(line, pos + 1))
            if (value != "" && C.EN.Has(key))
                C.texts[key] := StrReplace(value, "\n", "`n")
        }
    }

    ; Creates a language file with the English texts as a starting point for translation
    CreateLanguageFile(path) {
        content := "; MonitorRescanner - language file (" MonitorRescanner.language ")`n"
        content .= "; Translate the text to the right of each equals sign and save the file as UTF-8.`n"
        content .= "; {1}, {2}... are values inserted by the program (keep them). \n is a line break.`n"
        content .= "; If a key is missing or empty, the English text is used.`n`n[Texts]`n"
        for key, value in MonitorRescanner.EN
            content .= key "=" StrReplace(value, "`n", "\n") "`n"
        try {
            f := FileOpen(path, "w", "UTF-8")
            f.Write(StrReplace(content, "`n", "`r`n"))
            f.Close()
        }
    }

    ; ---------------- SINGLE INSTANCE ----------------

    ; Returns false if another instance is already running.
    ; The mutex is created unowned: closing the handle is enough to release it.
    SingleInstance() {
        h := DllCall("CreateMutexW", "ptr", 0, "int", 0, "str", "Local\MonitorRescanner_SingleInstance", "ptr")
        if (A_LastError = 183) {   ; ERROR_ALREADY_EXISTS
            if h
                DllCall("CloseHandle", "ptr", h)
            return false
        }
        MonitorRescanner.mutex := h
        return true
    }

    ReleaseMutex() {
        if MonitorRescanner.mutex {
            DllCall("CloseHandle", "ptr", MonitorRescanner.mutex)
            MonitorRescanner.mutex := 0
        }
    }

    ; ---------------- CONFIGURATION (INI) ----------------

    LoadConfig() {
        C := MonitorRescanner
        SplitPath(A_ScriptFullPath, , &dir, , &name)
        C.iniPath := dir "\" name ".ini"

        if !FileExist(C.iniPath)
            this.CreateIni()

        C.language := Trim(this.ReadText("General", "Language", C.language))
        if (C.language = "")
            C.language := "en"

        C.expectedMonitors := Max(1, this.ReadInt("Monitors", "Expected", C.expectedMonitors))
        C.targetW := Max(1, this.ReadInt("Monitors", "Width", C.targetW))
        C.targetH := Max(1, this.ReadInt("Monitors", "Height", C.targetH))
        C.excludePrimary := this.ReadInt("Monitors", "ExcludePrimary", 0) != 0
        C.minResolutions := Max(0, this.ReadInt("Monitors", "MinResolutions", C.minResolutions))

        ; Comma-separated fragments; empty = do not check the ID
        C.genericIds := []
        for frag in StrSplit(this.ReadText("Monitors", "GenericIds", ""), ",", " `t") {
            if (frag != "")
                C.genericIds.Push(frag)
        }

        C.maxAttempts := Max(1, this.ReadInt("Scan", "MaxAttempts", C.maxAttempts))
        C.timeoutMs := Max(1000, this.ReadInt("Scan", "TimeoutMs", C.timeoutMs))
        C.postScanWaitMs := Max(0, this.ReadInt("Scan", "PostScanWaitMs", C.postScanWaitMs))
        C.graceMs := Max(0, this.ReadInt("Scan", "GraceMs", C.graceMs))
        C.taskWaitMs := Max(0, this.ReadInt("Scan", "TaskWaitMs", C.taskWaitMs))
        C.pollMs := Max(50, this.ReadInt("Scan", "PollMs", C.pollMs))

        task := Trim(this.ReadText("Scan", "Task", ""))
        C.taskName := (task != "") ? task : "ScanPnP"

        C.intervalSec := Min(86400, Max(0, this.ReadInt("Resident", "IntervalSec", 300)))
        if (C.intervalSec > 0)
            C.intervalSec := Max(10, C.intervalSec)
        C.onResume := this.ReadInt("Resident", "OnResume", 1) != 0
        C.resumeDelaySec := Min(600, Max(1, this.ReadInt("Resident", "ResumeDelaySec", 15)))
        C.watchChanges := this.ReadInt("Resident", "WatchChanges", 1) != 0
        C.cooldownMs := Max(5000, this.ReadInt("Resident", "CooldownMs", 30000))
        C.logMaxKB := Max(16, this.ReadInt("Log", "MaxKB", 512))

        C.logEnabled := this.ReadInt("Log", "Enabled", 1) != 0
        path := Trim(this.ReadText("Log", "Path", ""))
        C.logPath := (path != "") ? path : (A_Temp "\MonitorRescanner.log")

        this.LoadLanguage()
    }

    ReadText(section, key, default) {
        try return IniRead(MonitorRescanner.iniPath, section, key, default)
        return default
    }

    ReadInt(section, key, default) {
        value := Trim(this.ReadText(section, key, default))
        return IsInteger(value) ? Integer(value) : default
    }

    ; Creates the INI with default values. Plain ANSI ASCII so any editor handles it cleanly.
    CreateIni() {
        C := MonitorRescanner
        ids := ""
        for f in C.genericIds
            ids .= (ids = "" ? "" : ",") f

        template := "
        (
            ; MonitorRescanner - configuration
            ; Comments must be on their own line (inline ; comments after a value do not work).
            ; Command-line arguments override this file.
            
            [General]
            Language={1}
            
            [Monitors]
            Expected={2}
            Width={3}
            Height={4}
            ExcludePrimary={5}
            MinResolutions={6}
            GenericIds={7}
            
            [Scan]
            MaxAttempts={8}
            TimeoutMs={9}
            PostScanWaitMs={10}
            GraceMs={11}
            TaskWaitMs={12}
            PollMs={13}
            Task={14}
            
            [Resident]
            IntervalSec=300
            OnResume=1
            ResumeDelaySec=15
            WatchChanges=1
            CooldownMs=30000
            
            [Log]
            Enabled=1
            Path=
            MaxKB=512
        )"

        content := Format(template, C.language, C.expectedMonitors, C.targetW, C.targetH, C.excludePrimary ? 1 : 0
            , C.minResolutions, ids, C.maxAttempts, C.timeoutMs, C.postScanWaitMs, C.graceMs
            , C.taskWaitMs, C.pollMs, C.taskName)

        try {
            f := FileOpen(C.iniPath, "w", "CP0")
            f.Write(StrReplace(content, "`n", "`r`n"))
            f.Close()
        }
    }

    ; ---------------- LOG ----------------

    ; Deletes the previous log and starts a fresh one (only if enabled)
    InitLog() {
        if !MonitorRescanner.logEnabled
            return
        try FileDelete(MonitorRescanner.logPath)
        this.logReady := true
    }

    Log(text) {
        if !MonitorRescanner.logEnabled || !this.logReady
            return
        if this.resident {
            try {
                if (FileExist(MonitorRescanner.logPath) && FileGetSize(MonitorRescanner.logPath) > MonitorRescanner.logMaxKB * 1024)
                    FileMove(MonitorRescanner.logPath, MonitorRescanner.logPath ".1", true)
            }
        }
        try FileAppend(FormatTime(, "yyyy-MM-dd HH:mm:ss") " | " text "`n", MonitorRescanner.logPath, "UTF-8")
    }

    Exit(message, ms := 2000) {
        this.Log("END: " message)
        this.ShowToast(message, ms)
        ExitApp()
    }

    ; ---------------- DPI ----------------

    ; Switches the thread to physical DPI (per-monitor v2) and returns the previous context
    DpiPhysicalOn() {
        return DllCall("SetThreadDpiAwarenessContext", "ptr", -4, "ptr")
    }

    DpiRestore(prev) {
        if prev
            DllCall("SetThreadDpiAwarenessContext", "ptr", prev, "ptr")
    }

    ; ---------------- SCHEDULED TASK ----------------

    TaskExists() {
        return (RunWait('schtasks.exe /query /tn "' MonitorRescanner.taskName '"', , "Hide") = 0)
    }

    ; Task Scheduler states: 2 = queued, 4 = running
    TaskBusy(task) {
        try {
            state := task.State
            return (state = 2 || state = 4)
        }
        return false
    }

    ; Waits in three phases: (1) task starts, (2) task finishes, (3) logs the outcome.
    ; Returns true only if confirmed that the task started and finished within the timeout.
    WaitTaskFinished(ms) {
        try {
            svc := ComObject("Schedule.Service")
            svc.Connect()
            task := svc.GetFolder("\").GetTask(MonitorRescanner.taskName)
        } catch {
            this.Log("Task wait: could not query task state; continuing unconfirmed")
            return false
        }

        ; Phase 1: wait up to 2 s for the task to start (a very fast task might finish unseen)
        t0 := A_TickCount
        started := false
        while ((A_TickCount - t0) < 2000) {
            if this.IsCancelled() {
                this.Log("Task wait: cancelled")
                return false
            }
            if this.TaskBusy(task) {
                started := true
                break
            }
            Sleep(100)
        }
        if !started {
            this.Log("Task wait: not seen running within 2 s (may have finished quickly or failed to start)")
            return false
        }

        ; Phase 2: wait for it to finish
        t1 := A_TickCount
        while this.TaskBusy(task) {
            if this.IsCancelled() {
                this.Log("Task wait: cancelled")
                return false
            }
            if ((A_TickCount - t1) >= ms) {
                this.Log("Task wait: STILL running after " ms " ms; continuing unconfirmed")
                return false
            }
            Sleep(250)
        }
        this.Log("Task wait: finished after " (A_TickCount - t1) " ms")
        return true
    }

    ; Runs this same program with administrator privileges (UAC) and waits for it to exit.
    ; Throws if the user cancels the prompt.
    RunElevated(arg) {
        if A_IsCompiled
            RunWait('*RunAs "' A_ScriptFullPath '" ' arg)
        else
            RunWait('*RunAs "' A_AhkPath '" "' A_ScriptFullPath '" ' arg)
    }

    ; Asks the user (explaining why) before requesting administrator privileges
    InstallTask() {
        this.Log("Prompting user for confirmation before requesting administrator permission")
        answer := MsgBox(this.T("consent_text", MonitorRescanner.taskName), this.T("consent_title"), "YesNo Iconi")
        if (answer != "Yes") {
            this.Log("User declined to create the task")
            this.Exit(this.T("install_cancelled"), 3000)
        }
        this.Log("User agreed to create the task")

        try {
            this.Log("Requesting permission to register the task")
            this.RunElevated("--install-task")
        } catch {
            this.Exit(this.T("permission_cancelled"), 3000)
        }

        exists := this.TaskExists()
        this.Log("After installation, task " (exists ? "exists" : "does NOT exist"))
        if !exists
            this.Exit(this.T("task_register_failed", MonitorRescanner.taskName), 3500)

        ; Release mutex so the relaunched instance can start
        this.Log("Relaunching in normal mode")
        this.ReleaseMutex()
        this.Relaunch()
    }

    ; Removes the scheduled task (asks for UAC) and logs the event
    UninstallTask() {
        name := MonitorRescanner.taskName
        this.Log("Uninstall requested (--uninstall) | task=" name)

        if !this.TaskExists()
            this.Exit(this.T("task_not_found", name), 2500)

        try {
            this.Log("Requesting permission to remove the task")
            this.RunElevated("--uninstall-task")
        } catch {
            this.Exit(this.T("delete_cancelled", name), 3000)
        }

        exists := this.TaskExists()
        this.Log("After uninstall, task " (exists ? "STILL exists" : "no longer exists"))
        if exists
            this.Exit(this.T("task_delete_failed", name), 3500)
        this.SetStartup(false)
        this.SendToResident(4)
        this.Exit(this.T("task_deleted", name), 2500)
    }

    ; Relaunches in normal mode (unelevated) preserving original arguments
    Relaunch() {
        args := ' "--post-install"'
        for a in A_Args
            args .= ' "' a '"'
        if A_IsCompiled
            Run('"' A_ScriptFullPath '"' args)
        else
            Run('"' A_AhkPath '" "' A_ScriptFullPath '"' args)
    }

    RegisterTaskElevated() {
        ; ONEVENT with a nonexistent EventID: never triggers automatically, only on demand.
        ; conhost --headless runs pnputil without opening a console window.
        cmd := 'schtasks.exe /create /tn "' MonitorRescanner.taskName '" /tr "conhost.exe --headless pnputil.exe /scan-devices" /sc ONEVENT /ec System /mo "*[System[EventID=99999]]" /rl HIGHEST /f'
        code := RunWait(cmd, , "Hide")
        this.Log("schtasks /create returned " code " (elevated process)")
    }

    DeleteTaskElevated() {
        code := RunWait('schtasks.exe /delete /tn "' MonitorRescanner.taskName '" /f', , "Hide")
        this.Log("schtasks /delete returned " code " (elevated process)")
    }

    ; ---------------- MAIN LOGIC ----------------

    ; Once mode
    RunOnce() {
        C := MonitorRescanner
        this.LogConfig()
        this.Log("START" (C.force ? " (--force)" : "") " | " this.DiagnosisLog())
        r := this.RunEpisode(C.force)
        this.Exit(r.msg, r.state = "ok" ? 1800 : r.state = "fixed" ? 2200 : 3500)
    }

    LogConfig() {
        C := MonitorRescanner
        ids := ""
        for f in C.genericIds
            ids .= (ids = "" ? "" : ",") f
        this.Log("MonitorRescanner v" C.version " | Config: " C.iniPath " | language=" C.language " (" C.texts.Count " translated texts) | expected=" C.expectedMonitors
            " target=" C.targetW "x" C.targetH " excludePrimary=" (C.excludePrimary ? 1 : 0)
            " minResolutions=" C.minResolutions " genericIds=" ids
            " maxAttempts=" C.maxAttempts " timeoutMs=" C.timeoutMs " postScanMs=" C.postScanWaitMs
            " graceMs=" C.graceMs " task=" C.taskName)
    }

    CancelByEsc(*) {
        if !this.escCancelled {
            this.escCancelled := true
            this.Log("Scan cancelled by user (Esc)")
        }
    }

    IsCancelled() {
        return (this.pauseSeq != this.epPauseSeq) || this.escCancelled
    }

    ; One recovery episode. Returns {state: ok|fixed|failed|cancelled|error, msg}
    RunEpisode(force, initialGrace := true) {
        C := MonitorRescanner
        this.escCancelled := false
        try {
            try Hotkey("$Escape", this.fnCancelScan, "On")
            ; Except for --force: if already healthy (or all monitors present and settling), do not scan
            if !force && this.WaitStateOK(0, initialGrace)
                return { state: "ok", msg: this.T("monitors_ok", C.expectedMonitors, C.targetW, C.targetH) }

            start := A_TickCount
            attempt := 0

            while (attempt < C.maxAttempts) && ((A_TickCount - start) < C.timeoutMs) && !this.IsCancelled() {
                attempt++
                this.Log("Attempt " attempt "/" C.maxAttempts " | " this.DiagnosisLog())
                this.ShowToast(this.T("scanning", this.Diagnosis(), attempt, C.maxAttempts))

                ; A nonzero code usually means the previous attempt's task is still running: keep waiting
                try code := RunWait('schtasks.exe /run /tn "' C.taskName '"', , "Hide")
                catch Error as e
                    return { state: "error", msg: this.T("schtasks_error", e.Message) }
                this.Log("schtasks /run returned " code)

                ; Do not rescan until the task finishes and Windows has time to settle
                this.WaitTaskFinished(C.taskWaitMs)
                if this.IsCancelled()
                    break

                if this.WaitStateOK(C.postScanWaitMs)
                    return { state: "fixed", msg: this.T("monitor_fixed", C.targetW, C.targetH, attempt) }
            }

            if this.IsCancelled()
                return { state: "cancelled", msg: this.escCancelled ? this.T("scan_cancelled") : "", byEsc: this.escCancelled }
            return { state: "failed", msg: this.T("failed", attempt, this.Diagnosis()) }
        } finally {
            try Hotkey("$Escape", "Off")
        }
    }

    ; Polls every pollMs (at least once) until state is OK or timeout expires.
    ; If all monitors are present but the target is not recovered, extends the wait up to
    ; graceMs so it can settle (e.g. Windows reading EDID), without rescanning.
    ; If the count drops again after being full, returns false immediately.
    WaitStateOK(ms, useGrace := true) {
        C := MonitorRescanner
        deadline := A_TickCount + ms
        last := ""
        fullSince := 0
        loop {
            ev := this.Evaluate()
            state := this.DiagnosisLog(ev)
            if (state != last) {
                this.Log("State: " state)
                last := state
            }

            if ev.ok
                return true
            if this.IsCancelled()
                return false

            if (useGrace && ev.total = C.expectedMonitors) {
                if !fullSince
                    fullSince := A_TickCount
                deadline := Max(deadline, fullSince + C.graceMs)
            } else if (useGrace && fullSince) {
                this.Log("Monitor count dropped again; will rescan")
                return false
            }

            if (A_TickCount >= deadline)
                return false
            Sleep(C.pollMs)
        }
    }

    ; ---------------- MONITORS ----------------

    ; Lists active monitors: display name, hardware ID, physical resolution and whether it is primary (p).
    ; If a monitor appears or disappears during enumeration, it is skipped.
    ListMonitors() {
        primaryName := ""
        if MonitorRescanner.excludePrimary {
            try primaryName := MonitorGetName(this.GetActualPrimaryMonitor())
        }

        list := []
        crit := A_IsCritical
        Critical("On")
        prev := this.DpiPhysicalOn()
        try {
            resolutions := Map()
            loop MonitorGetCount() {
                i := A_Index
                try {
                    MonitorGet(i, &l, &t, &r, &b)
                    resolutions[MonitorGetName(i)] := { w: r - l, h: b - t }
                }
            }

            adapter := 0
            loop {
                dd := Buffer(840, 0)                ; DISPLAY_DEVICE (WCHAR)
                NumPut("uint", 840, dd, 0)
                if !DllCall("EnumDisplayDevicesW", "ptr", 0, "uint", adapter, "ptr", dd, "uint", 0)
                    break
                adapter++

                if !(NumGet(dd, 324, "uint") & 1)   ; DISPLAY_DEVICE_ATTACHED_TO_DESKTOP
                    continue

                name := StrGet(dd.Ptr + 4, 32)

                ; Second level: the monitor attached to that adapter (flag 1 = interface path, unique per port)
                mon := Buffer(840, 0)
                NumPut("uint", 840, mon, 0)
                if !DllCall("EnumDisplayDevicesW", "str", name, "uint", 0, "ptr", mon, "uint", 1)
                    continue

                res := resolutions.Has(name) ? resolutions[name] : { w: 0, h: 0 }
                list.Push({ name: name, id: StrGet(mon.Ptr + 328, 128), w: res.w, h: res.h
                    , p: (primaryName != "" && name = primaryName) })
            }
        } finally {
            this.DpiRestore(prev)
            Critical(crit)
        }
        return list
    }

    ; Number of distinct resolutions (width x height) Windows offers for that display.
    ; Without EDID there are usually very few; with EDID, significantly more.
    CountResolutions(displayName) {
        dm := Buffer(220, 0)                ; DEVMODEW
        NumPut("ushort", 220, dm, 68)       ; dmSize
        seen := Map()
        i := 0
        while DllCall("EnumDisplaySettingsW", "str", displayName, "uint", i, "ptr", dm) {
            seen[NumGet(dm, 172, "uint") "x" NumGet(dm, 176, "uint")] := true   ; dmPelsWidth x dmPelsHeight
            i++
            if (i > 3000)
                break
        }
        return seen.Count
    }

    ; Returns the generic fragment contained in the ID (e.g. "Default_Monitor"), or "" if no match
    ; or the check is disabled
    GenericId(id) {
        for frag in MonitorRescanner.genericIds {
            if (frag != "" && InStr(id, frag))
                return frag
        }
        return ""
    }

    ; Snapshots and evaluates state. Returns {ok, text, total, list}.
    ; OK = expected monitor count AND a (non-excluded) monitor at the target resolution offering at least
    ; minResolutions modes and, if genericIds is configured, whose ID is not generic.
    Evaluate() {
        C := MonitorRescanner
        list := this.ListMonitors()
        ev := { ok: false, text: "", total: MonitorGetCount(), list: list }

        if (ev.total != C.expectedMonitors) {
            ev.text := this.T("detected", ev.total, C.expectedMonitors)
            return ev
        }

        reason := ""
        summary := ""
        for m in list {
            atTarget := (m.w = C.targetW && m.h = C.targetH)
            excluded := (C.excludePrimary && m.p)
            summary .= (summary = "" ? "" : ", ") m.w "x" m.h (excluded ? " (" this.T("primary_excluded") ")" : "")
            if (!atTarget || excluded)
                continue

            m.modes := this.CountResolutions(m.name)
            generic := this.GenericId(m.id)
            if (C.minResolutions > 0 && m.modes < C.minResolutions) {
                reason := this.T("monitor_few_modes", m.w, m.h, m.modes, C.minResolutions)
            } else if (generic != "") {
                reason := this.T("monitor_no_edid", m.w, m.h, generic)
            } else {
                ev.ok := true
                ev.text := this.T("monitor_present", m.w, m.h)
                return ev
            }
        }

        ev.text := (reason != "") ? reason : this.T("no_monitor", C.targetW, C.targetH, summary)
        return ev
    }

    Diagnosis() {
        return this.Evaluate().text
    }

    ; Log version: appends the full list with name, resolution, ID and, if counted, number of modes
    DiagnosisLog(ev := "") {
        if !MonitorRescanner.logEnabled
            return ""
        if !IsObject(ev)
            ev := this.Evaluate()
        detail := ""
        for m in ev.list
            detail .= " [" m.name " " m.w "x" m.h " " SubStr(m.id, 1, 28) (m.HasProp("modes") ? " modes=" m.modes : "") "]"
        return ev.text " | total=" ev.total "/" MonitorRescanner.expectedMonitors " |" detail
    }

    ShowList() {
        text := ""
        for m in this.ListMonitors()
            text .= m.name "  " m.w "x" m.h "  (" this.T("list_modes", this.CountResolutions(m.name)) ")`n" m.id "`n`n"
        MsgBox(text = "" ? this.T("list_empty") : text, this.T("list_title"))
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

    ; Each message creates a new window whose height fits the text; then the previous one is closed.
    ShowToast(message, closeAfterMs := 0) {
        SetTimer(this.fnCloseToast, 0)
        previous := this.toastGui

        g := Gui("+AlwaysOnTop +ToolWindow -Caption +Border")
        g.BackColor := "1E1E1E"
        g.SetFont("s10 cWhite", "Segoe UI")
        g.MarginX := 10
        g.MarginY := 12
        g.Add("Text", "w380 Center", message)

        ; Created hidden to measure its actual size and center with those values
        g.Show("Hide")
        g.GetPos(, , &actualW, &actualH)

        primary := this.GetActualPrimaryMonitor()
        MonitorGetWorkArea(primary, &mLeft, &mTop, &mRight, &mBottom)
        xPos := mLeft + ((mRight - mLeft) - actualW) // 2
        yPos := mTop + ((mBottom - mTop) - actualH) // 2
        g.Show("x" xPos " y" yPos " NoActivate")

        this.toastGui := g
        if IsObject(previous)
            previous.Destroy()

        if (closeAfterMs > 0) {
            Sleep(closeAfterMs)
            g.Destroy()
            this.toastGui := ""
        }
    }

    CloseToast() {
        if IsObject(this.toastGui)
            this.toastGui.Destroy()
        this.toastGui := ""
    }

    ; Shows a toast that closes automatically without blocking
    Notify(message, ms := 3000) {
        this.ShowToast(message)
        SetTimer(this.fnCloseToast, -ms)
    }

    ; ---------------- RESIDENT ----------------

    StartResident() {
        C := MonitorRescanner
        this.fnPeriodic := ObjBindMethod(this, "Check", "periodic")
        this.fnRecheck := ObjBindMethod(this, "Check", "recheck")
        this.fnChange := ObjBindMethod(this, "Check", "display change")
        this.fnResume := ObjBindMethod(this, "OnResume")
        this.fnForce := ObjBindMethod(this, "Recover", true, "manual")

        this.shortStatus := this.T("status_checking")
        this.BuildMenu()
        OnMessage(0x218, ObjBindMethod(this, "OnPower"))          ; WM_POWERBROADCAST
        OnMessage(0x7E, ObjBindMethod(this, "OnDisplayChange"))   ; WM_DISPLAYCHANGE
        OnMessage(this.IpcMessage(), ObjBindMethod(this, "OnCommand"))
        WinSetTitle(C.residentTitle, A_ScriptHwnd)
        Persistent()

        this.LogConfig()
        this.Log("RESIDENT started | intervalSec=" C.intervalSec " onResume=" (C.onResume ? 1 : 0)
            " resumeDelaySec=" C.resumeDelaySec " watchChanges=" (C.watchChanges ? 1 : 0) " cooldownMs=" C.cooldownMs)
        this.SchedulePeriodic()
        SetTimer(this.fnRecheck, -1000)
    }

    SchedulePeriodic() {
        ms := MonitorRescanner.intervalSec * 1000
        SetTimer(this.fnPeriodic, (ms && !this.paused) ? ms : 0)
    }

    ; Only inspects state. Acts if it is bad and persists for at least graceMs.
    Check(origin) {
        C := MonitorRescanner
        if (this.paused || this.busy || this.resuming)
            return
        ev := this.Evaluate()
        state := this.DiagnosisLog(ev)
        if (state != this.lastCheck) {
            this.Log("Check (" origin "): " state)
            this.lastCheck := state
        }
        this.SetStatus(ev.ok ? this.T("status_ok") : ev.text)

        if ev.ok {
            this.badSince := 0
            this.failed := 0
            SetTimer(this.fnRecheck, 0)
            return
        }
        ; After a failure do not retry while nothing changes (nor more than N times in a row)
        if (this.failed >= C.maxFailedEpisodes || (this.failed && ev.total = this.failTotal))
            return
        if !this.badSince {
            this.badSince := A_TickCount
            SetTimer(this.fnRecheck, -(C.graceMs + 250))
            return
        }
        remaining := this.badSince + C.graceMs - A_TickCount
        if this.episodeEnd
            remaining := Max(remaining, this.episodeEnd + C.cooldownMs - A_TickCount)
        if (remaining > 0) {
            SetTimer(this.fnRecheck, -(remaining + 100))
            return
        }
        this.Recover(false, origin)
    }

    Recover(force, reason) {
        if this.busy {
            this.Log("Request ignored (" reason "): a recovery is already in progress")
            return
        }
        this.busy := true
        this.epPauseSeq := this.pauseSeq
        SetTimer(this.fnRecheck, 0)
        if force
            this.failed := 0
        r := { state: "error", msg: "", byEsc: false }
        try {
            this.SetStatus(this.T("status_scanning"))
            this.Log("EPISODE (" reason (force ? ", forced" : "") ") | " this.DiagnosisLog())
            if this.TaskExists()
                r := this.RunEpisode(force, false)
            else
                r.msg := this.T("task_missing", MonitorRescanner.taskName)
        } catch Error as e {
            r.msg := e.Message
        } finally {
            byEsc := (r.HasProp("byEsc") && r.byEsc)
            if (r.state = "failed" || r.state = "error") {
                this.failed++
                try this.failTotal := MonitorGetCount()
            } else if (r.state = "cancelled" && byEsc) {
                this.failed := Max(this.failed, 1)
                try this.failTotal := MonitorGetCount()
            } else if (r.state != "cancelled") {
                this.failed := 0
            }
            this.episodeEnd := A_TickCount
            this.badSince := 0
            this.busy := false
        }
        this.Log("END EPISODE: " r.state " " r.msg)

        if (r.state = "cancelled") {
            if (r.HasProp("byEsc") && r.byEsc) {
                this.Notify(r.msg, 2500)
                this.SetStatus(this.paused ? this.T("status_paused") : r.msg)
            } else {
                this.CloseToast()
                this.SetStatus(this.T(this.paused ? "status_paused" : "status_checking"))
                if !this.paused
                    SetTimer(this.fnRecheck, -100)
            }
            return
        }
        if (r.state != "ok")
            this.Notify(r.msg, r.state = "fixed" ? 2500 : 4000)
        if this.paused
            this.SetStatus(this.T("status_paused"))
        else if (r.state = "ok" || r.state = "fixed")
            this.SetStatus(this.T("status_ok"))
        else
            this.SetStatus(r.msg)
    }

    ; ---------------- EVENTS ----------------

    OnPower(wParam, *) {
        this.Log("WM_POWERBROADCAST wParam=" Format("0x{:X}", wParam))
        if (wParam = 0x4) {     ; PBT_APMSUSPEND
            this.badSince := 0
        } else if ((wParam = 0x12 || wParam = 0x7) && MonitorRescanner.onResume) {
            this.resuming := true         ; 0x12 and 0x07 may arrive together: timer is reset
            SetTimer(this.fnRecheck, 0)
            SetTimer(this.fnChange, 0)
            SetTimer(this.fnResume, -MonitorRescanner.resumeDelaySec * 1000)
        }
        return true
    }

    OnResume() {
        if this.busy {
            SetTimer(this.fnResume, -2000)
            return
        }
        this.resuming := false
        this.failed := 0
        this.badSince := 0
        this.episodeEnd := 0
        this.lastCheck := ""
        this.Check("resume")
    }

    OnDisplayChange(*) {
        ; Ignore display changes caused by our own scan (busy)
        if (MonitorRescanner.watchChanges && !this.busy && !this.paused && !this.resuming)
            SetTimer(this.fnChange, -3000)     ; debounce
    }

    ; ---------------- INTER-INSTANCE COMMUNICATION ----------------

    IpcMessage() {
        return DllCall("RegisterWindowMessageW", "str", "MonitorRescanner_Command", "uint")
    }

    ; 1 = check, 2 = force, 3 = settings, 4 = exit
    SendToResident(command) {
        DetectHiddenWindows(true)
        SetTitleMatchMode(3)
        loop 10 {
            if (hwnd := WinExist(MonitorRescanner.residentTitle " ahk_class AutoHotkey")) {
                try PostMessage(this.IpcMessage(), command, 0, , hwnd)
                return
            }
            Sleep(200)
        }
    }

    OnCommand(command, *) {
        if (command = 1)
            SetTimer(this.fnRecheck, -10)
        else if (command = 2)
            SetTimer(this.fnForce, -10)
        else if (command = 3)
            SetTimer(ObjBindMethod(this, "ShowConfig"), -10)
        else if (command = 4)
            SetTimer(() => ExitApp(), -10)
        return true
    }

    ; ---------------- TRAY ----------------

    BuildMenu() {
        m := A_TrayMenu
        m.Delete()
        m.Add(this.T("status_checking"), (*) => 0)
        m.Disable("1&")
        m.Add()
        m.Add(this.T("menu_scan"), (*) => SetTimer(this.fnForce, -10))
        m.Add(this.T(this.paused ? "menu_resume" : "menu_pause"), (*) => this.TogglePause())
        m.Add(this.T("menu_settings"), (*) => this.ShowConfig())
        m.Add(this.T("menu_log"), (*) => this.ViewLog())
        m.Add(this.T("menu_about"), (*) => this.ShowAbout())
        m.Add()
        m.Add(this.T("menu_exit"), (*) => ExitApp())
        m.Default := this.T("menu_settings")
        m.ClickCount := 2
        this.SetStatus(this.shortStatus)
    }

    SetStatus(text) {
        this.shortStatus := text
        A_IconTip := SubStr("MonitorRescanner`n" text, 1, 127)
        try A_TrayMenu.Rename("1&", SubStr(StrReplace(text, "&", "&&"), 1, 100))
        try A_TrayMenu.Disable("1&")
    }

    TogglePause() {
        this.paused := !this.paused
        this.Log(this.paused ? "Monitoring paused" : "Monitoring resumed")
        if this.paused {
            this.pauseSeq++
            SetTimer(this.fnRecheck, 0)
            SetTimer(this.fnChange, 0)
            this.shortStatus := this.T("status_paused")
        } else {
            this.failed := 0
            this.badSince := 0
            this.lastCheck := ""
            this.shortStatus := this.T("status_checking")
            SetTimer(this.fnRecheck, -100)
        }
        this.SchedulePeriodic()
        this.BuildMenu()
    }

    ViewLog() {
        if FileExist(MonitorRescanner.logPath) {
            try Run('notepad.exe "' MonitorRescanner.logPath '"')
        } else {
            this.Notify(this.T("no_log"), 2000)
        }
    }

    ; ---------------- SETTINGS WINDOW ----------------

    WrapTip(text, maxLen := 58) {
        out := ""
        line := ""
        for word in StrSplit(text, " ") {
            if (line = "") {
                line := word
            } else if (StrLen(line) + 1 + StrLen(word) <= maxLen) {
                line .= " " word
            } else {
                out .= (out = "" ? "" : "`n") line
                line := word
            }
        }
        return out . (out = "" ? "" : "`n") line
    }

    RegisterTip(ctrlHwnd, text) {
        if (ctrlHwnd && text != "")
            this.cfgTips[ctrlHwnd] := this.WrapTip(text)
    }

    HideConfigTip() {
        if this.cfgTipHwnd {
            ToolTip()
            this.cfgTipHwnd := 0
        }
    }

    UpdateConfigTip() {
        if (!IsObject(this.cfgGui) || !WinActive(this.cfgGui.Hwnd)) {
            this.HideConfigTip()
            return
        }
        MouseGetPos(, , &winHwnd, &ctrlHwnd, 2)
        if (winHwnd != this.cfgGui.Hwnd || !ctrlHwnd || !this.cfgTips.Has(ctrlHwnd)) {
            this.HideConfigTip()
            return
        }
        if (ctrlHwnd != this.cfgTipHwnd) {
            this.cfgTipHwnd := ctrlHwnd
            ToolTip(this.cfgTips[ctrlHwnd])
        }
    }

    ShowConfig() {
        if IsObject(this.cfgGui) {
            this.cfgGui.Show()
            SetTimer(this.fnCfgTip, 120)
            return
        }
        K := MonitorRescanner
        g := Gui("-MinimizeBox", this.T("cfg_title"))
        g.SetFont("s9", "Segoe UI")
        g.OnEvent("Close", (*) => this.CloseConfig())
        g.OnEvent("Escape", (*) => this.CloseConfig())
        ctl := Map()
        this.cfgTips := Map()
        this.cfgTipHwnd := 0

        tabs := g.Add("Tab3", "xm ym w460 h285"
            , [this.T("tab_general"), this.T("tab_scan"), this.T("tab_resident"), this.T("tab_log")])

        addNum(key, value, first := false) {
            lbl := g.Add("Text", (first ? "xm+14 ym+38" : "xm+14 y+14") " w235", this.T("cfg_" key))
            ctrl := g.Add("Edit", "x+10 yp-3 w100 Number", value)
            ctl[key] := ctrl
            tip := this.T("tip_" key)
            this.RegisterTip(lbl.Hwnd, tip)
            this.RegisterTip(ctrl.Hwnd, tip)
        }
        addText(key, value, first := false) {
            lbl := g.Add("Text", (first ? "xm+14 ym+38" : "xm+14 y+14") " w235", this.T("cfg_" key))
            ctrl := g.Add("Edit", "x+10 yp-3 w180", value)
            ctl[key] := ctrl
            tip := this.T("tip_" key)
            this.RegisterTip(lbl.Hwnd, tip)
            this.RegisterTip(ctrl.Hwnd, tip)
        }
        addCheck(key, checked, first := false) {
            ctrl := g.Add("Checkbox", (first ? "xm+14 ym+38" : "xm+14 y+12") " w415 Checked" (checked ? 1 : 0), this.T("cfg_" key))
            ctl[key] := ctrl
            this.RegisterTip(ctrl.Hwnd, this.T("tip_" key))
        }

        ; Tab 1: General & Monitors
        tabs.UseTab(1)
        languages := ["en"]
        SplitPath(A_ScriptFullPath, , &dir, , &name)
        loop files dir "\" name ".*.lang" {
            code := SubStr(A_LoopFileName, StrLen(name) + 2, -5)
            if (code != "en")
                languages.Push(code)
        }
        lblLang := g.Add("Text", "xm+14 ym+38 w235", this.T("cfg_language"))
        ctl["language"] := g.Add("ComboBox", "x+10 yp-3 w100", languages)
        ctl["language"].Text := K.language
        tipLang := this.T("tip_language")
        this.RegisterTip(lblLang.Hwnd, tipLang)
        this.RegisterTip(ctl["language"].Hwnd, tipLang)
        if (cbEdit := DllCall("GetWindow", "ptr", ctl["language"].Hwnd, "uint", 5, "ptr"))   ; GW_CHILD
            this.RegisterTip(cbEdit, tipLang)

        genericStr := ""
        for frag in K.genericIds
            genericStr .= (genericStr = "" ? "" : ", ") frag

        addNum("expected", K.expectedMonitors)
        addNum("width", K.targetW)
        addNum("height", K.targetH)
        addNum("minres", K.minResolutions)
        addText("generic_ids", genericStr)
        addCheck("exclude", K.excludePrimary)

        ; Tab 2: Scan
        tabs.UseTab(2)
        addNum("max_attempts", K.maxAttempts, true)
        addNum("timeout_ms", K.timeoutMs)
        addNum("post_scan_ms", K.postScanWaitMs)
        addNum("grace_ms", K.graceMs)
        addNum("task_wait_ms", K.taskWaitMs)
        addNum("poll_ms", K.pollMs)
        addText("task", K.taskName)

        ; Tab 3: Resident
        tabs.UseTab(3)
        addNum("interval", K.intervalSec, true)
        addNum("resume_delay", K.resumeDelaySec)
        addNum("cooldown_ms", K.cooldownMs)
        addCheck("resume", K.onResume)
        addCheck("changes", K.watchChanges)
        addCheck("startup", this.IsStartupEnabled())

        ; Tab 4: Log
        tabs.UseTab(4)
        addCheck("log", K.logEnabled, true)
        addText("log_path", this.ReadText("Log", "Path", ""))
        addNum("log_max_kb", K.logMaxKB)

        tabs.UseTab()
        tabs.GetPos(&tx, &ty, &tw, &th)
        btnW := 100
        btnGap := 10
        btnY := ty + th + 12
        cancelX := tx + tw - btnW
        saveX := cancelX - btnGap - btnW
        g.Add("Button", "x" saveX " y" btnY " w" btnW " Default", this.T("cfg_save")).OnEvent("Click", (*) => this.SaveConfig(ctl))
        g.Add("Button", "x" cancelX " y" btnY " w" btnW, this.T("cfg_cancel")).OnEvent("Click", (*) => this.CloseConfig())
        this.cfgGui := g
        g.Show()
        SetTimer(this.fnCfgTip, 120)
    }

    CloseConfig() {
        SetTimer(this.fnCfgTip, 0)
        this.HideConfigTip()
        this.cfgTips := Map()
        if IsObject(this.cfgGui)
            this.cfgGui.Destroy()
        this.cfgGui := ""
    }

    SaveConfig(ctl) {
        C_ := MonitorRescanner
        try {
            language := Trim(ctl["language"].Text)
            IniWrite(language = "" ? "en" : language, C_.iniPath, "General", "Language")
            for d in [["Monitors", "Expected", "expected"], ["Monitors", "Width", "width"], ["Monitors", "Height", "height"]
                , ["Monitors", "MinResolutions", "minres"]
                , ["Scan", "MaxAttempts", "max_attempts"], ["Scan", "TimeoutMs", "timeout_ms"]
                , ["Scan", "PostScanWaitMs", "post_scan_ms"], ["Scan", "GraceMs", "grace_ms"]
                , ["Scan", "TaskWaitMs", "task_wait_ms"], ["Scan", "PollMs", "poll_ms"]
                , ["Resident", "IntervalSec", "interval"], ["Resident", "ResumeDelaySec", "resume_delay"]
                , ["Resident", "CooldownMs", "cooldown_ms"], ["Log", "MaxKB", "log_max_kb"]] {
                if IsInteger(ctl[d[3]].Value)      ; empty = leave unchanged
                    IniWrite(ctl[d[3]].Value, C_.iniPath, d[1], d[2])
            }
            for d in [["Monitors", "GenericIds", "generic_ids"], ["Scan", "Task", "task"], ["Log", "Path", "log_path"]]
                IniWrite(Trim(ctl[d[3]].Value), C_.iniPath, d[1], d[2])
            for d in [["Monitors", "ExcludePrimary", "exclude"], ["Resident", "OnResume", "resume"]
                , ["Resident", "WatchChanges", "changes"], ["Log", "Enabled", "log"]]
                IniWrite(ctl[d[3]].Value, C_.iniPath, d[1], d[2])
            this.SetStartup(ctl["startup"].Value)
        } catch Error as e {
            MsgBox(this.T("cfg_error", e.Message), "MonitorRescanner", "Icon!")
            return
        }
        this.CloseConfig()

        ; Apply without restarting. Saved values replace command-line numbers
        this.nums := []
        this.LoadConfig()
        if !MonitorRescanner.watchChanges
            SetTimer(this.fnChange, 0)
        if !MonitorRescanner.onResume {
            SetTimer(this.fnResume, 0)
            this.resuming := false
        }
        if !this.busy {
            this.failed := 0
            this.badSince := 0
            this.lastCheck := ""
            this.shortStatus := this.T(this.paused ? "status_paused" : "status_checking")
        }
        this.Log("Settings saved and applied")
        this.LogConfig()
        this.BuildMenu()
        this.SchedulePeriodic()
        if (!this.busy && !this.paused)
            SetTimer(this.fnRecheck, -500)
    }

    IsStartupEnabled() {
        try return RegRead(MonitorRescanner.runKey, "MonitorRescanner") != ""
        return false
    }

    SetStartup(enable) {
        if enable {
            cmd := A_IsCompiled ? '"' A_ScriptFullPath '"' : '"' A_AhkPath '" "' A_ScriptFullPath '"'
            RegWrite(cmd, "REG_SZ", MonitorRescanner.runKey, "MonitorRescanner")
        } else {
            try RegDelete(MonitorRescanner.runKey, "MonitorRescanner")
        }
    }

    ; Uses a Gui instead of MsgBox so it does not block an episode in progress
    ShowAbout() {
        if IsObject(this.aboutGui)
            this.aboutGui.Destroy()
        C := MonitorRescanner
        g := Gui("-MinimizeBox", this.T("about_title"))
        g.SetFont("s9", "Segoe UI")
        g.Add("Text", "w420", "MonitorRescanner v" C.version "`n" this.T("about_desc"))
        g.Add("Text", "y+12", this.T("about_ini"))
        g.Add("Edit", "w420 ReadOnly -Tabstop", C.iniPath)
        g.Add("Text", "y+8", this.T("about_log"))
        g.Add("Edit", "w420 ReadOnly -Tabstop", C.logEnabled ? C.logPath : this.T("log_disabled"))
        g.OnEvent("Escape", (*) => g.Hide())
        this.aboutGui := g
        g.Show()
    }
}

app := MonitorRescanner()