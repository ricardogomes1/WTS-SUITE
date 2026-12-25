#requires -version 3.0
<#
==============================================================================
 WTS SUITE V12 - OTIMIZACAO, DIAGNOSTICO E REPARO PARA SERVIDORES WTS/RDS
 Windows Server 2012 / 2012 R2 / 2016 / 2019 / 2022 - ambientes KVM / OCI / QCOW2
 Requer PowerShell 3.0 ou mais novo (o que ja vem no Server 2012)
 Funciona com RDS nativo e com TSplus.
==============================================================================

 Une o V10 (seguro, auditoria) e o OTIMIZADOR MESTRE V7 (agressivo), mais o
 OTIMIZADOR-HEAP-WIN32K, com uma regra central:

   NADA AQUI PODE INTERROMPER USUARIOS CONECTADOS VIA RDP.

   - Nao reinicia TermService, Spooler, rede nem o servidor.
   - Nao desativa RSS, autotuning, NetBIOS, LLMNR nem a busca do Windows.
   - Nao apaga TEMP de usuarios logados nem a fila de impressao.
   - Ajustes de usuario vao para o perfil Default (novos perfis) ou politicas
     de maquina, nao para o HKCU de quem executa.
   - Tudo que e alterado e salvo em backup JSON e pode ser desfeito (Rollback).
   - Reparos que pesam no servidor ou exigem reboot pedem confirmacao antes.

 USO
   Menu interativo (recomendado):  ABRIR_WTS_SUITE.bat
   Linha de comando:
     .\WTS_Suite.ps1                                 -> menu
     .\WTS_Suite.ps1 -Acao Diagnostico               -> so leitura + HTML
     .\WTS_Suite.ps1 -Acao Analisar                  -> analise inteligente: problemas + sugestoes (nao altera)
     .\WTS_Suite.ps1 -Acao Analisar -Yes             -> analisa e aplica so as sugestoes recomendadas (seguras)
     .\WTS_Suite.ps1 -Acao Simular                   -> mostra o que mudaria
     .\WTS_Suite.ps1 -Acao Otimizar [-Yes]           -> aplica com backup
     .\WTS_Suite.ps1 -Acao HeapSimular | Heap        -> desktop heap / TSplus
     .\WTS_Suite.ps1 -Acao Rollback -BackupFile "C:\Logs\WTS_Backup\Backup_x.json"
     .\WTS_Suite.ps1 -Acao Otimizar -Perfil Leve|Padrao|Maximo -Yes
     .\WTS_Suite.ps1 -Acao Suporte                  -> gera zip para suporte
     .\WTS_Suite.ps1 -Acao RelatorioCliente         -> relatorio com logo e nota 0-100
     .\WTS_Suite.ps1 -Acao Alertas                  -> coleta + alertas (usado pela tarefa)
   Configuracao (alertas, logo, atualizacao): C:\ProgramData\WTS_Suite\WTS_Suite.config.json
   Interface grafica: WTS_Suite_GUI.ps1 (ABRIR_WTS_SUITE.bat)
   Gerenciador de sessoes (logoff em lote, reset, processos): WTS_Sessoes.ps1
     (ABRIR_GERENCIADOR_SESSOES.bat ou opcao 21 do menu)

 Saidas: C:\Logs (log .log, relatorio .html, backups em C:\Logs\WTS_Backup)
==============================================================================
#>
[CmdletBinding()]
param(
    [ValidateSet('Menu','Analisar','Diagnostico','Simular','Otimizar','HeapSimular','Heap','Rollback','Agendado','Suporte','Alertas','RelatorioCliente','Biblioteca')]
    [string]$Acao = 'Menu',
    [string]$BackupFile = '',
    [ValidateSet('','Leve','Padrao','Maximo')]
    [string]$Perfil = '',
    [switch]$ComWindowsUpdate,
    [switch]$Yes
)
$SuitePath = $PSCommandPath
$script:SuiteVersion = '13.0'

# ==============================================================================
# FLAGS DE CONFIGURACAO  ($true = executa / $false = nao executa)
# ==============================================================================

# ---------- OTIMIZACAO (opcao 2/3 do menu) -----------------------------------
$Cfg_PowerPlan            = $true   # Plano de energia "Alto desempenho"            [imediato]
$Cfg_DisableHibernation   = $true   # powercfg /h off (libera hiberfil.sys)         [imediato]
$Cfg_Services             = $true   # Telemetria, Mapas, Xbox, SysMain, RetailDemo  [imediato]
$Cfg_UserServiceTemplates = $true   # OneSyncSvc/PimIndex/Messaging por usuario     [proximo logon]
$Cfg_ScheduledTasks       = $true   # CEIP, Compatibility Appraiser, Maps, Feedback [imediato]
$Cfg_MachinePolicies      = $true   # Telemetria, Cortana/Web na busca, conteudo
                                    # sugerido, animacao 1o logon, Server Manager   [imediato/logon]
$Cfg_BrowserPolicies      = $true   # Edge/Chrome sem Startup Boost e sem 2o plano  [proxima abertura]
$Cfg_RdpTcpOnly           = $true   # RDP so por TCP (SelectTransport=1): evita tela preta/congelamento por UDP [novas conexoes]
$Cfg_CpuScheduling        = $true   # Win32PrioritySeparation=0x26 (prioriza apps)  [imediato]
$Cfg_FairShare            = $true   # Garante Fair Share CPU/Disco/Rede do RDS      [reboot]
$Cfg_NtfsLastAccess       = $true   # Desliga atualizacao de "ultimo acesso"        [reboot]
$Cfg_NtfsMemoryUsage      = $true   # NtfsMemoryUsage=2 (so com RAM >= 16 GB)       [reboot]
$Cfg_Ntfs8dot3            = $false  # Desliga nomes curtos 8.3 (cuidado: apps legados/Oracle)
$Cfg_DefaultUserProfile   = $true   # Efeitos visuais leves no perfil Default       [novos perfis]
$Cfg_DefaultUserNoBgApps  = $false  # Bloqueia apps UWP em 2o plano (novos perfis)  (pode afetar novo Teams)
$Cfg_TempCleanup          = $true   # TEMP antigo (Windows\Temp, WER, perfis DESLOGADOS)
$TempDaysOld              = 7       # So apaga arquivos mais velhos que N dias
$Cfg_Pagefile             = $false  # Fixa o pagefile em C: (o automatico ja atende a maioria)  [reboot]
$PagefileSizeGB           = 0       # 0 = automatico: metade da RAM, entre 8 e 32 GB

# ---------- CORRECAO DE RESIDUOS DO V7 ---------------------------------------
$Cfg_RepairV7             = $true   # Autotuning TCP=normal, devolve pasta do SearchApp,
                                    # reativa tarefas do Defender, remove chaves de
                                    # impressao nao documentadas gravadas pelo V7
$Cfg_RepairV7Rss          = $false  # Reativa RSS global (recomendado, mas faca em janela/reboot)
$Cfg_RepairV7NetBIOS      = $false  # Devolve NetBIOS/LLMNR ao padrao (se compartilhamentos falham)

# ---------- IMPRESSAO --------------------------------------------------------
$Cfg_PrintIsolationPolicy = $false  # Politica de isolamento de drivers             [reinicio do Spooler/reboot]
$Cfg_PrintIsolationForce  = $false  # Forca isolamento ate de drivers "incompativeis" (pode quebrar driver antigo)
$Cfg_PrintIsolateType3    = $false  # Drivers de impressao ANTIGOS (Tipo 3) em modo Isolado, igual ao Gerenciamento de Impressao [reinicio do Spooler/reboot]
$Cfg_PrintIsolateIncludeNone = $false # Isola tambem drivers que um admin deixou como "Nenhum"

# ---------- DESKTOP HEAP / SESSION VIEW (opcao 4 do menu) --------------------
$Heap_InteractiveKB       = 0       # 0 = automatico (30720 com RAM >= 8 GB). Padrao do Windows: 20480
$Heap_NonInteractiveKB    = 0       # 0 = manter o atual (padrao 768). NAO use 20480 (gasta sessao 0)
$Heap_SessionViewSizeMB   = 0       # 0 = automatico (128 se heap interativo > 20480). Padrao x64: 104
$Heap_ExpectedUsers       = 0       # 0 = usa as sessoes atuais (minimo 30). So para estimativa no relatorio
$TSplus_CleanOldIniLines  = $false  # Remove do config.ini as linhas HighDensityMode/UseLightShell
                                    # duplicadas pelo script antigo (com copia de backup)

# ---------- AUDITORIAS (opcao 1, e tambem ao final da otimizacao) ------------
$Aud_WindowsUpdate        = $true   # Historico e pendentes (a busca pode levar minutos)
$Aud_AD                   = $true
$Aud_Oracle               = $true
$Aud_Events               = $true
$Run_DiskSpd              = $false  # Teste de disco PESADO (30 s, 4 threads). So fora do expediente
$DiskSpdIgnoreSessions    = $false  # $true = roda mesmo com usuarios conectados (nao recomendado)

# ---------- INSTALADORES OPCIONAIS (do V10) -----------------------------------
$Install_VirtIO           = $false  # Com -Yes: instala o virtio-win-guest-tools*.exe da pasta. Atualiza driver de rede -> RDP cai. Bloqueado com sessoes
$Install_VirtViewer       = $false  # Com -Yes: instala o virt-viewer*.msi da pasta sem perguntar
$Cfg_OfferLocalInstallers = $true   # Na otimizacao, oferece instalar virt-viewer*.msi e virtio-win-guest-tools*.exe deixados na pasta do script
$InstallerChoice          = $null   # Usado pela interface grafica (escolha por arquivo)
$VirtIOIgnoreSessions     = $false  # $true = permite instalar VirtIO com usuarios conectados (o RDP deles CAI)

# ---------- REPAROS (opcao 5 do menu) -----------------------------------------
$Repair_LowPriority       = $true   # DISM/SFC rodam com prioridade abaixo do normal
$StuckJobHours            = 4       # Trabalhos de impressao em ERRO ha mais de N horas

# ==============================================================================
# CAMINHOS
# ==============================================================================
$basePath    = if ($PSScriptRoot) { $PSScriptRoot } else { 'C:\V10' }
$diskSpdExe  = Join-Path $basePath 'DiskSpd\amd64\diskspd.exe'

$logPath     = 'C:\Logs'
$backupDir   = Join-Path $logPath 'WTS_Backup'
$stamp       = Get-Date -Format 'yyyyMMdd_HHmmss'
$logFile     = Join-Path $logPath "WTS_Suite_$stamp.log"
$htmlFile    = Join-Path $logPath "WTS_Relatorio_$stamp.html"
$backupFileNew = Join-Path $backupDir "Backup_$stamp.json"

# ==============================================================================
# AUTO-ELEVACAO (repassa os parametros)
# ==============================================================================
$principal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    if ($Acao -eq 'Biblioteca') { throw 'A WTS Suite precisa ser executada como Administrador.' }
    if ([string]::IsNullOrWhiteSpace($PSCommandPath)) {
        Write-Host 'Execute a partir do arquivo .ps1 (ou pelo ABRIR_WTS_SUITE.bat).' -ForegroundColor Red
        exit 1
    }
    $argList = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$PSCommandPath`"", '-Acao', $Acao)
    if ($BackupFile) { $argList += @('-BackupFile', "`"$BackupFile`"") }
    if ($Perfil) { $argList += @('-Perfil', $Perfil) }
    if ($ComWindowsUpdate) { $argList += '-ComWindowsUpdate' }
    if ($Yes) { $argList += '-Yes' }
    try { Start-Process powershell.exe -Verb RunAs -ArgumentList $argList; exit }
    catch { Write-Host "Falha na elevacao: $_" -ForegroundColor Red; exit 1 }
}

try {
    foreach ($d in @($logPath, $backupDir)) {
        if (-not (Test-Path -LiteralPath $d)) { New-Item -ItemType Directory -Path $d -Force -ErrorAction Stop | Out-Null }
    }
} catch {
    if ($Acao -eq 'Biblioteca') { throw "Nao foi possivel criar $logPath : $_" }
    Write-Host "Nao foi possivel criar $logPath : $_" -ForegroundColor Red
    exit 1
}

# ==============================================================================
# ESTADO GLOBAL
# ==============================================================================
$script:DryRun         = $false
$script:CurrentModule  = ''
$script:ModuleChanges  = 0
$script:ModuleWarnings = 0
$script:ModuleResults  = New-Object System.Collections.ArrayList
$script:ChangeLog      = New-Object System.Collections.ArrayList
$script:Backup         = New-Object System.Collections.ArrayList
$script:Audit          = [ordered]@{}
$script:Recommend      = New-Object System.Collections.ArrayList
$script:RunTitle       = ''
$script:BackupWritten  = $false
$script:Sessions       = $null
$script:RdsRoleCache   = $null
$script:NoAutoOpen     = $false
$script:LastHtml       = ''
$script:LastSupportZip = ''
$script:QuietLog       = $false

# ==============================================================================
# COMPATIBILIDADE: SERVER 2012 (PS 3) E 2012 R2 (PS 4)
# ==============================================================================
# No PowerShell 5.1 os comandos nativos continuam sendo usados, sem mudanca.
$script:LegacyPS = ($PSVersionTable.PSVersion.Major -lt 5)
$script:OsBuild  = 0
try { $script:OsBuild = [int](Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -ErrorAction Stop).CurrentBuildNumber } catch { }

function Test-OsBuild {
    # Build do Windows: 9200 = 2012, 9600 = 2012 R2, 14393 = 2016. Build desconhecido conta como atual.
    param([int]$Min)
    return ($script:OsBuild -eq 0 -or $script:OsBuild -ge $Min)
}

if ($script:LegacyPS) {
    # PS 3/4: com o Windows fora do en-US a mensagem do evento pode vir vazia. Le em en-US e restaura.
    function Get-WinEvent {
        [CmdletBinding()]
        param([hashtable]$FilterHashtable, [long]$MaxEvents)
        $th = [Threading.Thread]::CurrentThread
        $old = $th.CurrentCulture
        try {
            $th.CurrentCulture = New-Object Globalization.CultureInfo('en-US')
            $found = @(Microsoft.PowerShell.Diagnostics\Get-WinEvent @PSBoundParameters)
        } finally { $th.CurrentCulture = $old }
        return $found
    }
}

function Get-Sha256 {
    # Get-FileHash so existe a partir do PS 4
    param([string]$Path)
    $sha = New-Object Security.Cryptography.SHA256CryptoServiceProvider
    $fs = New-Object IO.FileStream($Path, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::ReadWrite)
    try { return ([BitConverter]::ToString($sha.ComputeHash($fs)) -replace '-', '') }
    finally { $fs.Dispose(); $sha.Dispose() }
}

function New-ZipFromFolder {
    # Compress-Archive so existe a partir do PS 5
    param([string]$Folder, [string]$Zip)
    if (-not $script:LegacyPS) { Compress-Archive -Path (Join-Path $Folder '*') -DestinationPath $Zip -Force -ErrorAction Stop; return }
    Add-Type -AssemblyName System.IO.Compression.FileSystem -ErrorAction Stop
    if (Test-Path -LiteralPath $Zip) { Remove-Item -LiteralPath $Zip -Force -ErrorAction Stop }
    [IO.Compression.ZipFile]::CreateFromDirectory($Folder, $Zip)
}

function Find-FileByDepth {
    # Get-ChildItem -Depth so existe a partir do PS 5
    param([string]$Path, [string]$Filter, [int]$Depth, [int]$First)
    if (-not $script:LegacyPS) { return (Get-ChildItem -LiteralPath $Path -Recurse -Filter $Filter -ErrorAction SilentlyContinue -Depth $Depth | Select-Object -First $First) }
    $found = @(); $level = @($Path)
    for ($i = 0; $i -le $Depth -and $level.Count -gt 0; $i++) {
        $next = @()
        foreach ($d in $level) {
            $found += @(Get-ChildItem -LiteralPath $d -Filter $Filter -File -ErrorAction SilentlyContinue)
            if ($found.Count -ge $First) { return ($found | Select-Object -First $First) }
            # Nao segue junctions (evita laco)
            $next += @(Get-ChildItem -LiteralPath $d -Directory -ErrorAction SilentlyContinue | Where-Object { -not ($_.Attributes -band [IO.FileAttributes]::ReparsePoint) } | ForEach-Object { $_.FullName })
        }
        $level = $next
    }
    return $found
}

function Test-VirtioDevice {
    # Get-PnpDevice nao existe no Server 2012 / 2012 R2: usa a classe WMI equivalente
    if (Get-Command Get-PnpDevice -ErrorAction SilentlyContinue) {
        try { if (Get-PnpDevice -PresentOnly -ErrorAction Stop | Where-Object { $_.InstanceId -match 'VEN_1AF4' } | Select-Object -First 1) { return $true } } catch { }
        return $false
    }
    return [bool](Get-CimInstance Win32_PnPEntity -ErrorAction SilentlyContinue | Where-Object { $_.PNPDeviceID -match 'VEN_1AF4' } | Select-Object -First 1)
}

# ==============================================================================
# FUNCOES BASICAS: LOG, RESULTADO, AUDITORIA
# ==============================================================================
function Write-Log {
    param([string]$Message, [string]$Color = 'Gray')
    $entry = '{0} - {1}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Message
    try { Add-Content -LiteralPath $logFile -Value $entry -Encoding UTF8 -ErrorAction Stop } catch { }
    if (-not $script:QuietLog) { Write-Host $Message -ForegroundColor $Color }
}

function Write-Section {
    param([string]$Title)
    if (-not $script:QuietLog) {
        Write-Host ''
        Write-Host ('=== ' + $Title + ' ===') -ForegroundColor Cyan
    }
    try { Add-Content -LiteralPath $logFile -Value ("`r`n=== $Title ===") -Encoding UTF8 } catch { }
}

function Register-ModuleResult {
    param([string]$Module, [string]$Status, [string]$Details = '')
    [void]$script:ModuleResults.Add([pscustomobject]@{ Modulo = $Module; Status = $Status; Detalhes = $Details })
}

function Add-Audit {
    param([string]$Section, [string]$Item, [string]$Status, [string]$Detail = '')
    if (-not $script:Audit.Contains($Section)) { $script:Audit[$Section] = New-Object System.Collections.ArrayList }
    [void]$script:Audit[$Section].Add([pscustomobject]@{ Item = $Item; Status = $Status; Detalhe = $Detail })
    $color = switch ($Status) { 'OK' { 'Green' } 'ALERTA' { 'Yellow' } 'CRITICO' { 'Red' } default { 'Gray' } }
    Write-Log ("  [{0}] {1}: {2}" -f $Status, $Item, $Detail) $color
}

function Add-Recommendation {
    param([string]$Text)
    if (-not ($script:Recommend -contains $Text)) { [void]$script:Recommend.Add($Text) }
}

function Confirm-Action {
    param([string]$Question)
    if ($Yes) { return $true }
    $ans = Read-Host "$Question (S/N)"
    return ($ans -match '^(s|sim|y|yes)$')
}

function Invoke-Module {
    param([string]$Name, [bool]$Enabled, [scriptblock]$Action, [string]$SkipReason = 'Desativado nas flags')
    if (-not $Enabled) {
        Register-ModuleResult $Name 'IGNORADO' $SkipReason
        return
    }
    Write-Section $Name
    $script:CurrentModule  = $Name
    $script:ModuleChanges  = 0
    $script:ModuleWarnings = 0
    try {
        & $Action
        if ($script:ModuleWarnings -gt 0) { $st = 'AVISO' }
        elseif ($script:DryRun) { $st = 'SIMULADO' }
        else { $st = 'OK' }
        $verb = if ($script:DryRun) { 'alteracao(oes) previstas' } else { 'alteracao(oes)' }
        Register-ModuleResult $Name $st ("{0} {1}; {2} aviso(s)" -f $script:ModuleChanges, $verb, $script:ModuleWarnings)
    } catch {
        Write-Log ("  ERRO no modulo {0}: {1}" -f $Name, $_.Exception.Message) 'Red'
        Register-ModuleResult $Name 'ERRO' $_.Exception.Message
    }
}

function Add-Warn {
    param([string]$Message)
    $script:ModuleWarnings++
    Write-Log "  AVISO: $Message" 'Yellow'
}

# ==============================================================================
# BACKUP / REGISTRO DE ALTERACOES
# ==============================================================================
function Save-BackupFile {
    if ($script:DryRun) { return }
    try {
        ConvertTo-Json -InputObject @($script:Backup.ToArray()) -Depth 6 |
            Set-Content -LiteralPath $backupFileNew -Encoding UTF8 -ErrorAction Stop
        $script:BackupWritten = $true
    } catch {
        Write-Log "  AVISO: falha ao gravar backup: $($_.Exception.Message)" 'Yellow'
    }
}

function Add-Backup {
    param([string]$Type, [hashtable]$Data)
    if ($script:DryRun) { return }
    $o = [ordered]@{ Type = $Type; Module = $script:CurrentModule; Time = (Get-Date -Format s) }
    foreach ($k in $Data.Keys) { $o[$k] = $Data[$k] }
    [void]$script:Backup.Add([pscustomobject]$o)
    Save-BackupFile
}

function Record-Change {
    param([string]$Item, [string]$Before, [string]$After, [string]$Effect)
    $script:ModuleChanges++
    if ($script:DryRun) { $tag = '[SIMULACAO] '; $c = 'Yellow' } else { $tag = ''; $c = 'Green' }
    Write-Log ("  {0}{1}: {2} -> {3}   [efeito: {4}]" -f $tag, $Item, $Before, $After, $Effect) $c
    [void]$script:ChangeLog.Add([pscustomobject]@{
        Modulo = $script:CurrentModule; Item = $Item; Antes = $Before; Depois = $After
        Efeito = $Effect; Simulado = $script:DryRun
    })
}

function Format-Val {
    param($v)
    if ($null -eq $v) { return '(inexistente)' }
    if ($v -is [byte[]]) { return (($v | ForEach-Object { $_.ToString('X2') }) -join ' ') }
    if ($v -is [array]) { return ($v -join ';') }
    if ($v -is [int] -or $v -is [long] -or $v -is [uint32]) { return ('{0} (0x{0:X})' -f $v) }
    return [string]$v
}

# ==============================================================================
# REGISTRO (com backup e simulacao)
# ==============================================================================
function Get-RegState {
    param([string]$Path, [string]$Name)
    $st = @{ KeyExisted = $false; Existed = $false; Value = $null; Kind = $null }
    if (Test-Path -LiteralPath $Path) {
        $st.KeyExisted = $true
        $key = Get-Item -LiteralPath $Path -ErrorAction SilentlyContinue
        if ($key -and ($key.GetValueNames() -contains $Name)) {
            $st.Existed = $true
            $st.Kind  = $key.GetValueKind($Name).ToString()
            $st.Value = $key.GetValue($Name, $null, 'DoNotExpandEnvironmentNames')
        }
        if ($key) { $key.Close() }
    }
    return $st
}

function ConvertTo-BackupValue {
    param($Value, [string]$Kind)
    if ($null -eq $Value) { return $null }
    if ($Kind -eq 'Binary') { return [Convert]::ToBase64String([byte[]]$Value) }
    return $Value
}

function ConvertFrom-BackupValue {
    param($Value, [string]$Kind)
    switch ($Kind) {
        'Binary'      { return [Convert]::FromBase64String([string]$Value) }
        'MultiString' { return [string[]]@($Value) }
        'DWord'       { return [int]$Value }
        'QWord'       { return [long]$Value }
        default       { return [string]$Value }
    }
}

function Set-RegValue {
    param(
        [string]$Path, [string]$Name, $Value,
        [ValidateSet('DWord','String','ExpandString','Binary','MultiString','QWord')][string]$Type = 'DWord',
        [string]$Item = '', [string]$Effect = 'Imediato', [switch]$NoBackup
    )
    if (-not $Item) { $Item = $Name }
    $st = Get-RegState $Path $Name
    if ($st.Existed -and $st.Kind -eq $Type -and ((Format-Val $st.Value) -eq (Format-Val $Value))) {
        Write-Log ("  = {0} ja configurado ({1})" -f $Item, (Format-Val $Value)) 'DarkGray'
        return $false
    }
    $before = if ($st.Existed) { Format-Val $st.Value } else { '(inexistente)' }
    if ($script:DryRun) {
        Record-Change $Item $before (Format-Val $Value) $Effect
        return $true
    }
    if (-not $st.KeyExisted) { New-Item -Path $Path -Force -ErrorAction Stop | Out-Null }
    if (-not $NoBackup) {
        Add-Backup 'Registry' @{
            Path = $Path; Name = $Name; Existed = $st.Existed; OldKind = $st.Kind
            OldValue = (ConvertTo-BackupValue $st.Value $st.Kind)
        }
    }
    New-ItemProperty -LiteralPath $Path -Name $Name -Value $Value -PropertyType $Type -Force -ErrorAction Stop | Out-Null
    Record-Change $Item $before (Format-Val $Value) $Effect
    return $true
}

function Remove-RegValue {
    param([string]$Path, [string]$Name, [string]$Item = '', [string]$Effect = 'Imediato')
    if (-not $Item) { $Item = $Name }
    $st = Get-RegState $Path $Name
    if (-not $st.Existed) { return $false }
    if ($script:DryRun) { Record-Change $Item (Format-Val $st.Value) '(removido)' $Effect; return $true }
    Add-Backup 'Registry' @{
        Path = $Path; Name = $Name; Existed = $true; OldKind = $st.Kind
        OldValue = (ConvertTo-BackupValue $st.Value $st.Kind)
    }
    Remove-ItemProperty -LiteralPath $Path -Name $Name -Force -ErrorAction Stop
    Record-Change $Item (Format-Val $st.Value) '(removido)' $Effect
    return $true
}

# ==============================================================================
# SERVICOS E TAREFAS (com backup e simulacao)
# ==============================================================================
function Get-SvcStartInfo {
    param([string]$Name)
    $k = "HKLM:\SYSTEM\CurrentControlSet\Services\$Name"
    if (-not (Test-Path -LiteralPath $k)) { return $null }
    $p = Get-ItemProperty -LiteralPath $k -ErrorAction SilentlyContinue
    if ($null -eq $p.Start) { return $null }
    return [pscustomobject]@{ Start = [int]$p.Start; Delayed = [int]($p.DelayedAutostart -eq 1) }
}

function Convert-StartText {
    param([int]$Start, [int]$Delayed)
    switch ($Start) {
        0 { 'Boot' } 1 { 'System' }
        2 { if ($Delayed) { 'AutomaticDelayed' } else { 'Automatic' } }
        3 { 'Manual' } 4 { 'Disabled' } default { "Start=$Start" }
    }
}

function Set-SvcStartRaw {
    param([string]$Name, [string]$Mode, [switch]$Template)
    if ($Template) {
        $k = "HKLM:\SYSTEM\CurrentControlSet\Services\$Name"
        $map = @{ Disabled = 4; Manual = 3; Automatic = 2; AutomaticDelayed = 2 }
        Set-ItemProperty -LiteralPath $k -Name Start -Value $map[$Mode] -Type DWord -ErrorAction Stop
        return
    }
    $scMode = @{ Disabled = 'disabled'; Manual = 'demand'; Automatic = 'auto'; AutomaticDelayed = 'delayed-auto' }[$Mode]
    $out = & sc.exe config "$Name" start= $scMode 2>&1
    if ($LASTEXITCODE -ne 0) { throw "sc.exe config $Name falhou: $out" }
}

function Disable-ServiceSafe {
    param([string]$Name, [switch]$Template, [switch]$StopNow)
    $info = Get-SvcStartInfo $Name
    if (-not $info) { Write-Log "  - $Name nao existe neste sistema" 'DarkGray'; return }
    $old = Convert-StartText $info.Start $info.Delayed
    $svc = Get-Service -Name $Name -ErrorAction SilentlyContinue
    $wasRunning = [bool]($svc -and $svc.Status -eq 'Running' -and -not $Template)
    $needStop = ($StopNow -and $wasRunning)
    if ($old -eq 'Disabled' -and -not $needStop) {
        Write-Log "  = $Name ja esta desativado" 'DarkGray'
        return
    }
    if ($Template) { $effect = 'Proximo logon de cada usuario' }
    elseif ($needStop) { $effect = 'Imediato (servico parado)' }
    else { $effect = 'Imediato' }

    if ($script:DryRun) {
        $extra = if ($needStop) { ' + parar' } else { '' }
        Record-Change "Servico $Name" $old ("Disabled$extra") $effect
        return
    }
    Add-Backup 'Service' @{ Name = $Name; Start = $info.Start; Delayed = $info.Delayed; WasRunning = $wasRunning; Template = [bool]$Template }
    Set-SvcStartRaw -Name $Name -Mode 'Disabled' -Template:$Template
    if ($needStop) {
        $deps = @($svc.DependentServices | Where-Object { $_.Status -eq 'Running' })
        if ($deps.Count -gt 0) {
            Add-Warn "$Name tem dependentes ativos ($(($deps | ForEach-Object Name) -join ', ')). Desativado, mas nao parado agora (para no proximo reboot)."
        } else {
            try {
                # -NoWait so existe no PS 5; Stop() tambem volta sem esperar
                if ($script:LegacyPS) { $svc.Stop() } else { Stop-Service -Name $Name -Force -NoWait -ErrorAction Stop }
                $svc.WaitForStatus('Stopped', [TimeSpan]::FromSeconds(20))
            } catch {
                Add-Warn "$Name nao parou em 20 s (fica desativado no proximo boot): $($_.Exception.Message)"
            }
        }
    }
    Record-Change "Servico $Name" $old 'Disabled' $effect
}

function Set-TaskStateSafe {
    param([string]$FullPath, [bool]$Enable)
    $i  = $FullPath.LastIndexOf('\')
    $tp = $FullPath.Substring(0, $i + 1)
    $tn = $FullPath.Substring($i + 1)
    $t = Get-ScheduledTask -TaskPath $tp -TaskName $tn -ErrorAction SilentlyContinue
    if (-not $t) { Write-Log "  - Tarefa inexistente: $FullPath" 'DarkGray'; return }
    $isEnabled = ($t.State -ne 'Disabled')
    if ($isEnabled -eq $Enable) { Write-Log "  = Tarefa ja no estado desejado: $tn" 'DarkGray'; return }
    $before = if ($isEnabled) { 'Habilitada' } else { 'Desabilitada' }
    $after  = if ($Enable) { 'Habilitada' } else { 'Desabilitada' }
    if (-not $script:DryRun) {
        Add-Backup 'Task' @{ Path = $FullPath; WasEnabled = $isEnabled }
        if ($Enable) { Enable-ScheduledTask -InputObject $t -ErrorAction Stop | Out-Null }
        else { Disable-ScheduledTask -InputObject $t -ErrorAction Stop | Out-Null }
    }
    Record-Change "Tarefa $tn" $before $after 'Imediato'
}

# ==============================================================================
# INFORMACOES DO SISTEMA / SESSOES
# ==============================================================================
function Get-SessionSummary {
    $map = Get-SessionUserMap
    $active = @($map.Values | Where-Object { $_.State -eq 'Ativa' }).Count
    $disc   = @($map.Values | Where-Object { $_.State -eq 'Desconectada' }).Count
    if ($active -eq 0) {
        $explorerSessions = @(Get-Process -Name explorer -ErrorAction SilentlyContinue | Where-Object { $_.SessionId -gt 0 } | Select-Object -ExpandProperty SessionId -Unique)
        $active = $explorerSessions.Count
    }
    return [pscustomobject]@{ Active = $active; Disconnected = $disc; Total = ($active + $disc); Users = @($map.Values | ForEach-Object { $_.User } | Sort-Object -Unique) }
}

function Get-RamGB {
    try { return [Math]::Round((Get-CimInstance Win32_ComputerSystem -ErrorAction Stop).TotalPhysicalMemory / 1GB, 1) }
    catch { return 0 }
}

function Get-TSplusInfo {
    $paths = @("${env:ProgramFiles(x86)}\TSplus", "$env:ProgramFiles\TSplus", 'C:\Program Files (x86)\TSplus', 'C:\Program Files\TSplus')
    $root = $paths | Where-Object { $_ -and (Test-Path -LiteralPath $_) } | Select-Object -First 1
    $svcs = @(Get-Service -ErrorAction SilentlyContinue | Where-Object { $_.Name -like '*TSplus*' -or $_.DisplayName -like '*TSplus*' })
    $installed = [bool]($root -or $svcs.Count -gt 0)
    $ini = $null
    if ($root) {
        $cand = Join-Path $root 'UserDesktop\config.ini'
        if (Test-Path -LiteralPath $cand) { $ini = $cand }
    }
    if (-not $ini) {
        foreach ($c in @('C:\Program Files\TSPlus\UserDesktop\config.ini', 'C:\Program Files (x86)\TSplus\UserDesktop\config.ini')) {
            if (Test-Path -LiteralPath $c) { $ini = $c; break }
        }
    }
    return [pscustomobject]@{ Installed = $installed; Root = $root; Services = $svcs; ConfigIni = $ini }
}

function Get-RdsRoleInstalled {
    if ($null -ne $script:RdsRoleCache) { return $script:RdsRoleCache }
    $script:RdsRoleCache = Get-RdsRoleInstalledRaw
    return $script:RdsRoleCache
}

function Get-RdsRoleInstalledRaw {
    try {
        $f = Get-WindowsFeature -Name RDS-RD-Server -ErrorAction Stop
        return [bool]$f.Installed
    } catch {
        return (Test-Path 'HKLM:\SYSTEM\CurrentControlSet\Services\TSFairShare')
    }
}

function Show-Banner {
    param([string]$Title)
    Clear-Host
    Write-Host '==============================================================================' -ForegroundColor Cyan
    Write-Host "  WTS SUITE V12 - $Title" -ForegroundColor Cyan
    Write-Host '==============================================================================' -ForegroundColor Cyan
    $os = (Get-CimInstance Win32_OperatingSystem -ErrorAction SilentlyContinue).Caption
    $script:Sessions = Get-SessionSummary
    $ts = Get-TSplusInfo
    $platform = if ($ts.Installed) { 'TSplus' } elseif (Get-RdsRoleInstalled) { 'RDS (Microsoft)' } else { 'Sem RDS/TSplus detectado' }
    Write-Log "Servidor: $env:COMPUTERNAME | $os | RAM: $(Get-RamGB) GB | Plataforma: $platform" 'Gray'
    Write-Log ("Sessoes: {0} ativas, {1} desconectadas" -f $script:Sessions.Active, $script:Sessions.Disconnected) 'Gray'
    Write-Log "Log: $logFile" 'DarkGray'
}

# ==============================================================================
# >>>>>>>>>>>>>>>>>>>>>>>>>>>>  MODULOS DE OTIMIZACAO  <<<<<<<<<<<<<<<<<<<<<<<<<<<
# ==============================================================================

function Opt-PowerPlan {
    $hp = '8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c'
    $cur = (& powercfg.exe /getactivescheme) -join ' '
    $curGuid = if ($cur -match '([0-9a-fA-F-]{36})') { $Matches[1].ToLower() } else { '' }
    if ($curGuid -eq $hp) { Write-Log '  = Plano Alto desempenho ja ativo' 'DarkGray'; return }
    $list = (& powercfg.exe /list) -join ' '
    if ($list -notmatch $hp) { Add-Warn 'Plano Alto desempenho nao existe neste sistema. Nada alterado.'; return }
    if (-not $script:DryRun) {
        Add-Backup 'PowerPlan' @{ OldGuid = $curGuid }
        & powercfg.exe /setactive $hp | Out-Null
        if ($LASTEXITCODE -ne 0) { throw 'powercfg /setactive falhou' }
    }
    Record-Change 'Plano de energia' $curGuid 'Alto desempenho' 'Imediato'
}

function Opt-Hibernation {
    $st = Get-RegState 'HKLM:\SYSTEM\CurrentControlSet\Control\Power' 'HibernateEnabled'
    $hiberfil = Join-Path $env:SystemDrive 'hiberfil.sys'
    $exists = Test-Path -LiteralPath $hiberfil -ErrorAction SilentlyContinue
    if (($st.Existed -and $st.Value -eq 0) -and -not $exists) { Write-Log '  = Hibernacao ja desativada' 'DarkGray'; return }
    if (-not $script:DryRun) {
        Add-Backup 'Hibernate' @{ WasEnabled = $true }
        & powercfg.exe /hibernate off | Out-Null
    }
    Record-Change 'Hibernacao (hiberfil.sys)' 'Ativa' 'Desativada' 'Imediato (libera espaco em disco)'
}

function Opt-Services {
    # Nenhum destes e usado por usuarios de RDS. Podem parar com seguranca.
    $stopNow = @('DiagTrack', 'dmwappushservice', 'MapsBroker', 'RetailDemo', 'lfsvc',
                 'SysMain', 'XblAuthManager', 'XblGameSave', 'XboxNetApiSvc', 'XboxGipSvc', 'WMPNetworkSvc')
    foreach ($s in $stopNow) {
        try { Disable-ServiceSafe -Name $s -StopNow } catch { Add-Warn "$s : $($_.Exception.Message)" }
    }
    Write-Log '  Preservados de proposito: WSearch (busca do Outlook), Spooler, DoSvc (Windows Update), WerSvc, RemoteRegistry, Fax, CDPUserSvc, Defender.' 'DarkGray'
}

function Opt-UserServiceTemplates {
    # Servicos por usuario: cada sessao RDP cria uma instancia (Nome_xxxxx).
    # Alteramos so o modelo: vale no proximo logon; instancias atuais nao sao tocadas.
    foreach ($s in @('OneSyncSvc', 'PimIndexMaintenanceSvc', 'MessagingService', 'BcastDVRUserService')) {
        try { Disable-ServiceSafe -Name $s -Template } catch { Add-Warn "$s : $($_.Exception.Message)" }
    }
}

function Opt-ScheduledTasks {
    $tasks = @(
        '\Microsoft\Windows\Application Experience\Microsoft Compatibility Appraiser',
        '\Microsoft\Windows\Application Experience\ProgramDataUpdater',
        '\Microsoft\Windows\Customer Experience Improvement Program\Consolidator',
        '\Microsoft\Windows\Customer Experience Improvement Program\KernelCeipTask',
        '\Microsoft\Windows\Customer Experience Improvement Program\UsbCeip',
        '\Microsoft\Windows\Autochk\Proxy',
        '\Microsoft\Windows\DiskDiagnostic\Microsoft-Windows-DiskDiagnosticDataCollector',
        '\Microsoft\Windows\Feedback\Siuf\DmClient',
        '\Microsoft\Windows\Feedback\Siuf\DmClientOnScenarioDownload',
        '\Microsoft\Windows\Maps\MapsToastTask',
        '\Microsoft\Windows\Maps\MapsUpdateTask',
        '\Microsoft\Windows\Device Information\Device',
        '\Microsoft\Windows\PI\Sqm-Tasks',
        '\Microsoft\Windows\NetTrace\GatherNetworkInfo',
        '\Microsoft\XblGameSave\XblGameSaveTask'
    )
    foreach ($t in $tasks) {
        try { Set-TaskStateSafe -FullPath $t -Enable $false } catch { Add-Warn "$t : $($_.Exception.Message)" }
    }
    Write-Log '  Preservadas: tarefas do Defender, Windows Update, ScheduledDefrag (faz TRIM em disco virtual).' 'DarkGray'
}

function Opt-MachinePolicies {
    # Politicas do Windows 10/2016+ nao tem efeito no Server 2012 / 2012 R2: la nem sao gravadas nem sugeridas
    $w10 = Test-OsBuild 14393
    if ($w10) {
        $dc = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\DataCollection'
        Set-RegValue $dc 'AllowTelemetry' 0 -Item 'Telemetria (AllowTelemetry=0)' | Out-Null
        Set-RegValue $dc 'DoNotShowFeedbackNotifications' 1 -Item 'Sem pedidos de feedback' | Out-Null
    } else { Write-Log '  - Telemetria, Cortana, sugestoes, linha do tempo e Game DVR: nao existem neste Windows' 'DarkGray' }

    $ws = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\Windows Search'
    if ($w10) {
        Set-RegValue $ws 'AllowCortana' 0 -Item 'Cortana desativada' -Effect 'Proximo logon' | Out-Null
        Set-RegValue $ws 'AllowCloudSearch' 0 -Item 'Busca na nuvem desativada' -Effect 'Proximo logon' | Out-Null
    }
    if (Test-OsBuild 9600) {   # busca web no Iniciar: 2012 R2 em diante
        Set-RegValue $ws 'DisableWebSearch' 1 -Item 'Busca web no Iniciar desativada' -Effect 'Proximo logon' | Out-Null
        Set-RegValue $ws 'ConnectedSearchUseWeb' 0 -Item 'Resultados web na busca desativados' -Effect 'Proximo logon' | Out-Null
    }

    if ($w10) {
        $cc = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\CloudContent'
        Set-RegValue $cc 'DisableWindowsConsumerFeatures' 1 -Item 'Sem apps/sugestoes da Microsoft' -Effect 'Proximo logon' | Out-Null
        Set-RegValue $cc 'DisableSoftLanding' 1 -Item 'Sem dicas do Windows' -Effect 'Proximo logon' | Out-Null
        $sy = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\System'
        Set-RegValue $sy 'EnableActivityFeed' 0 -Item 'Linha do tempo desativada' -Effect 'Proximo logon' | Out-Null
        Set-RegValue $sy 'PublishUserActivities' 0 -Item 'Historico de atividades desativado' -Effect 'Proximo logon' | Out-Null
        Set-RegValue $sy 'UploadUserActivities' 0 -Item 'Envio de atividades desativado' -Effect 'Proximo logon' | Out-Null
        Set-RegValue 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\AdvertisingInfo' 'DisabledByGroupPolicy' 1 -Item 'ID de publicidade desativado' | Out-Null
        Set-RegValue 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\GameDVR' 'AllowGameDVR' 0 -Item 'Game Bar/DVR desativado' -Effect 'Proximo logon' | Out-Null
    }
    Set-RegValue 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System' 'EnableFirstLogonAnimation' 0 -Item 'Sem animacao no 1o logon (logon mais rapido)' -Effect 'Proximo 1o logon' | Out-Null
    Set-RegValue 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\Server\ServerManager' 'DoNotOpenAtLogon' 1 -Item 'Server Manager nao abre no logon de admins' -Effect 'Proximo logon' | Out-Null
}

function Opt-BrowserPolicies {
    $edgePaths = @("${env:ProgramFiles(x86)}\Microsoft\Edge\Application\msedge.exe", "$env:ProgramFiles\Microsoft\Edge\Application\msedge.exe")
    if ($edgePaths | Where-Object { $_ -and (Test-Path -LiteralPath $_) }) {
        $e = 'HKLM:\SOFTWARE\Policies\Microsoft\Edge'
        Set-RegValue $e 'StartupBoostEnabled' 0 -Item 'Edge: sem Startup Boost (nao abre no logon)' -Effect 'Proxima abertura do Edge' | Out-Null
        Set-RegValue $e 'BackgroundModeEnabled' 0 -Item 'Edge: nao fica rodando apos fechar' -Effect 'Proxima abertura do Edge' | Out-Null
    } else { Write-Log '  - Edge nao instalado' 'DarkGray' }

    $chromePaths = @("${env:ProgramFiles(x86)}\Google\Chrome\Application\chrome.exe", "$env:ProgramFiles\Google\Chrome\Application\chrome.exe")
    if ($chromePaths | Where-Object { $_ -and (Test-Path -LiteralPath $_) }) {
        Set-RegValue 'HKLM:\SOFTWARE\Policies\Google\Chrome' 'BackgroundModeEnabled' 0 -Item 'Chrome: nao fica rodando apos fechar' -Effect 'Proxima abertura do Chrome' | Out-Null
    } else { Write-Log '  - Chrome nao instalado' 'DarkGray' }
}

function Opt-CpuScheduling {
    # 0x26 = intervalos curtos e variaveis + reforco para o primeiro plano ("Programas").
    # Melhora a resposta interativa das sessoes. Efeito imediato, sem reinicio.
    Set-RegValue 'HKLM:\SYSTEM\CurrentControlSet\Control\PriorityControl' 'Win32PrioritySeparation' 38 -Item 'Agendamento de CPU para programas (0x26)' | Out-Null
}

function Opt-FairShare {
    if (-not (Get-RdsRoleInstalled)) {
        Write-Log '  - Funcao RD Session Host nao instalada (ex.: TSplus). Fair Share nao se aplica.' 'DarkGray'
        return
    }
    $items = @(
        @{ P = 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Quota System'; N = 'EnableCpuQuota'; I = 'Fair Share de CPU' },
        @{ P = 'HKLM:\SYSTEM\CurrentControlSet\Services\TSFairShare\Disk'; N = 'EnableFairShare'; I = 'Fair Share de disco' },
        @{ P = 'HKLM:\SYSTEM\CurrentControlSet\Services\TSFairShare\NetFS'; N = 'EnableFairShare'; I = 'Fair Share de rede' }
    )
    foreach ($x in $items) {
        $st = Get-RegState $x.P $x.N
        if ($st.Existed -and $st.Value -eq 0) {
            Set-RegValue $x.P $x.N 1 -Item $x.I -Effect 'Reboot' | Out-Null
        } else {
            Write-Log ("  = {0}: ativo/padrao" -f $x.I) 'DarkGray'
        }
    }
}

function Opt-Ntfs {
    $fs = 'HKLM:\SYSTEM\CurrentControlSet\Control\FileSystem'
    if ($Cfg_NtfsLastAccess) {
        $st = Get-RegState $fs 'NtfsDisableLastAccessUpdate'
        $disabled = ($st.Existed -and (([int64]$st.Value -band 1) -eq 1))
        if ($disabled) { Write-Log '  = LastAccess ja desativado' 'DarkGray' }
        else {
            if (-not $script:DryRun) {
                Add-Backup 'Registry' @{ Path = $fs; Name = 'NtfsDisableLastAccessUpdate'; Existed = $st.Existed; OldKind = $st.Kind; OldValue = $st.Value }
                & fsutil.exe behavior set disablelastaccess 1 | Out-Null
            }
            Record-Change 'NTFS DisableLastAccess' (Format-Val $st.Value) '1' 'Reboot'
        }
    }
    if ($Cfg_NtfsMemoryUsage) {
        $ram = Get-RamGB
        if ($ram -lt 16) {
            Write-Log "  - NtfsMemoryUsage mantido: RAM de $ram GB (< 16 GB)" 'DarkGray'
        } else {
            $st = Get-RegState $fs 'NtfsMemoryUsage'
            if ($st.Existed -and $st.Value -eq 2) { Write-Log '  = NtfsMemoryUsage ja = 2' 'DarkGray' }
            else {
                if (-not $script:DryRun) {
                    Add-Backup 'Registry' @{ Path = $fs; Name = 'NtfsMemoryUsage'; Existed = $st.Existed; OldKind = $st.Kind; OldValue = $st.Value }
                    & fsutil.exe behavior set memoryusage 2 | Out-Null
                }
                Record-Change 'NTFS MemoryUsage' (Format-Val $st.Value) '2' 'Reboot'
            }
        }
    }
    if ($Cfg_Ntfs8dot3) {
        $st = Get-RegState $fs 'NtfsDisable8dot3NameCreation'
        if ($st.Existed -and $st.Value -eq 1) { Write-Log '  = 8dot3 ja desativado' 'DarkGray' }
        else {
            if (-not $script:DryRun) {
                Add-Backup 'Registry' @{ Path = $fs; Name = 'NtfsDisable8dot3NameCreation'; Existed = $st.Existed; OldKind = $st.Kind; OldValue = $st.Value }
                & fsutil.exe behavior set disable8dot3 1 | Out-Null
            }
            Record-Change 'NTFS 8dot3 (nomes curtos)' (Format-Val $st.Value) '1' 'Novos arquivos'
        }
    }
}

function Opt-DefaultUserProfile {
    $profList = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\ProfileList' -ErrorAction Stop
    $defDir = [Environment]::ExpandEnvironmentVariables($profList.Default)
    $hive = Join-Path $defDir 'NTUSER.DAT'
    if (-not (Test-Path -LiteralPath $hive)) { throw "Hive do perfil Default nao encontrada: $hive" }

    $mount = 'WTS_DEFAULT_OPT'
    $root  = "Registry::HKEY_USERS\$mount"
    if (Test-Path -LiteralPath $root) { throw "HKU\$mount ja esta montada. Desmonte com: reg unload HKU\$mount" }

    $loadPath = $hive
    if ($script:DryRun) {
        # Simulacao: le uma COPIA da hive, sem tocar no arquivo original
        $loadPath = Join-Path $env:TEMP "wts_default_copy_$stamp.dat"
        Copy-Item -LiteralPath $hive -Destination $loadPath -Force -ErrorAction Stop
    } else {
        $copy = Join-Path $backupDir "Default_NTUSER_$stamp.DAT"
        Copy-Item -LiteralPath $hive -Destination $copy -Force -ErrorAction Stop
        Add-Backup 'DefaultHive' @{ Hive = $hive; Copy = $copy }
        Write-Log "  Backup da hive Default: $copy" 'DarkGray'
    }

    $out = & reg.exe load "HKU\$mount" "$loadPath" 2>&1
    if ($LASTEXITCODE -ne 0) { throw "reg load falhou: $out" }
    try {
        $fx = 'Novos perfis'
        Set-RegValue "$root\Control Panel\Desktop" 'UserPreferencesMask' ([byte[]](0x90,0x12,0x03,0x80,0x10,0x00,0x00,0x00)) -Type Binary -Item 'Efeitos visuais: melhor desempenho (mantem ClearType)' -Effect $fx -NoBackup | Out-Null
        Set-RegValue "$root\Control Panel\Desktop" 'DragFullWindows' '0' -Type String -Item 'Arrastar janela sem conteudo' -Effect $fx -NoBackup | Out-Null
        Set-RegValue "$root\Control Panel\Desktop\WindowMetrics" 'MinAnimate' '0' -Type String -Item 'Sem animacao ao minimizar/maximizar' -Effect $fx -NoBackup | Out-Null
        Set-RegValue "$root\Software\Microsoft\Windows\CurrentVersion\Explorer\VisualEffects" 'VisualFXSetting' 3 -Item 'Efeitos visuais: personalizado' -Effect $fx -NoBackup | Out-Null
        $adv = "$root\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced"
        Set-RegValue $adv 'TaskbarAnimations' 0 -Item 'Sem animacao na barra de tarefas' -Effect $fx -NoBackup | Out-Null
        Set-RegValue $adv 'ListviewAlphaSelect' 0 -Item 'Sem selecao translucida' -Effect $fx -NoBackup | Out-Null
        Set-RegValue $adv 'ListviewShadow' 0 -Item 'Sem sombra nos icones' -Effect $fx -NoBackup | Out-Null
        Set-RegValue "$root\Software\Microsoft\Windows\DWM" 'EnableAeroPeek' 0 -Item 'Sem Aero Peek' -Effect $fx -NoBackup | Out-Null
        Set-RegValue "$root\Software\Microsoft\Windows\DWM" 'AlwaysHibernateThumbnails' 0 -Item 'Sem cache de miniaturas da barra' -Effect $fx -NoBackup | Out-Null
        $cdm = "$root\Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager"
        foreach ($n in @('SilentInstalledAppsEnabled','SystemPaneSuggestionsEnabled','SoftLandingEnabled','PreInstalledAppsEnabled',
                         'OemPreInstalledAppsEnabled','SubscribedContent-338388Enabled','SubscribedContent-338389Enabled','SubscribedContent-310093Enabled')) {
            if (-not (Test-OsBuild 14393)) { break }   # conteudo sugerido so existe do Windows 10/2016 em diante
            Set-RegValue $cdm $n 0 -Item "Sem conteudo sugerido ($n)" -Effect $fx -NoBackup | Out-Null
        }
        Set-RegValue "$root\Software\Policies\Microsoft\Windows\Explorer" 'DisableThumbsDBOnNetworkFolders' 1 -Item 'Sem thumbs.db em pastas de rede' -Effect $fx -NoBackup | Out-Null
        if ($Cfg_DefaultUserNoBgApps) {
            Set-RegValue "$root\Software\Microsoft\Windows\CurrentVersion\BackgroundAccessApplications" 'GlobalUserDisabled' 1 -Item 'Apps UWP sem execucao em 2o plano' -Effect $fx -NoBackup | Out-Null
        }
    } finally {
        [gc]::Collect(); [gc]::WaitForPendingFinalizers()
        $ok = $false
        for ($i = 0; $i -lt 5 -and -not $ok; $i++) {
            Start-Sleep -Milliseconds 500
            & reg.exe unload "HKU\$mount" 2>&1 | Out-Null
            $ok = ($LASTEXITCODE -eq 0)
        }
        if (-not $ok) { Add-Warn "Nao foi possivel desmontar HKU\$mount. Execute: reg unload HKU\$mount" }
        if ($script:DryRun -and (Test-Path -LiteralPath $loadPath)) { Remove-Item -LiteralPath $loadPath -Force -ErrorAction SilentlyContinue }
    }
    Write-Log '  Usuarios existentes NAO sao alterados (para eles, use GPO de usuario no dominio).' 'DarkGray'
}

function Opt-TempCleanup {
    $limit = (Get-Date).AddDays(-$TempDaysOld)
    $targets = New-Object System.Collections.ArrayList
    [void]$targets.Add("$env:SystemRoot\Temp")
    [void]$targets.Add("$env:ProgramData\Microsoft\Windows\WER\ReportArchive")
    [void]$targets.Add("$env:ProgramData\Microsoft\Windows\WER\ReportQueue")

    # Somente perfis NAO carregados (usuario deslogado). Usuarios conectados nao sao tocados.
    $skipped = 0
    try {
        $profiles = Get-CimInstance Win32_UserProfile -ErrorAction Stop | Where-Object { -not $_.Special -and $_.LocalPath }
        foreach ($p in $profiles) {
            if ($p.Loaded) { $skipped++; continue }
            $t = Join-Path $p.LocalPath 'AppData\Local\Temp'
            if (Test-Path -LiteralPath $t) { [void]$targets.Add($t) }
        }
    } catch { Add-Warn "Nao foi possivel listar perfis: $($_.Exception.Message)" }
    Write-Log "  Perfis com usuario conectado (ignorados): $skipped" 'Gray'
    Write-Log '  C:\Temp NAO e limpo (muitos sistemas/ERPs usam como pasta de trabalho).' 'DarkGray'

    $totalFiles = 0; $totalBytes = 0; $failed = 0
    foreach ($path in $targets) {
        if (-not (Test-Path -LiteralPath $path)) { continue }
        $files = @(Get-ChildItem -LiteralPath $path -File -Recurse -Force -ErrorAction SilentlyContinue |
                   Where-Object { $_.LastWriteTime -lt $limit -and $_.LastAccessTime -lt $limit })
        $bytes = ($files | Measure-Object -Property Length -Sum).Sum
        if (-not $bytes) { $bytes = 0 }
        if ($script:DryRun) {
            $totalFiles += $files.Count; $totalBytes += $bytes
        } else {
            foreach ($f in $files) {
                try { Remove-Item -LiteralPath $f.FullName -Force -ErrorAction Stop; $totalFiles++; $totalBytes += $f.Length }
                catch { $failed++ }   # arquivo em uso: fica onde esta
            }
        }
    }
    $mb = [Math]::Round($totalBytes / 1MB, 1)
    if ($totalFiles -gt 0) {
        $verb = if ($script:DryRun) { 'seriam removidos' } else { 'removidos' }
        Record-Change "Arquivos temporarios > $TempDaysOld dias" "$totalFiles arquivos" "$verb ($mb MB)" 'Imediato'
    } else { Write-Log '  = Nada para limpar' 'DarkGray' }
    if ($failed -gt 0) { Write-Log "  $failed arquivo(s) em uso foram mantidos." 'DarkGray' }
}

function Opt-RepairV7 {
    # 1) Autotuning TCP (V7 colocava highlyrestricted: ruim para RDS). Afeta so novas conexoes.
    try {
        $lv = @(Get-NetTCPSetting -ErrorAction Stop | Where-Object { $_.AutoTuningLevelLocal } |
                Select-Object -ExpandProperty AutoTuningLevelLocal | ForEach-Object { "$_" } | Sort-Object -Unique)
        $bad = @($lv | Where-Object { $_ -ne 'Normal' })
        if ($bad.Count -gt 0) {
            if (-not $script:DryRun) {
                Add-Backup 'TcpAutotuning' @{ OldLevel = $bad[0] }
                & netsh.exe int tcp set global autotuninglevel=normal | Out-Null
            }
            Record-Change 'TCP autotuning' ($bad -join ',') 'Normal' 'Novas conexoes (sem queda)'
        } else { Write-Log '  = TCP autotuning ja Normal' 'DarkGray' }
    } catch { Add-Warn "Autotuning: $($_.Exception.Message)" }

    # 2) RSS global (opcional, recomendado em janela de manutencao)
    try {
        $off = Get-NetOffloadGlobalSetting -ErrorAction Stop
        if ("$($off.ReceiveSideScaling)" -eq 'Disabled') {
            if ($Cfg_RepairV7Rss) {
                if (-not $script:DryRun) {
                    Add-Backup 'Rss' @{ OldValue = 'Disabled' }
                    Set-NetOffloadGlobalSetting -ReceiveSideScaling Enabled -ErrorAction Stop
                }
                Record-Change 'RSS global' 'Disabled' 'Enabled' 'Reboot recomendado'
            } else {
                Add-Warn 'RSS global esta DESATIVADO (provavel residuo do V7). Ative $Cfg_RepairV7Rss e rode em janela de manutencao.'
            }
        }
    } catch { Write-Log "  - RSS: nao foi possivel consultar ($($_.Exception.Message))" 'DarkGray' }

    # 3) Pasta do SearchApp renomeada pelo V7 (quebra a busca do menu Iniciar)
    $sp = "$env:SystemRoot\SystemApps\Microsoft.Windows.Search_cw5n1h2txyewy"
    if ((Test-Path -LiteralPath "${sp}_disabled") -and -not (Test-Path -LiteralPath $sp)) {
        if (-not $script:DryRun) {
            try {
                Rename-Item -LiteralPath "${sp}_disabled" -NewName (Split-Path $sp -Leaf) -ErrorAction Stop
                Add-Backup 'Rename' @{ From = "${sp}_disabled"; To = $sp }
                Record-Change 'Pasta do SearchApp' '_disabled' 'restaurada' 'Proximo logon'
            } catch { Add-Warn "Nao foi possivel restaurar a pasta do SearchApp: $($_.Exception.Message)" }
        } else { Record-Change 'Pasta do SearchApp' '_disabled' 'restaurada' 'Proximo logon' }
    }

    # 4) Tarefas do Defender desativadas pelo V7
    foreach ($t in @('\Microsoft\Windows\Windows Defender\Windows Defender Cache Maintenance',
                     '\Microsoft\Windows\Windows Defender\Windows Defender Cleanup',
                     '\Microsoft\Windows\Windows Defender\Windows Defender Verification')) {
        try { Set-TaskStateSafe -FullPath $t -Enable $true } catch { Add-Warn "$t : $($_.Exception.Message)" }
    }

    # 5) Valores nao documentados gravados pelo V7 na chave de impressao
    $pk = 'HKLM:\SYSTEM\CurrentControlSet\Control\Print'
    foreach ($n in @('IsolateDrivers','DisableServerRendering','ForceLegacyDriver','SpoolerThreadLimit','EnableDriverLogging')) {
        try { Remove-RegValue $pk $n -Item "Impressao: valor $n (V7)" -Effect 'Reinicio do Spooler (reboot)' | Out-Null } catch { Add-Warn $_.Exception.Message }
    }
    $pr = "$pk\Printers"
    if (Test-Path -LiteralPath $pr) {
        foreach ($k in Get-ChildItem -LiteralPath $pr -ErrorAction SilentlyContinue) {
            try { Remove-RegValue $k.PSPath 'PrinterDriverIsolation' -Item "Impressora $($k.PSChildName): PrinterDriverIsolation (V7)" -Effect 'Reinicio do Spooler (reboot)' | Out-Null } catch { Add-Warn $_.Exception.Message }
        }
    }

    # 6) NetBIOS / LLMNR (opcional)
    if ($Cfg_RepairV7NetBIOS) {
        try {
            $ads = Get-CimInstance Win32_NetworkAdapterConfiguration -Filter 'IPEnabled=TRUE' -ErrorAction Stop | Where-Object { $_.TcpipNetbiosOptions -eq 2 }
            foreach ($a in $ads) {
                if (-not $script:DryRun) {
                    Add-Backup 'NetBIOS' @{ Index = $a.Index; OldValue = 2 }
                    Invoke-CimMethod -InputObject $a -MethodName SetTcpipNetbios -Arguments @{ TcpipNetbiosOptions = [uint32]0 } | Out-Null
                }
                Record-Change "NetBIOS: $($a.Description)" 'Desativado' 'Padrao (DHCP)' 'Imediato'
            }
        } catch { Add-Warn "NetBIOS: $($_.Exception.Message)" }
        $llmnr = Get-RegState 'HKLM:\SOFTWARE\Policies\Microsoft\Windows NT\DNSClient' 'EnableMulticast'
        if ($llmnr.Existed -and $llmnr.Value -eq 0) {
            Remove-RegValue 'HKLM:\SOFTWARE\Policies\Microsoft\Windows NT\DNSClient' 'EnableMulticast' -Item 'LLMNR (politica do V7)' | Out-Null
        }
    }
}

function Opt-PrintIsolation {
    $p = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows NT\Printers'
    Set-RegValue $p 'PrintDriverIsolationExecutionPolicy' 1 -Item 'Executar drivers de impressao isolados' -Effect 'Reinicio do Spooler (reboot)' | Out-Null
    if ($Cfg_PrintIsolationForce) {
        Set-RegValue $p 'PrintDriverIsolationOverrideCompat' 1 -Item 'Forcar isolamento mesmo em drivers antigos' -Effect 'Reinicio do Spooler (reboot)' | Out-Null
    }
}



# ==============================================================================
# >>>>>>>>>>>>>>>>>>>>>>>>  DESKTOP HEAP / SESSION VIEW / TSPLUS  <<<<<<<<<<<<<<<<<<
# ==============================================================================
function Opt-HeapAndSession {
    if (-not [Environment]::Is64BitOperatingSystem) { throw 'Somente para Windows 64 bits.' }
    $ram = Get-RamGB
    $ss  = 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\SubSystems'
    $mm  = 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Memory Management'
    $win = (Get-ItemProperty -LiteralPath $ss -Name Windows -ErrorAction Stop).Windows

    if ($win -notmatch 'SharedSection=(\d+),(\d+)(?:,(\d+))?') { throw "SharedSection nao encontrado no valor Windows: $win" }
    $cur1 = [int]$Matches[1]; $cur2 = [int]$Matches[2]
    $cur3 = if ($Matches[3]) { [int]$Matches[3] } else { 768 }
    Write-Log "  SharedSection atual: $cur1,$cur2,$cur3  (sistema, interativo, nao interativo - KB)" 'Gray'

    # --- Heap interativo (por desktop de cada sessao) ---
    if ($Heap_InteractiveKB -gt 0) { $new2 = $Heap_InteractiveKB }
    elseif ($ram -ge 8) { $new2 = [Math]::Max($cur2, 30720) }
    else { $new2 = $cur2; Write-Log "  RAM de $ram GB (< 8 GB): heap interativo mantido." 'Yellow' }
    if ($new2 -gt 65536) { Add-Warn "Heap interativo de $new2 KB e excessivo. Limitado a 65536."; $new2 = 65536 }
    if ($new2 -lt 20480) { $new2 = [Math]::Max($cur2, 20480) }

    # --- Heap nao interativo (servicos, sessao 0) ---
    if ($Heap_NonInteractiveKB -gt 0) { $new3 = $Heap_NonInteractiveKB } else { $new3 = $cur3 }
    if ($new3 -gt 4096) { Add-Warn "Heap nao interativo de $new3 KB consome a sessao 0 a cada servico. Limitado a 4096."; $new3 = 4096 }

    # --- SessionViewSize (MB) ---
    $svs = Get-RegState $mm 'SessionViewSize'
    $curSvs = if ($svs.Existed) { [int]$svs.Value } else { 104 }
    if ($Heap_SessionViewSizeMB -gt 0) { $newSvs = $Heap_SessionViewSizeMB }
    elseif ($new2 -gt 20480) { $newSvs = [Math]::Max($curSvs, 128) }
    else { $newSvs = $curSvs }
    if ($newSvs -gt 256) { Add-Warn 'SessionViewSize acima de 256 MB nao e recomendado. Limitado a 256.'; $newSvs = 256 }

    $newWin = $win -replace 'SharedSection=\d+,\d+(,\d+)?', ("SharedSection={0},{1},{2}" -f $cur1, $new2, $new3)
    if ($newWin -ne $win) {
        Set-RegValue $ss 'Windows' $newWin -Type ExpandString -Item ("SharedSection {0},{1},{2} -> {0},{3},{4}" -f $cur1, $cur2, $cur3, $new2, $new3) -Effect 'Reboot' | Out-Null
    } else { Write-Log '  = SharedSection ja adequado' 'DarkGray' }
    if ($newSvs -ne $curSvs -or -not $svs.Existed) {
        if ($newSvs -ne $curSvs) {
            Set-RegValue $mm 'SessionViewSize' $newSvs -Item "SessionViewSize (MB)" -Effect 'Reboot' | Out-Null
        }
    }
    if ($newSvs -eq $curSvs) { Write-Log "  = SessionViewSize mantido em $curSvs MB" 'DarkGray' }

    $users = if ($Heap_ExpectedUsers -gt 0) { $Heap_ExpectedUsers } else { [Math]::Max(30, $script:Sessions.Total) }
    $extraMB = [Math]::Round((($new2 - $cur2) * $users) / 1024, 0)
    Add-Audit 'Desktop Heap' 'SharedSection' 'INFO' ("{0},{1},{2} -> {0},{3},{4} KB" -f $cur1, $cur2, $cur3, $new2, $new3)
    Add-Audit 'Desktop Heap' 'SessionViewSize' 'INFO' "$curSvs MB -> $newSvs MB"
    Add-Audit 'Desktop Heap' 'Estimativa de memoria' 'INFO' ("Pior caso: +{0} MB com {1} usuarios. O heap e reservado por sessao e so ocupa RAM quando usado." -f $extraMB, $users)

    # --- TSplus ---
    $ts = Get-TSplusInfo
    if (-not $ts.Installed) {
        Add-Audit 'TSplus' 'Instalacao' 'INFO' 'TSplus nao detectado. Aplicado somente o ajuste de heap/sessao (vale para RDS).'
        return
    }
    Add-Audit 'TSplus' 'Instalacao' 'OK' ("Pasta: {0} | Servicos: {1}" -f $ts.Root, (($ts.Services | ForEach-Object Name) -join ', '))
    if ($ts.ConfigIni) {
        $lines = @(Get-Content -LiteralPath $ts.ConfigIni -ErrorAction SilentlyContinue)
        $old = @($lines | Where-Object { $_ -match '^\s*(HighDensityMode|UseLightShell)\s*=' })
        if ($old.Count -gt 0) {
            Add-Audit 'TSplus' 'config.ini' 'ALERTA' "$($old.Count) linha(s) HighDensityMode/UseLightShell do script antigo (nao documentadas pela TSplus; duplicadas a cada execucao)."
            if ($TSplus_CleanOldIniLines) {
                if (-not $script:DryRun) {
                    $copy = Join-Path $backupDir ("TSplus_config_$stamp.ini")
                    Copy-Item -LiteralPath $ts.ConfigIni -Destination $copy -Force -ErrorAction Stop
                    Add-Backup 'FileCopy' @{ Original = $ts.ConfigIni; Copy = $copy }
                    $keep = @($lines | Where-Object { $_ -notmatch '^\s*(HighDensityMode|UseLightShell)\s*=' })
                    Set-Content -LiteralPath $ts.ConfigIni -Value $keep -Encoding Default -ErrorAction Stop
                }
                Record-Change 'TSplus config.ini' "$($old.Count) linhas antigas" 'removidas' 'Proximo logon'
            } else {
                Add-Recommendation 'TSplus: o config.ini tem linhas HighDensityMode/UseLightShell repetidas pelo script antigo. Ative $TSplus_CleanOldIniLines para limpa-las (com backup).'
            }
        } else { Add-Audit 'TSplus' 'config.ini' 'OK' 'Sem linhas duplicadas do script antigo.' }
    }
    Add-Recommendation 'TSplus: ajustes de sessao (WinXshell quando necessario, logoff de sessoes sem aplicativo) ficam no AdminTool > Advanced > Session. Nao gravamos chaves nao documentadas.'
}

# ==============================================================================
# >>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>  AUDITORIAS  <<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<
# ==============================================================================
function Aud-Hardware {
    $sec = 'Hardware e plataforma'
    try {
        $cs  = Get-CimInstance Win32_ComputerSystem -ErrorAction Stop
        $os  = Get-CimInstance Win32_OperatingSystem -ErrorAction Stop
        $cpu = @(Get-CimInstance Win32_Processor -ErrorAction Stop)
        $load = [Math]::Round(($cpu | Measure-Object LoadPercentage -Average).Average, 1)
        $lp = ($cpu | Measure-Object NumberOfLogicalProcessors -Sum).Sum
        Add-Audit $sec 'Sistema' 'INFO' "$($os.Caption) build $($os.BuildNumber) | Ultimo boot: $($os.LastBootUpTime)"
        Add-Audit $sec 'Virtualizacao' 'INFO' "$($cs.Manufacturer) / $($cs.Model)"
        $st = if ($load -gt 85) { 'ALERTA' } else { 'OK' }
        Add-Audit $sec 'CPU' $st "$lp vCPU | uso agora: $load %"
        $totalGB = [Math]::Round($os.TotalVisibleMemorySize / 1MB, 1)
        $freeGB  = [Math]::Round($os.FreePhysicalMemory / 1MB, 1)
        $pct = [Math]::Round((($totalGB - $freeGB) / $totalGB) * 100, 1)
        $st = if ($pct -gt 90) { 'CRITICO' } elseif ($pct -gt 80) { 'ALERTA' } else { 'OK' }
        Add-Audit $sec 'Memoria' $st "Total $totalGB GB | livre $freeGB GB | uso $pct %"
        if ($script:Sessions.Total -gt 0) {
            $per = [Math]::Round(($totalGB * 1024) / $script:Sessions.Total, 0)
            Add-Audit $sec 'RAM por sessao' 'INFO' "$per MB por sessao ($($script:Sessions.Total) sessoes)"
        }
        $up = (Get-Date) - $os.LastBootUpTime
        if ($up.TotalDays -gt 35) { Add-Recommendation ("Servidor ligado ha {0} dias. Programe um reboot fora do expediente (aplica atualizacoes e ajustes pendentes)." -f [int]$up.TotalDays) }
    } catch { Add-Audit $sec 'Coleta' 'ALERTA' $_.Exception.Message }

    try {
        $dk = @(Get-CimInstance Win32_PerfFormattedData_PerfDisk_PhysicalDisk -ErrorAction Stop | Where-Object { $_.Name -eq '_Total' })
        if ($dk) {
            $lat = [Math]::Round($dk[0].AvgDisksecPerTransfer * 1000, 1)
            $q = $dk[0].CurrentDiskQueueLength
            $st = if ($lat -gt 20) { 'CRITICO' } elseif ($lat -gt 10) { 'ALERTA' } else { 'OK' }
            Add-Audit $sec 'Disco (latencia instantanea)' $st "$lat ms | fila: $q"
            if ($st -ne 'OK') { Add-Recommendation 'Latencia de disco alta: verifique o storage do host (cache do QCOW2, discard, IOPS contratadas na OCI).' }
        }
    } catch { }

    try {
        foreach ($v in Get-CimInstance Win32_LogicalDisk -Filter 'DriveType=3' -ErrorAction Stop) {
            if (-not $v.Size) { continue }
            $freePct = [Math]::Round(($v.FreeSpace / $v.Size) * 100, 1)
            $st = if ($freePct -lt 10) { 'CRITICO' } elseif ($freePct -lt 15) { 'ALERTA' } else { 'OK' }
            Add-Audit $sec "Volume $($v.DeviceID)" $st ("{0} GB livres de {1} GB ({2} %)" -f [Math]::Round($v.FreeSpace/1GB,1), [Math]::Round($v.Size/1GB,1), $freePct)
        }
    } catch { }
}

function Aud-Sessions {
    $sec = 'Sessoes e RDS'
    $s = $script:Sessions
    Add-Audit $sec 'Sessoes' 'INFO' ("{0} ativas, {1} desconectadas" -f $s.Active, $s.Disconnected)
    $ts = Get-TSplusInfo
    $rds = Get-RdsRoleInstalled
    $plat = if ($ts.Installed) { 'TSplus' } elseif ($rds) { 'RDS Session Host' } else { 'Nenhum (admin RDP apenas)' }
    Add-Audit $sec 'Plataforma' 'INFO' $plat

    $tsPol = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows NT\Terminal Services'
    $disc = Get-RegState $tsPol 'MaxDisconnectionTime'
    $idle = Get-RegState $tsPol 'MaxIdleTime'
    $discTxt = if ($disc.Existed) { "{0} min" -f ([int]$disc.Value / 60000) } else { 'sem limite (politica nao definida)' }
    $idleTxt = if ($idle.Existed) { "{0} min" -f ([int]$idle.Value / 60000) } else { 'sem limite (politica nao definida)' }
    $st = if (-not $disc.Existed -and $s.Disconnected -gt 0) { 'ALERTA' } else { 'INFO' }
    Add-Audit $sec 'Limite de sessao desconectada' $st $discTxt
    Add-Audit $sec 'Limite de sessao ociosa' 'INFO' $idleTxt
    if ($st -eq 'ALERTA') {
        Add-Recommendation "Ha $($s.Disconnected) sessao(oes) desconectadas sem limite de tempo. Elas consomem RAM. Considere uma politica (ex.: encerrar desconectadas apos 8 h) - decisao de negocio, nao aplicada pelo script."
    }

    $ps = Get-RegState 'HKLM:\SYSTEM\CurrentControlSet\Control\PriorityControl' 'Win32PrioritySeparation'
    Add-Audit $sec 'Agendamento de CPU' 'INFO' (Format-Val $ps.Value)
    if ($rds) {
        $cpuq = Get-RegState 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Quota System' 'EnableCpuQuota'
        $st = if ($cpuq.Existed -and $cpuq.Value -eq 0) { 'ALERTA' } else { 'OK' }
        Add-Audit $sec 'Fair Share de CPU' $st (Format-Val $cpuq.Value)
    }
    $ss = (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\SubSystems' -Name Windows -ErrorAction SilentlyContinue).Windows
    if ($ss -match 'SharedSection=([\d,]+)') { Add-Audit $sec 'Desktop heap (SharedSection)' 'INFO' $Matches[1] }
    $wt = @(Get-Process PCSIS* -ErrorAction SilentlyContinue)
    if ($wt.Count -gt 0) {
        $wtMB = [Math]::Round((($wt | Measure-Object WorkingSet64 -Sum).Sum) / 1MB, 0)
        Add-Audit $sec 'WinThor' 'INFO' ("{0} processo(s) PCSIS abertos, {1} MB" -f $wt.Count, $wtMB)
    }

    try {
        $fsl = Get-ItemProperty 'HKLM:\SOFTWARE\FSLogix\Profiles' -ErrorAction Stop
        $txt = "Enabled=$($fsl.Enabled) | VHDLocations=$($fsl.VHDLocations)"
        Add-Audit $sec 'FSLogix' 'INFO' $txt
    } catch {
        $inst = Test-Path 'C:\Program Files\FSLogix\Apps\frx.exe'
        Add-Audit $sec 'FSLogix' 'INFO' $(if ($inst) { 'Instalado, sem configuracao de perfis' } else { 'Nao instalado' })
    }

    # Processos que mais consomem RAM (somados por nome)
    try {
        $top = Get-Process -ErrorAction SilentlyContinue | Group-Object ProcessName | ForEach-Object {
            [pscustomobject]@{ Nome = $_.Name; Qtde = $_.Count; MB = [Math]::Round((($_.Group | Measure-Object WorkingSet64 -Sum).Sum) / 1MB, 0) }
        } | Sort-Object MB -Descending | Select-Object -First 10
        foreach ($p in $top) { Add-Audit 'Top 10 processos (RAM)' $p.Nome 'INFO' ("{0} MB em {1} processo(s)" -f $p.MB, $p.Qtde) }
    } catch { }
}

function Aud-PendingReboot {
    $sec = 'Reboot pendente'
    $r = @()
    if (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending') { $r += 'CBS (atualizacao de componentes)' }
    if (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired') { $r += 'Windows Update' }
    $pfr = Get-RegState 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager' 'PendingFileRenameOperations'
    if ($pfr.Existed -and $pfr.Value) { $r += 'Renomeacao de arquivos pendente' }
    if ($r.Count -gt 0) {
        Add-Audit $sec 'Status' 'ALERTA' ($r -join ' | ')
        Add-Recommendation 'Ha reboot pendente. Reinicie fora do expediente. Reparos como DISM/SFC funcionam melhor depois do reboot.'
    } else { Add-Audit $sec 'Status' 'OK' 'Nenhum reboot pendente' }
}

function Aud-Config {
    $sec = 'Configuracao atual'
    try {
        $tr = Get-RdpTransportState
        Add-Audit $sec 'RDP transporte (SelectTransport)' $(if ($tr.TcpOnly) { 'OK' } else { 'INFO' }) ("{0}{1}" -f $tr.Texto, $(if ($tr.TcpOnly) { '' } elseif ($tr.UdpOuvindo) { '. UDP 3389 em uso: em rede/VPN instavel pode causar tela preta; o perfil de otimizacao forca so TCP' } else { '' }))
    } catch { }
    try {
        $cs = Get-CimInstance Win32_ComputerSystem -ErrorAction Stop
        $pf = @(Get-CimInstance Win32_PageFileUsage -ErrorAction SilentlyContinue)
        $mode = if ($cs.AutomaticManagedPagefile) { 'automatico' } else { 'manual' }
        $pfTxt = ($pf | ForEach-Object { "$($_.Name): $($_.AllocatedBaseSize) MB, pico $($_.PeakUsage) MB" }) -join ' | '
        Add-Audit $sec 'Pagefile' 'INFO' "Gerenciamento $mode | $pfTxt"
    } catch { }
    $fs = 'HKLM:\SYSTEM\CurrentControlSet\Control\FileSystem'
    foreach ($n in @('NtfsDisableLastAccessUpdate', 'NtfsMemoryUsage', 'NtfsDisable8dot3NameCreation')) {
        $st = Get-RegState $fs $n
        Add-Audit $sec "NTFS $n" 'INFO' (Format-Val $st.Value)
    }
    $plan = (& powercfg.exe /getactivescheme) -join ' '
    Add-Audit $sec 'Plano de energia' 'INFO' ($plan -replace '^.*?:\s*', '')

    # Rede: residuos do V7
    try {
        $lv = (Get-NetTCPSetting -ErrorAction Stop | Where-Object { $_.AutoTuningLevelLocal } | Select-Object -ExpandProperty AutoTuningLevelLocal | ForEach-Object { "$_" } | Sort-Object -Unique) -join ','
        $st = if ($lv -match 'Restricted|Disabled') { 'ALERTA' } else { 'OK' }
        Add-Audit $sec 'TCP autotuning' $st $lv
    } catch { }
    try {
        $rss = "$((Get-NetOffloadGlobalSetting -ErrorAction Stop).ReceiveSideScaling)"
        $st = if ($rss -eq 'Disabled') { 'ALERTA' } else { 'OK' }
        Add-Audit $sec 'RSS global' $st $rss
        if ($st -eq 'ALERTA') { Add-Recommendation 'RSS global desativado (V7). Com varias vCPUs isso concentra a rede em um nucleo. Reative em janela de manutencao ($Cfg_RepairV7Rss).' }
    } catch { }
    try {
        $nb = @(Get-CimInstance Win32_NetworkAdapterConfiguration -Filter 'IPEnabled=TRUE' -ErrorAction Stop | Where-Object { $_.TcpipNetbiosOptions -eq 2 })
        if ($nb.Count -gt 0) { Add-Audit $sec 'NetBIOS' 'ALERTA' "Desativado em $($nb.Count) adaptador(es). Se compartilhamentos por nome curto falharem, ative `$Cfg_RepairV7NetBIOS." }
        else { Add-Audit $sec 'NetBIOS' 'OK' 'Padrao' }
    } catch { }

    # Servicos que o V7 desativava e que fazem falta
    $check = @{
        'WSearch'        = 'Busca do Outlook/Iniciar lenta para os usuarios. Ative (Automatico atrasado) fora do expediente: a indexacao inicial pesa.'
        'DoSvc'          = 'Pode causar falhas de download do Windows Update.'
        'WerSvc'         = 'Sem relatorios de falha de aplicativos (dificulta diagnostico).'
        'RemoteRegistry' = 'Ferramentas de gerenciamento remoto podem falhar.'
    }
    foreach ($k in $check.Keys) {
        $i = Get-SvcStartInfo $k
        if ($i -and $i.Start -eq 4) {
            Add-Audit $sec "Servico $k" 'ALERTA' "Desativado. $($check[$k])"
            Add-Recommendation "Servico $k esta desativado: $($check[$k])"
        }
    }
}

function Aud-Events {
    $sec = 'Erros de sistema (48 h)'
    try {
        $ev = @(Get-WinEvent -FilterHashtable @{ LogName = 'System'; Level = 1, 2; StartTime = (Get-Date).AddDays(-2) } -ErrorAction Stop |
               Group-Object ProviderName, Id | Sort-Object Count -Descending | Select-Object -First 10)
        foreach ($g in $ev) {
            $e = $g.Group[0]
            $msg = ($e.Message -split "`n")[0]
            if ($msg.Length -gt 200) { $msg = $msg.Substring(0, 200) + '...' }
            Add-Audit $sec ("{0} (ID {1})" -f $e.ProviderName, $e.Id) 'ALERTA' ("{0}x | ultimo {1} | {2}" -f $g.Count, $e.TimeCreated, $msg)
        }
    } catch {
        Add-Audit $sec 'Eventos' 'OK' 'Nenhum erro critico no log System nas ultimas 48 h'
    }
}

function Aud-AD {
    $sec = 'Active Directory / DNS / Hora'
    $cs = Get-CimInstance Win32_ComputerSystem -ErrorAction SilentlyContinue
    if (-not ($cs -and $cs.PartOfDomain)) { Add-Audit $sec 'Dominio' 'INFO' 'WORKGROUP (fora de dominio)'; return }
    $domain = $cs.Domain
    Add-Audit $sec 'Dominio' 'INFO' $domain
    try { Resolve-DnsName $domain -ErrorAction Stop | Out-Null; Add-Audit $sec 'DNS' 'OK' "Resolve $domain" }
    catch { Add-Audit $sec 'DNS' 'CRITICO' "Falha ao resolver $domain"; Add-Recommendation 'DNS nao resolve o dominio: logons lentos e GPO falhando. Verifique o DNS do adaptador.' }
    try {
        if (Test-ComputerSecureChannel -ErrorAction Stop) { Add-Audit $sec 'Canal seguro' 'OK' 'Relacao de confianca integra' }
        else { Add-Audit $sec 'Canal seguro' 'CRITICO' 'Relacao de confianca quebrada'; Add-Recommendation 'Canal seguro com o AD quebrado: Test-ComputerSecureChannel -Repair (com credencial de dominio).' }
    } catch { Add-Audit $sec 'Canal seguro' 'ALERTA' 'Nao foi possivel contatar um DC' }
    try {
        $w = (& w32tm.exe /query /status 2>&1) -join ' '
        $src = (& w32tm.exe /query /source 2>&1) -join ' '
        $st = if ($LASTEXITCODE -ne 0 -or $src -match 'Local CMOS|Free-running') { 'ALERTA' } else { 'OK' }
        Add-Audit $sec 'Hora (Kerberos)' $st "Fonte: $($src.Trim())"
    } catch { }
    try { Get-CimInstance Win32_OperatingSystem -ErrorAction Stop | Out-Null; Add-Audit $sec 'WMI' 'OK' 'Responde' }
    catch { Add-Audit $sec 'WMI' 'CRITICO' 'Nao responde (use o reparo de WMI no menu)' }
    if ($cs.DomainRole -ge 4) {
        $rep = (& repadmin.exe /replsummary 2>&1) -join ' '
        $st = if ($rep -match 'fail|erro|error|1722|8453') { 'CRITICO' } else { 'OK' }
        Add-Audit $sec 'Replicacao AD (DC)' $st 'repadmin /replsummary'
        $dd = (& dcdiag.exe /q 2>&1) -join ' '
        Add-Audit $sec 'DCDiag (DC)' $(if ($dd.Trim()) { 'ALERTA' } else { 'OK' }) $(if ($dd.Trim()) { $dd.Substring(0, [Math]::Min(400, $dd.Length)) } else { 'Sem erros' })
    }
}

function Aud-WindowsUpdate {
    $sec = 'Windows Update'
    try {
        $session  = New-Object -ComObject Microsoft.Update.Session
        $searcher = $session.CreateUpdateSearcher()
        $count = $searcher.GetTotalHistoryCount()
        if ($count -gt 0) {
            $hist = $searcher.QueryHistory(0, [Math]::Min($count, 10))
            $codes = @{ 0 = 'Nao iniciado'; 1 = 'Em andamento'; 2 = 'Sucesso'; 3 = 'Sucesso c/ erros'; 4 = 'FALHOU'; 5 = 'Abortado' }
            foreach ($h in $hist) {
                if (-not $h.Title) { continue }
                $st = if ($h.ResultCode -eq 4) { 'ALERTA' } else { 'INFO' }
                Add-Audit "$sec - historico" $h.Date.ToString('dd/MM/yyyy HH:mm') $st ("{0} | {1}" -f $codes[[int]$h.ResultCode], $h.Title)
            }
        }
        Write-Log '  Buscando atualizacoes pendentes (pode levar alguns minutos)...' 'DarkGray'
        $res = $searcher.Search("IsInstalled=0 and Type='Software' and IsHidden=0")
        if ($res.Updates.Count -eq 0) { Add-Audit "$sec - pendentes" 'Status' 'OK' 'Nenhuma atualizacao pendente' }
        else {
            foreach ($u in $res.Updates) {
                $sev = if ($u.MsrcSeverity) { $u.MsrcSeverity } else { 'N/A' }
                Add-Audit "$sec - pendentes" $sev 'ALERTA' $u.Title
            }
            Add-Recommendation "Ha $($res.Updates.Count) atualizacao(oes) pendente(s). Instale em janela de manutencao."
        }
    } catch {
        Add-Audit $sec 'Consulta' 'ALERTA' "Falhou: $($_.Exception.Message). Se persistir, use o reparo do Windows Update no menu."
    }
}

function Aud-Spooler {
    $sec = 'Impressao'
    try {
        $sp = Get-Service Spooler -ErrorAction Stop
        Add-Audit $sec 'Servico Spooler' $(if ($sp.Status -eq 'Running') { 'OK' } else { 'CRITICO' }) "$($sp.Status)"
        $files = @(Get-ChildItem "$env:SystemRoot\System32\spool\PRINTERS" -File -ErrorAction SilentlyContinue)
        $old = @($files | Where-Object { $_.LastWriteTime -lt (Get-Date).AddHours(-$StuckJobHours) })
        $st = if ($old.Count -gt 0) { 'ALERTA' } else { 'OK' }
        Add-Audit $sec 'Arquivos na fila' $st "$($files.Count) arquivo(s), $($old.Count) com mais de $StuckJobHours h"
        $printers = @(Get-Printer -ErrorAction Stop)
        Add-Audit $sec 'Impressoras' 'INFO' "$($printers.Count) (inclui redirecionadas das sessoes)"
        $err = 0
        foreach ($p in $printers) {
            $err += @(Get-PrintJob -PrinterObject $p -ErrorAction SilentlyContinue | Where-Object { "$($_.JobStatus)" -match 'Error|Erro|Blocked' }).Count
        }
        if ($err -gt 0) { Add-Audit $sec 'Trabalhos em erro' 'ALERTA' "$err (use o reparo de fila de impressao no menu)" }
        $t3 = @(Get-PrinterDriver -ErrorAction Stop | Where-Object { $_.MajorVersion -eq 3 })
        if ($t3.Count -gt 0) {
            Add-Audit $sec 'Drivers Tipo 3' 'ALERTA' (($t3 | ForEach-Object Name) -join ' | ')
            Add-Recommendation 'Drivers de impressao Tipo 3 podem travar o Spooler para todos. Prefira Tipo 4 ou isole os drivers Tipo 3 ($Cfg_PrintIsolateType3, perfil Maximo).'
        } else { Add-Audit $sec 'Drivers Tipo 3' 'OK' 'Nenhum' }
    } catch { Add-Audit $sec 'Consulta' 'ALERTA' $_.Exception.Message }
}

function Aud-Oracle {
    $sec = 'Oracle Client'
    $found = $false
    foreach ($p in @('C:\Oracle', 'C:\app', 'C:\Program Files\Oracle', 'C:\Program Files (x86)\Oracle')) {
        if (-not (Test-Path -LiteralPath $p)) { continue }
        $oci = Find-FileByDepth -Path $p -Filter 'oci.dll' -Depth 6 -First 3
        foreach ($o in $oci) {
            $found = $true
            $bits = if ($o.FullName -match 'x86|32') { '(32 bits?)' } else { '' }
            Add-Audit $sec 'oci.dll' 'OK' "$($o.FullName) $bits v$($o.VersionInfo.FileVersion)"
        }
    }
    foreach ($rk in @('HKLM:\SOFTWARE\ORACLE', 'HKLM:\SOFTWARE\WOW6432Node\ORACLE')) {
        Get-ChildItem -LiteralPath $rk -ErrorAction SilentlyContinue | Where-Object { $_.PSChildName -like 'KEY_*' } | ForEach-Object {
            $h = Get-ItemProperty -LiteralPath $_.PSPath -ErrorAction SilentlyContinue
            $found = $true
            Add-Audit $sec "Home $($_.PSChildName)" 'INFO' "ORACLE_HOME=$($h.ORACLE_HOME)"
        }
    }
    $tns = [Environment]::GetEnvironmentVariable('TNS_ADMIN', 'Machine')
    if ($tns) { Add-Audit $sec 'TNS_ADMIN' $(if (Test-Path -LiteralPath $tns) { 'OK' } else { 'ALERTA' }) $tns }
    $pathOra = ([Environment]::GetEnvironmentVariable('Path', 'Machine') -split ';' | Where-Object { $_ -match 'oracle|instantclient' }) -join ' | '
    if ($pathOra) { Add-Audit $sec 'PATH (entradas Oracle)' 'INFO' $pathOra }
    if (-not $found) { Add-Audit $sec 'Instalacao' 'INFO' 'Nenhum Oracle Client encontrado nos caminhos padrao' }
}

function Aud-DiskSpd {
    $sec = 'DiskSpd'
    if ($script:Sessions.Total -gt 0 -and -not $DiskSpdIgnoreSessions) {
        Add-Audit $sec 'Teste' 'INFO' "Nao executado: ha $($script:Sessions.Total) sessao(oes). O teste satura o disco por 30 s."
        return
    }
    if (-not (Test-Path -LiteralPath $diskSpdExe)) { Add-Audit $sec 'Teste' 'ALERTA' "diskspd.exe nao encontrado em $diskSpdExe"; return }
    $test = Join-Path $env:SystemDrive 'WTS_diskspd_test.dat'
    $outF = Join-Path $logPath "DiskSpd_$stamp.txt"
    try {
        Write-Log '  Executando DiskSpd (30 s)...' 'Yellow'
        $r = & $diskSpdExe -c1G -d30 -W5 -L -o32 -t4 -b64K -Sh $test 2>&1
        $r | Out-File -LiteralPath $outF -Encoding UTF8
        $line = ($r | Select-String '^\s*total:' | Select-Object -First 1).Line
        if ($line) {
            $parts = ($line -split '\|') | ForEach-Object { $_.Trim() }
            # total: bytes | I/Os | MiB/s | I/O per s | AvgLat | LatStdDev
            $mbps = $parts[2]; $iops = $parts[3]; $lat = $parts[4]
            $latV = [double]($lat -replace ',', '.')
            $st = if ($latV -gt 20) { 'CRITICO' } elseif ($latV -gt 5) { 'ALERTA' } else { 'OK' }
            Add-Audit $sec 'Resultado' $st "IOPS $iops | MB/s $mbps | latencia media $lat ms"
        } else { Add-Audit $sec 'Resultado' 'ALERTA' "Formato inesperado. Veja $outF" }
    } catch { Add-Audit $sec 'Teste' 'ALERTA' $_.Exception.Message }
    finally { if (Test-Path -LiteralPath $test) { Remove-Item -LiteralPath $test -Force -ErrorAction SilentlyContinue } }
}

function Run-AllAudits {
    Invoke-Module 'Auditoria: hardware e disco'     $true { Aud-Hardware }
    Invoke-Module 'Auditoria: sessoes e RDS/TSplus' $true { Aud-Sessions }
    Invoke-Module 'Auditoria: reboot pendente'      $true { Aud-PendingReboot }
    Invoke-Module 'Auditoria: configuracao atual'   $true { Aud-Config }
    Invoke-Module 'Auditoria: eventos'              $Aud_Events { Aud-Events }
    Invoke-Module 'Auditoria: AD/DNS/hora'          $Aud_AD { Aud-AD }
    Invoke-Module 'Auditoria: impressao'            $true { Aud-Spooler }
    Invoke-Module 'Auditoria: StorSvc (armazenamento)' $true { $null = Diag-StorSvc }
    Invoke-Module 'Auditoria: Oracle'               $Aud_Oracle { Aud-Oracle }
    Invoke-Module 'Auditoria: Windows Update'       $Aud_WindowsUpdate { Aud-WindowsUpdate }
    Invoke-Module 'Auditoria: DiskSpd'              $Run_DiskSpd { Aud-DiskSpd } 'Desativado (teste pesado; ative $Run_DiskSpd fora do expediente)'
}

# ==============================================================================
# >>>>>>>>>>>>>>>>>>>>>>>>>>>>>  REPAROS DO WINDOWS  <<<<<<<<<<<<<<<<<<<<<<<<<<<<<<
# ==============================================================================
function Invoke-ToolLowPriority {
    # Executa uma ferramenta de console com prioridade abaixo do normal, mostrando a saida no log.
    param([string]$Exe, [string]$Arguments, [string]$OutName)
    $out = Join-Path $logPath ("{0}_{1}.txt" -f $OutName, $stamp)
    Write-Log "  Executando: $Exe $Arguments" 'Cyan'
    Write-Log "  Saida completa: $out" 'DarkGray'
    $p = Start-Process -FilePath $Exe -ArgumentList $Arguments -NoNewWindow -PassThru -RedirectStandardOutput $out -RedirectStandardError "$out.err"
    $null = $p.Handle   # garante que o ExitCode fique disponivel no PS 5.1
    if ($Repair_LowPriority) {
        try { $p.PriorityClass = 'BelowNormal' } catch { }
    }
    $lastLen = 0
    while (-not $p.HasExited) {
        Start-Sleep -Seconds 5
        if ($Repair_LowPriority) {
            # DISM/SFC delegam trabalho ao TiWorker (TrustedInstaller): baixa a prioridade dele tambem
            Get-Process -Name TiWorker, DismHost -ErrorAction SilentlyContinue | ForEach-Object { try { $_.PriorityClass = 'BelowNormal' } catch { } }
        }
        try {
            $txt = Get-Content -LiteralPath $out -Raw -ErrorAction SilentlyContinue
            if ($txt -and $txt.Length -gt $lastLen) {
                $new = $txt.Substring($lastLen) -replace "`0", ''
                $lastLen = $txt.Length
                $pct = [regex]::Matches($new, '(\d{1,3}(?:[.,]\d)?)\s*%') | Select-Object -Last 1
                if ($pct) { Write-Host ("    progresso: {0}" -f $pct.Value) -ForegroundColor DarkGray }
            }
        } catch { }
    }
    $p.WaitForExit()
    $code = $p.ExitCode
    $tail = (Get-Content -LiteralPath $out -ErrorAction SilentlyContinue | ForEach-Object { $_ -replace "`0", '' } | Where-Object { $_.Trim() } | Select-Object -Last 6) -join ' | '
    return [pscustomobject]@{ ExitCode = $code; Tail = $tail; OutFile = $out }
}

function Test-DirtyText {
    # Saida do 'fsutil dirty query' em EN ou PT-BR: sujo se NAO houver negacao
    param([string]$Text)
    if (-not $Text) { return $false }
    return -not ($Text -match '(?i)\bNOT\b|n.o est')
}

function Show-ImpactAndConfirm {
    param([string]$Name, [string]$Impact, [string]$Duration, [string]$Reboot, [string]$UsersEffect)
    Write-Host ''
    Write-Host "  >> $Name" -ForegroundColor Cyan
    Write-Host "     Impacto no servidor : $Impact" -ForegroundColor Gray
    Write-Host "     Duracao estimada    : $Duration" -ForegroundColor Gray
    Write-Host "     Reboot              : $Reboot" -ForegroundColor Gray
    Write-Host "     Efeito nos usuarios : $UsersEffect" -ForegroundColor Gray
    Write-Host ("     Sessoes agora       : {0} ativas, {1} desconectadas" -f $script:Sessions.Active, $script:Sessions.Disconnected) -ForegroundColor Gray
    return (Confirm-Action '     Executar agora?')
}

function Repair-DismCheck {
    if (-not (Show-ImpactAndConfirm 'DISM CheckHealth + ScanHealth (somente leitura)' 'CPU/disco moderados' '5 a 20 min' 'Nao' 'Nenhum; roda em prioridade baixa')) { return }
    $r1 = Invoke-ToolLowPriority 'dism.exe' '/Online /Cleanup-Image /CheckHealth' 'DISM_CheckHealth'
    $r2 = Invoke-ToolLowPriority 'dism.exe' '/Online /Cleanup-Image /ScanHealth' 'DISM_ScanHealth'
    $st = if ($r2.ExitCode -eq 0) { 'OK' } else { 'ALERTA' }
    Add-Audit 'Reparos' 'DISM ScanHealth' $st ("codigo {0} | {1}" -f $r2.ExitCode, $r2.Tail)
    if ($r2.Tail -match 'repar|repairable|corrup') { Add-Recommendation 'DISM encontrou corrupcao reparavel: rode "DISM RestoreHealth" e depois "SFC".' }
}

function Repair-DismRestore {
    if (-not (Show-ImpactAndConfirm 'DISM RestoreHealth (repara o repositorio de componentes)' 'CPU/disco ALTOS; baixa arquivos do Windows Update' '15 a 60 min' 'Nao exige; raramente sugere' 'Pode deixar o servidor mais lento durante a execucao')) { return }
    $r = Invoke-ToolLowPriority 'dism.exe' '/Online /Cleanup-Image /RestoreHealth' 'DISM_RestoreHealth'
    $st = if ($r.ExitCode -eq 0) { 'OK' } else { 'ALERTA' }
    Add-Audit 'Reparos' 'DISM RestoreHealth' $st ("codigo {0} | {1}" -f $r.ExitCode, $r.Tail)
    if ($r.ExitCode -ne 0) { Add-Recommendation 'DISM RestoreHealth falhou (geralmente 0x800f081f: sem fonte). Monte a ISO da mesma versao e use /Source:WIM:D:\sources\install.wim:1 /LimitAccess.' }
}

function Repair-Sfc {
    if (-not (Show-ImpactAndConfirm 'SFC /scannow (verifica e repara arquivos do sistema)' 'CPU/disco moderados a altos' '10 a 30 min' 'So se algum arquivo em uso precisar ser trocado' 'Pode deixar o servidor mais lento durante a execucao')) { return }
    $r = Invoke-ToolLowPriority 'sfc.exe' '/scannow' 'SFC'
    $txt = $r.Tail
    $st = switch -Regex ($txt) {
        'did not find|n.o encontrou' { 'OK'; break }
        'successfully repaired|reparou'            { 'ALERTA'; break }
        'unable to fix|n.o p.de' { 'CRITICO'; break }
        default { if ($r.ExitCode -eq 0) { 'OK' } else { 'ALERTA' } }
    }
    Add-Audit 'Reparos' 'SFC' $st ("codigo {0} | {1} | detalhes: C:\Windows\Logs\CBS\CBS.log" -f $r.ExitCode, $txt)
    if ($st -eq 'CRITICO') { Add-Recommendation 'SFC nao conseguiu reparar tudo: rode DISM RestoreHealth e depois SFC de novo.' }
    if ($st -eq 'ALERTA') { Add-Recommendation 'SFC reparou arquivos. Reinicie fora do expediente para concluir.' }
}

function Repair-ChkdskReadOnly {
    $vols = @(Get-CimInstance Win32_LogicalDisk -Filter 'DriveType=3' -ErrorAction SilentlyContinue | Where-Object { $_.FileSystem -eq 'NTFS' })
    if (-not (Show-ImpactAndConfirm "CHKDSK somente leitura ($((($vols | ForEach-Object DeviceID) -join ', ')))" 'Leitura de disco moderada' '2 a 15 min por volume' 'Nao' 'Nenhum (nao bloqueia o volume, nao corrige nada)')) { return }
    foreach ($v in $vols) {
        $dirty = (& fsutil.exe dirty query $v.DeviceID 2>&1) -join ' '
        $isDirty = Test-DirtyText $dirty
        Add-Audit 'Reparos' "Volume $($v.DeviceID) - bit sujo" $(if ($isDirty) { 'ALERTA' } else { 'OK' }) $dirty.Trim()
        $r = Invoke-ToolLowPriority 'chkdsk.exe' $v.DeviceID ("CHKDSK_{0}" -f $v.DeviceID.TrimEnd(':'))
        $st = switch ($r.ExitCode) { 0 { 'OK' } 1 { 'OK' } 2 { 'ALERTA' } default { 'CRITICO' } }
        Add-Audit 'Reparos' "CHKDSK $($v.DeviceID) (leitura)" $st ("codigo {0} | {1}" -f $r.ExitCode, $r.Tail)
        if ($st -ne 'OK') { Add-Recommendation "CHKDSK encontrou problemas em $($v.DeviceID). Agende a correcao para o proximo reboot (opcao do menu), fora do expediente." }
    }
}

function Repair-ChkdskSchedule {
    Write-Host ''
    Write-Host '  ATENCAO: agenda CHKDSK /F para o PROXIMO REBOOT do volume do sistema.' -ForegroundColor Yellow
    Write-Host '  O proximo boot pode demorar de minutos a HORAS (servidor fora do ar).' -ForegroundColor Yellow
    if (-not (Show-ImpactAndConfirm 'Agendar CHKDSK /F no proximo reboot' 'Nenhum agora' 'Executa no boot (pode demorar muito)' 'SIM - so roda no proximo reboot' 'Servidor indisponivel durante o boot')) { return }
    if (-not (Confirm-Action '  Confirma de novo: o proximo reboot sera longo')) { return }
    # Marca o volume como 'sujo': o autochk corrige no proximo boot (independe do idioma do Windows)
    $out = (& fsutil.exe dirty set $env:SystemDrive 2>&1) -join ' '
    Add-Audit 'Reparos' "CHKDSK $env:SystemDrive agendado para o proximo boot" 'ALERTA' "Rodara no proximo reboot. Para cancelar antes do reboot: chkntfs /x $env:SystemDrive"
    Write-Log "  $out" 'DarkGray'
}

function Repair-WindowsUpdate {
    $sd = "$env:SystemRoot\SoftwareDistribution"
    if (-not (Show-ImpactAndConfirm 'Reparar Windows Update (reset do cache)' 'Baixo. Para wuauserv/BITS/UsoSvc por ~1 min e renomeia SoftwareDistribution' '1 a 3 min' 'Nao' 'Nenhum (nao mexe em logon, impressao nem rede). Historico de updates na tela some; os updates instalados continuam')) { return }
    $svcs = @('wuauserv', 'UsoSvc', 'bits', 'DoSvc')
    $state = @{}
    foreach ($s in $svcs) {
        $g = Get-Service $s -ErrorAction SilentlyContinue
        if ($g) { $state[$s] = $g.Status; if ($g.Status -eq 'Running') { try { Stop-Service $s -Force -ErrorAction Stop } catch { Write-Log "  Nao parou $s : $($_.Exception.Message)" 'Yellow' } } }
    }
    try {
        if (Test-Path -LiteralPath $sd) {
            $newName = "SoftwareDistribution.bak_$stamp"
            Rename-Item -LiteralPath $sd -NewName $newName -ErrorAction Stop
            Add-Audit 'Reparos' 'SoftwareDistribution' 'OK' "Renomeada para $newName (pode apagar depois de confirmar que o WU funciona)"
        }
    } catch { Add-Audit 'Reparos' 'SoftwareDistribution' 'ALERTA' "Nao renomeada: $($_.Exception.Message)" }
    foreach ($s in @('bits', 'DoSvc', 'UsoSvc', 'wuauserv')) {
        $i = Get-SvcStartInfo $s
        if ($i -and $i.Start -ne 4) { try { Start-Service $s -ErrorAction Stop } catch { } }
    }
    Add-Audit 'Reparos' 'Windows Update' 'OK' 'Cache reiniciado. Rode "Verificar atualizacoes" no Windows Update.'
    Write-Host ''
    Write-Host '  catroot2 NAO foi limpo: exige parar o CryptSvc, que valida certificados de logon/TLS.' -ForegroundColor DarkGray
    if (Confirm-Action '  Limpar tambem o catroot2 (para o CryptSvc por alguns segundos; so se o erro persistir)?') {
        try {
            Stop-Service CryptSvc -Force -ErrorAction Stop
            Rename-Item -LiteralPath "$env:SystemRoot\System32\catroot2" -NewName "catroot2.bak_$stamp" -ErrorAction Stop
            Add-Audit 'Reparos' 'catroot2' 'OK' "Renomeada para catroot2.bak_$stamp"
        } catch { Add-Audit 'Reparos' 'catroot2' 'ALERTA' $_.Exception.Message }
        finally { Start-Service CryptSvc -ErrorAction SilentlyContinue }
    }
}

function Repair-ComponentCleanup {
    if (-not (Show-ImpactAndConfirm 'Limpeza do WinSxS (StartComponentCleanup, sem /ResetBase)' 'CPU/disco ALTOS' '10 a 40 min' 'Nao' 'Servidor mais lento durante a execucao. Mantem a possibilidade de desinstalar updates')) { return }
    $before = (Get-PSDrive ($env:SystemDrive.TrimEnd(':'))).Free
    $r = Invoke-ToolLowPriority 'dism.exe' '/Online /Cleanup-Image /StartComponentCleanup' 'DISM_ComponentCleanup'
    $after = (Get-PSDrive ($env:SystemDrive.TrimEnd(':'))).Free
    $gain = [Math]::Round(($after - $before) / 1GB, 2)
    Add-Audit 'Reparos' 'Limpeza WinSxS' $(if ($r.ExitCode -eq 0) { 'OK' } else { 'ALERTA' }) ("codigo {0} | espaco liberado: {1} GB" -f $r.ExitCode, $gain)
}

function Repair-PrintQueue {
    $limit = (Get-Date).AddHours(-$StuckJobHours)
    $jobs = @()
    try {
        foreach ($p in Get-Printer -ErrorAction Stop) {
            $jobs += @(Get-PrintJob -PrinterObject $p -ErrorAction SilentlyContinue |
                       Where-Object { "$($_.JobStatus)" -match 'Error|Erro|Blocked|Deleting' -and $_.SubmittedTime -lt $limit } |
                       ForEach-Object { [pscustomobject]@{ Printer = $p.Name; Job = $_ } })
        }
    } catch { Add-Audit 'Reparos' 'Fila de impressao' 'ALERTA' $_.Exception.Message; return }
    if ($jobs.Count -eq 0) { Add-Audit 'Reparos' 'Fila de impressao' 'OK' "Nenhum trabalho travado ha mais de $StuckJobHours h"; return }
    foreach ($j in $jobs) { Write-Host ("    {0} | {1} | {2} | {3}" -f $j.Printer, $j.Job.UserName, $j.Job.DocumentName, $j.Job.SubmittedTime) -ForegroundColor Gray }
    if (-not (Show-ImpactAndConfirm "Remover $($jobs.Count) trabalho(s) em ERRO ha mais de $StuckJobHours h" 'Nenhum' 'Segundos' 'Nao' 'Somente estes trabalhos travados sao removidos. O Spooler NAO e reiniciado')) { return }
    $n = 0
    foreach ($j in $jobs) { try { Remove-PrintJob -InputObject $j.Job -ErrorAction Stop; $n++ } catch { } }
    Add-Audit 'Reparos' 'Fila de impressao' 'OK' "$n de $($jobs.Count) trabalho(s) travado(s) removido(s), sem reiniciar o Spooler"
}

function Repair-QuickHealth {
    Aud-PendingReboot
    $crit = @('TermService', 'SessionEnv', 'UmRdpService', 'Spooler', 'Winmgmt', 'EventLog', 'Dnscache', 'LanmanWorkstation', 'ProfSvc', 'gpsvc', 'CryptSvc', 'Netlogon')
    foreach ($s in $crit) {
        $g = Get-Service $s -ErrorAction SilentlyContinue
        if (-not $g) { continue }
        $i = Get-SvcStartInfo $s
        $st = if ($g.Status -eq 'Running') { 'OK' } elseif ($i -and $i.Start -eq 4) { 'INFO' } else { 'ALERTA' }
        Add-Audit 'Saude rapida' "Servico $s" $st "$($g.Status) / $(Convert-StartText $i.Start $i.Delayed)"
    }
    $auto = @(Get-CimInstance Win32_Service -Filter "StartMode='Auto' AND State<>'Running'" -ErrorAction SilentlyContinue |
              Where-Object { $_.Name -notmatch '^(gupdate|edgeupdate|MapsBroker|sppsvc|RemoteRegistry|WbioSrvc|tiledatamodelsvc|ShellHWDetection|CDPSvc|Bits|wuauserv|UsoSvc|TrustedInstaller|clr_optimization.*|DoSvc)$' })
    foreach ($s in $auto) {
        $delayed = (Get-SvcStartInfo $s.Name).Delayed
        if ($delayed) { continue }
        Add-Audit 'Saude rapida' "Automatico parado: $($s.Name)" 'ALERTA' $s.DisplayName
    }
    $dirty = (& fsutil.exe dirty query $env:SystemDrive 2>&1) -join ' '
    Add-Audit 'Saude rapida' "Bit sujo $env:SystemDrive" 'INFO' $dirty.Trim()
    $r = (& winmgmt.exe /verifyrepository 2>&1) -join ' '
    Add-Audit 'Saude rapida' 'WMI' 'INFO' $r.Trim()
}

function Show-RepairMenu {
    while ($true) {
        Write-Host ''
        Write-Host '------------------ VERIFICACAO E REPARO DO WINDOWS ------------------' -ForegroundColor Cyan
        Write-Host '  1. Saude rapida (servicos criticos, reboot pendente, WMI)  [leitura]'
        Write-Host '  2. DISM CheckHealth + ScanHealth                          [leitura]'
        Write-Host '  3. CHKDSK somente leitura (todos os volumes NTFS)         [leitura]'
        Write-Host '  4. DISM RestoreHealth                                     [reparo, pesado]'
        Write-Host '  5. SFC /scannow                                           [reparo, pesado]'
        Write-Host '  6. Sequencia recomendada: DISM RestoreHealth + SFC        [reparo, pesado]'
        Write-Host '  7. Reparar Windows Update (reset do cache)                [reparo, leve]'
        Write-Host '  8. WMI: desempenho, repositorio e contadores (reparo guiado)'
        Write-Host '  9. Remover trabalhos de impressao travados (sem reiniciar Spooler)'
        Write-Host ' 10. Limpeza do WinSxS (StartComponentCleanup)              [pesado]'
        Write-Host ' 11. Agendar CHKDSK /F no proximo reboot                    [EXIGE REBOOT]' -ForegroundColor Yellow
        Write-Host ' 12. Reiniciar o Spooler (avisa impacto; confirmacao forte com usuarios)' -ForegroundColor Yellow
        Write-Host ' 13. StorSvc (Servico de Armazenamento): diagnostico           [leitura]'
        Write-Host ' 14. StorSvc: isolar, voltar para Manual e encerrar o processo travado' -ForegroundColor Yellow
        Write-Host ' 15. StorSvc: instalar vigia (encerra/religa acima de 2 GB, a cada 5 min)'
        Write-Host ' 16. StorSvc: remover vigia'
        Write-Host '  0. Voltar (gera relatorio do que foi feito)'
        $o = Read-Host 'Opcao'
        $script:Sessions = Get-SessionSummary
        switch ($o) {
            '1'  { Repair-QuickHealth }
            '2'  { Repair-DismCheck }
            '3'  { Repair-ChkdskReadOnly }
            '4'  { Repair-DismRestore }
            '5'  { Repair-Sfc }
            '6'  { Repair-DismRestore; Repair-Sfc }
            '7'  { Repair-WindowsUpdate }
            '8'  { Repair-WmiFull }
            '9'  { Repair-PrintQueue }
            '10' { Repair-ComponentCleanup }
            '11' { Repair-ChkdskSchedule }
            '12' { Repair-SpoolerRestart }
            '13' { $null = Diag-StorSvc }
            '14' { Repair-StorSvc }
            '15' { $l = Read-Host '  Limite em MB (Enter = 2048)'; if ($l -notmatch '^\d+$') { $l = 2048 }; if (Confirm-Action "  Instalar o vigia (limite $l MB, a cada 5 min, como SYSTEM)?") { Install-StorSvcWatch -LimitMB ([int]$l) } }
            '16' { Remove-StorSvcWatch }
            '0'  { return }
            default { Write-Host 'Opcao invalida.' -ForegroundColor Yellow }
        }
    }
}

# ==============================================================================
# >>>>>>>>>>>>>>>>>>>>>>>>>>  SESSOES: MAPA SESSAO -> USUARIO  <<<<<<<<<<<<<<<<<<<<
# ==============================================================================
function Get-SessionUserMap {
    $map = @{}
    try {
        foreach ($l in (& qwinsta.exe 2>$null)) {
            if ($l -match '^\s*>?(\S+\s+)?(\S+)\s+(\d+)\s+(Active|Ativo|Ativa|Disc|Desc\w*)\b') {
                $id = [int]$Matches[3]
                if ($id -gt 0) {
                    $state = if ($Matches[4] -match '^(Disc|Desc)') { 'Desconectada' } else { 'Ativa' }
                    $map[$id] = [pscustomobject]@{ User = $Matches[2]; State = $state }
                }
            }
        }
    } catch { }
    return $map
}

function Confirm-Typed {
    # Confirmacao forte para acoes de alto impacto. -Yes NUNCA aprova estas acoes.
    param([string]$Word, [string]$Message)
    Write-Host ''
    Write-Host "  $Message" -ForegroundColor Red
    $a = Read-Host "  Para confirmar, digite exatamente $Word (qualquer outra coisa cancela)"
    return ($a -ceq $Word)
}

function Test-TcpPort {
    param([string]$TargetHost, [int]$Port, [int]$TimeoutMs = 2000)
    $c = New-Object System.Net.Sockets.TcpClient
    try {
        $iar = $c.BeginConnect($TargetHost, $Port, $null, $null)
        $ok = $iar.AsyncWaitHandle.WaitOne($TimeoutMs, $false) -and $c.Connected
        return [bool]$ok
    } catch { return $false }
    finally { $c.Close() }
}

function Wait-OrQuit {
    # Espera N segundos; retorna $true se o operador apertou Q
    param([int]$Seconds)
    for ($i = 0; $i -lt ($Seconds * 4); $i++) {
        try {
            if ([Console]::KeyAvailable) {
                $k = [Console]::ReadKey($true)
                if ($k.Key -eq 'Q') { return $true }
            }
        } catch { }
        Start-Sleep -Milliseconds 250
    }
    return $false
}

# ==============================================================================
# >>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>  PAGEFILE (opcional)  <<<<<<<<<<<<<<<<<<<<<<<<<<<<
# ==============================================================================
function Opt-Pagefile {
    $cs  = Get-CimInstance Win32_ComputerSystem -ErrorAction Stop
    $ram = Get-RamGB
    $size = if ($PagefileSizeGB -gt 0) { $PagefileSizeGB } else { [int][Math]::Min([Math]::Max([Math]::Ceiling($ram / 2), 8), 32) }
    $sizeMB = $size * 1024
    $pfName = "$env:SystemDrive\pagefile.sys"
    $cur = @(Get-CimInstance Win32_PageFileSetting -ErrorAction SilentlyContinue)
    $curC = $cur | Where-Object { $_.Name -ieq $pfName } | Select-Object -First 1
    if (-not $cs.AutomaticManagedPagefile -and $curC -and $curC.InitialSize -eq $sizeMB -and $curC.MaximumSize -eq $sizeMB) {
        Write-Log "  = Pagefile ja fixo em $size GB" 'DarkGray'; return
    }
    $free = (Get-CimInstance Win32_LogicalDisk -Filter "DeviceID='$env:SystemDrive'").FreeSpace / 1GB
    $alloc = (@(Get-CimInstance Win32_PageFileUsage -ErrorAction SilentlyContinue) | Where-Object { $_.Name -ieq $pfName } | Measure-Object AllocatedBaseSize -Sum).Sum / 1024
    if (($free + $alloc) -lt ($size + 10)) { Add-Warn ("Espaco insuficiente em {0} para pagefile de {1} GB (+10 GB de folga). Nada alterado." -f $env:SystemDrive, $size); return }
    $before = if ($cs.AutomaticManagedPagefile) { 'Automatico' } elseif ($curC) { "$($curC.InitialSize)-$($curC.MaximumSize) MB" } else { 'Manual (sem C:)' }
    if (-not $script:DryRun) {
        Add-Backup 'Pagefile' @{
            WasAutomatic = [bool]$cs.AutomaticManagedPagefile
            Settings = @($cur | ForEach-Object { @{ Name = $_.Name; Initial = $_.InitialSize; Maximum = $_.MaximumSize } })
        }
        if ($cs.AutomaticManagedPagefile) { Set-CimInstance -InputObject $cs -Property @{ AutomaticManagedPagefile = $false } -ErrorAction Stop }
        $wmiPf = Get-WmiObject Win32_PageFileSetting | Where-Object { $_.Name -ieq $pfName }
        if (-not $wmiPf) { $wmiPf = Set-WmiInstance -Class Win32_PageFileSetting -Arguments @{ Name = $pfName } -ErrorAction Stop }
        $wmiPf.InitialSize = $sizeMB; $wmiPf.MaximumSize = $sizeMB
        [void]$wmiPf.Put()
    }
    Record-Change "Pagefile $pfName" $before "$size GB fixo" 'Reboot'
}

# ==============================================================================
# >>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>  WMI (diagnostico + reparo)  <<<<<<<<<<<<<<<<<<<<<
# ==============================================================================
function Repair-WmiFull {
    $sec = 'WMI'
    # 1) Desempenho: tempo de consulta e consumo do WmiPrvSE
    $t = Measure-Command { try { Get-CimInstance Win32_OperatingSystem -ErrorAction Stop | Out-Null } catch { } }
    $sec1 = [Math]::Round($t.TotalSeconds, 2)
    $st = if ($sec1 -gt 5) { 'CRITICO' } elseif ($sec1 -gt 2) { 'ALERTA' } else { 'OK' }
    Add-Audit $sec 'Tempo de consulta simples' $st "$sec1 s"

    $cores = [Environment]::ProcessorCount
    $snap = @{}
    Get-Process WmiPrvSE -ErrorAction SilentlyContinue | ForEach-Object { $snap[$_.Id] = $_.TotalProcessorTime.TotalSeconds }
    Start-Sleep -Seconds 3
    $wmiBusy = $false
    foreach ($p in Get-Process WmiPrvSE -ErrorAction SilentlyContinue) {
        $pct = 0
        if ($snap.ContainsKey($p.Id)) { $pct = [Math]::Round((($p.TotalProcessorTime.TotalSeconds - $snap[$p.Id]) / 3) / $cores * 100, 1) }
        $mb = [Math]::Round($p.WorkingSet64 / 1MB, 0)
        $st = if ($pct -gt 20 -or $p.HandleCount -gt 10000 -or $mb -gt 500) { 'ALERTA' } else { 'OK' }
        if ($st -eq 'ALERTA') { $wmiBusy = $true }
        Add-Audit $sec "WmiPrvSE PID $($p.Id)" $st ("CPU {0}% | {1} MB | {2} handles" -f $pct, $mb, $p.HandleCount)
    }

    # 2) Quem esta martelando o WMI (consultas com erro nas ultimas 24 h)
    try {
        $ev = @(Get-WinEvent -FilterHashtable @{ LogName = 'Microsoft-Windows-WMI-Activity/Operational'; Id = 5858; StartTime = (Get-Date).AddHours(-24) } -MaxEvents 3000 -ErrorAction Stop)
        $rows = foreach ($e in $ev) {
            $m = $e.Message
            $op  = if ($m -match 'Operation\s*=\s*([^;]+)') { $Matches[1].Trim() } else { '?' }
            $cpid = if ($m -match 'ClientProcessId\s*=\s*(\d+)') { [int]$Matches[1] } else { 0 }
            if ($op.Length -gt 120) { $op = $op.Substring(0, 120) + '...' }
            [pscustomobject]@{ Op = $op; Pid = $cpid }
        }
        foreach ($g in ($rows | Group-Object Op | Sort-Object Count -Descending | Select-Object -First 5)) {
            $pids = ($g.Group | Select-Object -ExpandProperty Pid -Unique | Select-Object -First 3)
            $names = ($pids | ForEach-Object { $pp = Get-Process -Id $_ -ErrorAction SilentlyContinue; if ($pp) { "$($pp.ProcessName)($_)" } else { "PID $_ (encerrado)" } }) -join ', '
            Add-Audit $sec "Consulta com erro ($($g.Count)x em 24 h)" 'ALERTA' "$($g.Name) | origem: $names"
        }
        if ($ev.Count -eq 0) { Add-Audit $sec 'Erros de consulta (24 h)' 'OK' 'Nenhum' }
    } catch { Add-Audit $sec 'Erros de consulta (24 h)' 'OK' 'Nenhum evento 5858' }

    # 3) Repositorio
    $r = (& winmgmt.exe /verifyrepository 2>&1) -join ' '
    $consistent = ($LASTEXITCODE -eq 0) -and ($r -notmatch 'inconsistent|inconsistente|not consistent|nao e consistente')
    Add-Audit $sec 'Repositorio' $(if ($consistent) { 'OK' } else { 'CRITICO' }) $r.Trim()

    # 4) Contadores de desempenho
    $countersOk = $true
    try { Get-CimInstance Win32_PerfFormattedData_PerfOS_Memory -ErrorAction Stop | Out-Null } catch { $countersOk = $false }
    Add-Audit $sec 'Contadores de desempenho' $(if ($countersOk) { 'OK' } else { 'ALERTA' }) $(if ($countersOk) { 'Respondem' } else { 'Classes de desempenho nao respondem' })

    if (-not $consistent) {
        if (Show-ImpactAndConfirm 'WMI: salvagerepository (repara o repositorio mantendo os dados)' 'Baixo' '1 a 2 min' 'Nao' 'Consultas WMI podem falhar por alguns segundos') {
            $r2 = (& winmgmt.exe /salvagerepository 2>&1) -join ' '
            Add-Audit $sec 'salvagerepository' $(if ($LASTEXITCODE -eq 0) { 'OK' } else { 'CRITICO' }) $r2.Trim()
            Start-Sleep -Seconds 5
            $r3 = (& winmgmt.exe /verifyrepository 2>&1) -join ' '
            $consistent = ($LASTEXITCODE -eq 0) -and ($r3 -notmatch 'inconsistent|inconsistente|not consistent')
            Add-Audit $sec 'Repositorio apos salvage' $(if ($consistent) { 'OK' } else { 'CRITICO' }) $r3.Trim()
        }
        if (-not $consistent) {
            Write-Host ''
            Write-Host '  resetrepository RECRIA o repositorio do zero.' -ForegroundColor Yellow
            Write-Host '  - Perde o registro de providers de terceiros (SQL, antivirus, agentes de monitoramento, backup).' -ForegroundColor Yellow
            Write-Host '    Esses produtos podem precisar ser reparados/reinstalados depois.' -ForegroundColor Yellow
            Write-Host '  - Reinicia o servico WMI e seus dependentes.' -ForegroundColor Yellow
            Write-Host '  - Recomendado: fora do expediente, depois de um reboot nao ter resolvido.' -ForegroundColor Yellow
            if (Confirm-Typed 'RESET' 'Executar winmgmt /resetrepository agora?') {
                $r4 = (& winmgmt.exe /resetrepository 2>&1) -join ' '
                Add-Audit $sec 'resetrepository' $(if ($LASTEXITCODE -eq 0) { 'ALERTA' } else { 'CRITICO' }) "$($r4.Trim()) | Verifique produtos que usam WMI."
                Add-Recommendation 'O repositorio WMI foi recriado: confira antivirus, agentes de monitoramento e SQL (podem precisar de reparo).'
            }
        }
    }

    if (-not $countersOk) {
        if (Show-ImpactAndConfirm 'Reconstruir contadores de desempenho (lodctr /r + winmgmt /resyncperf)' 'Baixo' '1 min' 'Nao' 'Nenhum') {
            $o1 = (& lodctr.exe /r 2>&1) -join ' '
            $o2 = (& winmgmt.exe /resyncperf 2>&1) -join ' '
            Add-Audit $sec 'Contadores reconstruidos' 'OK' "$o1 $o2".Trim()
        }
    }

    # 5) Reinicio do servico: so se o operador pedir e houver motivo
    if ($wmiBusy -or $sec1 -gt 5) {
        Write-Host ''
        Write-Host '  O WMI parece sobrecarregado. Antes de reiniciar, veja acima QUAL processo gera as consultas' -ForegroundColor Yellow
        Write-Host '  (agente de monitoramento, antivirus, script agendado): corrigir a origem resolve de vez.' -ForegroundColor Yellow
        $deps = @((Get-Service Winmgmt).DependentServices | Where-Object { $_.Status -eq 'Running' })
        Write-Host ("  Reiniciar o Winmgmt tambem para/reinicia: {0}" -f (($deps | ForEach-Object Name) -join ', ')) -ForegroundColor Yellow
        if (Confirm-Typed 'REINICIAR' 'Reiniciar o servico WMI agora? (normalmente nao e necessario)') {
            try {
                Restart-Service Winmgmt -Force -ErrorAction Stop
                foreach ($d in $deps) { Start-Service $d.Name -ErrorAction SilentlyContinue }
                Add-Audit $sec 'Servico WMI' 'OK' "Reiniciado; dependentes religados: $(($deps | ForEach-Object Name) -join ', ')"
            } catch { Add-Audit $sec 'Servico WMI' 'CRITICO' $_.Exception.Message }
        }
    }
    Write-Log '  Nao recompilamos todos os .MOF: a Microsoft desaconselha (alguns MOFs de desinstalacao quebram o sistema).' 'DarkGray'
}

# ==============================================================================
# >>>>>>>>>>>>>>>>>>>>>>>>>  DOMINIO / CANAL SEGURO / DNS / HORA  <<<<<<<<<<<<<<<<<
# ==============================================================================
function Get-DomainDC {
    $cs = Get-CimInstance Win32_ComputerSystem -ErrorAction SilentlyContinue
    if (-not ($cs -and $cs.PartOfDomain)) { return $null }
    $dc = $null; $ip = $null
    foreach ($l in (& nltest.exe "/dsgetdc:$($cs.Domain)" 2>&1)) {
        if ($l -match '^\s*DC:\s*\\\\(\S+)') { $dc = $Matches[1] }
        elseif ($l -match '^\s*(Address|Endere\S*):\s*\\\\(\S+)') { $ip = $Matches[2] }
    }
    return [pscustomobject]@{ Domain = $cs.Domain; DC = $dc; DCIP = $ip; Role = $cs.DomainRole }
}

function Diag-Domain {
    $sec = 'Dominio e canal seguro'
    $d = Get-DomainDC
    if (-not $d) { Add-Audit $sec 'Dominio' 'INFO' 'Servidor fora de dominio (WORKGROUP)'; return $null }
    Add-Audit $sec 'Dominio' 'INFO' $d.Domain
    if (-not $d.DC) { Add-Audit $sec 'Localizar DC (nltest)' 'CRITICO' 'Nenhum DC encontrado. Verifique DNS e rede.'; Add-Recommendation 'Nenhum DC localizado: verifique se o DNS do servidor aponta para os DCs.' }
    else { Add-Audit $sec 'DC encontrado' 'OK' "$($d.DC) ($($d.DCIP))" }

    try {
        $ok = if ($d.DC) { Test-ComputerSecureChannel -Server $d.DC -ErrorAction Stop } else { Test-ComputerSecureChannel -ErrorAction Stop }
        Add-Audit $sec 'Canal seguro' $(if ($ok) { 'OK' } else { 'CRITICO' }) $(if ($ok) { 'Relacao de confianca integra' } else { 'QUEBRADO: use "Reparar canal seguro"' })
    } catch { Add-Audit $sec 'Canal seguro' 'ALERTA' "Nao testado: $($_.Exception.Message)" }

    if ($d.DC) {
        foreach ($port in @(53, 88, 389, 445)) {
            $ok = Test-TcpPort $d.DC $port
            Add-Audit $sec "Porta $port no DC" $(if ($ok) { 'OK' } else { 'CRITICO' }) $(if ($ok) { 'Aberta' } else { 'Sem resposta' })
        }
        # Hora: Kerberos tolera 5 minutos
        $sc = (& w32tm.exe /stripchart "/computer:$($d.DC)" /samples:1 /dataonly 2>&1) -join ' '
        if ($sc -match '([+-]\d+[.,]\d+)s') {
            $off = [Math]::Abs([double]($Matches[1] -replace ',', '.'))
            $st = if ($off -gt 300) { 'CRITICO' } elseif ($off -gt 60) { 'ALERTA' } else { 'OK' }
            Add-Audit $sec 'Diferenca de hora com o DC' $st ("{0:N1} s" -f $off)
        }
        $src = ((& w32tm.exe /query /source 2>&1) -join ' ').Trim()
        $st = if ($src -match 'Local CMOS|Free-running|VM IC') { 'ALERTA' } else { 'OK' }
        Add-Audit $sec 'Fonte de hora' $st $src
        if ($st -eq 'ALERTA') { Add-Recommendation 'A fonte de hora nao e o dominio. Use "Ressincronizar hora" no menu de dominio.' }

        # MTU (so diagnostico)
        $png = (& ping.exe -n 1 -f -l 1472 $d.DC 2>&1) -join ' '
        if ($png -match 'fragment|DF') { Add-Audit $sec 'MTU ate o DC' 'ALERTA' 'Pacotes de 1500 bytes nao passam sem fragmentar (VPN/tunel?). Kerberos/SMB podem falhar. Ajuste a MTU da interface em janela de manutencao.' }
        else { Add-Audit $sec 'MTU ate o DC' 'OK' '1500 sem fragmentacao' }
    }

    # DNS de cada interface
    try {
        foreach ($a in Get-DnsClientServerAddress -AddressFamily IPv4 -ErrorAction Stop | Where-Object { $_.ServerAddresses.Count -gt 0 -and $_.InterfaceAlias -notmatch 'Loopback|isatap' }) {
            $bad = @()
            foreach ($s in $a.ServerAddresses) {
                try { Resolve-DnsName -Name "_ldap._tcp.dc._msdcs.$($d.Domain)" -Type SRV -Server $s -QuickTimeout -ErrorAction Stop | Out-Null }
                catch { $bad += $s }
            }
            $st = if ($bad.Count -eq 0) { 'OK' } elseif ($bad.Count -lt $a.ServerAddresses.Count) { 'ALERTA' } else { 'CRITICO' }
            $txt = "Servidores: $($a.ServerAddresses -join ', ')"
            if ($bad.Count) { $txt += " | NAO resolvem o AD: $($bad -join ', ')" }
            Add-Audit $sec "DNS - $($a.InterfaceAlias)" $st $txt
            if ($st -ne 'OK') { Add-Recommendation "DNS da interface $($a.InterfaceAlias) inclui servidores que nao conhecem o AD ($($bad -join ', ')). Membros do dominio devem usar so os DNS dos DCs." }
        }
    } catch { }

    $v6 = Get-RegState 'HKLM:\SYSTEM\CurrentControlSet\Services\Tcpip6\Parameters' 'DisabledComponents'
    if ($v6.Existed -and [int]$v6.Value -ne 0) { Add-Audit $sec 'IPv6' 'INFO' ("DisabledComponents = {0}. A Microsoft recomenda 0x20 (preferir IPv4) em vez de desligar (0xFF)." -f (Format-Val $v6.Value)) }
    return $d
}

function Repair-SecureChannel {
    param($d)
    if (-not $d) { $d = Get-DomainDC }
    if (-not $d) { Write-Log 'Servidor fora de dominio.' 'Yellow'; return }
    if (-not (Show-ImpactAndConfirm "Reparar canal seguro com $($d.Domain) (Test-ComputerSecureChannel -Repair)" 'Nenhum' 'Segundos' 'NAO' 'Nenhum; corrige erro "relacao de confianca falhou" em novos logons')) { return }
    $cred = Get-Credential -Message 'Conta do dominio com permissao para resetar a conta de computador'
    if (-not $cred) { return }
    try {
        $args1 = @{ Repair = $true; Credential = $cred; ErrorAction = 'Stop' }
        if ($d.DC) { $args1.Server = $d.DC }
        $r = Test-ComputerSecureChannel @args1
        $ok = Test-ComputerSecureChannel -ErrorAction SilentlyContinue
        Add-Audit 'Reparos' 'Canal seguro' $(if ($ok) { 'OK' } else { 'CRITICO' }) $(if ($ok) { 'Reparado' } else { 'Ainda quebrado: tente "Resetar senha da conta de computador"' })
    } catch { Add-Audit 'Reparos' 'Canal seguro' 'CRITICO' $_.Exception.Message }
}

function Repair-MachinePassword {
    $d = Get-DomainDC
    if (-not $d -or -not $d.DC) { Write-Log 'DC nao localizado.' 'Yellow'; return }
    if (-not (Show-ImpactAndConfirm "Resetar senha da conta de computador no DC $($d.DC)" 'Nenhum' 'Segundos' 'NAO' 'Nenhum')) { return }
    $cred = Get-Credential -Message 'Conta do dominio com permissao na conta de computador'
    if (-not $cred) { return }
    try {
        Reset-ComputerMachinePassword -Server $d.DC -Credential $cred -ErrorAction Stop
        $ok = Test-ComputerSecureChannel -Server $d.DC -ErrorAction SilentlyContinue
        Add-Audit 'Reparos' 'Senha da conta de computador' $(if ($ok) { 'OK' } else { 'ALERTA' }) $(if ($ok) { 'Resetada; canal seguro OK' } else { 'Resetada; canal ainda falha (replicacao entre DCs pode levar minutos)' })
    } catch { Add-Audit 'Reparos' 'Senha da conta de computador' 'CRITICO' $_.Exception.Message }
}

function Repair-TimeSync {
    $src = ((& w32tm.exe /query /source 2>&1) -join ' ').Trim()
    if (-not (Show-ImpactAndConfirm "Ressincronizar hora (fonte atual: $src)" 'Nenhum' 'Segundos' 'NAO' 'Nenhum (corrige erros de Kerberos por relogio)')) { return }
    if ($src -match 'Local CMOS|Free-running|VM IC') {
        & w32tm.exe /config /syncfromflags:domhier /update 2>&1 | Out-Null
        Write-Log '  Fonte de hora configurada para a hierarquia do dominio.' 'Green'
    }
    $o = ((& w32tm.exe /resync /force 2>&1) -join ' ').Trim()
    Add-Audit 'Reparos' 'Hora' $(if ($LASTEXITCODE -eq 0) { 'OK' } else { 'ALERTA' }) $o
}

function Repair-DnsServers {
    $d = Get-DomainDC
    $adapters = @(Get-DnsClientServerAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue | Where-Object { $_.InterfaceAlias -notmatch 'Loopback|isatap' } |
                  Where-Object { (Get-NetAdapter -InterfaceIndex $_.InterfaceIndex -ErrorAction SilentlyContinue).Status -eq 'Up' })
    if ($adapters.Count -eq 0) { Write-Log 'Nenhuma interface ativa.' 'Yellow'; return }
    for ($i = 0; $i -lt $adapters.Count; $i++) { Write-Host ("  {0}. {1}  DNS atual: {2}" -f ($i + 1), $adapters[$i].InterfaceAlias, ($adapters[$i].ServerAddresses -join ', ')) }
    $sel = Read-Host 'Interface (numero, 0 = cancelar)'
    if (-not ($sel -match '^\d+$') -or [int]$sel -lt 1 -or [int]$sel -gt $adapters.Count) { return }
    $a = $adapters[[int]$sel - 1]
    $sug = if ($d -and $d.DCIP) { $d.DCIP } else { '' }
    $in = Read-Host "IPs dos DNS/DCs separados por virgula [$sug]"
    if (-not $in) { $in = $sug }
    $ips = @($in -split '[,; ]+' | Where-Object { $_ -match '^\d{1,3}(\.\d{1,3}){3}$' })
    if ($ips.Count -eq 0) { Write-Log 'Nenhum IP valido informado.' 'Yellow'; return }
    foreach ($ip in $ips) {
        $ok = $false
        if ($d) { try { Resolve-DnsName -Name "_ldap._tcp.dc._msdcs.$($d.Domain)" -Type SRV -Server $ip -QuickTimeout -ErrorAction Stop | Out-Null; $ok = $true } catch { } }
        Write-Host ("  {0}: {1}" -f $ip, $(if ($ok) { 'resolve o AD' } else { 'NAO resolveu o AD (confira antes de aplicar)' })) -ForegroundColor $(if ($ok) { 'Green' } else { 'Yellow' })
    }
    if (-not (Show-ImpactAndConfirm "Trocar DNS de '$($a.InterfaceAlias)': $($a.ServerAddresses -join ', ') -> $($ips -join ', ')" 'Nenhum (nao reinicia a placa nem o servico DNS Client)' 'Segundos' 'NAO' 'Nenhum; afeta resolucao de nomes nas proximas consultas')) { return }
    $script:CurrentModule = 'DNS'
    Add-Backup 'DnsServers' @{ InterfaceAlias = $a.InterfaceAlias; Old = @($a.ServerAddresses) }
    Set-DnsClientServerAddress -InterfaceAlias $a.InterfaceAlias -ServerAddresses $ips -ErrorAction Stop
    Clear-DnsClientCache -ErrorAction SilentlyContinue
    Record-Change "DNS $($a.InterfaceAlias)" ($a.ServerAddresses -join ', ') ($ips -join ', ') 'Imediato'
    Write-Log "  Backup para rollback: $backupFileNew" 'DarkGray'
}

function Show-DomainMenu {
    $script:RunTitle = 'Dominio / canal seguro / DNS / hora'
    $d = $null
    while ($true) {
        Write-Host ''
        Write-Host '----------------- DOMINIO / CANAL SEGURO / DNS / HORA -----------------' -ForegroundColor Cyan
        Write-Host '  1. Diagnostico completo (DC, canal seguro, portas, hora, DNS, MTU)  [leitura]'
        Write-Host '  2. Reparar canal seguro (pede credencial do dominio)'
        Write-Host '  3. Resetar senha da conta de computador (pede credencial)'
        Write-Host '  4. Ressincronizar hora com o dominio'
        Write-Host '  5. Corrigir DNS da interface (informe o IP do DC; com backup)'
        Write-Host '  6. Limpar cache DNS (ipconfig /flushdns)'
        Write-Host '  0. Voltar'
        Write-Host '  Obs.: re-ingressar no dominio (Add-Computer) exige reboot e nao esta aqui de proposito.' -ForegroundColor DarkGray
        Write-Host '        Se 2 e 3 nao resolverem, faca o re-ingresso manualmente em janela de manutencao.' -ForegroundColor DarkGray
        $o = Read-Host 'Opcao'
        $script:Sessions = Get-SessionSummary
        switch ($o) {
            '1' { $d = Diag-Domain }
            '2' { Repair-SecureChannel $d }
            '3' { Repair-MachinePassword }
            '4' { Repair-TimeSync }
            '5' { Repair-DnsServers }
            '6' { & ipconfig.exe /flushdns | Out-Null; Add-Audit 'Reparos' 'Cache DNS' 'OK' 'Limpo' }
            '0' { return }
            default { Write-Host 'Opcao invalida.' -ForegroundColor Yellow }
        }
    }
}

# ==============================================================================
# >>>>>>>>>>>>>>>>>>>>>>>>>  RDP: CLIPBOARD E REDIRECIONAMENTOS  <<<<<<<<<<<<<<<<<<<
# ==============================================================================
function Get-RdpTransportState {
    $pol = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows NT\Terminal Services'
    $p = Get-RegState $pol 'SelectTransport'
    $txt = if (-not $p.Existed) { 'nao definido (padrao: UDP e TCP)' } else {
        switch ([int]$p.Value) { 0 { '0 = UDP e TCP' } 1 { '1 = so TCP' } 2 { '2 = UDP ou TCP' } default { "$($p.Value) (valor desconhecido)" } }
    }
    $udpPort = $false
    try { $udpPort = [bool](Get-NetUDPEndpoint -LocalPort 3389 -ErrorAction Stop) } catch { }
    return [pscustomobject]@{ Existed = $p.Existed; Value = $p.Value; Texto = $txt; TcpOnly = ($p.Existed -and [int]$p.Value -eq 1); UdpOuvindo = $udpPort }
}

function Opt-RdpTcpOnly {
    # Politica "Selecionar protocolos de transporte RDP" = Usar somente TCP.
    # Vale para novas conexoes/reconexoes. Sessoes abertas continuam como estao; ninguem cai.
    $pol = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows NT\Terminal Services'
    $before = Get-RegState $pol 'SelectTransport'
    Set-RegValue $pol 'SelectTransport' 1 -Item 'RDP so por TCP (SelectTransport=1)' -Effect 'Novas conexoes (sessoes abertas nao caem)' | Out-Null
    if ($before.Existed -and [int]$before.Value -ne 1) { Add-Recommendation "SelectTransport estava em $($before.Value). Se vier de GPO de dominio, a GPO volta o valor no proximo gpupdate: ajuste na GPO (Servicos de Area de Trabalho Remota > Conexoes > Selecionar protocolos de transporte RDP = Usar somente TCP)." }
}

function Diag-RdpRedirection {
    $sec = 'RDP - clipboard e redirecionamentos'
    $pol = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows NT\Terminal Services'
    $ws  = 'HKLM:\SYSTEM\CurrentControlSet\Control\Terminal Server\WinStations\RDP-Tcp'
    $names = [ordered]@{ fDisableClip = 'Clipboard'; fDisableCdm = 'Unidades (drives)'; fDisableCpm = 'Impressoras'; fDisableCcm = 'Portas COM'; fDisableLPT = 'Portas LPT' }
    $blocked = @()
    foreach ($n in $names.Keys) {
        $p = Get-RegState $pol $n
        $w = Get-RegState $ws $n
        $isBlocked = ($p.Existed -and $p.Value -eq 1) -or ($w.Existed -and $w.Value -eq 1)
        if ($isBlocked) { $blocked += $n }
        $orig = @()
        if ($p.Existed -and $p.Value -eq 1) { $orig += 'politica' }
        if ($w.Existed -and $w.Value -eq 1) { $orig += 'RDP-Tcp' }
        Add-Audit $sec $names[$n] $(if ($isBlocked) { 'ALERTA' } else { 'OK' }) $(if ($isBlocked) { "BLOQUEADO ($($orig -join ' + '))" } else { 'Permitido' })
    }
    $tr = Get-RdpTransportState
    Add-Audit $sec 'Transporte RDP (SelectTransport)' $(if ($tr.TcpOnly) { 'OK' } else { 'INFO' }) ("{0}{1}" -f $tr.Texto, $(if ($tr.TcpOnly) { '' } else { '. Se houver tela preta ou congelamento, force so TCP ($Cfg_RdpTcpOnly)' }))
    foreach ($n in @('MaxIdleTime', 'MaxDisconnectionTime')) {
        $p = Get-RegState $pol $n
        Add-Audit $sec "Politica $n" 'INFO' $(if ($p.Existed) { "{0} min" -f ([int]$p.Value / 60000) } else { 'nao definida' })
    }
    # Sessoes ativas sem rdpclip = clipboard quebrado para aquele usuario
    $map = Get-SessionUserMap
    $clipSessions = @(Get-Process rdpclip -ErrorAction SilentlyContinue | Select-Object -ExpandProperty SessionId -Unique)
    $missing = @($map.Keys | Where-Object { $map[$_].State -eq 'Ativa' -and $clipSessions -notcontains $_ } | ForEach-Object { $map[$_].User })
    if ($missing.Count -gt 0) {
        Add-Audit $sec 'Sessoes sem rdpclip' 'ALERTA' "$($missing -join ', ') -> clipboard nao funciona. O usuario resolve desconectando e reconectando (ou executando rdpclip.exe)."
    } else { Add-Audit $sec 'Sessoes sem rdpclip' 'OK' 'Todas as sessoes ativas tem rdpclip' }
    return $blocked
}

function Repair-RdpRedirection {
    $script:CurrentModule = 'RDP redirecionamentos'
    $blocked = Diag-RdpRedirection
    $pol = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows NT\Terminal Services'
    $ws  = 'HKLM:\SYSTEM\CurrentControlSet\Control\Terminal Server\WinStations\RDP-Tcp'
    if ($blocked.Count -gt 0) {
        if (Show-ImpactAndConfirm "Liberar: $($blocked -join ', ')" 'Nenhum' 'Segundos' 'NAO' 'Vale na proxima conexao/reconexao de cada usuario. Sessoes atuais nao caem') {
            foreach ($n in $blocked) {
                foreach ($k in @($pol, $ws)) {
                    $st = Get-RegState $k $n
                    if ($st.Existed -and $st.Value -eq 1) { Set-RegValue $k $n 0 -Item "$n ($k)" -Effect 'Proxima conexao' | Out-Null }
                }
            }
            Add-Recommendation 'Se o bloqueio vier de GPO do dominio, ele volta no proximo gpupdate: ajuste a GPO no AD.'
        }
    } else { Write-Log '  Nenhum redirecionamento bloqueado.' 'Green' }

    $idle = Get-RegState $pol 'MaxIdleTime'; $disc = Get-RegState $pol 'MaxDisconnectionTime'
    if ($idle.Existed -or $disc.Existed) {
        Write-Host ''
        Write-Host '  Ha limite de ociosidade/desconexao definido por politica local.' -ForegroundColor Yellow
        Write-Host '  Remover deixa sessoes desconectadas abertas indefinidamente (consomem RAM). E decisao de negocio.' -ForegroundColor Yellow
        if (Confirm-Action '  Remover MaxIdleTime/MaxDisconnectionTime da politica local?') {
            Remove-RegValue $pol 'MaxIdleTime' -Item 'Limite de ociosidade' -Effect 'Proxima conexao' | Out-Null
            Remove-RegValue $pol 'MaxDisconnectionTime' -Item 'Limite de sessao desconectada' -Effect 'Proxima conexao' | Out-Null
        }
    }
    if ($script:BackupWritten) { Write-Log "  Backup para rollback: $backupFileNew" 'DarkGray' }
}

# ==============================================================================
# >>>>>>>>>>>>>>>>>>>>>>>>>>>>  MONITORES EM TEMPO REAL  <<<<<<<<<<<<<<<<<<<<<<<<<<<
# ==============================================================================
function Get-ProcOwnerLabel {
    param($Proc, $Map)
    if ($Map.ContainsKey([int]$Proc.SessionId)) { return $Map[[int]$Proc.SessionId].User }
    if ($Proc.SessionId -eq 0) { return '(sessao 0 / servicos)' }
    return "(sessao $($Proc.SessionId))"
}

function Invoke-OptionalKill {
    param([string]$Hint)
    Write-Host ''
    $id = Read-Host "PID para encerrar ($Hint) - ENTER para nao encerrar nada"
    if (-not ($id -match '^\d+$')) { return }
    $p = Get-Process -Id ([int]$id) -ErrorAction SilentlyContinue
    if (-not $p) { Write-Host 'PID nao encontrado.' -ForegroundColor Yellow; return }
    $map = Get-SessionUserMap
    $who = Get-ProcOwnerLabel $p $map
    $critical = @('csrss','winlogon','lsass','services','smss','wininit','svchost','explorer','spoolsv','TermService','dwm','LogonUI')
    if ($critical -contains $p.ProcessName) { Write-Host "  $($p.ProcessName) e um processo do sistema/sessao. Encerrar derruba a sessao ou o servidor. Cancelado." -ForegroundColor Red; return }
    $effect = if ($p.ProcessName -eq 'rdpclip') { 'O clipboard deste usuario para de funcionar ate ele reconectar. A sessao NAO cai.' } else { 'O usuario perde o que nao salvou neste programa.' }
    if (Confirm-Typed 'ENCERRAR' ("Encerrar {0} (PID {1}) de {2}? {3}" -f $p.ProcessName, $p.Id, $who, $effect)) {
        try { Stop-Process -Id $p.Id -Force -ErrorAction Stop; Write-Log ("  Processo {0} PID {1} de {2} encerrado pelo operador." -f $p.ProcessName, $p.Id, $who) 'Yellow' }
        catch { Write-Log "  Falha: $($_.Exception.Message)" 'Red' }
    }
}

function Monitor-Rdpclip {
    $log = Join-Path $logPath "Monitor_rdpclip_$stamp.log"
    while ($true) {
        $map = Get-SessionUserMap
        $rows = @(Get-Process rdpclip -ErrorAction SilentlyContinue | ForEach-Object {
            [pscustomobject]@{ Usuario = (Get-ProcOwnerLabel $_ $map); Sessao = $_.SessionId; PID = $_.Id; Handles = $_.HandleCount; MB = [Math]::Round($_.WorkingSet64 / 1MB, 1) }
        } | Sort-Object Handles -Descending)
        Clear-Host
        Write-Host '=== MONITOR RDPCLIP (clipboard por usuario) | atualiza a cada 5 s | Q = sair ===' -ForegroundColor Cyan
        if ($rows.Count -eq 0) { Write-Host 'Nenhum rdpclip em execucao.' -ForegroundColor Yellow }
        else {
            $rows | Format-Table -AutoSize | Out-Host
            $top = $rows[0]
            $c = if ($top.Handles -gt 5000) { 'Red' } elseif ($top.Handles -gt 2000) { 'Yellow' } else { 'Green' }
            Write-Host ("Maior: {0} | {1} handles (acima de ~2000 costuma travar copiar/colar e transferencia de arquivos)" -f $top.Usuario, $top.Handles) -ForegroundColor $c
            Add-Content -LiteralPath $log -Value ("{0} | {1}" -f (Get-Date -Format 'HH:mm:ss'), (($rows | Select-Object -First 5 | ForEach-Object { "$($_.Usuario)=$($_.Handles)" }) -join ' ; '))
        }
        if (Wait-OrQuit 5) { break }
    }
    Write-Log "Historico do monitor: $log" 'DarkGray'
    Invoke-OptionalKill 'ex.: rdpclip com handles muito altos'
}

function Monitor-Memory {
    $log = Join-Path $logPath "Monitor_memoria_$stamp.log"
    $cores = [Environment]::ProcessorCount
    $prevCpu = @{}
    while ($true) {
        $map = Get-SessionUserMap
        try {
            $m = Get-CimInstance Win32_PerfFormattedData_PerfOS_Memory -ErrorAction Stop
            $commit = [double]$m.CommittedBytes; $limit = [double]$m.CommitLimit; $availMB = $m.AvailableMBytes
        } catch {
            $os = Get-CimInstance Win32_OperatingSystem
            $commit = ($os.TotalVirtualMemorySize - $os.FreeVirtualMemory) * 1KB; $limit = $os.TotalVirtualMemorySize * 1KB; $availMB = [Math]::Round($os.FreePhysicalMemory / 1KB)
        }
        $pct = if ($limit -gt 0) { [Math]::Round($commit / $limit * 100, 1) } else { 0 }
        $procs = @(Get-Process -ErrorAction SilentlyContinue)

        Clear-Host
        Write-Host '=== MONITOR DE MEMORIA E VAZAMENTO | atualiza a cada 15 s | Q = sair (nada e encerrado automaticamente) ===' -ForegroundColor Cyan
        $c = if ($pct -gt 90) { 'Red' } elseif ($pct -gt 80) { 'Yellow' } else { 'Green' }
        $line = "{0} | Commit {1:N1} / {2:N1} GB ({3}%) | RAM livre {4} MB" -f (Get-Date -Format 'HH:mm:ss'), ($commit / 1GB), ($limit / 1GB), $pct, $availMB
        Write-Host $line -ForegroundColor $c
        Add-Content -LiteralPath $log -Value $line

        Write-Host "`nConsumo por sessao (top 10):" -ForegroundColor Cyan
        $procs | Group-Object SessionId | ForEach-Object {
            $sid = [int]$_.Name
            $u = if ($map.ContainsKey($sid)) { "$($map[$sid].User) ($($map[$sid].State))" } elseif ($sid -eq 0) { '(sessao 0 / servicos)' } else { "(sessao $sid)" }
            [pscustomobject]@{ Sessao = $sid; Usuario = $u; Processos = $_.Count; RAM_MB = [Math]::Round((($_.Group | Measure-Object WorkingSet64 -Sum).Sum) / 1MB, 0); Privada_MB = [Math]::Round((($_.Group | Measure-Object PrivateMemorySize64 -Sum).Sum) / 1MB, 0) }
        } | Sort-Object Privada_MB -Descending | Select-Object -First 10 | Format-Table -AutoSize | Out-Host

        Write-Host 'Processos com mais memoria privada (top 10):' -ForegroundColor Cyan
        $procs | Sort-Object PrivateMemorySize64 -Descending | Select-Object -First 10 | ForEach-Object {
            $cpu = 0
            try { $t = $_.TotalProcessorTime.TotalSeconds; if ($prevCpu.ContainsKey($_.Id)) { $cpu = [Math]::Round((($t - $prevCpu[$_.Id]) / 15) / $cores * 100, 1) } } catch { }
            [pscustomobject]@{ Processo = $_.ProcessName; PID = $_.Id; Usuario = (Get-ProcOwnerLabel $_ $map); Privada_MB = [Math]::Round($_.PrivateMemorySize64 / 1MB, 0); Handles = $_.HandleCount; Threads = $_.Threads.Count; CPU = "$cpu%" }
        } | Format-Table -AutoSize | Out-Host

        # Suspeitos de vazamento: so registra em log
        $sus = @($procs | Where-Object { $_.PrivateMemorySize64 -gt 1500MB -or $_.HandleCount -gt 50000 -or $_.Threads.Count -gt 500 })
        foreach ($s in $sus) {
            $msg = "{0} | SUSPEITO: {1} PID {2} ({3}) privada={4} MB handles={5} threads={6}" -f (Get-Date -Format 'HH:mm:ss'), $s.ProcessName, $s.Id, (Get-ProcOwnerLabel $s $map), [Math]::Round($s.PrivateMemorySize64 / 1MB), $s.HandleCount, $s.Threads.Count
            Write-Host $msg -ForegroundColor Yellow
            Add-Content -LiteralPath $log -Value $msg
        }
        $prevCpu = @{}
        foreach ($p in $procs) { try { $prevCpu[$p.Id] = $p.TotalProcessorTime.TotalSeconds } catch { } }
        if (Wait-OrQuit 15) { break }
    }
    Write-Log "Historico do monitor: $log" 'DarkGray'
    Invoke-OptionalKill 'processo com vazamento confirmado'
}

function Show-MonitorMenu {
    while ($true) {
        Write-Host ''
        Write-Host '----------------------- MONITORES EM TEMPO REAL -----------------------' -ForegroundColor Cyan
        Write-Host '  1. rdpclip por usuario (clipboard/transferencia travando)'
        Write-Host '  2. Memoria, consumo por sessao e suspeitos de vazamento'
        Write-Host '  0. Voltar'
        Write-Host '  Nenhum monitor encerra processos sozinho. Ao sair (Q), voce pode encerrar um PID com confirmacao.' -ForegroundColor DarkGray
        switch (Read-Host 'Opcao') {
            '1' { Monitor-Rdpclip }
            '2' { Monitor-Memory }
            '0' { return }
        }
    }
}

# ==============================================================================
# >>>>>>>>>>>>>>>>>>>>>>>>>>>>>>  LOGON LENTO / TRAVANDO  <<<<<<<<<<<<<<<<<<<<<<<<<<
# ==============================================================================
function Get-EventDataMap {
    param($Evt)
    $h = @{}
    try { foreach ($d in ([xml]$Evt.ToXml()).Event.EventData.Data) { $h[$d.Name] = $d.'#text' } } catch { }
    return $h
}

function Diag-SlowLogon {
    $sec = 'Logon lento'
    $out = Join-Path $logPath "Diagnostico_Logon_$stamp"
    New-Item -ItemType Directory -Path $out -Force | Out-Null

    # 1) Tempo de processamento de GPO por usuario (evento 8001)
    try {
        $ev = @(Get-WinEvent -FilterHashtable @{ LogName = 'Microsoft-Windows-GroupPolicy/Operational'; Id = 8001; StartTime = (Get-Date).AddDays(-3) } -MaxEvents 500 -ErrorAction Stop)
        $rows = foreach ($e in $ev) {
            $d = Get-EventDataMap $e
            $s = 0
            if ($d['PolicyElaspedTimeInSeconds']) { $s = [int]$d['PolicyElaspedTimeInSeconds'] } elseif ($e.Message -match '(\d+)\s+(seconds|segundos)') { $s = [int]$Matches[1] }
            [pscustomobject]@{ Quando = $e.TimeCreated; Usuario = $d['PrincipalSamName']; Seg = $s }
        }
        $avg = [Math]::Round(($rows | Measure-Object Seg -Average).Average, 1)
        Add-Audit $sec 'GPO de usuario no logon (3 dias)' $(if ($avg -gt 30) { 'ALERTA' } else { 'OK' }) "$($rows.Count) logons | media $avg s"
        foreach ($r in ($rows | Sort-Object Seg -Descending | Select-Object -First 5)) {
            if ($r.Seg -gt 30) { Add-Audit $sec "Logon lento: $($r.Usuario)" 'ALERTA' "$($r.Seg) s em $($r.Quando)" }
        }
    } catch { Add-Audit $sec 'GPO de usuario' 'INFO' 'Sem eventos 8001 (log GroupPolicy/Operational)' }

    # 2) Extensoes de GPO mais lentas (evento 5016)
    try {
        $ev = @(Get-WinEvent -FilterHashtable @{ LogName = 'Microsoft-Windows-GroupPolicy/Operational'; Id = 5016; StartTime = (Get-Date).AddDays(-3) } -MaxEvents 3000 -ErrorAction Stop)
        $rows = foreach ($e in $ev) { $d = Get-EventDataMap $e; [pscustomobject]@{ Ext = $d['CSEExtensionName']; Ms = [int]$d['CSEElaspedTimeInMilliSeconds'] } }
        foreach ($g in ($rows | Where-Object Ext | Group-Object Ext | ForEach-Object { [pscustomobject]@{ Ext = $_.Name; Max = ($_.Group | Measure-Object Ms -Maximum).Maximum; Avg = [Math]::Round(($_.Group | Measure-Object Ms -Average).Average) } } | Sort-Object Max -Descending | Select-Object -First 5)) {
            Add-Audit $sec "Extensao de GPO: $($g.Ext)" $(if ($g.Max -gt 10000) { 'ALERTA' } else { 'INFO' }) "media $($g.Avg) ms | pior $($g.Max) ms"
        }
    } catch { }

    # 3) Perfil de usuario: perfis temporarios e erros
    try {
        $ev = @(Get-WinEvent -FilterHashtable @{ LogName = 'Application'; ProviderName = 'Microsoft-Windows-User Profiles Service'; StartTime = (Get-Date).AddDays(-7) } -MaxEvents 2000 -ErrorAction Stop | Where-Object { $_.Level -le 3 })
        foreach ($g in ($ev | Group-Object Id | Sort-Object Count -Descending)) {
            $st = if ($g.Name -in @('1511', '1515', '1508', '1509', '1500', '1502')) { 'CRITICO' } else { 'ALERTA' }
            $msg = ($g.Group[0].Message -split "`n")[0]
            Add-Audit $sec "Perfil: evento $($g.Name) ($($g.Count)x em 7 dias)" $st $msg
        }
        if ($ev.Count -eq 0) { Add-Audit $sec 'Erros de perfil (7 dias)' 'OK' 'Nenhum' }
    } catch { Add-Audit $sec 'Erros de perfil (7 dias)' 'OK' 'Nenhum' }
    $bak = @(Get-ChildItem 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\ProfileList' -ErrorAction SilentlyContinue | Where-Object { $_.PSChildName -like '*.bak' })
    if ($bak.Count -gt 0) {
        Add-Audit $sec 'Perfis .bak no registro' 'CRITICO' "$($bak.Count) (usuarios caem em perfil TEMPORARIO). SIDs: $(($bak | ForEach-Object PSChildName) -join ', ')"
        Add-Recommendation 'Ha perfis .bak no ProfileList: esses usuarios recebem perfil temporario. Corrija manualmente com o usuario deslogado.'
    }
    $temp = @(Get-ChildItem "$env:SystemDrive\Users" -Directory -Filter 'TEMP*' -ErrorAction SilentlyContinue)
    if ($temp.Count -gt 0) { Add-Audit $sec 'Pastas TEMP em C:\Users' 'ALERTA' (($temp | ForEach-Object Name) -join ', ') }

    # 4) NTUSER.DAT grandes deixam o logon lento
    $big = @(Get-ChildItem "$env:SystemDrive\Users" -Directory -ErrorAction SilentlyContinue | ForEach-Object {
        $f = Join-Path $_.FullName 'NTUSER.DAT'
        if (Test-Path -LiteralPath $f) { $i = Get-Item -LiteralPath $f -Force -ErrorAction SilentlyContinue; if ($i -and $i.Length -gt 50MB) { "$($_.Name)=$([Math]::Round($i.Length / 1MB)) MB" } }
    })
    if ($big.Count -gt 0) { Add-Audit $sec 'Registros de usuario grandes (>50 MB)' 'ALERTA' ($big -join ' | ') } else { Add-Audit $sec 'Registros de usuario grandes' 'OK' 'Nenhum NTUSER.DAT acima de 50 MB' }

    # 5) Servicos de que o logon depende
    foreach ($s in @('ProfSvc', 'gpsvc', 'Netlogon', 'Dnscache', 'LanmanWorkstation', 'AppReadiness', 'Winmgmt', 'SENS', 'UserManager', 'CoreMessagingRegistrar')) {
        $i = Get-SvcStartInfo $s
        if (-not $i) { continue }
        $g = Get-Service $s -ErrorAction SilentlyContinue
        $st = if ($i.Start -eq 4) { 'CRITICO' } else { 'OK' }
        $txt = "$($g.Status) / $(Convert-StartText $i.Start $i.Delayed)"
        if ($s -eq 'AppReadiness' -and $i.Start -eq 4) { $txt += ' -> primeiro logon de usuarios novos fica preso em "Preparando o Windows" (V3/V4 desativavam este servico)' }
        Add-Audit $sec "Servico $s" $st $txt
        if ($s -eq 'AppReadiness' -and $i.Start -eq 4) { Add-Recommendation 'Reative o servico AppReadiness (Manual): desativado ele trava o primeiro logon.' }
    }

    # 6) DC e DNS (logon depende deles)
    $null = Diag-Domain

    # 7) Coleta bruta (zip) para analise
    Write-Log '  Coletando arquivos (gpresult, sessoes, rede, drivers, seguranca, eventos)...' 'DarkGray'
    $collect = [ordered]@{
        '01_gpresult.txt'        = { & gpresult.exe /r 2>&1 }
        '02_sessoes.txt'         = { & qwinsta.exe 2>&1; ''; & quser.exe 2>&1 }
        '03_ipconfig.txt'        = { & ipconfig.exe /all 2>&1 }
        '04_nltest.txt'          = { $d = (Get-CimInstance Win32_ComputerSystem).Domain; & nltest.exe "/dsgetdc:$d" 2>&1; & nltest.exe "/sc_query:$d" 2>&1 }
        '05_seguranca.txt'       = { Get-Service | Where-Object { $_.DisplayName -match 'Defender|Trellix|McAfee|Kaspersky|ESET|Sophos|CrowdStrike|Sentinel|Symantec|Bitdefender|Trend' } | Format-Table Name, DisplayName, Status -AutoSize | Out-String -Width 300 }
        '06_drivers.txt'         = { & driverquery.exe /v 2>&1 }
        '07_tarefas_rodando.txt' = { Get-ScheduledTask | Where-Object State -eq 'Running' | Format-Table TaskPath, TaskName -AutoSize | Out-String -Width 300 }
        '08_eventos_24h.txt'     = { foreach ($ln in 'System', 'Application') { "===== $ln"; Get-WinEvent -FilterHashtable @{ LogName = $ln; Level = 1, 2, 3; StartTime = (Get-Date).AddHours(-24) } -MaxEvents 300 -ErrorAction SilentlyContinue | Format-List TimeCreated, Id, ProviderName, LevelDisplayName, Message | Out-String -Width 300 } }
        '09_eventos_reboot.txt'  = { Get-WinEvent -FilterHashtable @{ LogName = 'System'; Id = 41, 1074, 6005, 6006, 6008; StartTime = (Get-Date).AddDays(-7) } -ErrorAction SilentlyContinue | Format-List TimeCreated, Id, Message | Out-String -Width 300 }
        '10_top_processos.txt'   = { Get-Process | Sort-Object WorkingSet64 -Descending | Select-Object -First 40 Name, Id, SessionId, @{ n = 'MB'; e = { [Math]::Round($_.WorkingSet64 / 1MB) } }, CPU | Format-Table -AutoSize | Out-String -Width 300 }
    }
    foreach ($k in $collect.Keys) {
        try { & $collect[$k] | Out-File -LiteralPath (Join-Path $out $k) -Encoding UTF8 -Width 300 } catch { "ERRO: $($_.Exception.Message)" | Out-File -LiteralPath (Join-Path $out $k) }
    }
    try {
        New-ZipFromFolder -Folder $out -Zip "$out.zip"
        Add-Audit $sec 'Coleta para analise' 'INFO' "$out.zip"
    } catch { Add-Audit $sec 'Coleta para analise' 'INFO' $out }
}

# ==============================================================================
# >>>>>>>>>>>>>>>>>>>>>>>>>  TRAVAMENTOS, BSOD E RISCO DE REBOOT  <<<<<<<<<<<<<<<<<<
# ==============================================================================
function Diag-Crash {
    $sec = 'Travamentos e BSOD'
    $since = (Get-Date).AddDays(-90)
    try {
        $bc = @(Get-WinEvent -FilterHashtable @{ LogName = 'System'; Id = 1001; StartTime = $since } -ErrorAction Stop | Where-Object { $_.ProviderName -match 'WER-SystemErrorReporting|BugCheck' })
        foreach ($e in ($bc | Select-Object -First 10)) { Add-Audit $sec "Tela azul $($e.TimeCreated)" 'CRITICO' (($e.Message -split "`n")[0]) }
        if ($bc.Count -eq 0) { Add-Audit $sec 'Telas azuis (90 dias)' 'OK' 'Nenhuma' }
        else { Add-Recommendation "Houve $($bc.Count) tela(s) azul(is) em 90 dias. Analise os minidumps (WinDbg: !analyze -v) e confira drivers VirtIO/antivirus/impressao." }
    } catch { Add-Audit $sec 'Telas azuis (90 dias)' 'OK' 'Nenhuma' }
    try {
        $kp = @(Get-WinEvent -FilterHashtable @{ LogName = 'System'; Id = 41; ProviderName = 'Microsoft-Windows-Kernel-Power'; StartTime = $since } -ErrorAction Stop)
        Add-Audit $sec 'Desligamentos inesperados (Kernel-Power 41)' $(if ($kp.Count) { 'ALERTA' } else { 'OK' }) $(if ($kp.Count) { "$($kp.Count) | ultimo: $($kp[0].TimeCreated)" } else { 'Nenhum' })
    } catch { Add-Audit $sec 'Desligamentos inesperados' 'OK' 'Nenhum' }
    try {
        $r = @(Get-WinEvent -FilterHashtable @{ LogName = 'System'; Id = 1074; StartTime = (Get-Date).AddDays(-30) } -MaxEvents 5 -ErrorAction Stop)
        foreach ($e in $r) { $d = Get-EventDataMap $e; Add-Audit $sec "Reinicio solicitado $($e.TimeCreated)" 'INFO' ("{0} | {1} | {2}" -f $d['param7'], $d['param1'], $d['param3']) }
    } catch { }
    try {
        $wh = @(Get-WinEvent -FilterHashtable @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-WHEA-Logger'; StartTime = (Get-Date).AddDays(-30) } -ErrorAction Stop)
        Add-Audit $sec 'Erros de hardware WHEA (30 dias)' $(if ($wh.Count) { 'ALERTA' } else { 'OK' }) $(if ($wh.Count) { "$($wh.Count) evento(s) - em VM, avise o provedor/host" } else { 'Nenhum' })
    } catch { Add-Audit $sec 'Erros de hardware WHEA (30 dias)' 'OK' 'Nenhum' }

    $md = @(Get-ChildItem "$env:SystemRoot\Minidump" -File -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending)
    Add-Audit $sec 'Minidumps' 'INFO' $(if ($md.Count) { "$($md.Count) | mais recente: $($md[0].Name) ($($md[0].LastWriteTime))" } else { 'Nenhum' })
    $full = Get-Item "$env:SystemRoot\MEMORY.DMP" -ErrorAction SilentlyContinue
    if ($full) { Add-Audit $sec 'MEMORY.DMP' 'INFO' ("{0:N1} GB de {1}" -f ($full.Length / 1GB), $full.LastWriteTime) }
    $cc = Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\CrashControl' -ErrorAction SilentlyContinue
    $dumpTxt = switch ([int]$cc.CrashDumpEnabled) { 0 { 'DESATIVADO' } 1 { 'Completo' } 2 { 'Kernel' } 3 { 'Pequeno (minidump)' } 7 { 'Automatico' } default { "$($cc.CrashDumpEnabled)" } }
    Add-Audit $sec 'Gravacao de dump' $(if ([int]$cc.CrashDumpEnabled -eq 0) { 'ALERTA' } else { 'OK' }) "$dumpTxt | reinicio automatico: $($cc.AutoReboot)"

    try {
        $bad = @(Get-CimInstance Win32_PnPEntity -ErrorAction Stop | Where-Object { $_.ConfigManagerErrorCode -ne 0 })
        foreach ($b in $bad) { Add-Audit $sec "Dispositivo com erro: $($b.Name)" 'ALERTA' "Codigo $($b.ConfigManagerErrorCode)" }
        if ($bad.Count -eq 0) { Add-Audit $sec 'Dispositivos com erro' 'OK' 'Nenhum' }
    } catch { }
    try {
        $drv = @(Get-CimInstance Win32_PnPSignedDriver -ErrorAction Stop | Where-Object { $_.DriverProviderName -and $_.DriverProviderName -notmatch '^Microsoft' } | Sort-Object DeviceName -Unique)
        foreach ($x in ($drv | Select-Object -First 25)) {
            $dt = if ($x.DriverDate) { ([datetime]$x.DriverDate).ToString('yyyy-MM-dd') } else { '?' }
            Add-Audit 'Drivers de terceiros' $x.DeviceName 'INFO' ("{0} v{1} ({2})" -f $x.DriverProviderName, $x.DriverVersion, $dt)
        }
    } catch { }
    try {
        foreach ($v in Get-Volume -ErrorAction Stop | Where-Object DriveLetter) {
            Add-Audit $sec "Volume $($v.DriveLetter):" $(if ($v.HealthStatus -eq 'Healthy') { 'OK' } else { 'CRITICO' }) "$($v.HealthStatus) / $($v.OperationalStatus)"
        }
    } catch { }
    try {
        $auto = @(Get-CimInstance Win32_Service -Filter "StartMode='Auto' AND State<>'Running'" -ErrorAction Stop)
        $auto = @($auto | Where-Object { -not (Get-SvcStartInfo $_.Name).Delayed })
        if ($auto.Count) { Add-Audit $sec 'Servicos automaticos parados' 'INFO' ((($auto | ForEach-Object Name) -join ', ') + ' (so relatado; nada foi iniciado)') }
    } catch { }
}

function Diag-BootRisk {
    $sec = 'Risco de reboot'
    $score = 0
    Aud-PendingReboot
    $dirty = (& fsutil.exe dirty query $env:SystemDrive 2>&1) -join ' '
    if (Test-DirtyText $dirty) { $score += 2; Add-Audit $sec 'Bit sujo do volume' 'ALERTA' 'CHKDSK vai rodar no proximo boot (boot demorado)' } else { Add-Audit $sec 'Bit sujo do volume' 'OK' 'Limpo' }
    try {
        $st = @(Get-WinEvent -FilterHashtable @{ LogName = 'System'; StartTime = (Get-Date).AddDays(-7); Id = 7, 11, 15, 51, 55, 98, 129, 153, 157, 161 } -MaxEvents 500 -ErrorAction Stop |
                Where-Object { $_.ProviderName -match 'disk|Ntfs|storport|viostor|vioscsi|stor|volmgr|partmgr' })
        if ($st.Count) {
            $score += 2
            $grp = ($st | Group-Object ProviderName, Id | ForEach-Object { "$($_.Name)=$($_.Count)" }) -join ' | '
            Add-Audit $sec 'Eventos de disco (7 dias)' 'ALERTA' $grp
        } else { Add-Audit $sec 'Eventos de disco (7 dias)' 'OK' 'Nenhum' }
    } catch { Add-Audit $sec 'Eventos de disco (7 dias)' 'OK' 'Nenhum' }
    $bcd = (& bcdedit.exe /enum '{current}' 2>&1) -join ' '
    if ($LASTEXITCODE -ne 0) { $score += 3; Add-Audit $sec 'BCD (configuracao de boot)' 'CRITICO' 'bcdedit nao conseguiu ler a entrada atual' } else { Add-Audit $sec 'BCD (configuracao de boot)' 'OK' 'Legivel' }
    $free = (Get-CimInstance Win32_LogicalDisk -Filter "DeviceID='$env:SystemDrive'").FreeSpace / 1GB
    if ($free -lt 2) { $score += 3; Add-Audit $sec "Espaco livre em $env:SystemDrive" 'CRITICO' ("{0:N1} GB - updates podem falhar no boot" -f $free) } else { Add-Audit $sec "Espaco livre em $env:SystemDrive" 'OK' ("{0:N1} GB" -f $free) }
    $dism = (& dism.exe /Online /Cleanup-Image /CheckHealth 2>&1) -join ' '
    if ($dism -match 'repairable|reparav|corrup') { $score += 1; Add-Audit $sec 'Imagem do Windows (DISM CheckHealth)' 'ALERTA' 'Marcada como corrompida: rode DISM RestoreHealth + SFC antes do reboot' } else { Add-Audit $sec 'Imagem do Windows (DISM CheckHealth)' 'OK' 'Sem marca de corrupcao' }
    $verdict = if ($score -ge 3) { 'ALTO - investigue antes de reiniciar' } elseif ($score -ge 1) { 'MEDIO - reinicie com acesso ao console da VM' } else { 'BAIXO' }
    Add-Audit $sec 'VEREDITO' $(if ($score -ge 3) { 'CRITICO' } elseif ($score -ge 1) { 'ALERTA' } else { 'OK' }) "Risco $verdict. Nenhum teste garante o boot: tenha snapshot/console da VM."
}

function Show-CrashMenu {
    $script:RunTitle = 'Travamentos, BSOD e risco de reboot'
    while ($true) {
        Write-Host ''
        Write-Host '------------------- TRAVAMENTOS, BSOD E RISCO DE REBOOT -------------------' -ForegroundColor Cyan
        Write-Host '  1. Historico de telas azuis, desligamentos, dumps, drivers e dispositivos [leitura]'
        Write-Host '  2. E seguro reiniciar? (pendencias, disco, BCD, imagem)                 [leitura]'
        Write-Host '  3. Verificacao de integridade sem reparar (SFC /verifyonly, ~10 min)     [leitura]'
        Write-Host '  0. Voltar'
        Write-Host '  Nao exportamos hives do registro (SAM/SECURITY contem hashes de senha).' -ForegroundColor DarkGray
        switch (Read-Host 'Opcao') {
            '1' { Diag-Crash }
            '2' { Diag-BootRisk }
            '3' { Repair-SfcVerifyOnly }
            '0' { return }
        }
    }
}

# ==============================================================================
# >>>>>>>>>>>>>>>>>>>>>>>>>>>>  SPOOLER (reinicio controlado)  <<<<<<<<<<<<<<<<<<<<<
# ==============================================================================
function Repair-SpoolerRestart {
    $s = $script:Sessions
    $wt = @(Get-Process PCSIS* -ErrorAction SilentlyContinue).Count
    Write-Host ''
    Write-Host '  Reiniciar o Spooler em servidor RDS:' -ForegroundColor Yellow
    Write-Host '  - Interrompe impressoes em andamento de TODOS os usuarios.' -ForegroundColor Yellow
    Write-Host '  - Impressoras redirecionadas somem das sessoes abertas ate cada usuario reconectar.' -ForegroundColor Yellow
    if ($wt -gt 0) { Write-Host "  - WinThor aberto: $wt processo(s) PCSIS. Impressoes do WinThor podem travar." -ForegroundColor Yellow }
    Write-Host ("  Sessoes agora: {0} ativas, {1} desconectadas" -f $s.Active, $s.Disconnected) -ForegroundColor Yellow
    $word = if ($s.Total -gt 0) { 'REINICIAR' } else { 'S' }
    if ($s.Total -gt 0) { $ok = Confirm-Typed $word 'Reiniciar o Spooler COM usuarios conectados?' } else { $ok = Confirm-Action 'Reiniciar o Spooler (nenhum usuario conectado)?' }
    if (-not $ok) { return }
    $clean = Confirm-Action "  Apagar tambem arquivos da fila com mais de $StuckJobHours h enquanto o servico estiver parado?"
    try {
        Stop-Service Spooler -Force -ErrorAction Stop
        $n = 0
        if ($clean) {
            Get-ChildItem "$env:SystemRoot\System32\spool\PRINTERS" -File -ErrorAction SilentlyContinue |
                Where-Object { $_.LastWriteTime -lt (Get-Date).AddHours(-$StuckJobHours) } |
                ForEach-Object { try { Remove-Item -LiteralPath $_.FullName -Force -ErrorAction Stop; $n++ } catch { } }
        }
        Start-Service Spooler -ErrorAction Stop
        Add-Audit 'Reparos' 'Spooler' 'OK' "Reiniciado pelo operador; $n arquivo(s) antigo(s) removido(s) da fila. Usuarios devem reconectar para recuperar impressoras redirecionadas."
    } catch {
        Start-Service Spooler -ErrorAction SilentlyContinue
        Add-Audit 'Reparos' 'Spooler' 'CRITICO' $_.Exception.Message
    }
}

# ==============================================================================
# >>>>>>>>>>>>>>>>>>>>>>>>>>  PERFIS DE OTIMIZACAO  <<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<
# ==============================================================================
function Get-OptimizationProfile {
    # Devolve os valores das flags para o perfil. Quem chama aplica as variaveis.
    param([ValidateSet('Leve', 'Padrao', 'Maximo')][string]$Name)
    $ram = Get-RamGB
    $users = (Get-SessionSummary).Total
    $h = [ordered]@{
        Cfg_PowerPlan = $true; Cfg_DisableHibernation = $true; Cfg_Services = $true; Cfg_UserServiceTemplates = $false
        Cfg_ScheduledTasks = $true; Cfg_MachinePolicies = $true; Cfg_BrowserPolicies = $true; Cfg_RdpTcpOnly = $true; Cfg_CpuScheduling = $false
        Cfg_FairShare = $true; Cfg_NtfsLastAccess = $false; Cfg_NtfsMemoryUsage = $false; Cfg_Ntfs8dot3 = $false
        Cfg_DefaultUserProfile = $false; Cfg_DefaultUserNoBgApps = $false; Cfg_TempCleanup = $true; TempDaysOld = 14
        Cfg_RepairV7 = $true; Cfg_RepairV7Rss = $false; Cfg_RepairV7NetBIOS = $false; Cfg_PrintIsolationPolicy = $false; Cfg_PrintIsolateType3 = $false
        Cfg_Pagefile = $false; PagefileSizeGB = 0; Heap_InteractiveKB = 0; Heap_SessionViewSizeMB = 0
    }
    if ($Name -in @('Padrao', 'Maximo')) {
        $h.Cfg_UserServiceTemplates = $true; $h.Cfg_CpuScheduling = $true; $h.Cfg_NtfsLastAccess = $true
        $h.Cfg_NtfsMemoryUsage = ($ram -ge 16); $h.Cfg_DefaultUserProfile = $true; $h.TempDaysOld = 7
        $h.Heap_InteractiveKB = if ($ram -ge 8) { 30720 } else { 20480 }
        $h.Heap_SessionViewSizeMB = if ($ram -ge 8) { 128 } else { 104 }
    }
    if ($Name -eq 'Maximo') {
        $h.Cfg_DefaultUserNoBgApps = $true; $h.Cfg_PrintIsolationPolicy = $true; $h.Cfg_PrintIsolateType3 = $true; $h.TempDaysOld = 3
        $h.Cfg_Pagefile = ($ram -ge 8)
        $h.PagefileSizeGB = if ($ram -le 16) { [int][Math]::Max(8, $ram) } else { [int][Math]::Min([Math]::Max([Math]::Ceiling($ram / 2), 16), 32) }
        # RSS so com o servidor vazio (a troca pode piscar a rede em alguns drivers)
        $h.Cfg_RepairV7Rss = ($users -eq 0)
        if ($ram -ge 32 -and $users -ge 40) { $h.Heap_InteractiveKB = 40960; $h.Heap_SessionViewSizeMB = 160 }
    }
    $desc = switch ($Name) {
        'Leve'   { 'Somente ajustes imediatos e reversiveis: energia, telemetria, tarefas, politicas, navegadores, TEMP > 14 dias.' }
        'Padrao' { 'Leve + servicos por usuario, prioridade de CPU, NTFS, perfil Default e TEMP > 7 dias. Recomendado.' }
        'Maximo' { "Padrao + pagefile fixo ($($h.PagefileSizeGB) GB), isolamento de impressao, apps UWP sem 2o plano, TEMP > 3 dias" + $(if ($h.Cfg_RepairV7Rss) { ', reativa RSS (servidor vazio).' } else { '. RSS fica de fora: ha usuarios conectados.' }) }
    }
    $h['Descricao'] = "$desc (RAM $ram GB, $users sessao(oes))"
    return $h
}

# ==============================================================================
# >>>>>>>>>>>>>>>>>>>>>>>>>>>  ANTES x DEPOIS (snapshots)  <<<<<<<<<<<<<<<<<<<<<<<<<
# ==============================================================================
$script:SnapBefore = $null
$script:SnapAfter  = $null
$script:SnapTitle  = ''

function Get-PerfSnapshot {
    $cpu = @()
    for ($i = 0; $i -lt 5; $i++) {
        $cpu += (Get-CimInstance Win32_Processor -ErrorAction SilentlyContinue | Measure-Object LoadPercentage -Average).Average
        Start-Sleep -Milliseconds 700
    }
    $os = Get-CimInstance Win32_OperatingSystem -ErrorAction SilentlyContinue
    $mem = Get-CimInstance Win32_PerfFormattedData_PerfOS_Memory -ErrorAction SilentlyContinue
    $dk = Get-CimInstance Win32_PerfFormattedData_PerfDisk_PhysicalDisk -ErrorAction SilentlyContinue | Where-Object { $_.Name -eq '_Total' } | Select-Object -First 1
    $procs = @(Get-Process -ErrorAction SilentlyContinue)
    $ramPct = if ($os) { [Math]::Round((1 - $os.FreePhysicalMemory / $os.TotalVisibleMemorySize) * 100, 1) } else { $null }
    return [ordered]@{
        Data              = (Get-Date -Format 'yyyy-MM-dd HH:mm')
        'CPU media (%)'   = [Math]::Round(($cpu | Measure-Object -Average).Average, 1)
        'RAM em uso (%)'  = $ramPct
        'RAM livre (MB)'  = if ($os) { [Math]::Round($os.FreePhysicalMemory / 1KB) } else { $null }
        'Commit (%)'      = if ($mem -and $mem.CommitLimit) { [Math]::Round($mem.CommittedBytes / $mem.CommitLimit * 100, 1) } else { $null }
        'Latencia disco (ms)' = if ($dk) { [Math]::Round($dk.AvgDisksecPerTransfer * 1000, 1) } else { $null }
        'Processos'       = $procs.Count
        'Handles'         = ($procs | Measure-Object HandleCount -Sum).Sum
        'Servicos rodando' = @(Get-Service -ErrorAction SilentlyContinue | Where-Object { $_.Status -eq 'Running' }).Count
        'Tarefas ativas'  = @(Get-ScheduledTask -ErrorAction SilentlyContinue | Where-Object { $_.State -ne 'Disabled' }).Count
        'Sessoes'         = (Get-SessionSummary).Total
    }
}

function Save-OptimizationSnapshots {
    $dir = Join-Path $logPath 'WTS_Snapshots'
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    $obj = [ordered]@{ Antes = $script:SnapBefore; Depois = $script:SnapAfter; Backup = $backupFileNew }
    $json = ConvertTo-Json -InputObject $obj -Depth 4
    Set-Content -LiteralPath (Join-Path $dir "Otimizacao_$stamp.json") -Value $json -Encoding UTF8
    Set-Content -LiteralPath (Join-Path $dir 'UltimaOtimizacao.json') -Value $json -Encoding UTF8
}

function Get-LastOptimizationBaseline {
    $f = Join-Path $logPath 'WTS_Snapshots\UltimaOtimizacao.json'
    if (-not (Test-Path -LiteralPath $f)) { return $null }
    try { return (Get-Content -LiteralPath $f -Raw -Encoding UTF8 | ConvertFrom-Json).Antes } catch { return $null }
}

function Get-ComparisonHtml {
    if (-not ($script:SnapBefore -and $script:SnapAfter)) { return '' }
    $b = $script:SnapBefore; $a = $script:SnapAfter
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.Append("<h2>$(HtmlEnc $script:SnapTitle)</h2><table><tr><th>Metrica</th><th>Antes ($(HtmlEnc $b.Data))</th><th>Depois ($(HtmlEnc $a.Data))</th><th>Diferenca</th></tr>")
    $names = if ($a -is [System.Collections.IDictionary]) { $a.Keys } else { $a.PSObject.Properties.Name }
    foreach ($n in $names) {
        if ($n -eq 'Data') { continue }
        $vb = $b.$n; $va = $a.$n
        $diff = ''; $cls = 'INFO'
        if ($null -ne $vb -and $null -ne $va -and "$vb" -match '^-?[\d.]+$' -and "$va" -match '^-?[\d.]+$') {
            $d = [Math]::Round([double]$va - [double]$vb, 1)
            $diff = if ($d -gt 0) { "+$d" } else { "$d" }
            $lowerIsBetter = $n -notmatch 'livre'
            if ($d -ne 0) { $cls = if (($d -lt 0) -eq $lowerIsBetter) { 'OK' } else { 'ALERTA' } }
        }
        [void]$sb.Append("<tr><td>$(HtmlEnc $n)</td><td>$(HtmlEnc $vb)</td><td>$(HtmlEnc $va)</td><td class='$cls'>$diff</td></tr>")
    }
    [void]$sb.Append("</table><p style='color:#8b949e'>Varios ajustes so aparecem depois do reboot e com carga parecida de usuarios. Para medir o efeito real, rode o Diagnostico depois do proximo reboot: ele compara com o 'antes' desta otimizacao.</p>")
    return $sb.ToString()
}

# ==============================================================================
# >>>>>>>>>>>>>>>>>>>>>>>>>>>>>>  AGENDAMENTO  <<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<
# ==============================================================================
$script:ScheduleTaskName = 'WTS Suite - Diagnostico e limpeza'
$script:ScheduleTaskPath = '\WTS Suite\'

function Install-SuiteSchedule {
    param([string]$Time = '03:00', [ValidateSet('Diario', 'Semanal')][string]$Frequency = 'Diario', [bool]$WithWindowsUpdate = $false)
    if (-not $SuitePath -or -not (Test-Path -LiteralPath $SuitePath)) { throw 'Caminho do WTS_Suite.ps1 nao identificado.' }
    $dest = Join-Path $env:ProgramData 'WTS_Suite'
    New-Item -ItemType Directory -Path $dest -Force | Out-Null
    Protect-SuiteFolder $dest
    Copy-Item -LiteralPath $SuitePath -Destination (Join-Path $dest 'WTS_Suite.ps1') -Force
    $ds = Join-Path (Split-Path $SuitePath -Parent) 'DiskSpd'
    if (Test-Path -LiteralPath $ds) { Copy-Item -LiteralPath $ds -Destination $dest -Recurse -Force }
    Protect-SuiteFolder $dest
    $arg = "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$dest\WTS_Suite.ps1`" -Acao Agendado"
    if ($WithWindowsUpdate) { $arg += ' -ComWindowsUpdate' }
    $at = [datetime]::ParseExact($Time, 'HH:mm', $null)
    $trigger = if ($Frequency -eq 'Diario') { New-ScheduledTaskTrigger -Daily -At $at } else { New-ScheduledTaskTrigger -Weekly -DaysOfWeek Sunday -At $at }
    $action = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument $arg
    $principal = New-ScheduledTaskPrincipal -UserId 'SYSTEM' -LogonType ServiceAccount -RunLevel Highest
    $settings = New-ScheduledTaskSettingsSet -ExecutionTimeLimit (New-TimeSpan -Hours 3) -StartWhenAvailable -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -Priority 7
    Register-ScheduledTask -TaskName $script:ScheduleTaskName -TaskPath $script:ScheduleTaskPath -Action $action -Trigger $trigger -Principal $principal -Settings $settings -Description 'WTS Suite: limpeza de TEMP antigo + diagnostico com relatorio em C:\Logs. Nao reinicia nada.' -Force | Out-Null
    Add-Audit 'Agendamento' 'Tarefa' 'OK' ("{0} as {1} (copia da suite em {2}){3}" -f $Frequency, $Time, $dest, $(if ($WithWindowsUpdate) { ', com auditoria do Windows Update' } else { '' }))
    Add-Recommendation 'Ao atualizar a suite, recrie o agendamento para copiar a versao nova para C:\ProgramData\WTS_Suite.'
}

function Remove-SuiteSchedule {
    $t = Get-ScheduledTask -TaskName $script:ScheduleTaskName -TaskPath $script:ScheduleTaskPath -ErrorAction SilentlyContinue
    if (-not $t) { Add-Audit 'Agendamento' 'Tarefa' 'INFO' 'Nao havia agendamento'; return }
    Unregister-ScheduledTask -TaskName $script:ScheduleTaskName -TaskPath $script:ScheduleTaskPath -Confirm:$false
    Add-Audit 'Agendamento' 'Tarefa' 'OK' 'Agendamento removido'
}

function Get-SuiteScheduleStatus {
    $t = Get-ScheduledTask -TaskName $script:ScheduleTaskName -TaskPath $script:ScheduleTaskPath -ErrorAction SilentlyContinue
    if (-not $t) { return 'Nenhum agendamento criado.' }
    $i = Get-ScheduledTaskInfo -InputObject $t
    $res = if ($i.LastTaskResult -eq 0) { 'sucesso' } elseif ($i.LastTaskResult -eq 267011) { 'ainda nao rodou' } else { "codigo $($i.LastTaskResult)" }
    return ("Estado: {0} | Ultima execucao: {1} ({2}) | Proxima: {3}" -f $t.State, $i.LastRunTime, $res, $i.NextRunTime)
}

function Run-Scheduled {
    $script:RunTitle = 'Execucao agendada (limpeza + diagnostico)'
    $script:NoAutoOpen = $true
    Show-Banner $script:RunTitle
    $script:DryRun = $false
    Invoke-Module 'Limpeza de TEMP' $true { Opt-TempCleanup }
    Set-Variable -Name Aud_WindowsUpdate -Value ([bool]$ComWindowsUpdate) -Scope Script
    Set-Variable -Name Run_DiskSpd -Value $false -Scope Script
    $script:DryRun = $true
    Run-AllAudits
    try {
        $q = Get-QuickMetrics
        $script:HealthScore = Get-HealthScore $q
        Save-HealthScore $script:HealthScore
        Add-HistoryPoint $q 'Agendado' $script:HealthScore.Nota
    } catch { }
    $base = Get-LastOptimizationBaseline
    if ($base) { $script:SnapBefore = $base; $script:SnapAfter = Get-PerfSnapshot; $script:SnapTitle = 'Desde a ultima otimizacao x agora' }
    # Retencao: apaga logs/relatorios da suite com mais de 60 dias (backups sao mantidos)
    $old = (Get-Date).AddDays(-60)
    Get-ChildItem -LiteralPath $logPath -ErrorAction SilentlyContinue |
        Where-Object { $_.LastWriteTime -lt $old -and $_.Name -match '^(WTS_Suite_|WTS_Relatorio_|Diagnostico_Logon_|Monitor_|DISM_|SFC|CHKDSK_|DiskSpd_|Suporte_)' } |
        ForEach-Object { Remove-Item -LiteralPath $_.FullName -Recurse -Force -ErrorAction SilentlyContinue }
    Show-FinalSummary
}

# ==============================================================================
# >>>>>>>>>>>>>>>>>>>>>>>>>>>>>  PACOTE PARA SUPORTE  <<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<
# ==============================================================================
function New-SupportPackage {
    param([int]$Days = 7)
    $dir = Join-Path $logPath ("Suporte_{0}_{1}" -f $env:COMPUTERNAME, $stamp)
    New-Item -ItemType Directory -Path $dir -Force | Out-Null
    $since = (Get-Date).AddDays(-$Days)
    Get-ChildItem -LiteralPath $logPath -File -ErrorAction SilentlyContinue |
        Where-Object { $_.LastWriteTime -gt $since -and $_.Extension -in @('.log', '.html', '.txt', '.zip') -and $_.Name -notlike 'Suporte_*' } |
        Copy-Item -Destination $dir -Force -ErrorAction SilentlyContinue
    $bk = Join-Path $dir 'Backups'
    New-Item -ItemType Directory -Path $bk -Force | Out-Null
    Get-ChildItem -LiteralPath $backupDir -Filter '*.json' -File -ErrorAction SilentlyContinue | Where-Object { $_.LastWriteTime -gt $since } | Copy-Item -Destination $bk -Force
    $snapDir = Join-Path $logPath 'WTS_Snapshots'
    if (Test-Path -LiteralPath $snapDir) { Copy-Item -LiteralPath $snapDir -Destination $dir -Recurse -Force }
    Write-Log '  Coletando informacoes do sistema...' 'DarkGray'
    $collect = [ordered]@{
        'sistema.txt'   = { & systeminfo.exe 2>&1 }
        'sessoes.txt'   = { & qwinsta.exe 2>&1; ''; & quser.exe 2>&1 }
        'servicos.txt'  = { Get-Service | Sort-Object Status, Name | Format-Table Status, Name, DisplayName, @{ n = 'StartType'; e = { $i = Get-SvcStartInfo $_.Name; if ($i) { Convert-StartText $i.Start $i.Delayed } } } -AutoSize | Out-String -Width 300 }
        'programas.txt' = { Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*', 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*' -ErrorAction SilentlyContinue | Where-Object DisplayName | Sort-Object DisplayName | Format-Table DisplayName, DisplayVersion, Publisher, InstallDate -AutoSize | Out-String -Width 300 }
        'hotfixes.txt'  = { Get-HotFix -ErrorAction SilentlyContinue | Sort-Object InstalledOn -Descending | Format-Table HotFixID, Description, InstalledOn -AutoSize | Out-String -Width 200 }
        'rede.txt'      = { & ipconfig.exe /all 2>&1 }
        'eventos_72h.txt' = { foreach ($ln in 'System', 'Application') { "===== $ln"; Get-WinEvent -FilterHashtable @{ LogName = $ln; Level = 1, 2; StartTime = (Get-Date).AddHours(-72) } -MaxEvents 500 -ErrorAction SilentlyContinue | Format-List TimeCreated, Id, ProviderName, Message | Out-String -Width 300 } }
        'desempenho.json' = { ConvertTo-Json -InputObject (Get-PerfSnapshot) }
    }
    foreach ($k in $collect.Keys) {
        try { & $collect[$k] | Out-File -LiteralPath (Join-Path $dir $k) -Encoding UTF8 -Width 300 } catch { "ERRO: $($_.Exception.Message)" | Out-File -LiteralPath (Join-Path $dir $k) }
    }
    $zip = "$dir.zip"
    New-ZipFromFolder -Folder $dir -Zip $zip
    Remove-Item -LiteralPath $dir -Recurse -Force -ErrorAction SilentlyContinue
    $mb = [Math]::Round((Get-Item -LiteralPath $zip).Length / 1MB, 1)
    Add-Audit 'Pacote de suporte' 'Arquivo' 'OK' "$zip ($mb MB). Contem nomes do servidor e de usuarios: revise antes de enviar. Nao inclui a copia da hive Default nem senhas."
    $script:LastSupportZip = $zip
}

# ==============================================================================
# >>>>>>>>>>>>>>>>>>>>>>>>>>>>  PERFIS DE USUARIO ANTIGOS  <<<<<<<<<<<<<<<<<<<<<<<<<<
# ==============================================================================
function Get-StaleProfiles {
    param([int]$Days = 90, [switch]$WithSize)
    $limit = (Get-Date).AddDays(-$Days)
    $online = @((Get-SessionUserMap).Values | ForEach-Object { $_.User.ToLower() })
    $me = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    $result = New-Object System.Collections.ArrayList
    foreach ($p in Get-CimInstance Win32_UserProfile -ErrorAction Stop) {
        if ($p.Special -or -not $p.LocalPath -or $p.SID -notmatch '^S-1-5-21-') { continue }
        if ($p.Loaded -or $p.SID -eq $me -or $p.SID -match '-500$') { continue }
        $leaf = Split-Path $p.LocalPath -Leaf
        $user = try { (New-Object Security.Principal.SecurityIdentifier($p.SID)).Translate([Security.Principal.NTAccount]).Value } catch { '(conta excluida do AD/local)' }
        $short = ($user -split '\\')[-1].ToLower()
        if ($online -contains $short -or $online -contains $leaf.ToLower()) { continue }
        $exists = Test-Path -LiteralPath $p.LocalPath
        $ntTime = $null
        if ($exists) { $ntTime = (Get-Item -LiteralPath (Join-Path $p.LocalPath 'NTUSER.DAT') -Force -ErrorAction SilentlyContinue).LastWriteTime }
        $last = @($p.LastUseTime, $ntTime) | Where-Object { $_ } | Sort-Object -Descending | Select-Object -First 1
        $reason = $null
        if (-not $exists) { $reason = 'Pasta nao existe (registro orfao)' }
        elseif ($leaf -match '^TEMP(\.|$)') { $reason = 'Perfil temporario' }
        elseif ($user -like '(conta*') { $reason = 'Conta nao existe mais' }
        elseif ($last -and $last -lt $limit) { $reason = "Sem uso ha mais de $Days dias" }
        if (-not $reason) { continue }
        $mb = $null
        if ($WithSize -and $exists) { $mb = [Math]::Round(((Get-ChildItem -LiteralPath $p.LocalPath -Recurse -Force -File -ErrorAction SilentlyContinue | Measure-Object Length -Sum).Sum) / 1MB, 0) }
        [void]$result.Add([pscustomobject]@{
            Usuario = $user; Pasta = $p.LocalPath; UltimoUso = $(if ($last) { $last.ToString('yyyy-MM-dd') } else { '?' })
            Dias = $(if ($last) { [int]((Get-Date) - $last).TotalDays } else { $null }); Motivo = $reason; TamanhoMB = $mb; SID = $p.SID
        })
    }
    return $result
}

function Remove-StaleProfiles {
    param([string[]]$Sids)
    $online = @((Get-SessionUserMap).Values | ForEach-Object { $_.User.ToLower() })
    foreach ($sid in $Sids) {
        $p = Get-CimInstance Win32_UserProfile -Filter "SID='$sid'" -ErrorAction SilentlyContinue
        if (-not $p) { continue }
        $leaf = (Split-Path $p.LocalPath -Leaf).ToLower()
        if ($p.Loaded -or $online -contains $leaf) { Add-Audit 'Perfis de usuario' $p.LocalPath 'ALERTA' 'Em uso agora: NAO excluido'; continue }
        try {
            Remove-CimInstance -InputObject $p -ErrorAction Stop
            Add-Audit 'Perfis de usuario' $p.LocalPath 'OK' 'Excluido (pasta + registro)'
        } catch { Add-Audit 'Perfis de usuario' $p.LocalPath 'CRITICO' $_.Exception.Message }
    }
}

function Show-ProfileCleanupConsole {
    $d = Read-Host 'Perfis sem uso ha quantos dias? [90]'
    if (-not ($d -match '^\d+$')) { $d = 90 }
    Write-Log 'Calculando (pode demorar com muitos perfis)...' 'DarkGray'
    $list = @(Get-StaleProfiles -Days ([int]$d) -WithSize)
    if ($list.Count -eq 0) { Write-Log 'Nenhum perfil candidato.' 'Green'; return }
    for ($i = 0; $i -lt $list.Count; $i++) { Write-Host ("  {0,3}. {1,-35} {2,8} MB  {3}  {4}" -f ($i + 1), $list[$i].Usuario, $list[$i].TamanhoMB, $list[$i].UltimoUso, $list[$i].Motivo) }
    $sel = Read-Host 'Numeros separados por virgula, T = todos, ENTER = cancelar'
    if (-not $sel) { return }
    $pick = if ($sel -match '^[tT]$') { $list } else { @($sel -split '[,; ]+' | Where-Object { $_ -match '^\d+$' -and [int]$_ -ge 1 -and [int]$_ -le $list.Count } | ForEach-Object { $list[[int]$_ - 1] }) }
    if ($pick.Count -eq 0) { return }
    if (Confirm-Typed 'EXCLUIR' ("Excluir {0} perfil(is) PERMANENTEMENTE (pasta e registro; nao ha rollback)?" -f $pick.Count)) {
        Remove-StaleProfiles -Sids @($pick | ForEach-Object SID)
    }
}

function Show-ScheduleConsole {
    Write-Host ''
    Write-Host ('  ' + (Get-SuiteScheduleStatus)) -ForegroundColor Gray
    Write-Host '  1. Criar/atualizar   2. Remover   0. Voltar'
    switch (Read-Host 'Opcao') {
        '1' {
            $t = Read-Host 'Horario HH:mm [03:00]'; if (-not ($t -match '^\d{2}:\d{2}$')) { $t = '03:00' }
            $f = if ((Read-Host 'D = diario, S = semanal (domingo) [D]') -match '^[sS]') { 'Semanal' } else { 'Diario' }
            $w = Confirm-Action 'Incluir auditoria do Windows Update (mais lenta)?'
            Install-SuiteSchedule -Time $t -Frequency $f -WithWindowsUpdate $w
        }
        '2' { Remove-SuiteSchedule }
    }
}

# ==============================================================================
# >>>>>>>>>>>>>>>>>>>>>>>>>>>>>  FUNCOES PARA A INTERFACE  <<<<<<<<<<<<<<<<<<<<<<<<<<
# ==============================================================================
function Apply-DnsServers {
    param([string]$InterfaceAlias, [string[]]$Servers)
    $a = Get-DnsClientServerAddress -InterfaceAlias $InterfaceAlias -AddressFamily IPv4 -ErrorAction Stop
    $script:CurrentModule = 'DNS'
    Add-Backup 'DnsServers' @{ InterfaceAlias = $InterfaceAlias; Old = @($a.ServerAddresses) }
    Set-DnsClientServerAddress -InterfaceAlias $InterfaceAlias -ServerAddresses $Servers -ErrorAction Stop
    Clear-DnsClientCache -ErrorAction SilentlyContinue
    Record-Change "DNS $InterfaceAlias" ($a.ServerAddresses -join ', ') ($Servers -join ', ') 'Imediato'
    $d = Get-DomainDC
    if ($d) {
        foreach ($s in $Servers) {
            $ok = $true
            try { Resolve-DnsName -Name "_ldap._tcp.dc._msdcs.$($d.Domain)" -Type SRV -Server $s -QuickTimeout -ErrorAction Stop | Out-Null } catch { $ok = $false }
            Add-Audit 'Dominio e canal seguro' "DNS $s" $(if ($ok) { 'OK' } else { 'ALERTA' }) $(if ($ok) { 'Resolve o AD' } else { 'Nao resolveu o AD: use o rollback se necessario' })
        }
    }
}

function Repair-SfcVerifyOnly {
    if (-not (Show-ImpactAndConfirm 'SFC /verifyonly' 'CPU/disco moderados' '5 a 15 min' 'Nao' 'Nenhum; roda em prioridade baixa')) { return }
    $r = Invoke-ToolLowPriority 'sfc.exe' '/verifyonly' 'SFC_verifyonly'
    Add-Audit 'Reparos' 'SFC /verifyonly' $(if ($r.Tail -match 'did not find|n.o encontrou') { 'OK' } else { 'ALERTA' }) $r.Tail
}

# ==============================================================================
# ROLLBACK
# ==============================================================================
function Invoke-Rollback {
    param([string]$File)
    if (-not $File) {
        $list = @(Get-ChildItem -LiteralPath $backupDir -Filter 'Backup_*.json' -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending)
        if ($list.Count -eq 0) { Write-Log 'Nenhum backup encontrado em C:\Logs\WTS_Backup.' 'Yellow'; return }
        Write-Host ''
        for ($i = 0; $i -lt [Math]::Min($list.Count, 15); $i++) { Write-Host ("  {0}. {1}  ({2})" -f ($i + 1), $list[$i].Name, $list[$i].LastWriteTime) }
        $sel = Read-Host 'Numero do backup a desfazer (0 = cancelar)'
        if (-not ($sel -match '^\d+$') -or [int]$sel -lt 1 -or [int]$sel -gt $list.Count) { return }
        $File = $list[[int]$sel - 1].FullName
    }
    if (-not (Test-Path -LiteralPath $File)) { Write-Log "Arquivo nao encontrado: $File" 'Red'; return }
    $raw = ConvertFrom-Json (Get-Content -LiteralPath $File -Raw -Encoding UTF8)
    $items = @($raw)
    Write-Log "Rollback de $($items.Count) alteracao(oes) a partir de $File" 'Cyan'
    if (-not (Confirm-Action 'Desfazer estas alteracoes?')) { return }

    $script:CurrentModule = 'Rollback'
    $ok = 0; $fail = 0
    for ($i = $items.Count - 1; $i -ge 0; $i--) {
        $c = $items[$i]
        try {
            switch ($c.Type) {
                'Registry' {
                    if ($c.Existed) {
                        if (-not (Test-Path -LiteralPath $c.Path)) { New-Item -Path $c.Path -Force | Out-Null }
                        New-ItemProperty -LiteralPath $c.Path -Name $c.Name -Value (ConvertFrom-BackupValue $c.OldValue $c.OldKind) -PropertyType $c.OldKind -Force -ErrorAction Stop | Out-Null
                    } elseif (Test-Path -LiteralPath $c.Path) {
                        Remove-ItemProperty -LiteralPath $c.Path -Name $c.Name -ErrorAction SilentlyContinue
                    }
                    Write-Log "  Registro restaurado: $($c.Path)\$($c.Name)" 'Green'
                }
                'Service' {
                    $mode = Convert-StartText ([int]$c.Start) ([int]$c.Delayed)
                    Set-SvcStartRaw -Name $c.Name -Mode $mode -Template:([bool]$c.Template)
                    if ($c.WasRunning) { Start-Service -Name $c.Name -ErrorAction SilentlyContinue }
                    Write-Log "  Servico $($c.Name) -> $mode" 'Green'
                }
                'Task' {
                    $i2 = $c.Path.LastIndexOf('\')
                    $t = Get-ScheduledTask -TaskPath $c.Path.Substring(0, $i2 + 1) -TaskName $c.Path.Substring($i2 + 1) -ErrorAction Stop
                    if ($c.WasEnabled) { Enable-ScheduledTask -InputObject $t | Out-Null } else { Disable-ScheduledTask -InputObject $t | Out-Null }
                    Write-Log "  Tarefa restaurada: $($c.Path)" 'Green'
                }
                'PowerPlan'     { if ($c.OldGuid) { & powercfg.exe /setactive $c.OldGuid | Out-Null }; Write-Log '  Plano de energia restaurado' 'Green' }
                'Hibernate'     { & powercfg.exe /hibernate on | Out-Null; Write-Log '  Hibernacao reativada' 'Green' }
                'TcpAutotuning' { & netsh.exe int tcp set global autotuninglevel=$("$($c.OldLevel)".ToLower()) | Out-Null; Write-Log "  Autotuning -> $($c.OldLevel)" 'Green' }
                'Rss'           { Set-NetOffloadGlobalSetting -ReceiveSideScaling Disabled; Write-Log '  RSS -> Disabled' 'Green' }
                'NetBIOS'       {
                    $a = Get-CimInstance Win32_NetworkAdapterConfiguration -Filter "Index=$($c.Index)"
                    Invoke-CimMethod -InputObject $a -MethodName SetTcpipNetbios -Arguments @{ TcpipNetbiosOptions = [uint32]$c.OldValue } | Out-Null
                    Write-Log "  NetBIOS adaptador $($c.Index) restaurado" 'Green'
                }
                'Rename'        { Rename-Item -LiteralPath $c.To -NewName (Split-Path $c.From -Leaf) -ErrorAction Stop; Write-Log "  Renomeado de volta: $($c.From)" 'Green' }
                'DefaultHive'   {
                    if (Test-Path -LiteralPath 'Registry::HKEY_USERS\WTS_DEFAULT_OPT') { throw 'Hive Default montada; desmonte antes.' }
                    Copy-Item -LiteralPath $c.Copy -Destination $c.Hive -Force -ErrorAction Stop
                    Write-Log '  Perfil Default restaurado' 'Green'
                }
                'DnsServers'    {
                    $old = @($c.Old)
                    if ($old.Count -gt 0) { Set-DnsClientServerAddress -InterfaceAlias $c.InterfaceAlias -ServerAddresses $old -ErrorAction Stop }
                    else { Set-DnsClientServerAddress -InterfaceAlias $c.InterfaceAlias -ResetServerAddresses -ErrorAction Stop }
                    Write-Log "  DNS de $($c.InterfaceAlias) restaurado: $($old -join ', ')" 'Green'
                }
                'Pagefile'      {
                    $pfs = Get-WmiObject Win32_PageFileSetting
                    foreach ($x in @($c.Settings)) {
                        $w = $pfs | Where-Object { $_.Name -ieq $x.Name }
                        if ($w) { $w.InitialSize = [uint32]$x.Initial; $w.MaximumSize = [uint32]$x.Maximum; [void]$w.Put() }
                    }
                    if ($c.WasAutomatic) {
                        $cs = Get-CimInstance Win32_ComputerSystem
                        Set-CimInstance -InputObject $cs -Property @{ AutomaticManagedPagefile = $true } -ErrorAction Stop
                    }
                    Write-Log '  Pagefile restaurado (vale apos reboot)' 'Green'
                }
                'DefenderExclusion' {
                    if ($c.Kind -eq 'Processo') { Remove-MpPreference -ExclusionProcess $c.Value -ErrorAction Stop } else { Remove-MpPreference -ExclusionPath $c.Value -ErrorAction Stop }
                    Write-Log "  Exclusao do Defender removida: $($c.Value)" 'Green'
                }
                'PrintIsolationGroups' {
                    Initialize-SpoolApi
                    if ($c.Existed) { [WtsSpool]::Set('PrintDriverIsolationGroups', [string]$c.Old) } else { [WtsSpool]::Delete('PrintDriverIsolationGroups') }
                    Write-Log '  Isolamento dos drivers de impressao restaurado (vale no proximo reinicio do Spooler)' 'Green'
                }
                'SvcConfig'     {
                    $type = if (([int]$c.OldType -band 0x20) -ne 0) { 'share' } else { 'own' }
                    $start = switch ([int]$c.OldStart) { 2 { if ([int]$c.OldDelayed -eq 1) { 'delayed-auto' } else { 'auto' } } 3 { 'demand' } 4 { 'disabled' } default { 'demand' } }
                    $o = & sc.exe config $c.Name type= $type start= $start 2>&1
                    if ($LASTEXITCODE -ne 0) { throw "sc config: $o" }
                    Write-Log "  $($c.Name): tipo $type, inicio $start (como antes)" 'Green'
                }
                'FileCopy'      { Copy-Item -LiteralPath $c.Copy -Destination $c.Original -Force -ErrorAction Stop; Write-Log "  Arquivo restaurado: $($c.Original)" 'Green' }
                default         { throw "Tipo desconhecido: $($c.Type)" }
            }
            $ok++
        } catch {
            $fail++
            Write-Log "  FALHA ao desfazer $($c.Type) $($c.Name)$($c.Path): $($_.Exception.Message)" 'Red'
        }
    }
    $st = if ($fail -eq 0) { 'OK' } else { 'AVISO' }
    Register-ModuleResult 'Rollback' $st "$ok desfeito(s), $fail falha(s). Ajustes de NTFS/heap/Fair Share voltam a valer apos reboot."
}

# ==============================================================================
# RELATORIO
# ==============================================================================
function HtmlEnc { param($s) return [System.Net.WebUtility]::HtmlEncode([string]$s) }

function Get-RebootNotice {
    $l = New-Object System.Collections.ArrayList
    if ($Cfg_NtfsLastAccess -or $Cfg_NtfsMemoryUsage -or $Cfg_Ntfs8dot3) { [void]$l.Add('NTFS (LastAccess / MemoryUsage / 8dot3) .......... apos REBOOT') }
    if ($Cfg_FairShare) { [void]$l.Add('Fair Share de CPU/disco/rede (se estava off) .... apos REBOOT') }
    if ($Cfg_Pagefile) { [void]$l.Add('Pagefile fixo ................................... apos REBOOT') }
    if ($Cfg_UserServiceTemplates) { [void]$l.Add('Servicos por usuario (OneSync etc.) ............. proximo LOGON de cada usuario') }
    if ($Cfg_DefaultUserProfile) { [void]$l.Add('Perfil Default (efeitos visuais) ................ somente NOVOS perfis') }
    if ($Cfg_MachinePolicies) { [void]$l.Add('Politicas de busca/conteudo/logon ............... proximo LOGON') }
    if ($Cfg_BrowserPolicies) { [void]$l.Add('Politicas do Edge/Chrome ........................ proxima abertura do navegador') }
    if ($Cfg_RdpTcpOnly) { [void]$l.Add('RDP so por TCP .................................. novas conexoes (ninguem cai)') }
    if ($Cfg_RepairV7) { [void]$l.Add('Limpeza de chaves de impressao do V7 ............ reinicio do Spooler (REBOOT)') }
    if ($Cfg_RepairV7Rss) { [void]$l.Add('Reativar RSS .................................... REBOOT recomendado (janela)') }
    if ($Cfg_PrintIsolationPolicy) { [void]$l.Add('Isolamento de drivers de impressao .............. reinicio do Spooler (REBOOT)') }
    if ($Cfg_PrintIsolateType3) { [void]$l.Add('Drivers Tipo 3 em modo Isolado ................. reinicio do Spooler ou REBOOT') }
    [void]$l.Add('IMEDIATO: plano de energia, hibernacao, servicos de telemetria, tarefas, prioridade de CPU, TEMP, autotuning (novas conexoes)')
    return $l
}

function Write-HtmlReport {
    $sess = $script:Sessions
    $sb = New-Object System.Text.StringBuilder
    $css = @'
body{font-family:Segoe UI,Arial,sans-serif;background:#0d1117;color:#c9d1d9;margin:24px}
h1{color:#58a6ff;margin-bottom:4px} h2{color:#58a6ff;margin-top:28px;border-bottom:1px solid #30363d;padding-bottom:4px}
table{width:100%;border-collapse:collapse;margin:8px 0 16px} th,td{border:1px solid #30363d;padding:6px 8px;text-align:left;vertical-align:top;font-size:13px}
th{background:#161b22} .OK{color:#3fb950;font-weight:bold} .ALERTA,.AVISO,.SIMULADO{color:#d29922;font-weight:bold}
.CRITICO,.ERRO{color:#f85149;font-weight:bold} .INFO,.IGNORADO{color:#8b949e}
.box{background:#161b22;border:1px solid #30363d;border-radius:6px;padding:10px 14px;margin:8px 0} li{margin:3px 0}
'@
    [void]$sb.Append("<!DOCTYPE html><html lang='pt-br'><head><meta charset='utf-8'><title>WTS Suite - $env:COMPUTERNAME</title><style>$css</style></head><body>")
    [void]$sb.Append("<h1>WTS Suite $($script:SuiteVersion) - $(HtmlEnc $script:RunTitle)</h1>")
    [void]$sb.Append("<div class='box'>Servidor: <b>$env:COMPUTERNAME</b> | Gerado em: $(Get-Date -Format 'dd/MM/yyyy HH:mm') | Sessoes: $($sess.Active) ativas, $($sess.Disconnected) desconectadas")
    if ($script:BackupWritten) { [void]$sb.Append("<br>Backup para rollback: <b>$(HtmlEnc $backupFileNew)</b>") }
    [void]$sb.Append('</div>')

    if ($script:HealthScore) { [void]$sb.Append((Get-ScoreHtml $script:HealthScore)) }
    if ($script:SmartResult) { [void]$sb.Append((Get-SmartHtml $script:SmartResult)) }
    [void]$sb.Append((Get-ComparisonHtml))
    if ($script:RunTitle -match 'Diagnostico|agendada|cliente') { try { [void]$sb.Append((Get-HistoryHtml 30)) } catch { } }
    if ($script:Recommend.Count -gt 0) {
        [void]$sb.Append('<h2>Recomendacoes</h2><div class=''box''><ul>')
        foreach ($r in $script:Recommend) { [void]$sb.Append("<li>$(HtmlEnc $r)</li>") }
        [void]$sb.Append('</ul></div>')
    }
    if ($script:ModuleResults.Count -gt 0) {
        [void]$sb.Append('<h2>Resultado por modulo</h2><table><tr><th>Modulo</th><th>Status</th><th>Detalhes</th></tr>')
        foreach ($m in $script:ModuleResults) { [void]$sb.Append("<tr><td>$(HtmlEnc $m.Modulo)</td><td class='$($m.Status)'>$($m.Status)</td><td>$(HtmlEnc $m.Detalhes)</td></tr>") }
        [void]$sb.Append('</table>')
    }
    if ($script:ChangeLog.Count -gt 0) {
        $t = if ($script:DryRun) { 'Alteracoes que SERIAM feitas (simulacao)' } else { 'Alteracoes aplicadas' }
        [void]$sb.Append("<h2>$t</h2><table><tr><th>Modulo</th><th>Item</th><th>Antes</th><th>Depois</th><th>Efeito</th></tr>")
        foreach ($c in $script:ChangeLog) { [void]$sb.Append("<tr><td>$(HtmlEnc $c.Modulo)</td><td>$(HtmlEnc $c.Item)</td><td>$(HtmlEnc $c.Antes)</td><td>$(HtmlEnc $c.Depois)</td><td>$(HtmlEnc $c.Efeito)</td></tr>") }
        [void]$sb.Append('</table>')
    }
    foreach ($sec in $script:Audit.Keys) {
        [void]$sb.Append("<h2>$(HtmlEnc $sec)</h2><table><tr><th style='width:28%'>Item</th><th style='width:9%'>Status</th><th>Detalhe</th></tr>")
        foreach ($a in $script:Audit[$sec]) { [void]$sb.Append("<tr><td>$(HtmlEnc $a.Item)</td><td class='$($a.Status)'>$($a.Status)</td><td>$(HtmlEnc $a.Detalhe)</td></tr>") }
        [void]$sb.Append('</table>')
    }
    [void]$sb.Append("<p style='color:#8b949e'>Log: $(HtmlEnc $logFile)</p></body></html>")
    try {
        Set-Content -LiteralPath $htmlFile -Value $sb.ToString() -Encoding UTF8 -ErrorAction Stop
        Write-Log "Relatorio HTML: $htmlFile" 'Green'
        $script:LastHtml = $htmlFile
        if (-not $script:NoAutoOpen) { Start-Process $htmlFile -ErrorAction SilentlyContinue }
    } catch { Write-Log "Falha ao gerar HTML: $($_.Exception.Message)" 'Red' }
}

function Show-FinalSummary {
    Write-Host ''
    Write-Host '============================== RESULTADO ==============================' -ForegroundColor Cyan
    foreach ($m in $script:ModuleResults) {
        $c = switch ($m.Status) { 'OK' { 'Green' } 'ERRO' { 'Red' } 'AVISO' { 'Yellow' } 'SIMULADO' { 'Yellow' } default { 'DarkGray' } }
        Write-Log ("{0,-40} {1,-9} {2}" -f $m.Modulo, $m.Status, $m.Detalhes) $c
    }
    if ($script:Recommend.Count -gt 0) {
        Write-Host ''
        Write-Host 'RECOMENDACOES:' -ForegroundColor Yellow
        foreach ($r in $script:Recommend) { Write-Log " - $r" 'Yellow' }
    }
    if ($script:BackupWritten) { Write-Log "Backup (rollback): $backupFileNew" 'Cyan' }
    $pend = @($script:ChangeLog | Where-Object { $_.Efeito -match 'Reboot|REBOOT|Spooler' })
    if ($pend.Count -gt 0 -and -not $script:DryRun) {
        Write-Log ("{0} ajuste(s) so valem apos REBOOT. Programe fora do expediente. O script NAO reinicia nada." -f $pend.Count) 'Yellow'
    }
    Write-HtmlReport
}

# ==============================================================================
# FLUXOS
# ==============================================================================
function Run-Optimization {
    param([bool]$Simulate)
    $script:DryRun = $Simulate
    $script:RunTitle = if ($Simulate) { 'Otimizacao - SIMULACAO (nada foi alterado)' } else { 'Otimizacao - APLICADA' }
    Show-Banner $script:RunTitle

    Write-Host ''
    Write-Host 'O QUE SO FAZ EFEITO DEPOIS (o script nunca reinicia nada):' -ForegroundColor Yellow
    foreach ($l in Get-RebootNotice) { Write-Host "  - $l" -ForegroundColor Yellow }
    Write-Host ''
    if (-not $Simulate) {
        Write-Host 'Nada aqui interrompe as sessoes RDP. Backup de tudo em C:\Logs\WTS_Backup.' -ForegroundColor Gray
        if (-not (Confirm-Action 'Aplicar a otimizacao agora?')) { Write-Log 'Cancelado pelo usuario.' 'Yellow'; return }
    }

    if (-not $Simulate) {
        Write-Log 'Medindo o servidor ANTES (5 s)...' 'DarkGray'
        $script:SnapBefore = Get-PerfSnapshot
    }
    Invoke-Module 'Plano de energia'               $Cfg_PowerPlan { Opt-PowerPlan }
    Invoke-Module 'Hibernacao'                     $Cfg_DisableHibernation { Opt-Hibernation }
    Invoke-Module 'Servicos desnecessarios'        $Cfg_Services { Opt-Services }
    Invoke-Module 'Servicos por usuario (modelo)'  $Cfg_UserServiceTemplates { Opt-UserServiceTemplates }
    Invoke-Module 'Tarefas agendadas'              $Cfg_ScheduledTasks { Opt-ScheduledTasks }
    Invoke-Module 'Politicas de maquina'           $Cfg_MachinePolicies { Opt-MachinePolicies }
    Invoke-Module 'Politicas de navegador'         $Cfg_BrowserPolicies { Opt-BrowserPolicies }
    Invoke-Module 'RDP so por TCP'                 $Cfg_RdpTcpOnly { Opt-RdpTcpOnly }
    Invoke-Module 'Agendamento de CPU'             $Cfg_CpuScheduling { Opt-CpuScheduling }
    Invoke-Module 'Fair Share RDS'                 $Cfg_FairShare { Opt-FairShare }
    Invoke-Module 'NTFS'                           ($Cfg_NtfsLastAccess -or $Cfg_NtfsMemoryUsage -or $Cfg_Ntfs8dot3) { Opt-Ntfs }
    Invoke-Module 'Perfil Default (novos usuarios)' $Cfg_DefaultUserProfile { Opt-DefaultUserProfile }
    Invoke-Module 'Limpeza de TEMP'                $Cfg_TempCleanup { Opt-TempCleanup }
    Invoke-Module 'Pagefile'                       $Cfg_Pagefile { Opt-Pagefile }
    Invoke-Module 'Correcao de residuos do V7'     $Cfg_RepairV7 { Opt-RepairV7 }
    Invoke-Module 'Isolamento de impressao'        $Cfg_PrintIsolationPolicy { Opt-PrintIsolation }
    Invoke-Module 'Drivers antigos (Tipo 3) isolados' $Cfg_PrintIsolateType3 { Opt-IsolateType3Drivers }

    if (-not $Simulate) {
        Write-Log 'Medindo o servidor DEPOIS (5 s)...' 'DarkGray'
        $script:SnapAfter = Get-PerfSnapshot
        $script:SnapTitle = 'Antes x depois (imediato; o efeito completo aparece apos o reboot)'
        try { Save-OptimizationSnapshots } catch { }
        try { Add-HistoryPoint (Get-QuickMetrics) 'Otimizacao' } catch { }
    }
    # Instaladores deixados na pasta (depois da medicao, para nao distorcer o 'depois')
    Invoke-Module 'Instaladores da pasta (Virt-Viewer/VirtIO)' $Cfg_OfferLocalInstallers { Invoke-LocalInstallers }
    Offer-SpoolerRestartAfterIsolation
    # Auditorias leves ao final (sem DiskSpd e sem Windows Update, que sao demorados)
    $script:DryRun = $Simulate
    Invoke-Module 'Auditoria: sessoes e RDS/TSplus' $true { Aud-Sessions }
    Invoke-Module 'Auditoria: reboot pendente'      $true { Aud-PendingReboot }
    Invoke-Module 'Auditoria: configuracao atual'   $true { Aud-Config }
    Show-FinalSummary
}

function Run-Heap {
    param([bool]$Simulate)
    $script:DryRun = $Simulate
    $script:RunTitle = if ($Simulate) { 'Desktop Heap / Sessao - SIMULACAO' } else { 'Desktop Heap / Sessao - APLICADO' }
    Show-Banner $script:RunTitle
    Write-Host ''
    Write-Host 'Desktop heap (SharedSection) e SessionViewSize so valem apos REBOOT.' -ForegroundColor Yellow
    Write-Host 'Indicado quando usuarios relatam janelas que nao abrem, menus em branco ou erros' -ForegroundColor Gray
    Write-Host 'de "memoria insuficiente" com RAM sobrando (comum em ERPs com muitas janelas).' -ForegroundColor Gray
    if (-not $Simulate -and -not (Confirm-Action 'Aplicar (vale no proximo reboot)?')) { return }
    Invoke-Module 'Desktop heap / SessionViewSize / TSplus' $true { Opt-HeapAndSession }
    Show-FinalSummary
}

function Run-Diagnostics {
    $script:DryRun = $true
    $script:RunTitle = 'Diagnostico completo (somente leitura)'
    Show-Banner $script:RunTitle
    Run-AllAudits
    Invoke-Module 'Nota de saude e historico' $true {
        $q = Get-QuickMetrics
        $script:HealthScore = Get-HealthScore $q
        Save-HealthScore $script:HealthScore
        Add-HistoryPoint $q 'Diagnostico' $script:HealthScore.Nota
        Write-Log ("Nota de saude: {0} ({1})" -f $script:HealthScore.Nota, $script:HealthScore.Faixa) 'Cyan'
    }
    $base = Get-LastOptimizationBaseline
    if ($base) {
        $script:SnapBefore = $base
        $script:SnapAfter = Get-PerfSnapshot
        $script:SnapTitle = 'Antes da ultima otimizacao x agora'
    }
    Show-FinalSummary
}

function Show-MainMenu {
    while ($true) {
        Show-Banner 'MENU PRINCIPAL'
        Write-Host ''
        Write-Host '  1. Diagnostico completo do servidor (somente leitura) + relatorio HTML'
        Write-Host '  2. Otimizacao - SIMULAR (mostra o que mudaria, nao altera nada)'
        Write-Host '  3. Otimizacao - APLICAR (seguro com usuarios conectados, com backup)' -ForegroundColor Green
        Write-Host '  4. Desktop heap / SessionViewSize / TSplus (vale apos reboot)'
        Write-Host '  5. Verificacao e reparo do Windows (DISM, SFC, CHKDSK, Windows Update, WMI, Spooler)'
        Write-Host '  6. Dominio: canal seguro, DNS, hora'
        Write-Host '  7. Logon lento ou travando (analise + coleta zip)'
        Write-Host '  8. Travamentos, tela azul e "e seguro reiniciar?"'
        Write-Host '  9. RDP: clipboard e redirecionamentos (diagnostico e liberacao)'
        Write-Host ' 10. Monitores em tempo real (rdpclip, memoria/vazamento, consumo por sessao)'
        Write-Host ' 11. Desfazer uma otimizacao (rollback)'
        Write-Host ' 12. Abrir pasta de logs e relatorios'
        Write-Host ' 13. Gerar pacote para suporte (zip com logs e relatorios)'
        Write-Host ' 14. Agendamento (limpeza + diagnostico de madrugada)'
        Write-Host ' 15. Perfis de usuario antigos/temporarios (listar e excluir)'
        Write-Host ' 16. Relatorio para o cliente (logo + nota de saude 0 a 100)'
        Write-Host ' 17. Alertas por Teams/e-mail e configuracao'
        Write-Host ' 18. Oracle e WinThor (TNS, porta, latencia, client 32/64 bits)'
        Write-Host ' 19. Antivirus: exclusoes sugeridas (Defender so com confirmacao)'
        Write-Host ' 20. Verificar atualizacao da suite'
        Write-Host ' 21. Gerenciador de sessoes (janela: logoff em lote, reset, processos por sessao)'
        Write-Host ' 22. ANALISE INTELIGENTE: encontra problemas, sugere e aplica o que voce aceitar' -ForegroundColor Green
        Write-Host '  Interface grafica: WTS_Suite_GUI.ps1' -ForegroundColor DarkGray
        Write-Host '  0. Sair'
        $o = Read-Host 'Opcao'
        # cada opcao gera seu proprio log/relatorio
        $script:stampLocal = Get-Date -Format 'yyyyMMdd_HHmmss'
        Set-Variable -Name stamp -Scope Script -Value $script:stampLocal
        Set-Variable -Name logFile -Scope Script -Value (Join-Path $logPath "WTS_Suite_$($script:stampLocal).log")
        Set-Variable -Name htmlFile -Scope Script -Value (Join-Path $logPath "WTS_Relatorio_$($script:stampLocal).html")
        Set-Variable -Name backupFileNew -Scope Script -Value (Join-Path $backupDir "Backup_$($script:stampLocal).json")
        Reset-RunState
        switch ($o) {
            '1' { Run-Diagnostics }
            '2' { Select-ProfileConsole; Run-Optimization -Simulate $true }
            '3' { Select-ProfileConsole; Run-Optimization -Simulate $false }
            '4' {
                $s = Read-Host '  S = simular, A = aplicar'
                if ($s -match '^[sS]') { Run-Heap -Simulate $true } elseif ($s -match '^[aA]') { Run-Heap -Simulate $false }
            }
            '5' {
                $script:RunTitle = 'Verificacao e reparo'
                Show-RepairMenu
                if ($script:Audit.Count -gt 0) { Show-FinalSummary }
            }
            '6'  { Show-DomainMenu; if ($script:Audit.Count -gt 0 -or $script:ChangeLog.Count -gt 0) { Show-FinalSummary } }
            '7'  { $script:RunTitle = 'Logon lento'; Show-Banner $script:RunTitle; Invoke-Module 'Diagnostico de logon' $true { Diag-SlowLogon }; Show-FinalSummary }
            '8'  { Show-CrashMenu; if ($script:Audit.Count -gt 0) { Show-FinalSummary } }
            '9'  {
                $script:RunTitle = 'RDP: clipboard e redirecionamentos'
                Show-Banner $script:RunTitle
                Repair-RdpRedirection
                Show-FinalSummary
            }
            '10' { Show-MonitorMenu }
            '11' { $script:RunTitle = 'Rollback'; Invoke-Rollback ''; Show-FinalSummary }
            '12' { Start-Process explorer.exe $logPath }
            '13' { $script:RunTitle = 'Pacote para suporte'; Show-Banner $script:RunTitle; Invoke-Module 'Pacote para suporte' $true { New-SupportPackage }; Show-FinalSummary }
            '14' { $script:RunTitle = 'Agendamento'; Show-ScheduleConsole; if ($script:Audit.Count -gt 0) { Show-FinalSummary } }
            '16' { Run-ClientReport }
            '17' { $script:RunTitle = 'Alertas'; Show-Banner $script:RunTitle; Show-AlertsConsole; Show-FinalSummary }
            '18' { $script:RunTitle = 'Oracle e WinThor'; Show-Banner $script:RunTitle; $script:DryRun = $true; Invoke-Module 'Oracle e WinThor' $true { Diag-OracleWinThor }; Show-FinalSummary }
            '19' { $script:RunTitle = 'Antivirus'; Show-Banner $script:RunTitle; Invoke-Module 'Antivirus' $true { Show-AvConsole }; Show-FinalSummary }
            '20' { $script:RunTitle = 'Atualizacao'; Show-Banner $script:RunTitle; Show-UpdateConsole; Show-FinalSummary }
            '21' { Start-SessionManager }
            '22' { Show-SmartConsole }
            '15' { $script:RunTitle = 'Perfis de usuario'; Show-Banner $script:RunTitle; Show-ProfileCleanupConsole; if ($script:Audit.Count -gt 0) { Show-FinalSummary } }
            '0' { return }
            default { Write-Host 'Opcao invalida.' -ForegroundColor Yellow }
        }
        Write-Host ''
        Read-Host 'ENTER para voltar ao menu' | Out-Null
    }
}

function Start-SessionManager {
    # Abre o Gerenciador de sessoes (WinForms) em processo proprio: o menu continua livre
    $p = Join-Path (Split-Path $SuitePath -Parent) 'WTS_Sessoes.ps1'
    if (-not (Test-Path -LiteralPath $p)) { Write-Host "  WTS_Sessoes.ps1 nao encontrado em $(Split-Path $SuitePath -Parent). Copie-o para a mesma pasta da suite." -ForegroundColor Yellow; return }
    Start-Process powershell.exe -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-STA', '-WindowStyle', 'Hidden', '-File', "`"$p`"")
    Write-Host '  Gerenciador de sessoes aberto em outra janela. Logoff e reset pedem confirmacao digitada; a sua sessao fica protegida.' -ForegroundColor Green
}

function Select-ProfileConsole {
    $p = Read-Host '  Perfil: L = Leve, P = Padrao (recomendado), M = Maximo, ENTER = usar as flags do topo do script'
    $name = switch -Regex ($p) { '^[lL]' { 'Leve' } '^[pP]' { 'Padrao' } '^[mM]' { 'Maximo' } default { '' } }
    if ($name) { Use-OptimizationProfile $name }
}

function Use-OptimizationProfile {
    param([string]$Name)
    $h = Get-OptimizationProfile $Name
    foreach ($k in $h.Keys) { if ($k -ne 'Descricao') { Set-Variable -Name $k -Value $h[$k] -Scope Script } }
    Write-Log "Perfil $Name : $($h.Descricao)" 'Cyan'
}

function Reset-RunState {
    $script:DryRun = $false
    $script:ModuleResults = New-Object System.Collections.ArrayList
    $script:ChangeLog     = New-Object System.Collections.ArrayList
    $script:Backup        = New-Object System.Collections.ArrayList
    $script:Audit         = [ordered]@{}
    $script:Recommend     = New-Object System.Collections.ArrayList
    $script:BackupWritten = $false
    $script:SnapBefore    = $null
    $script:SnapAfter     = $null
    $script:LastHtml      = ''
    $script:HealthScore   = $null
    $script:SmartResult   = $null
    $script:QuietLog      = $false
}

# ==============================================================================
# >>>>>>>>>>>>>>>>>>>>>>  CONFIGURACAO (arquivo, sem senha)  <<<<<<<<<<<<<<<<<<<<<<<
# ==============================================================================
# Fica em C:\ProgramData\WTS_Suite\WTS_Suite.config.json (acesso so Administradores
# e SYSTEM). Nenhuma senha fica no script nem no JSON: a senha do SMTP, se houver,
# fica em smtp.cred.json criptografada com DPAPI da maquina.
$script:ConfigDir  = Join-Path $env:ProgramData 'WTS_Suite'
$script:ConfigFile = Join-Path $script:ConfigDir 'WTS_Suite.config.json'
$script:SmtpCredFile = Join-Path $script:ConfigDir 'smtp.cred.json'
$script:HistoryDir = Join-Path $logPath 'WTS_Historico'
$script:HistoryFile = Join-Path $script:HistoryDir ("Historico_{0}.csv" -f $env:COMPUTERNAME)
$script:LastScoreFile = Join-Path $script:HistoryDir 'UltimaNota.json'
$script:AlertStateFile = Join-Path $script:ConfigDir 'alertas_estado.json'
$script:AlertTaskName = 'WTS Suite - Alertas'
$script:Inv = [Globalization.CultureInfo]::InvariantCulture

function Get-DefaultSuiteConfig {
    return [ordered]@{
        Empresa = [ordered]@{ Nome = 'Mais Dados'; Logo = ''; Contato = ''; Cliente = '' }
        Alertas = [ordered]@{
            Ativo = $false; IntervaloMin = 15; RepetirAposHoras = 4
            DiscoLivreMinPct = 15; DiscoLivreMinGB = 10; RamMaxPct = 92; CommitMaxPct = 90; CpuMaxPct = 90
            LatenciaDiscoMaxMs = 25; SessoesMax = 0; ServicosCriticos = @('TermService', 'Spooler', 'Winmgmt')
            Teams = [ordered]@{ WebhookUrl = '' }
            Email = [ordered]@{ Servidor = ''; Porta = 587; Ssl = $true; De = ''; Para = @(); UsarCredencial = $false }
        }
        Atualizacao = [ordered]@{ Origem = ''; ExigirAssinatura = $false; VerificarAoAbrir = $true }
        Oracle = [ordered]@{ Aliases = @(); LatenciaAlertaMs = 5; LatenciaCriticaMs = 20 }
    }
}

function ConvertTo-PlainHashtable {
    param($o)
    if ($null -eq $o) { return $null }
    if ($o -is [string] -or $o -is [ValueType]) { return $o }
    if ($o -is [System.Collections.IDictionary]) {
        $h = [ordered]@{}; foreach ($k in $o.Keys) { $h[$k] = ConvertTo-PlainHashtable $o[$k] }; return $h
    }
    if ($o -is [System.Management.Automation.PSCustomObject]) {
        $h = [ordered]@{}; foreach ($p in $o.PSObject.Properties) { $h[$p.Name] = ConvertTo-PlainHashtable $p.Value }; return $h
    }
    if ($o -is [System.Collections.IEnumerable] -and $o -isnot [string]) { return , @($o | ForEach-Object { ConvertTo-PlainHashtable $_ }) }
    return $o
}

function Merge-ConfigDefaults {
    param($Default, $Current)
    $out = [ordered]@{}
    foreach ($k in $Default.Keys) {
        $d = $Default[$k]
        $has = $Current -and $Current.Contains($k)
        if ($d -is [System.Collections.IDictionary]) {
            $out[$k] = Merge-ConfigDefaults $d $(if ($has -and $Current[$k] -is [System.Collections.IDictionary]) { $Current[$k] } else { $null })
        } elseif ($has -and $null -ne $Current[$k]) {
            $out[$k] = $Current[$k]
        } else { $out[$k] = $d }
    }
    return $out
}

function Get-SuiteConfig {
    $def = Get-DefaultSuiteConfig
    if (-not (Test-Path -LiteralPath $script:ConfigFile)) { return $def }
    try {
        $cur = ConvertTo-PlainHashtable (Get-Content -LiteralPath $script:ConfigFile -Raw -Encoding UTF8 | ConvertFrom-Json)
        return (Merge-ConfigDefaults $def $cur)
    } catch {
        Write-Log "  AVISO: configuracao invalida ($($_.Exception.Message)). Usando padroes." 'Yellow'
        return $def
    }
}

function Protect-SuiteFile {
    # Deixa o arquivo acessivel so para Administradores e SYSTEM
    param([string]$Path)
    try { & icacls.exe $Path /inheritance:r /grant:r '*S-1-5-32-544:F' '*S-1-5-18:F' 2>&1 | Out-Null } catch { }
}

function Protect-SuiteFolder {
    # A pasta e executada como SYSTEM pelas tarefas: dono = Administradores e so Administradores/SYSTEM com acesso.
    # Evita que um usuario comum do RDS crie ou troque o script antes (escalada de privilegio).
    param([string]$Path)
    try {
        & icacls.exe $Path /setowner '*S-1-5-32-544' /T /C 2>&1 | Out-Null
        & icacls.exe $Path /inheritance:r /grant:r '*S-1-5-32-544:(OI)(CI)F' '*S-1-5-18:(OI)(CI)F' /T /C 2>&1 | Out-Null
    } catch { Write-Log "  AVISO: nao foi possivel restringir $Path : $($_.Exception.Message)" 'Yellow' }
}

function Save-SuiteConfig {
    param($Config)
    if (-not (Test-Path -LiteralPath $script:ConfigDir)) { New-Item -ItemType Directory -Path $script:ConfigDir -Force | Out-Null }
    Protect-SuiteFolder $script:ConfigDir
    $json = ConvertTo-Json -InputObject $Config -Depth 8
    if ($json -match '(?i)"(senha|password|pwd)"\s*:') { throw 'A configuracao nao pode conter senha. Use "Salvar credencial SMTP".' }
    Set-Content -LiteralPath $script:ConfigFile -Value $json -Encoding UTF8
    Protect-SuiteFile $script:ConfigFile
    Write-Log "Configuracao salva em $($script:ConfigFile) (acesso: Administradores e SYSTEM)" 'Green'
}

function Initialize-SuiteConfigFile {
    if (-not (Test-Path -LiteralPath $script:ConfigFile)) { Save-SuiteConfig (Get-DefaultSuiteConfig) }
    return $script:ConfigFile
}

function Save-SmtpCredential {
    param([System.Management.Automation.PSCredential]$Credential)
    if (-not $Credential) { Write-Log 'Nenhuma credencial informada.' 'Yellow'; return }
    Add-Type -AssemblyName System.Security
    $plain = [Text.Encoding]::UTF8.GetBytes($Credential.GetNetworkCredential().Password)
    $ent = [Text.Encoding]::UTF8.GetBytes('WTS_Suite_SMTP')
    $enc = [Security.Cryptography.ProtectedData]::Protect($plain, $ent, 'LocalMachine')
    [Array]::Clear($plain, 0, $plain.Length)
    if (-not (Test-Path -LiteralPath $script:ConfigDir)) { New-Item -ItemType Directory -Path $script:ConfigDir -Force | Out-Null }
    $obj = [ordered]@{ Usuario = $Credential.UserName; Protegido = [Convert]::ToBase64String($enc); Info = 'DPAPI LocalMachine. So este servidor decifra.' }
    Set-Content -LiteralPath $script:SmtpCredFile -Value (ConvertTo-Json $obj) -Encoding UTF8
    Protect-SuiteFile $script:SmtpCredFile
    Add-Audit 'Alertas' 'Credencial SMTP' 'OK' "Salva criptografada (DPAPI da maquina) para $($Credential.UserName)"
}

function Get-SmtpCredential {
    if (-not (Test-Path -LiteralPath $script:SmtpCredFile)) { return $null }
    Add-Type -AssemblyName System.Security
    $o = Get-Content -LiteralPath $script:SmtpCredFile -Raw -Encoding UTF8 | ConvertFrom-Json
    $bytes = [Security.Cryptography.ProtectedData]::Unprotect([Convert]::FromBase64String($o.Protegido), [Text.Encoding]::UTF8.GetBytes('WTS_Suite_SMTP'), 'LocalMachine')
    $ss = New-Object System.Security.SecureString
    foreach ($ch in [Text.Encoding]::UTF8.GetString($bytes).ToCharArray()) { $ss.AppendChar($ch) }
    [Array]::Clear($bytes, 0, $bytes.Length)
    $ss.MakeReadOnly()
    return (New-Object System.Management.Automation.PSCredential($o.Usuario, $ss))
}

function Copy-SuiteToProgramData {
    if (-not $SuitePath -or -not (Test-Path -LiteralPath $SuitePath)) { throw 'Caminho do WTS_Suite.ps1 nao identificado.' }
    $dest = $script:ConfigDir
    New-Item -ItemType Directory -Path $dest -Force | Out-Null
    Protect-SuiteFolder $dest
    $target = Join-Path $dest 'WTS_Suite.ps1'
    if ($SuitePath -ne $target) { Copy-Item -LiteralPath $SuitePath -Destination $target -Force }
    Protect-SuiteFolder $dest
    return $target
}

# ==============================================================================
# >>>>>>>>>>>>>>>>>>>>>>>>>>  HISTORICO E TENDENCIA  <<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<
# ==============================================================================
function Format-Inv { param($v, [int]$Dec = 1) if ($null -eq $v -or "$v" -eq '') { return '' } return ([Math]::Round([double]$v, $Dec)).ToString($script:Inv) }

function Get-QuickMetrics {
    # Coleta rapida (2 s), usada por alertas e historico
    $cpu = @()
    for ($i = 0; $i -lt 3; $i++) { $cpu += (Get-CimInstance Win32_Processor -ErrorAction SilentlyContinue | Measure-Object LoadPercentage -Average).Average; Start-Sleep -Milliseconds 600 }
    $os = Get-CimInstance Win32_OperatingSystem -ErrorAction SilentlyContinue
    $mem = Get-CimInstance Win32_PerfFormattedData_PerfOS_Memory -ErrorAction SilentlyContinue
    $dk = Get-CimInstance Win32_PerfFormattedData_PerfDisk_PhysicalDisk -ErrorAction SilentlyContinue | Where-Object { $_.Name -eq '_Total' } | Select-Object -First 1
    $disks = @(Get-CimInstance Win32_LogicalDisk -Filter 'DriveType=3' -ErrorAction SilentlyContinue | Where-Object { $_.Size -gt 0 })
    $sys = $disks | Where-Object { $_.DeviceID -eq $env:SystemDrive } | Select-Object -First 1
    $procs = @(Get-Process -ErrorAction SilentlyContinue)
    $s = Get-SessionSummary
    return [pscustomobject]@{
        Data = Get-Date
        CPU = [Math]::Round(($cpu | Measure-Object -Average).Average, 1)
        RAM = if ($os) { [Math]::Round((1 - $os.FreePhysicalMemory / $os.TotalVisibleMemorySize) * 100, 1) } else { $null }
        RamTotalGB = if ($os) { [Math]::Round($os.TotalVisibleMemorySize / 1MB, 1) } else { $null }
        Commit = if ($mem -and $mem.CommitLimit) { [Math]::Round($mem.CommittedBytes / $mem.CommitLimit * 100, 1) } else { $null }
        LatenciaMs = if ($dk) { [Math]::Round($dk.AvgDisksecPerTransfer * 1000, 1) } else { $null }
        DiscoLivrePct = if ($sys) { [Math]::Round($sys.FreeSpace / $sys.Size * 100, 1) } else { $null }
        DiscoLivreGB = if ($sys) { [Math]::Round($sys.FreeSpace / 1GB, 1) } else { $null }
        Discos = @($disks | ForEach-Object { [pscustomobject]@{ Unidade = $_.DeviceID; LivrePct = [Math]::Round($_.FreeSpace / $_.Size * 100, 1); LivreGB = [Math]::Round($_.FreeSpace / 1GB, 1) } })
        Sessoes = $s.Total; SessoesAtivas = $s.Active; SessoesDesc = $s.Disconnected
        Processos = $procs.Count; Handles = ($procs | Measure-Object HandleCount -Sum).Sum
        UptimeDias = if ($os) { [Math]::Round(((Get-Date) - $os.LastBootUpTime).TotalDays, 1) } else { $null }
    }
}

function Add-HistoryPoint {
    param($Metrics, [string]$Origem, $Nota = $null)
    try {
        if (-not (Test-Path -LiteralPath $script:HistoryDir)) { New-Item -ItemType Directory -Path $script:HistoryDir -Force | Out-Null }
        $m = $Metrics
        $line = @($m.Data.ToString('yyyy-MM-dd HH:mm'), $Origem, (Format-Inv $m.CPU), (Format-Inv $m.RAM), (Format-Inv $m.Commit), (Format-Inv $m.DiscoLivrePct),
                  (Format-Inv $m.DiscoLivreGB), (Format-Inv $m.LatenciaMs), $m.Sessoes, $m.Processos, $m.Handles, $(if ($null -ne $Nota) { $Nota } else { '' })) -join ';'
        if (-not (Test-Path -LiteralPath $script:HistoryFile)) {
            Set-Content -LiteralPath $script:HistoryFile -Value 'Data;Origem;CPU;RAM;Commit;DiscoLivrePct;DiscoLivreGB;LatenciaMs;Sessoes;Processos;Handles;Nota' -Encoding UTF8
        }
        Add-Content -LiteralPath $script:HistoryFile -Value $line -Encoding UTF8
        # Retencao: ~300 dias com uma coleta a cada 15 min (corta para ~3 MB, abaixo do gatilho de 4 MB)
        if ((Get-Item -LiteralPath $script:HistoryFile).Length -gt 4MB) {
            $all = Get-Content -LiteralPath $script:HistoryFile -Encoding UTF8
            Set-Content -LiteralPath $script:HistoryFile -Value (@($all[0]) + @($all | Select-Object -Skip 1 | Select-Object -Last 30000)) -Encoding UTF8
        }
    } catch { Write-Log "  AVISO: historico nao gravado: $($_.Exception.Message)" 'Yellow' }
}

function Get-SuiteHistory {
    param([int]$Days = 30)
    if (-not (Test-Path -LiteralPath $script:HistoryFile)) { return @() }
    $limit = (Get-Date).AddDays(-$Days)
    $rows = @()
    foreach ($r in (Import-Csv -LiteralPath $script:HistoryFile -Delimiter ';' -Encoding UTF8)) {
        $d = [datetime]::MinValue
        if (-not [datetime]::TryParseExact($r.Data, 'yyyy-MM-dd HH:mm', $script:Inv, 'None', [ref]$d)) { continue }
        if ($d -lt $limit) { continue }
        $o = [ordered]@{ Data = $d; Origem = $r.Origem }
        foreach ($f in 'CPU', 'RAM', 'Commit', 'DiscoLivrePct', 'DiscoLivreGB', 'LatenciaMs', 'Sessoes', 'Processos', 'Handles', 'Nota') {
            $v = 0.0
            $o[$f] = if ([double]::TryParse([string]$r.$f, [Globalization.NumberStyles]::Float, $script:Inv, [ref]$v)) { $v } else { $null }
        }
        $rows += [pscustomobject]$o
    }
    return $rows
}

function Get-TrendSvg {
    # Grafico de linha simples (uma serie), SVG inline. Ponto com tooltip nativo (<title>).
    param($Rows, [string]$Field, [string]$Title, [string]$Unit = '', $Threshold = $null, [string]$ThresholdLabel = '',
          [double]$FixedMax = 0, [switch]$Light)
    $pts = @($Rows | Where-Object { $null -ne $_.$Field })
    if ($pts.Count -lt 2) { return '' }
    $W = 420; $H = 170; $L = 40; $R = 12; $T = 34; $B = 26
    $pw = $W - $L - $R; $ph = $H - $T - $B
    $vals = @($pts | ForEach-Object { [double]$_.$Field })
    $max = if ($FixedMax -gt 0) { $FixedMax } else { [Math]::Max(1, [Math]::Ceiling(($vals | Measure-Object -Maximum).Maximum * 1.15)) }
    if ($null -ne $Threshold -and $FixedMax -le 0) { $max = [Math]::Max($max, [Math]::Ceiling([double]$Threshold * 1.15)) }
    $t0 = $pts[0].Data.Ticks; $t1 = $pts[-1].Data.Ticks; $span = [Math]::Max([double]1, [double]($t1 - $t0))
    $ink = if ($Light) { '#1f2328' } else { '#e6edf3' }; $muted = if ($Light) { '#59636e' } else { '#8b949e' }
    $grid = if ($Light) { '#e5e7eb' } else { '#21262d' }; $line = if ($Light) { '#1D63D6' } else { '#58a6ff' }
    $warn = if ($Light) { '#b45309' } else { '#d29922' }; $bg = if ($Light) { '#ffffff' } else { '#161b22' }
    $sb = New-Object System.Text.StringBuilder
    $last = $vals[-1]
    [void]$sb.Append("<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 $W $H' width='$W' height='$H' role='img' aria-label='$(HtmlEnc $Title)' style='background:$bg;border-radius:8px'>")
    [void]$sb.Append("<text x='$L' y='18' font-size='13' font-weight='600' fill='$ink'>$(HtmlEnc $Title)</text>")
    [void]$sb.Append("<text x='$($W - $R)' y='18' font-size='12' fill='$muted' text-anchor='end'>atual: $(HtmlEnc ((Format-Inv $last) + $Unit))</text>")
    foreach ($f in 0, 0.5, 1) {
        $y = [Math]::Round($T + $ph - $f * $ph, 1); $lab = Format-Inv ($max * $f) 0
        [void]$sb.Append("<line x1='$L' x2='$($W - $R)' y1='$y' y2='$y' stroke='$grid' stroke-width='1'/><text x='$($L - 6)' y='$($y + 4)' font-size='10' fill='$muted' text-anchor='end'>$lab</text>")
    }
    if ($null -ne $Threshold) {
        $ty = [Math]::Round($T + $ph - [Math]::Min([double]1, [double]$Threshold / $max) * $ph, 1)
        [void]$sb.Append("<line x1='$L' x2='$($W - $R)' y1='$ty' y2='$ty' stroke='$warn' stroke-width='1' stroke-dasharray='4 3'/>")
        [void]$sb.Append("<text x='$($W - $R)' y='$($ty - 4)' font-size='10' fill='$muted' text-anchor='end'>$(HtmlEnc $ThresholdLabel)</text>")
    }
    $coords = New-Object System.Collections.ArrayList
    $dots = New-Object System.Text.StringBuilder
    for ($i = 0; $i -lt $pts.Count; $i++) {
        $x = [Math]::Round($L + ($pts[$i].Data.Ticks - $t0) / $span * $pw, 1)
        $y = [Math]::Round($T + $ph - [Math]::Min([double]1, [double]($vals[$i] / $max)) * $ph, 1)
        [void]$coords.Add(("{0},{1}" -f $x.ToString($script:Inv), $y.ToString($script:Inv)))
        if ($pts.Count -le 120 -or $i % [Math]::Ceiling($pts.Count / 120) -eq 0 -or $i -eq $pts.Count - 1) {
            [void]$dots.Append("<circle cx='$($x.ToString($script:Inv))' cy='$($y.ToString($script:Inv))' r='6' fill='transparent'><title>$($pts[$i].Data.ToString('dd/MM HH:mm')): $(Format-Inv $vals[$i])$Unit</title></circle>")
        }
    }
    [void]$sb.Append("<polyline fill='none' stroke='$line' stroke-width='2' stroke-linejoin='round' stroke-linecap='round' points='$($coords -join ' ')'/>")
    $lx = $coords[-1].Split(',')
    [void]$sb.Append("<circle cx='$($lx[0])' cy='$($lx[1])' r='4' fill='$line' stroke='$bg' stroke-width='2'/>")
    [void]$sb.Append($dots.ToString())
    [void]$sb.Append("<text x='$L' y='$($H - 8)' font-size='10' fill='$muted'>$($pts[0].Data.ToString('dd/MM'))</text><text x='$($W - $R)' y='$($H - 8)' font-size='10' fill='$muted' text-anchor='end'>$($pts[-1].Data.ToString('dd/MM HH:mm'))</text>")
    [void]$sb.Append('</svg>')
    return $sb.ToString()
}

function Get-TrendCharts {
    param($Rows, [switch]$Light)
    $c = Get-SuiteConfig
    $a = $c.Alertas
    $out = @(
        (Get-TrendSvg $Rows 'CPU' 'CPU (%)' '%' $a.CpuMaxPct "limite $($a.CpuMaxPct)%" 100 -Light:$Light),
        (Get-TrendSvg $Rows 'RAM' 'Memoria em uso (%)' '%' $a.RamMaxPct "limite $($a.RamMaxPct)%" 100 -Light:$Light),
        (Get-TrendSvg $Rows 'Commit' 'Commit / memoria virtual (%)' '%' $a.CommitMaxPct "limite $($a.CommitMaxPct)%" 100 -Light:$Light),
        (Get-TrendSvg $Rows 'DiscoLivrePct' "Disco $env:SystemDrive livre (%)" '%' $a.DiscoLivreMinPct "minimo $($a.DiscoLivreMinPct)%" 100 -Light:$Light),
        (Get-TrendSvg $Rows 'LatenciaMs' 'Latencia de disco (ms)' ' ms' $a.LatenciaDiscoMaxMs "limite $($a.LatenciaDiscoMaxMs) ms" -Light:$Light),
        (Get-TrendSvg $Rows 'Sessoes' 'Sessoes RDP' '' $(if ($a.SessoesMax -gt 0) { $a.SessoesMax } else { $null }) 'limite' -Light:$Light)
    ) | Where-Object { $_ }
    return @($out)
}

function Get-HistoryHtml {
    param([int]$Days = 30)
    $rows = Get-SuiteHistory $Days
    if ($rows.Count -lt 2) { return '' }
    $charts = Get-TrendCharts $rows
    if ($charts.Count -eq 0) { return '' }
    return "<h2>Tendencia dos ultimos $Days dias ($($rows.Count) coletas)</h2><div style='display:flex;flex-wrap:wrap;gap:12px'>" + ($charts -join '') + "</div><p style='color:#8b949e;font-size:12px'>Passe o mouse sobre a linha para ver cada coleta. Linha tracejada = limite configurado dos alertas. Dados: $(HtmlEnc $script:HistoryFile)</p>"
}

# ==============================================================================
# >>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>  NOTA DE SAUDE  <<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<
# ==============================================================================
function Get-HealthScore {
    param($Metrics)
    $pen = New-Object System.Collections.ArrayList
    $crit = 0; $warn = 0
    foreach ($sec in $script:Audit.Keys) {
        foreach ($a in $script:Audit[$sec]) {
            if ($a.Status -eq 'CRITICO') { $crit++ } elseif ($a.Status -eq 'ALERTA') { $warn++ }
        }
    }
    if ($crit -gt 0) { [void]$pen.Add([pscustomobject]@{ Motivo = "$crit item(ns) critico(s) no diagnostico"; Pontos = [Math]::Min(40, 8 * $crit) }) }
    if ($warn -gt 0) { [void]$pen.Add([pscustomobject]@{ Motivo = "$warn alerta(s) no diagnostico"; Pontos = [Math]::Min(25, 2 * $warn) }) }
    $m = $Metrics
    if ($m) {
        if ($m.RAM -ge 92) { [void]$pen.Add([pscustomobject]@{ Motivo = "Memoria em uso $($m.RAM)%"; Pontos = 10 }) } elseif ($m.RAM -ge 85) { [void]$pen.Add([pscustomobject]@{ Motivo = "Memoria em uso $($m.RAM)%"; Pontos = 5 }) }
        if ($m.Commit -ge 90) { [void]$pen.Add([pscustomobject]@{ Motivo = "Commit $($m.Commit)%"; Pontos = 10 }) } elseif ($m.Commit -ge 80) { [void]$pen.Add([pscustomobject]@{ Motivo = "Commit $($m.Commit)%"; Pontos = 4 }) }
        if ($null -ne $m.DiscoLivrePct) {
            if ($m.DiscoLivrePct -lt 10) { [void]$pen.Add([pscustomobject]@{ Motivo = "Disco do sistema com $($m.DiscoLivrePct)% livre"; Pontos = 10 }) } elseif ($m.DiscoLivrePct -lt 15) { [void]$pen.Add([pscustomobject]@{ Motivo = "Disco do sistema com $($m.DiscoLivrePct)% livre"; Pontos = 5 }) }
        }
        if ($m.LatenciaMs -ge 25) { [void]$pen.Add([pscustomobject]@{ Motivo = "Latencia de disco $($m.LatenciaMs) ms"; Pontos = 8 }) } elseif ($m.LatenciaMs -ge 15) { [void]$pen.Add([pscustomobject]@{ Motivo = "Latencia de disco $($m.LatenciaMs) ms"; Pontos = 4 }) }
        if ($m.CPU -ge 85) { [void]$pen.Add([pscustomobject]@{ Motivo = "CPU media $($m.CPU)% na coleta"; Pontos = 8 }) } elseif ($m.CPU -ge 70) { [void]$pen.Add([pscustomobject]@{ Motivo = "CPU media $($m.CPU)% na coleta"; Pontos = 4 }) }
        if ($m.UptimeDias -ge 45) { [void]$pen.Add([pscustomobject]@{ Motivo = "Ligado ha $($m.UptimeDias) dias sem reboot"; Pontos = 3 }) }
    }
    $total = ($pen | Measure-Object Pontos -Sum).Sum
    $score = [int][Math]::Max(0, [Math]::Min(100, 100 - $total))
    $faixa = if ($score -ge 90) { 'Excelente' } elseif ($score -ge 75) { 'Bom' } elseif ($score -ge 55) { 'Atencao' } else { 'Critico' }
    return [pscustomobject]@{ Nota = $score; Faixa = $faixa; Penalidades = @($pen); Criticos = $crit; Alertas = $warn; Data = Get-Date }
}

function Save-HealthScore {
    param($Score)
    try {
        if (-not (Test-Path -LiteralPath $script:HistoryDir)) { New-Item -ItemType Directory -Path $script:HistoryDir -Force | Out-Null }
        $o = [ordered]@{ Nota = $Score.Nota; Faixa = $Score.Faixa; Data = $Score.Data.ToString('dd/MM/yyyy HH:mm'); Criticos = $Score.Criticos; Alertas = $Score.Alertas }
        Set-Content -LiteralPath $script:LastScoreFile -Value (ConvertTo-Json $o) -Encoding UTF8
    } catch { }
}

function Get-ScoreHtml {
    param($Score)
    if (-not $Score) { return '' }
    $col = switch ($Score.Faixa) { 'Excelente' { '#3fb950' } 'Bom' { '#3fb950' } 'Atencao' { '#d29922' } default { '#f85149' } }
    $list = if ($Score.Penalidades.Count -gt 0) { '<ul>' + (($Score.Penalidades | ForEach-Object { "<li>-$($_.Pontos): $(HtmlEnc $_.Motivo)</li>" }) -join '') + '</ul>' } else { '<p>Nenhum ponto descontado.</p>' }
    return "<div class='box' style='display:flex;gap:24px;align-items:center'><div style='font-size:46px;font-weight:700;color:$col'>$($Score.Nota)</div><div><b style='color:$col'>Nota de saude: $($Score.Faixa)</b> (0 a 100)$list</div></div>"
}

# ==============================================================================
# >>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>>  ALERTAS  <<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<
# ==============================================================================
function Enable-Tls12 {
    try { [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12 } catch { }
}

function Send-TeamsAlert {
    param([string]$Url, [string]$Title, [string[]]$Lines, [string]$Level = 'warning')
    Enable-Tls12
    $color = switch ($Level) { 'critical' { 'Attention' } 'ok' { 'Good' } default { 'Warning' } }
    $body = @(
        @{ type = 'TextBlock'; text = $Title; weight = 'Bolder'; size = 'Medium'; color = $color; wrap = $true },
        @{ type = 'TextBlock'; text = ("Servidor {0} - {1}" -f $env:COMPUTERNAME, (Get-Date -Format 'dd/MM/yyyy HH:mm')); isSubtle = $true; spacing = 'None'; wrap = $true }
    )
    foreach ($l in $Lines) { $body += @{ type = 'TextBlock'; text = "- $l"; wrap = $true; spacing = 'Small' } }
    $payload = @{
        type = 'message'
        attachments = @(@{
            contentType = 'application/vnd.microsoft.card.adaptive'; contentUrl = $null
            content = @{ '$schema' = 'http://adaptivecards.io/schemas/adaptive-card.json'; type = 'AdaptiveCard'; version = '1.4'; body = $body }
        })
    }
    $json = ConvertTo-Json -InputObject $payload -Depth 10
    $req = @{ Uri = $Url; Method = 'Post'; ContentType = 'application/json; charset=utf-8'; Body = [Text.Encoding]::UTF8.GetBytes($json); TimeoutSec = 30 }
    if (-not $script:LegacyPS) { $req.UseBasicParsing = $true }
    Invoke-RestMethod @req | Out-Null
}

function Send-EmailAlert {
    param($EmailCfg, [string]$Title, [string[]]$Lines)
    Enable-Tls12
    $to = @($EmailCfg.Para | Where-Object { $_ })
    if (-not $EmailCfg.Servidor -or -not $EmailCfg.De -or $to.Count -eq 0) { throw 'E-mail incompleto: preencha servidor, remetente e destinatarios.' }
    $msg = New-Object System.Net.Mail.MailMessage
    $msg.From = $EmailCfg.De
    foreach ($t in $to) { $msg.To.Add($t) }
    $msg.Subject = "[WTS Suite] $env:COMPUTERNAME - $Title"
    $msg.BodyEncoding = [Text.Encoding]::UTF8; $msg.SubjectEncoding = [Text.Encoding]::UTF8
    $msg.Body = ("Servidor: {0}`r`nData: {1}`r`n`r`n{2}`r`n`r`n-- WTS Suite" -f $env:COMPUTERNAME, (Get-Date -Format 'dd/MM/yyyy HH:mm'), (($Lines | ForEach-Object { "- $_" }) -join "`r`n"))
    $cli = New-Object System.Net.Mail.SmtpClient($EmailCfg.Servidor, [int]$EmailCfg.Porta)
    $cli.EnableSsl = [bool]$EmailCfg.Ssl
    $cli.Timeout = 30000
    if ($EmailCfg.UsarCredencial) {
        $cred = Get-SmtpCredential
        if (-not $cred) { throw 'UsarCredencial ligado, mas nenhuma credencial SMTP foi salva.' }
        $cli.Credentials = $cred.GetNetworkCredential()
    } else { $cli.UseDefaultCredentials = $false }
    try { $cli.Send($msg) } finally { $msg.Dispose(); $cli.Dispose() }
}

function Send-SuiteNotification {
    param([string]$Title, [string[]]$Lines, [string]$Level = 'warning')
    $c = Get-SuiteConfig
    $sent = @()
    if ($c.Alertas.Teams.WebhookUrl) {
        try { Send-TeamsAlert $c.Alertas.Teams.WebhookUrl $Title $Lines $Level; $sent += 'Teams' } catch { Write-Log "  Falha no Teams: $($_.Exception.Message)" 'Red' }
    }
    if ($c.Alertas.Email.Servidor) {
        try { Send-EmailAlert $c.Alertas.Email $Title $Lines; $sent += 'E-mail' } catch { Write-Log "  Falha no e-mail: $($_.Exception.Message)" 'Red' }
    }
    if ($sent.Count -eq 0) { Write-Log '  Nenhum canal de alerta funcionou ou esta configurado (Teams ou e-mail).' 'Yellow' }
    return $sent
}

function Get-AlertConditions {
    param($Metrics)
    $c = (Get-SuiteConfig).Alertas
    $m = $Metrics
    $list = New-Object System.Collections.ArrayList
    if ($m.CPU -ge $c.CpuMaxPct) { [void]$list.Add([pscustomobject]@{ Key = 'cpu'; Level = 'warning'; Text = "CPU em $($m.CPU)% (limite $($c.CpuMaxPct)%)" }) }
    if ($m.RAM -ge $c.RamMaxPct) { [void]$list.Add([pscustomobject]@{ Key = 'ram'; Level = 'warning'; Text = "Memoria em uso $($m.RAM)% (limite $($c.RamMaxPct)%)" }) }
    if ($m.Commit -ge $c.CommitMaxPct) { [void]$list.Add([pscustomobject]@{ Key = 'commit'; Level = 'critical'; Text = "Commit em $($m.Commit)% (limite $($c.CommitMaxPct)%): programas podem comecar a falhar" }) }
    if ($m.LatenciaMs -ge $c.LatenciaDiscoMaxMs) { [void]$list.Add([pscustomobject]@{ Key = 'lat'; Level = 'warning'; Text = "Latencia de disco $($m.LatenciaMs) ms (limite $($c.LatenciaDiscoMaxMs) ms)" }) }
    foreach ($d in $m.Discos) {
        if ($d.LivrePct -lt $c.DiscoLivreMinPct -or $d.LivreGB -lt $c.DiscoLivreMinGB) {
            $lvl = if ($d.LivrePct -lt 5 -or $d.LivreGB -lt 2) { 'critical' } else { 'warning' }
            [void]$list.Add([pscustomobject]@{ Key = "disk_$($d.Unidade)"; Level = $lvl; Text = "Disco $($d.Unidade) com $($d.LivreGB) GB livres ($($d.LivrePct)%)" })
        }
    }
    if ($c.SessoesMax -gt 0 -and $m.Sessoes -ge $c.SessoesMax) { [void]$list.Add([pscustomobject]@{ Key = 'sess'; Level = 'warning'; Text = "$($m.Sessoes) sessoes (limite $($c.SessoesMax))" }) }
    foreach ($sn in @($c.ServicosCriticos)) {
        $s = Get-Service -Name $sn -ErrorAction SilentlyContinue
        # Le do registro: a propriedade StartType do Get-Service vem vazia no Server 2012
        $si = Get-SvcStartInfo $sn
        if ($s -and $s.Status -ne 'Running' -and -not ($si -and $si.Start -eq 4)) { [void]$list.Add([pscustomobject]@{ Key = "svc_$sn"; Level = 'critical'; Text = "Servico $($s.DisplayName) ($sn) esta $($s.Status)" }) }
    }
    return @($list)
}

function Run-Alerts {
    # Execucao silenciosa (tarefa a cada X min): coleta, grava historico e avisa so o que mudou
    param([switch]$Test)
    $script:CurrentModule = 'Alertas'
    $cfg = Get-SuiteConfig
    $m = Get-QuickMetrics
    Add-HistoryPoint $m 'Alertas'
    if ($Test) {
        $lines = @("Teste de alerta da WTS Suite.", "CPU $($m.CPU)% | RAM $($m.RAM)% | Commit $($m.Commit)% | Disco $env:SystemDrive $($m.DiscoLivreGB) GB livres | $($m.Sessoes) sessoes")
        $sent = Send-SuiteNotification 'Teste de alerta' $lines 'ok'
        $st = if ($sent.Count -gt 0) { 'OK' } else { 'ALERTA' }
        Add-Audit 'Alertas' 'Teste de envio' $st $(if ($sent.Count -gt 0) { "Enviado por: $($sent -join ', ')" } else { 'Nada enviado. Confira a configuracao e o log.' })
        return
    }
    if (-not $cfg.Alertas.Ativo) { Write-Log 'Alertas desligados na configuracao (Alertas.Ativo = false). So o historico foi gravado.' 'DarkGray'; return }
    $state = @{}
    if (Test-Path -LiteralPath $script:AlertStateFile) { try { $state = ConvertTo-PlainHashtable (Get-Content -LiteralPath $script:AlertStateFile -Raw | ConvertFrom-Json) } catch { $state = @{} } }
    if (-not $state) { $state = @{} }
    $now = Get-Date
    $cond = Get-AlertConditions $m
    $toSend = @(); $newState = [ordered]@{}
    foreach ($c in $cond) {
        $prev = $null
        if ($state.Contains($c.Key)) { try { $prev = [datetime]::ParseExact([string]$state[$c.Key], 's', $script:Inv) } catch { } }
        if (-not $prev -or ($now - $prev).TotalHours -ge [double]$cfg.Alertas.RepetirAposHoras) { $toSend += $c; $newState[$c.Key] = $now.ToString('s') }
        else { $newState[$c.Key] = $state[$c.Key] }
    }
    $resolved = @($state.Keys | Where-Object { -not ($cond.Key -contains $_) })
    if ($toSend.Count -gt 0) {
        $lvl = if ($toSend | Where-Object { $_.Level -eq 'critical' }) { 'critical' } else { 'warning' }
        $sent = Send-SuiteNotification ("{0} alerta(s)" -f $toSend.Count) @($toSend | ForEach-Object { $_.Text }) $lvl
        Write-Log ("Alertas enviados ({0}): {1}" -f ($sent -join ', '), (($toSend | ForEach-Object { $_.Text }) -join ' | ')) 'Yellow'
    }
    if ($resolved.Count -gt 0) {
        $names = $resolved | ForEach-Object { $_ -replace '^disk_', 'Disco ' -replace '^svc_', 'Servico ' -replace '^cpu$', 'CPU' -replace '^ram$', 'Memoria' -replace '^commit$', 'Commit' -replace '^lat$', 'Latencia de disco' -replace '^sess$', 'Sessoes' }
        [void](Send-SuiteNotification 'Normalizado' @($names | ForEach-Object { "$_ voltou ao normal" }) 'ok')
    }
    if (-not (Test-Path -LiteralPath $script:ConfigDir)) { New-Item -ItemType Directory -Path $script:ConfigDir -Force | Out-Null }
    Set-Content -LiteralPath $script:AlertStateFile -Value (ConvertTo-Json $newState) -Encoding UTF8
    if ($cond.Count -eq 0) { Write-Log 'Alertas: tudo dentro dos limites.' 'Green' }
}

function Install-AlertSchedule {
    $cfg = Get-SuiteConfig
    $target = Copy-SuiteToProgramData
    $min = [Math]::Max(5, [int]$cfg.Alertas.IntervaloMin)
    $arg = "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$target`" -Acao Alertas"
    $trigger = New-ScheduledTaskTrigger -Once -At ((Get-Date).AddMinutes(2)) -RepetitionInterval (New-TimeSpan -Minutes $min) -RepetitionDuration ([TimeSpan]::FromDays(3650))
    $action = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument $arg
    $principal = New-ScheduledTaskPrincipal -UserId 'SYSTEM' -LogonType ServiceAccount -RunLevel Highest
    $settings = New-ScheduledTaskSettingsSet -ExecutionTimeLimit (New-TimeSpan -Minutes 5) -StartWhenAvailable -MultipleInstances IgnoreNew -Priority 7
    Register-ScheduledTask -TaskName $script:AlertTaskName -TaskPath $script:ScheduleTaskPath -Action $action -Trigger $trigger -Principal $principal -Settings $settings -Description 'WTS Suite: coleta metricas para o historico e envia alertas (Teams/e-mail). Somente leitura.' -Force | Out-Null
    $st = if ($cfg.Alertas.Ativo) { 'OK' } else { 'ALERTA' }
    Add-Audit 'Alertas' 'Tarefa de alertas' $st ("A cada {0} min como SYSTEM. {1}" -f $min, $(if ($cfg.Alertas.Ativo) { 'Envio ligado.' } else { 'Envio DESLIGADO na configuracao: so grava o historico.' }))
}

function Remove-AlertSchedule {
    $t = Get-ScheduledTask -TaskName $script:AlertTaskName -TaskPath $script:ScheduleTaskPath -ErrorAction SilentlyContinue
    if ($t) { Unregister-ScheduledTask -TaskName $script:AlertTaskName -TaskPath $script:ScheduleTaskPath -Confirm:$false; Add-Audit 'Alertas' 'Tarefa de alertas' 'OK' 'Removida' }
    else { Add-Audit 'Alertas' 'Tarefa de alertas' 'INFO' 'Nao existia' }
}

function Show-AlertStatus {
    $c = Get-SuiteConfig
    $a = $c.Alertas
    Add-Audit 'Alertas' 'Envio' $(if ($a.Ativo) { 'OK' } else { 'INFO' }) $(if ($a.Ativo) { 'Ligado' } else { 'Desligado (Alertas.Ativo = false)' })
    Add-Audit 'Alertas' 'Teams' 'INFO' $(if ($a.Teams.WebhookUrl) { 'Webhook configurado' } else { 'Nao configurado' })
    Add-Audit 'Alertas' 'E-mail' 'INFO' $(if ($a.Email.Servidor) { "$($a.Email.Servidor):$($a.Email.Porta) para $(@($a.Email.Para) -join ', ')" + $(if ($a.Email.UsarCredencial) { ' (com credencial salva)' } else { '' }) } else { 'Nao configurado' })
    Add-Audit 'Alertas' 'Limites' 'INFO' ("CPU {0}% | RAM {1}% | Commit {2}% | Disco livre {3}% ou {4} GB | Latencia {5} ms | Sessoes {6}" -f $a.CpuMaxPct, $a.RamMaxPct, $a.CommitMaxPct, $a.DiscoLivreMinPct, $a.DiscoLivreMinGB, $a.LatenciaDiscoMaxMs, $(if ($a.SessoesMax -gt 0) { $a.SessoesMax } else { 'sem limite' }))
    $t = Get-ScheduledTask -TaskName $script:AlertTaskName -TaskPath $script:ScheduleTaskPath -ErrorAction SilentlyContinue
    Add-Audit 'Alertas' 'Tarefa' 'INFO' $(if ($t) { "Criada ($($t.State))" } else { 'Nao criada' })
}

# ==============================================================================
# >>>>>>>>>>>>>>>>>>>>>>>>>>>>  RELATORIO PARA O CLIENTE  <<<<<<<<<<<<<<<<<<<<<<<<<<<<
# ==============================================================================
function Get-LogoDataUri {
    param([string]$Path)
    if (-not $Path -or -not (Test-Path -LiteralPath $Path)) { return '' }
    $ext = [IO.Path]::GetExtension($Path).ToLower()
    $mime = switch ($ext) { '.png' { 'image/png' } '.jpg' { 'image/jpeg' } '.jpeg' { 'image/jpeg' } '.gif' { 'image/gif' } '.svg' { 'image/svg+xml' } default { '' } }
    if (-not $mime -or (Get-Item -LiteralPath $Path).Length -gt 2MB) { return '' }
    return "data:$mime;base64," + [Convert]::ToBase64String([IO.File]::ReadAllBytes($Path))
}

function Get-ScoreRingSvg {
    param([int]$Score, [string]$Faixa)
    $col = switch ($Faixa) { 'Excelente' { '#15803d' } 'Bom' { '#15803d' } 'Atencao' { '#b45309' } default { '#b91c1c' } }
    $r = 52; $circ = 2 * [Math]::PI * $r; $len = [Math]::Round($circ * $Score / 100, 1)
    return "<svg viewBox='0 0 140 140' width='140' height='140' role='img' aria-label='Nota $Score de 100'><circle cx='70' cy='70' r='$r' fill='none' stroke='#e5e7eb' stroke-width='12'/><circle cx='70' cy='70' r='$r' fill='none' stroke='$col' stroke-width='12' stroke-linecap='round' stroke-dasharray='$($len.ToString($script:Inv)) $($circ.ToString($script:Inv))' transform='rotate(-90 70 70)'/><text x='70' y='76' text-anchor='middle' font-size='34' font-weight='700' fill='#1f2328'>$Score</text><text x='70' y='98' text-anchor='middle' font-size='11' fill='#59636e'>de 100</text></svg>"
}

function Write-ClientReport {
    param($Score, $Metrics, [int]$Days = 30)
    $cfg = Get-SuiteConfig
    $emp = $cfg.Empresa
    $os = Get-CimInstance Win32_OperatingSystem -ErrorAction SilentlyContinue
    $cs = Get-CimInstance Win32_ComputerSystem -ErrorAction SilentlyContinue
    $logo = Get-LogoDataUri $emp.Logo
    $cliente = if ($emp.Cliente) { $emp.Cliente } else { $cs.Domain }
    $ts = Get-TSplusInfo
    $plat = if ($ts.Installed) { 'TSplus' } elseif (Get-RdsRoleInstalled) { 'Microsoft RDS' } else { 'Windows Server' }
    $col = switch ($Score.Faixa) { 'Excelente' { '#15803d' } 'Bom' { '#15803d' } 'Atencao' { '#b45309' } default { '#b91c1c' } }
    $texto = switch ($Score.Faixa) {
        'Excelente' { 'O servidor esta saudavel e bem configurado. Nenhuma acao urgente.' }
        'Bom'       { 'O servidor esta saudavel. Ha pontos de melhoria listados abaixo, sem urgencia.' }
        'Atencao'   { 'O servidor funciona, mas ha pontos que podem causar lentidao ou paradas. Recomendamos tratar os itens abaixo.' }
        default     { 'Ha problemas que afetam ou podem afetar os usuarios em breve. Recomendamos acao prioritaria.' }
    }
    $css = @'
*{box-sizing:border-box} body{font-family:Segoe UI,Arial,sans-serif;color:#1f2328;background:#f6f8fa;margin:0}
.page{max-width:900px;margin:24px auto;background:#fff;padding:36px 44px;border:1px solid #d0d7de;border-radius:10px}
header{display:flex;justify-content:space-between;align-items:center;border-bottom:3px solid #1D63D6;padding-bottom:14px}
header img{max-height:64px;max-width:240px} h1{font-size:22px;margin:0} h2{font-size:16px;color:#1D63D6;margin:26px 0 8px;border-bottom:1px solid #d0d7de;padding-bottom:4px}
.muted{color:#59636e;font-size:12px} .hero{display:flex;gap:28px;align-items:center;margin-top:18px}
table{width:100%;border-collapse:collapse;font-size:13px} th,td{border-bottom:1px solid #e5e7eb;padding:6px 8px;text-align:left;vertical-align:top} th{background:#f6f8fa}
.grid{display:grid;grid-template-columns:repeat(3,1fr);gap:10px} .kpi{border:1px solid #d0d7de;border-radius:8px;padding:10px 12px} .kpi b{display:block;font-size:20px}
.CRITICO{color:#b91c1c;font-weight:600} .ALERTA{color:#b45309;font-weight:600} .charts{display:flex;flex-wrap:wrap;gap:10px}
.charts svg{border:1px solid #e5e7eb} button{background:#1D63D6;color:#fff;border:0;border-radius:6px;padding:8px 16px;font-size:14px;cursor:pointer}
footer{margin-top:28px;border-top:1px solid #d0d7de;padding-top:10px}
@media print{body{background:#fff}.page{border:0;margin:0;padding:0;max-width:none}.noprint{display:none}h2{break-after:avoid}table,svg{break-inside:avoid}}
@page{size:A4;margin:14mm}
'@
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.Append("<!DOCTYPE html><html lang='pt-br'><head><meta charset='utf-8'><title>Relatorio de saude - $env:COMPUTERNAME</title><style>$css</style></head><body>")
    [void]$sb.Append("<div class='noprint' style='max-width:900px;margin:16px auto 0;text-align:right'><button onclick='window.print()'>Imprimir / salvar em PDF</button></div><div class='page'>")
    [void]$sb.Append('<header><div>')
    if ($emp.Nome) { [void]$sb.Append("<div class='muted'>$(HtmlEnc $emp.Nome)</div>") }
    [void]$sb.Append("<h1>Relatorio de saude do servidor</h1><div class='muted'>$(HtmlEnc $cliente) - $env:COMPUTERNAME - $(Get-Date -Format 'dd/MM/yyyy HH:mm')</div></div>")
    if ($logo) { [void]$sb.Append("<img src='$logo' alt='logo'>") }
    elseif ($emp.Nome -match '(?i)^mais\s*dados$') {
        # Sem arquivo de logo: marca Mais Dados em vetor (mesma da interface)
        [void]$sb.Append("<svg width='210' height='48' viewBox='0 0 210 48' role='img' aria-label='Mais Dados'><defs><linearGradient id='md' x1='0' y1='0' x2='1' y2='1'><stop offset='0' stop-color='#2F8CFF'/><stop offset='1' stop-color='#16B8A6'/></linearGradient></defs><rect x='0' y='2' width='44' height='44' rx='10' fill='url(#md)'/><g fill='#fff'><rect x='9.9' y='25.1' width='5.5' height='11' rx='1.6'/><rect x='17.6' y='18.5' width='5.5' height='17.6' rx='1.6'/><rect x='25.3' y='11.9' width='5.5' height='24.2' rx='1.6'/><rect x='32.4' y='8.6' width='3.3' height='12.1' rx='1.3'/><rect x='28' y='13' width='12.1' height='3.3' rx='1.3'/></g><text x='54' y='33' font-family='Segoe UI,Arial,sans-serif' font-size='24'><tspan font-weight='700' fill='#0B1220'>mais</tspan><tspan font-weight='300' fill='#1D63D6'>dados</tspan></text></svg>")
    }
    [void]$sb.Append('</header>')
    [void]$sb.Append("<div class='hero'>$(Get-ScoreRingSvg $Score.Nota $Score.Faixa)<div><div style='font-size:20px;font-weight:700;color:$col'>$($Score.Faixa)</div><p>$(HtmlEnc $texto)</p><p class='muted'>Nota de 0 a 100: parte de 100 e desconta pontos por itens criticos e de atencao encontrados no diagnostico e pelo uso de recursos no momento da coleta.</p></div></div>")
    $m = $Metrics
    [void]$sb.Append("<h2>Resumo do servidor</h2><div class='grid'>")
    foreach ($k in @(
        @('Sistema', ($os.Caption -replace 'Microsoft ', '')), @('Plataforma', $plat), @('Processadores', "$([Environment]::ProcessorCount) vCPU"),
        @('Memoria', "$($m.RamTotalGB) GB ($($m.RAM)% em uso)"), @("Disco $env:SystemDrive", "$($m.DiscoLivreGB) GB livres ($($m.DiscoLivrePct)%)"), @('Sessoes no momento', "$($m.SessoesAtivas) ativas, $($m.SessoesDesc) desconectadas"),
        @('CPU na coleta', "$($m.CPU)%"), @('Latencia de disco', "$($m.LatenciaMs) ms"), @('Ligado ha', "$($m.UptimeDias) dias"))) {
        [void]$sb.Append("<div class='kpi'><span class='muted'>$(HtmlEnc $k[0])</span><b>$(HtmlEnc $k[1])</b></div>")
    }
    [void]$sb.Append('</div>')
    if ($Score.Penalidades.Count -gt 0) {
        [void]$sb.Append('<h2>Como a nota foi calculada</h2><table><tr><th>Ponto</th><th>Desconto</th></tr>')
        foreach ($p in $Score.Penalidades) { [void]$sb.Append("<tr><td>$(HtmlEnc $p.Motivo)</td><td>-$($p.Pontos)</td></tr>") }
        [void]$sb.Append('</table>')
    }
    $issues = @()
    foreach ($sec in $script:Audit.Keys) { foreach ($a in $script:Audit[$sec]) { if ($a.Status -in 'CRITICO', 'ALERTA') { $issues += [pscustomobject]@{ Area = $sec; Item = $a.Item; Status = $a.Status; Detalhe = $a.Detalhe } } } }
    $issues = @($issues | Sort-Object @{ e = { if ($_.Status -eq 'CRITICO') { 0 } else { 1 } } }, Area)
    [void]$sb.Append('<h2>Pontos de atencao</h2>')
    if ($issues.Count -eq 0) { [void]$sb.Append('<p>Nenhum ponto de atencao encontrado.</p>') }
    else {
        [void]$sb.Append('<table><tr><th>Area</th><th>Item</th><th>Situacao</th><th>Detalhe</th></tr>')
        foreach ($i in ($issues | Select-Object -First 25)) { [void]$sb.Append("<tr><td>$(HtmlEnc $i.Area)</td><td>$(HtmlEnc $i.Item)</td><td class='$($i.Status)'>$(if ($i.Status -eq 'CRITICO') { 'Critico' } else { 'Atencao' })</td><td>$(HtmlEnc $i.Detalhe)</td></tr>") }
        [void]$sb.Append('</table>')
        if ($issues.Count -gt 25) { [void]$sb.Append("<p class='muted'>Mais $($issues.Count - 25) item(ns) no relatorio tecnico.</p>") }
    }
    $okCount = 0; foreach ($sec in $script:Audit.Keys) { $okCount += @($script:Audit[$sec] | Where-Object { $_.Status -eq 'OK' }).Count }
    [void]$sb.Append("<p class='muted'>$okCount verificacao(oes) sem problema.</p>")
    if ($script:Recommend.Count -gt 0) {
        [void]$sb.Append('<h2>Recomendacoes</h2><ul>')
        foreach ($r in ($script:Recommend | Select-Object -First 15)) { [void]$sb.Append("<li>$(HtmlEnc $r)</li>") }
        [void]$sb.Append('</ul>')
    }
    $base = $null; $f = Join-Path $logPath 'WTS_Snapshots\UltimaOtimizacao.json'
    if (Test-Path -LiteralPath $f) { try { $base = Get-Content -LiteralPath $f -Raw -Encoding UTF8 | ConvertFrom-Json } catch { } }
    if ($base -and $base.Antes -and $base.Depois) {
        [void]$sb.Append("<h2>Ultima otimizacao ($(HtmlEnc $base.Depois.Data))</h2><table><tr><th>Metrica</th><th>Antes</th><th>Depois</th></tr>")
        foreach ($p in $base.Antes.PSObject.Properties) { if ($p.Name -ne 'Data') { [void]$sb.Append("<tr><td>$(HtmlEnc $p.Name)</td><td>$(HtmlEnc $p.Value)</td><td>$(HtmlEnc $base.Depois.($p.Name))</td></tr>") } }
        [void]$sb.Append('</table>')
    }
    $rows = Get-SuiteHistory $Days
    if ($rows.Count -ge 2) {
        $charts = Get-TrendCharts $rows -Light
        if ($charts.Count -gt 0) { [void]$sb.Append("<h2>Evolucao nos ultimos $Days dias</h2><div class='charts'>" + ($charts -join '') + "</div><p class='muted'>Linha tracejada: limite de alerta configurado.</p>") }
    }
    [void]$sb.Append('<footer class="muted">')
    if ($emp.Nome) { [void]$sb.Append("$(HtmlEnc $emp.Nome)") }
    if ($emp.Contato) { [void]$sb.Append(" - $(HtmlEnc $emp.Contato)") }
    [void]$sb.Append("<br>Gerado pela WTS Suite $($script:SuiteVersion) em $(Get-Date -Format 'dd/MM/yyyy HH:mm').</footer></div></body></html>")
    $file = Join-Path $logPath ("Relatorio_Cliente_{0}_{1}.html" -f $env:COMPUTERNAME, $stamp)
    Set-Content -LiteralPath $file -Value $sb.ToString() -Encoding UTF8
    Write-Log "Relatorio para o cliente: $file" 'Green'
    return $file
}

function Run-ClientReport {
    $script:DryRun = $true
    $script:RunTitle = 'Relatorio para o cliente'
    Show-Banner $script:RunTitle
    $prevWU = $Aud_WindowsUpdate
    Run-AllAudits
    $m = Get-QuickMetrics
    $score = Get-HealthScore $m
    $script:HealthScore = $score
    Save-HealthScore $score
    Add-HistoryPoint $m 'Relatorio' $score.Nota
    Write-Log ("Nota de saude: {0} ({1})" -f $score.Nota, $score.Faixa) 'Cyan'
    $file = Write-ClientReport $score $m
    $script:ClientReportFile = $file
    $script:NoAutoOpenSave = $script:NoAutoOpen
    $script:NoAutoOpen = $true
    Show-FinalSummary
    $script:NoAutoOpen = $script:NoAutoOpenSave
    $script:LastHtml = $file
    if (-not $script:NoAutoOpen) { Start-Process $file -ErrorAction SilentlyContinue }
}

# ==============================================================================
# >>>>>>>>>>>>>>>>>>>>>>>>>>>>  ATUALIZACAO DA SUITE  <<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<
# ==============================================================================
$script:SuiteFiles = @('WTS_Suite.ps1', 'WTS_Suite_GUI.ps1', 'WTS_Sessoes.ps1', 'ABRIR_WTS_SUITE.bat', 'ABRIR_WTS_SUITE_CONSOLE.bat', 'ABRIR_GERENCIADOR_SESSOES.bat', 'LEIA-ME.md')

function Get-SuiteVersionFromFile {
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) { return $null }
    $t = Get-Content -LiteralPath $Path -TotalCount 400 -Encoding UTF8
    foreach ($l in $t) { if ($l -match "^\`$script:SuiteVersion\s*=\s*'([\d.]+)'") { return [version]$Matches[1] } }
    return [version]'0.0'
}

function Get-SuiteUpdateInfo {
    $cfg = Get-SuiteConfig
    $src = [string]$cfg.Atualizacao.Origem
    $o = [ordered]@{ Origem = $src; Disponivel = $false; Local = [version]$script:SuiteVersion; Remota = $null; Motivo = ''; Arquivos = @() }
    if (-not $src) { $o.Motivo = 'Origem nao configurada (Atualizacao.Origem).'; return [pscustomobject]$o }
    $remote = Join-Path $src 'WTS_Suite.ps1'
    if (-not (Test-Path -LiteralPath $remote)) { $o.Motivo = "WTS_Suite.ps1 nao encontrado em $src"; return [pscustomobject]$o }
    $o.Remota = Get-SuiteVersionFromFile $remote
    $here = Split-Path $SuitePath -Parent
    foreach ($f in $script:SuiteFiles) {
        $r = Join-Path $src $f
        if (-not (Test-Path -LiteralPath $r)) { continue }
        $l = Join-Path $here $f
        $diff = (-not (Test-Path -LiteralPath $l)) -or ((Get-Sha256 $r) -ne (Get-Sha256 $l))
        if ($diff) { $o.Arquivos += $f }
    }
    $o.Disponivel = ($o.Remota -gt $o.Local) -and $o.Arquivos.Count -gt 0
    $o.Motivo = if ($o.Disponivel) { "Versao $($o.Remota) disponivel (instalada: $($o.Local))." } elseif ($o.Remota -lt $o.Local) { "A origem tem versao mais antiga ($($o.Remota))." } else { 'Ja esta na versao mais recente.' }
    return [pscustomobject]$o
}

function Update-SuiteFromSource {
    $info = Get-SuiteUpdateInfo
    Add-Audit 'Atualizacao' 'Verificacao' $(if ($info.Disponivel) { 'ALERTA' } else { 'OK' }) $info.Motivo
    if (-not $info.Disponivel) { return }
    $cfg = Get-SuiteConfig
    $here = Split-Path $SuitePath -Parent
    # Validacoes antes de copiar: sintaxe e (opcional) assinatura digital
    foreach ($f in ($info.Arquivos | Where-Object { $_ -like '*.ps1' })) {
        $p = Join-Path $info.Origem $f
        $tok = $null; $err = $null
        [void][System.Management.Automation.Language.Parser]::ParseFile($p, [ref]$tok, [ref]$err)
        if ($err -and $err.Count -gt 0) { Add-Audit 'Atualizacao' $f 'CRITICO' "Arquivo da origem com erro de sintaxe (linha $($err[0].Extent.StartLineNumber)). Atualizacao cancelada."; return }
        if ($cfg.Atualizacao.ExigirAssinatura) {
            $sig = Get-AuthenticodeSignature -LiteralPath $p
            if ($sig.Status -ne 'Valid') { Add-Audit 'Atualizacao' $f 'CRITICO' "Assinatura digital $($sig.Status). Atualizacao cancelada (ExigirAssinatura = true)."; return }
        }
    }
    Write-Host ''
    Write-Host "  Atualizar a WTS Suite de $($info.Local) para $($info.Remota)" -ForegroundColor Cyan
    Write-Host "  Origem: $($info.Origem)" -ForegroundColor Gray
    Write-Host "  Arquivos: $($info.Arquivos -join ', ')" -ForegroundColor Gray
    Write-Host '  Os arquivos atuais vao para C:\Logs\WTS_Backup (desfaz pelo Rollback). Nada e executado agora.' -ForegroundColor Gray
    if (-not (Confirm-Action '  Atualizar agora?')) { Add-Audit 'Atualizacao' 'Atualizacao' 'INFO' 'Cancelada pelo operador'; return }
    $script:DryRun = $false
    $script:CurrentModule = 'Atualizacao'
    $bk = Join-Path $backupDir "Suite_$stamp"
    New-Item -ItemType Directory -Path $bk -Force | Out-Null
    $pd = $script:ConfigDir
    foreach ($f in $info.Arquivos) {
        $l = Join-Path $here $f
        if (Test-Path -LiteralPath $l) {
            $copy = Join-Path $bk $f
            Copy-Item -LiteralPath $l -Destination $copy -Force
            Add-Backup 'FileCopy' @{ Copy = $copy; Original = $l }
        }
        Copy-Item -LiteralPath (Join-Path $info.Origem $f) -Destination $l -Force
        Record-Change "Arquivo $f" "$($info.Local)" "$($info.Remota)" 'Proxima abertura'
        # Mantem atualizada a copia usada pelas tarefas agendadas
        $pdf = Join-Path $pd $f
        if ($f -eq 'WTS_Suite.ps1' -and (Test-Path -LiteralPath $pdf) -and $pdf -ne $l) { Copy-Item -LiteralPath (Join-Path $info.Origem $f) -Destination $pdf -Force }
    }
    Add-Audit 'Atualizacao' 'Atualizacao' 'OK' "Atualizada para $($info.Remota). Feche e abra a suite de novo."
}

# ==============================================================================
# >>>>>>>>>>>>>>>>>>>>>>>>>>>>>  ORACLE E WINTHOR  <<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<
# ==============================================================================
function Get-PeArch {
    param([string]$Path)
    try {
        $fs = [IO.File]::Open($Path, 'Open', 'Read', 'ReadWrite')
        try {
            $br = New-Object IO.BinaryReader($fs)
            $fs.Position = 0x3C; $pe = $br.ReadInt32()
            $fs.Position = $pe + 4; $mach = $br.ReadUInt16()
            switch ($mach) { 0x14c { return 'x86' } 0x8664 { return 'x64' } default { return 'outro' } }
        } finally { $fs.Close() }
    } catch { return '?' }
}

function Get-OracleHomes {
    $homes = @()
    foreach ($rk in @('HKLM:\SOFTWARE\ORACLE', 'HKLM:\SOFTWARE\WOW6432Node\ORACLE')) {
        if (-not (Test-Path $rk)) { continue }
        foreach ($k in (Get-ChildItem $rk -ErrorAction SilentlyContinue | Where-Object { $_.PSChildName -match '^KEY_' })) {
            $p = Get-ItemProperty $k.PSPath -ErrorAction SilentlyContinue
            if (-not $p.ORACLE_HOME) { continue }
            $oci = Join-Path $p.ORACLE_HOME 'oci.dll'
            if (-not (Test-Path -LiteralPath $oci)) { $oci = Join-Path $p.ORACLE_HOME 'bin\oci.dll' }
            $homes += [pscustomobject]@{
                Nome = $k.PSChildName; Home = $p.ORACLE_HOME; NLS_LANG = $p.NLS_LANG; TNS_ADMIN = $p.TNS_ADMIN
                Arch = $(if (Test-Path -LiteralPath $oci) { Get-PeArch $oci } else { '?' }); Oci = $oci
                Versao = $(if (Test-Path -LiteralPath $oci) { (Get-Item -LiteralPath $oci).VersionInfo.FileVersion } else { '' })
            }
        }
    }
    return $homes
}

function Get-TnsEntries {
    param([string]$File)
    $out = @()
    if (-not (Test-Path -LiteralPath $File)) { return $out }
    $cur = $null; $buf = ''
    $flush = {
        if ($cur) {
            $h = if ($buf -match '(?i)HOST\s*=\s*([^\)\s]+)') { $Matches[1] } else { '' }
            $p = if ($buf -match '(?i)PORT\s*=\s*(\d+)') { [int]$Matches[1] } else { 1521 }
            $s = if ($buf -match '(?i)SERVICE_NAME\s*=\s*([^\)\s]+)') { $Matches[1] } elseif ($buf -match '(?i)\bSID\s*=\s*([^\)\s]+)') { "SID $($Matches[1])" } else { '' }
            foreach ($a in ($cur -split ',')) { $a = $a.Trim(); if ($a) { $script:__tns += [pscustomobject]@{ Alias = $a; Host = $h; Porta = $p; Servico = $s; Arquivo = $File } } }
        }
    }
    $script:__tns = @()
    foreach ($line in (Get-Content -LiteralPath $File -Encoding Default)) {
        $l = ($line -replace '#.*$', '')
        if (-not $l.Trim()) { continue }
        if ($l -match '^([A-Za-z0-9_.,\- ]+?)\s*=' -and $l -notmatch '^\s') { & $flush; $cur = $Matches[1]; $buf = $l.Substring($l.IndexOf('=') + 1) }
        else { $buf += $l }
    }
    & $flush
    return $script:__tns
}

function Measure-TcpLatency {
    param([string]$TargetHost, [int]$Port, [int]$Tries = 4)
    $times = @()
    for ($i = 0; $i -lt $Tries; $i++) {
        $c = New-Object System.Net.Sockets.TcpClient
        $sw = [Diagnostics.Stopwatch]::StartNew()
        try {
            $iar = $c.BeginConnect($TargetHost, $Port, $null, $null)
            if ($iar.AsyncWaitHandle.WaitOne(3000, $false) -and $c.Connected) { $sw.Stop(); $times += $sw.Elapsed.TotalMilliseconds }
        } catch { } finally { $c.Close() }
        Start-Sleep -Milliseconds 150
    }
    if ($times.Count -eq 0) { return $null }
    return [pscustomobject]@{ Media = [Math]::Round(($times | Measure-Object -Average).Average, 1); Max = [Math]::Round(($times | Measure-Object -Maximum).Maximum, 1); Ok = $times.Count; Total = $Tries }
}

function Diag-OracleWinThor {
    $sec = 'Oracle e WinThor'
    $cfg = (Get-SuiteConfig).Oracle
    # --- WinThor ---
    $pc = @(Get-Process PCSIS* -ErrorAction SilentlyContinue)
    $wtArch = $null
    if ($pc.Count -gt 0) {
        $paths = @($pc | ForEach-Object { try { $_.Path } catch { } } | Where-Object { $_ } | Sort-Object -Unique)
        $dirs = @($paths | ForEach-Object { Split-Path $_ -Parent } | Sort-Object -Unique)
        if ($paths.Count -gt 0) { $wtArch = Get-PeArch $paths[0] }
        $users = @($pc | Select-Object -ExpandProperty SessionId -Unique).Count
        $mem = [Math]::Round(($pc | Measure-Object PrivateMemorySize64 -Sum).Sum / 1MB)
        Add-Audit $sec 'WinThor em uso' 'INFO' ("{0} processo(s) PCSIS em {1} sessao(oes), {2} MB de memoria privada. Executaveis {3}" -f $pc.Count, $users, $mem, $(if ($wtArch) { $wtArch } else { '?' }))
        foreach ($d in ($dirs | Select-Object -First 3)) {
            $st = if ($d -like '\\*') { 'ALERTA' } else { 'INFO' }
            Add-Audit $sec 'Pasta do WinThor' $st $(if ($st -eq 'ALERTA') { "$d (rede): cada abertura de modulo le da rede; mais lento e sensivel a quedas" } else { $d })
        }
        $hung = @($pc | Where-Object { try { -not $_.Responding } catch { $false } })
        if ($hung.Count -gt 0) {
            $map = Get-SessionUserMap
            $who = ($hung | ForEach-Object { $u = if ($map.ContainsKey([int]$_.SessionId)) { $map[[int]$_.SessionId].User } else { "sessao $($_.SessionId)" }; "$($_.ProcessName) ($u)" }) -join ', '
            Add-Audit $sec 'Modulos sem responder' 'ALERTA' $who
        }
        $big = @($pc | Where-Object { $_.PrivateMemorySize64 -gt 1GB })
        if ($big.Count -gt 0) { Add-Audit $sec 'Modulos com mais de 1 GB' 'ALERTA' (($big | ForEach-Object { "$($_.ProcessName) PID $($_.Id): $([Math]::Round($_.PrivateMemorySize64 / 1MB)) MB" }) -join '; ') }
    } else { Add-Audit $sec 'WinThor' 'INFO' 'Nenhum processo PCSIS aberto agora' }

    # --- Oracle Client ---
    $homes = @(Get-OracleHomes)
    if ($homes.Count -eq 0) { Add-Audit $sec 'Oracle Client' 'ALERTA' 'Nenhum Oracle Home registrado (HKLM\SOFTWARE\ORACLE)'; }
    foreach ($h in $homes) { Add-Audit $sec "Oracle Home $($h.Nome)" 'INFO' ("{0} | {1} | v{2} | NLS_LANG {3}" -f $h.Home, $h.Arch, $h.Versao, $(if ($h.NLS_LANG) { $h.NLS_LANG } else { '(nao definido)' })) }
    if ($wtArch -in 'x86', 'x64' -and $homes.Count -gt 0) {
        if (-not ($homes | Where-Object { $_.Arch -eq $wtArch })) { Add-Audit $sec 'Client x WinThor' 'CRITICO' "O WinThor e $wtArch, mas nao ha Oracle Client $wtArch. Os modulos nao conectam ao banco." }
        else { Add-Audit $sec 'Client x WinThor' 'OK' "Ha Oracle Client $wtArch, compativel com o WinThor" }
    }

    # --- tnsnames / sqlnet ---
    $admins = @()
    $envTns = [Environment]::GetEnvironmentVariable('TNS_ADMIN', 'Machine')
    if ($envTns) { $admins += $envTns }
    foreach ($h in $homes) { if ($h.TNS_ADMIN) { $admins += $h.TNS_ADMIN }; $admins += (Join-Path $h.Home 'network\admin') }
    $admins = @($admins | Where-Object { Test-Path -LiteralPath (Join-Path $_ 'tnsnames.ora') } | Sort-Object -Unique)
    if ($admins.Count -eq 0) { Add-Audit $sec 'tnsnames.ora' 'ALERTA' 'Nao encontrado (TNS_ADMIN e Oracle Homes)'; return }
    Add-Audit $sec 'tnsnames.ora' 'INFO' ($admins -join ' | ')
    if ($admins.Count -gt 1) { Add-Recommendation 'Ha mais de um tnsnames.ora. Use TNS_ADMIN apontando para um so, para evitar que usuarios conectem em bancos diferentes.' }
    foreach ($a in $admins) {
        $sq = Join-Path $a 'sqlnet.ora'
        if (Test-Path -LiteralPath $sq) {
            $t = Get-Content -LiteralPath $sq -Raw -Encoding Default
            if ($t -notmatch '(?im)^\s*SQLNET\.EXPIRE_TIME\s*=') { Add-Audit $sec "sqlnet.ora ($a)" 'INFO' 'Sem SQLNET.EXPIRE_TIME. Em rede com firewall que derruba conexoes ociosas, EXPIRE_TIME = 10 evita sessoes presas e "travamento" ao voltar do almoco.' }
            if ($t -match '(?im)^\s*SQLNET\.AUTHENTICATION_SERVICES\s*=\s*\(\s*NTS\s*\)') { Add-Audit $sec "sqlnet.ora ($a)" 'INFO' 'AUTHENTICATION_SERVICES = (NTS). Se o login no banco demorar, teste NONE (o WinThor usa usuario e senha do banco).' }
        }
    }
    $entries = @()
    foreach ($a in $admins) { $entries += Get-TnsEntries (Join-Path $a 'tnsnames.ora') }
    if (@($cfg.Aliases).Count -gt 0) { $entries = @($entries | Where-Object { @($cfg.Aliases) -contains $_.Alias }) }
    $entries = @($entries | Where-Object { $_.Host } | Sort-Object Alias -Unique | Select-Object -First 15)
    $tnsping = $homes | ForEach-Object { Join-Path $_.Home 'bin\tnsping.exe' } | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
    foreach ($e in $entries) {
        $ip = $null
        try { $ip = ([Net.Dns]::GetHostAddresses($e.Host) | Select-Object -First 1).IPAddressToString } catch { }
        if (-not $ip) { Add-Audit $sec "TNS $($e.Alias)" 'CRITICO' "Host $($e.Host) nao resolve no DNS"; continue }
        $lat = Measure-TcpLatency $e.Host $e.Porta
        if (-not $lat) { Add-Audit $sec "TNS $($e.Alias)" 'CRITICO' "$($e.Host):$($e.Porta) sem resposta (listener parado, firewall ou rede)"; continue }
        $st = if ($lat.Media -ge $cfg.LatenciaCriticaMs) { 'CRITICO' } elseif ($lat.Media -ge $cfg.LatenciaAlertaMs -or $lat.Ok -lt $lat.Total) { 'ALERTA' } else { 'OK' }
        $det = "{0}:{1} ({2}) {3} | conexao TCP media {4} ms, max {5} ms, {6}/{7} ok" -f $e.Host, $e.Porta, $ip, $e.Servico, $lat.Media, $lat.Max, $lat.Ok, $lat.Total
        if ($tnsping) {
            try {
                $out = & $tnsping $e.Alias 2 2>&1 | Out-String
                if ($out -match 'OK \((\d+) msec\)') { $det += " | tnsping $($Matches[1]) ms" } elseif ($out -match '(TNS-\d+)') { $det += " | tnsping $($Matches[1])"; $st = 'CRITICO' }
            } catch { }
        }
        Add-Audit $sec "TNS $($e.Alias)" $st $det
    }
    if ($entries | Where-Object { $_ }) { Add-Recommendation "Latencia entre o WTS e o banco acima de $($cfg.LatenciaAlertaMs) ms deixa o WinThor lento (muitas idas e voltas por tela). O ideal e o WTS na mesma rede/datacenter do banco." }
}

# ==============================================================================
# >>>>>>>>>>>>>>>>>>>>>>>>>>>  ANTIVIRUS: EXCLUSOES  <<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<<
# ==============================================================================
function Get-AvProducts {
    $list = @()
    try {
        $mp = Get-MpComputerStatus -ErrorAction Stop
        $list += [pscustomobject]@{ Nome = 'Microsoft Defender'; Defender = $true; Modo = "$($mp.AMRunningMode)"; TempoReal = [bool]$mp.RealTimeProtectionEnabled; Tamper = [bool]$mp.IsTamperProtected }
    } catch { }
    $rx = 'Sophos|Kaspersky|ESET|Trend Micro|Apex One|Symantec|Endpoint Protection|McAfee|Trellix|Bitdefender|CrowdStrike|SentinelOne|Cylance|Avast|AVG|Panda|WithSecure|F-Secure|Webroot|Malwarebytes|Cortex XDR|Carbon Black|Norton|Avira|Cisco Secure Endpoint|Harmony'
    foreach ($s in (Get-Service -ErrorAction SilentlyContinue | Where-Object { $_.DisplayName -match $rx -and $_.Status -eq 'Running' })) {
        $n = ([regex]::Match($s.DisplayName, $rx)).Value
        if (-not ($list | Where-Object { $_.Nome -eq $n })) { $list += [pscustomobject]@{ Nome = $n; Defender = $false; Modo = 'ativo'; TempoReal = $true; Tamper = $false } }
    }
    return $list
}

function Get-AvExclusionSuggestions {
    $sug = New-Object System.Collections.ArrayList
    $add = { param($Tipo, $Valor, $Grupo, $Motivo, $Fonte) [void]$sug.Add([pscustomobject]@{ Grupo = $Grupo; Tipo = $Tipo; Valor = $Valor; Motivo = $Motivo; Fonte = $Fonte; JaExiste = $false }) }
    $fsl = "$env:ProgramFiles\FSLogix\Apps"
    if (Test-Path -LiteralPath $fsl) {
        $src = 'Microsoft Learn: FSLogix prerequisites'
        & $add 'Processo' "$fsl\frxsvc.exe" 'FSLogix' 'Servico do FSLogix' $src
        & $add 'Processo' "$fsl\frxccds.exe" 'FSLogix' 'Cloud Cache' $src
        foreach ($d in 'frxdrv.sys', 'frxdrvvt.sys', 'frxccd.sys') { & $add 'Pasta/arquivo' "$env:SystemRoot\System32\drivers\$d" 'FSLogix' 'Driver do FSLogix' $src }
        & $add 'Pasta/arquivo' "$env:ProgramData\FSLogix\Cache" 'FSLogix' 'Cloud Cache local' $src
        & $add 'Pasta/arquivo' "$env:ProgramData\FSLogix\Proxy" 'FSLogix' 'Cloud Cache proxy' $src
        foreach ($x in 'VHD', 'VHDX') {
            & $add 'Pasta/arquivo' "%TEMP%\*\*.$x" 'FSLogix' 'Discos de diferenca' $src
            & $add 'Pasta/arquivo' "%Windir%\TEMP\*\*.$x" 'FSLogix' 'Discos de diferenca' $src
        }
        $locs = @()
        foreach ($k in 'HKLM:\SOFTWARE\FSLogix\Profiles', 'HKLM:\SOFTWARE\Policies\FSLogix\ODFC') {
            $v = (Get-ItemProperty $k -Name VHDLocations -ErrorAction SilentlyContinue).VHDLocations
            if ($v) { $locs += @($v) }
        }
        foreach ($l in ($locs | Sort-Object -Unique)) {
            foreach ($x in 'VHD', 'VHDX') { foreach ($suf in '', '.lock', '.meta', '.metadata') { & $add 'Pasta/arquivo' ("{0}\*\*.{1}{2}" -f $l.TrimEnd('\'), $x, $suf) 'FSLogix' 'Containers de perfil no compartilhamento' $src } }
        }
    }
    $pc = @(Get-Process PCSIS* -ErrorAction SilentlyContinue)
    $dirs = @($pc | ForEach-Object { try { Split-Path $_.Path -Parent } catch { } } | Where-Object { $_ } | Sort-Object -Unique)
    if ($dirs.Count -eq 0) { foreach ($d in 'C:\WinThor', 'D:\WinThor') { if (Test-Path -LiteralPath $d) { $dirs += $d } } }
    foreach ($d in $dirs) {
        & $add 'Processo' "$d\PCSIS*.exe" 'WinThor' 'Cada modulo e um executavel; escanear a cada abertura deixa a abertura de telas lenta' 'Pratica comum em RDS. Confirme com o suporte do WinThor'
        & $add 'Pasta/arquivo' $d 'WinThor' 'Executaveis e DLLs do ERP lidos por todos os usuarios' 'Pratica comum em RDS. Confirme com o suporte do WinThor'
    }
    $ts = Get-TSplusInfo
    if ($ts.Installed -and $ts.Root) { & $add 'Pasta/arquivo' $ts.Root 'TSplus' 'Pasta do TSplus (gateway e servicos)' 'Confirme na documentacao da TSplus' }
    & $add 'Pasta/arquivo' "$env:SystemRoot\System32\spool\PRINTERS" 'Impressao' 'Opcional: so se houver lentidao para imprimir com muitos usuarios' 'Pratica comum; aplicar so com sintoma'
    # Marca o que ja esta excluido no Defender
    try {
        $pref = Get-MpPreference -ErrorAction Stop
        $have = @($pref.ExclusionPath) + @($pref.ExclusionProcess) | Where-Object { $_ }
        foreach ($s in $sug) { if ($have -contains $s.Valor) { $s.JaExiste = $true } }
    } catch { }
    return @($sug)
}

function Diag-Antivirus {
    $sec = 'Antivirus'
    $av = @(Get-AvProducts)
    if ($av.Count -eq 0) { Add-Audit $sec 'Antivirus' 'ALERTA' 'Nenhum antivirus identificado' }
    foreach ($a in $av) {
        $det = if ($a.Defender) { "Modo $($a.Modo); tempo real $(if ($a.TempoReal) { 'ligado' } else { 'DESLIGADO' }); protecao contra adulteracao $(if ($a.Tamper) { 'ligada' } else { 'desligada' })" } else { 'Servico em execucao' }
        Add-Audit $sec $a.Nome 'INFO' $det
    }
    $def = $av | Where-Object { $_.Defender -and $_.Modo -match 'Normal' }
    $other = @($av | Where-Object { -not $_.Defender })
    if ($def -and $other.Count -gt 0) { Add-Audit $sec 'Dois antivirus ativos' 'ALERTA' "Defender em modo ativo junto com $($other.Nome -join ', '). Dois escaneando em tempo real pesa muito em RDS." }
    if ((Get-ItemProperty 'HKLM:\SOFTWARE\Policies\Microsoft\Windows Defender' -Name DisableLocalAdminMerge -ErrorAction SilentlyContinue).DisableLocalAdminMerge -eq 1) {
        Add-Audit $sec 'Exclusoes locais' 'ALERTA' 'GPO com DisableLocalAdminMerge = 1: exclusoes feitas aqui sao ignoradas. Configure pela GPO/Intune.'
    }
    $sug = @(Get-AvExclusionSuggestions)
    foreach ($s in $sug) { Add-Audit "$sec - exclusoes sugeridas" "$($s.Grupo): $($s.Tipo)" $(if ($s.JaExiste) { 'OK' } else { 'INFO' }) ("{0}{1} | {2} | Fonte: {3}" -f $s.Valor, $(if ($s.JaExiste) { ' (ja excluido no Defender)' } else { '' }), $s.Motivo, $s.Fonte) }
    if ($other.Count -gt 0) { Add-Recommendation "Configure as exclusoes sugeridas no console do $($other.Nome -join ' / '). A suite so aplica exclusoes no Microsoft Defender." }
    Add-Audit $sec 'Exclusoes automaticas' 'INFO' 'O Defender no Windows Server ja exclui sozinho arquivos do sistema e das funcoes instaladas (RDS incluso).'
    $script:GuiExtra = $sug
    return $sug
}

function Apply-DefenderExclusions {
    param([object[]]$Items)
    $script:CurrentModule = 'Exclusoes do Defender'
    $mp = $null
    try { $mp = Get-MpComputerStatus -ErrorAction Stop } catch { }
    if (-not $mp -or "$($mp.AMRunningMode)" -notmatch 'Normal') { Add-Audit 'Antivirus' 'Aplicar exclusoes' 'ALERTA' 'Defender nao esta em modo ativo. Configure as exclusoes no antivirus em uso.'; return }
    $todo = @($Items | Where-Object { -not $_.JaExiste })
    if ($todo.Count -eq 0) { Add-Audit 'Antivirus' 'Aplicar exclusoes' 'INFO' 'Nada a aplicar'; return }
    Write-Host ''
    foreach ($i in $todo) { Write-Host ("  {0,-14} {1}" -f $i.Tipo, $i.Valor) -ForegroundColor Gray }
    Write-Host '  Cada exclusao deixa de ser escaneada em tempo real. Com backup (desfaz pelo Rollback).' -ForegroundColor Yellow
    if (-not (Confirm-Action "  Adicionar $($todo.Count) exclusao(oes) no Microsoft Defender?")) { Add-Audit 'Antivirus' 'Aplicar exclusoes' 'INFO' 'Cancelado'; return }
    $script:DryRun = $false
    $ok = 0
    foreach ($i in $todo) {
        try {
            if ($i.Tipo -eq 'Processo') { Add-MpPreference -ExclusionProcess $i.Valor -ErrorAction Stop } else { Add-MpPreference -ExclusionPath $i.Valor -ErrorAction Stop }
            Add-Backup 'DefenderExclusion' @{ Kind = $i.Tipo; Value = $i.Valor }
            Record-Change "Defender: $($i.Tipo)" '(sem exclusao)' $i.Valor 'Imediato'
            $ok++
        } catch { Write-Log "  Falha em $($i.Valor): $($_.Exception.Message)" 'Red' }
    }
    Register-ModuleResult 'Exclusoes do Defender' $(if ($ok -eq $todo.Count) { 'OK' } else { 'AVISO' }) "$ok de $($todo.Count) aplicada(s)"
}

function Show-AvConsole {
    $sug = Diag-Antivirus
    $todo = @($sug | Where-Object { -not $_.JaExiste })
    if ($todo.Count -eq 0) { return }
    Write-Host ''
    for ($i = 0; $i -lt $todo.Count; $i++) { Write-Host ("  {0,3}. [{1}] {2}" -f ($i + 1), $todo[$i].Grupo, $todo[$i].Valor) }
    $sel = Read-Host '  Numeros para aplicar no Defender (ex.: 1,3,5), T = todos, Enter = nenhum'
    if (-not $sel) { return }
    $pick = if ($sel -match '^[tT]$') { $todo } else { @($sel -split '[,; ]+' | Where-Object { $_ -match '^\d+$' -and [int]$_ -ge 1 -and [int]$_ -le $todo.Count } | ForEach-Object { $todo[[int]$_ - 1] }) }
    if ($pick.Count -gt 0) { Apply-DefenderExclusions $pick }
}

function Show-AlertsConsole {
    $f = Initialize-SuiteConfigFile
    Show-AlertStatus
    Write-Host ''
    Write-Host '  1. Abrir o arquivo de configuracao (Bloco de Notas)'
    Write-Host '  2. Salvar credencial SMTP (criptografada; so se o servidor exigir login)'
    Write-Host '  3. Enviar alerta de teste'
    Write-Host '  4. Criar/atualizar a tarefa de alertas (coleta a cada X min)'
    Write-Host '  5. Remover a tarefa de alertas'
    Write-Host '  0. Voltar'
    switch (Read-Host '  Opcao') {
        '1' { Start-Process notepad.exe $f }
        '2' { $c = Get-Credential -Message 'Usuario e senha do SMTP'; if ($c) { Save-SmtpCredential $c } }
        '3' { Run-Alerts -Test }
        '4' { Install-AlertSchedule }
        '5' { Remove-AlertSchedule }
    }
}

function Show-UpdateConsole {
    $info = Get-SuiteUpdateInfo
    Write-Log "Versao instalada: $($script:SuiteVersion). $($info.Motivo)" 'Cyan'
    if ($info.Disponivel) { Update-SuiteFromSource } else { Add-Audit 'Atualizacao' 'Verificacao' 'INFO' $info.Motivo }
}

# ==============================================================================
# >>>>>>>>>>>>>>>>>>>>  INSTALADORES DEIXADOS NA PASTA DA SUITE  <<<<<<<<<<<<<<<<<<<<<
# ==============================================================================
# Procura por padrao de nome na pasta do script: virt-viewer*.msi e virtio-win-guest-tools*.exe.
# Cada um so e instalado com confirmacao (console) ou marcado na interface.
# NUNCA reinicia: msiexec /norestart e bundle /norestart. VirtIO bloqueado com usuarios conectados.

function Get-MsiProperty {
    param([string]$Path, [string]$Property)
    try {
        $wi = New-Object -ComObject WindowsInstaller.Installer
        $db = $wi.GetType().InvokeMember('OpenDatabase', 'InvokeMethod', $null, $wi, @($Path, 0))
        $v = $db.GetType().InvokeMember('OpenView', 'InvokeMethod', $null, $db, @("SELECT Value FROM Property WHERE Property='$Property'"))
        [void]$v.GetType().InvokeMember('Execute', 'InvokeMethod', $null, $v, $null)
        $rec = $v.GetType().InvokeMember('Fetch', 'InvokeMethod', $null, $v, $null)
        $val = if ($rec) { $rec.GetType().InvokeMember('StringData', 'GetProperty', $null, $rec, 1) } else { $null }
        [void]$v.GetType().InvokeMember('Close', 'InvokeMethod', $null, $v, $null)
        [void][Runtime.InteropServices.Marshal]::FinalReleaseComObject($v)
        [void][Runtime.InteropServices.Marshal]::FinalReleaseComObject($db)
        [void][Runtime.InteropServices.Marshal]::FinalReleaseComObject($wi)
        return $val
    } catch { return $null }
}

function Get-InstalledProgram {
    param([string]$NamePattern)
    foreach ($k in 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*', 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*') {
        Get-ItemProperty $k -ErrorAction SilentlyContinue | Where-Object { $_.DisplayName -match $NamePattern } | ForEach-Object { [pscustomobject]@{ Nome = $_.DisplayName; Versao = $_.DisplayVersion } }
    }
}


function Test-VirtioVersionForOs {
    # Pacotes virtio-win depois do 0.1.240 deixaram de aceitar o Server 2012 / 2012 R2
    param([string]$Version)
    if (Test-OsBuild 14393) { return $true }
    try { return ([version]$Version -lt [version]'0.1.241') } catch { return $false }
}

function Get-LocalInstallers {
    $dir = $basePath
    $list = @()
    foreach ($f in (Get-ChildItem -LiteralPath $dir -Filter 'virt-viewer*.msi' -File -ErrorAction SilentlyContinue | Sort-Object Name -Descending | Select-Object -First 1)) {
        $ver = Get-MsiProperty $f.FullName 'ProductVersion'
        $inst = @(Get-InstalledProgram 'Virt.?Viewer')
        $have = $inst | Select-Object -First 1
        $same = $false
        if ($have -and $ver) { try { $same = ([version]$have.Versao -ge [version]$ver) } catch { $same = ($have.Versao -eq $ver) } }
        $list += [pscustomobject]@{ Tipo = 'MSI'; Arquivo = $f.Name; Caminho = $f.FullName; Descricao = "Virt-Viewer $ver"
            Instalado = [bool]$same; Compativel = $true; Reboot = 'Nao'
            Motivo = $(if ($same) { "Ja instalado: $($have.Nome) $($have.Versao)" } elseif ($have) { "Atualiza $($have.Nome) $($have.Versao) para $ver" } else { 'Nao instalado' }) }
    }
    foreach ($f in (Get-ChildItem -LiteralPath $dir -Filter 'virtio-win-guest-tools*.exe' -File -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 1)) {
        $ver = ("$($f.VersionInfo.ProductVersion)" -replace '[^\d\.].*$', '').Trim('.')
        $have = @(Get-InstalledProgram 'Virtio-win|virtio-win-guest-tools|Virtio-win-driver-installer') | Sort-Object { try { [version]$_.Versao } catch { [version]'0.0' } } -Descending | Select-Object -First 1
        $same = $false
        if ($have -and $ver) { try { $same = ([version]$have.Versao -ge [version]$ver) } catch { $same = ($have.Versao -eq $ver) } }
        $kvm = Test-VirtioDevice
        if (-not $kvm) { $cs = Get-CimInstance Win32_ComputerSystem -ErrorAction SilentlyContinue; $kvm = "$($cs.Manufacturer) $($cs.Model)" -match 'QEMU|Red Hat|oVirt|KVM|Nutanix|OpenStack' }
        $sess = Get-SessionSummary
        $ok = $true; $why = ''
        if ($same) { $why = "Ja instalado: $($have.Nome) $($have.Versao)" }
        elseif (-not $kvm) { $ok = $false; $why = 'Este servidor nao parece ser VM KVM/QEMU (nenhum dispositivo VirtIO). Nao instalado.' }
        elseif (-not (Test-VirtioVersionForOs $ver)) { $ok = $false; $why = "O pacote $ver nao atende o Server 2012 / 2012 R2. Use o virtio-win 0.1.240 ou anterior neste servidor. Nao instalado." }
        elseif ($sess.Total -gt 0 -and -not $VirtIOIgnoreSessions) { $ok = $false; $why = "Bloqueado: $($sess.Total) sessao(oes) conectada(s). O instalador atualiza o driver de rede (NetKVM): a placa reinicia e o RDP de todos CAI por alguns segundos. Rode sem usuarios (madrugada/manutencao)." }
        else { $why = $(if ($have) { "Atualiza $($have.Nome) $($have.Versao) para $ver" } else { 'Nao instalado' }) }
        $list += [pscustomobject]@{ Tipo = 'EXE'; Arquivo = $f.Name; Caminho = $f.FullName; Descricao = "VirtIO guest tools $ver"
            Instalado = [bool]$same; Compativel = $ok; Reboot = 'Provavel'; Motivo = $why }
    }
    return $list
}

function Install-LocalPackage {
    param($Item)
    $log = Join-Path $logPath ("Instalador_{0}_{1}" -f ([IO.Path]::GetFileNameWithoutExtension($Item.Arquivo) -replace '[^\w\.-]', '_'), $stamp)
    if ($Item.Tipo -eq 'MSI') {
        $p = Start-Process -FilePath 'msiexec.exe' -ArgumentList "/i `"$($Item.Caminho)`" /quiet /norestart /l*v `"$log.log`"" -Wait -PassThru -ErrorAction Stop
        $code = $p.ExitCode
        switch ($code) {
            0       { Record-Change $Item.Descricao '-' 'instalado' 'Imediato' }
            3010    { Record-Change $Item.Descricao '-' 'instalado' 'REBOOT para concluir'; Add-Recommendation "$($Item.Descricao) pediu reboot. Reinicie fora do expediente." }
            1641    { Record-Change $Item.Descricao '-' 'instalado' 'REBOOT para concluir' }
            1618    { throw 'Outra instalacao em andamento (1618). Tente de novo em alguns minutos.' }
            default { throw "msiexec retornou $code. Log: $log.log" }
        }
    } else {
        # VirtIO guest tools (bundle WiX): checa de novo as sessoes imediatamente antes
        $sess = Get-SessionSummary
        if ($sess.Total -gt 0 -and -not $VirtIOIgnoreSessions) { throw "Cancelado: $($sess.Total) sessao(oes) conectada(s) agora. A troca do driver de rede derrubaria o RDP." }
        Write-Log '  Instalando VirtIO guest tools. A placa de rede pode reiniciar (alguns segundos sem rede).' 'Yellow'
        $p = Start-Process -FilePath $Item.Caminho -ArgumentList "/install /quiet /norestart /log `"$log.log`"" -Wait -PassThru -ErrorAction Stop
        $code = $p.ExitCode
        switch ($code) {
            0       { Record-Change $Item.Descricao '-' 'instalado' 'Reboot recomendado (drivers de disco/memoria)'; Add-Recommendation 'VirtIO instalado: reinicie fora do expediente para os drivers de disco e balloon valerem. A suite nao reinicia.' }
            3010    { Record-Change $Item.Descricao '-' 'instalado' 'REBOOT para concluir'; Add-Recommendation 'VirtIO pediu reboot. Reinicie fora do expediente. A suite nao reinicia.' }
            1641    { Record-Change $Item.Descricao '-' 'instalado' 'REBOOT para concluir' }
            1602    { Add-Audit 'Instaladores' $Item.Descricao 'INFO' 'Instalacao cancelada (1602)' }
            1618    { throw 'Outra instalacao em andamento (1618). Tente de novo em alguns minutos.' }
            default { throw "Instalador retornou $code. Log: $log.log" }
        }
    }
}

function Invoke-LocalInstallers {
    $items = @(Get-LocalInstallers)
    if ($items.Count -eq 0) { Write-Log "  Nenhum instalador (virt-viewer*.msi ou virtio-win-guest-tools*.exe) em $basePath" 'DarkGray'; return }
    $pending = @()
    foreach ($i in $items) {
        if ($i.Instalado) { Add-Audit 'Instaladores' $i.Arquivo 'OK' $i.Motivo; continue }
        if (-not $i.Compativel) { Add-Audit 'Instaladores' $i.Arquivo 'ALERTA' "Nao sera instalado: $($i.Motivo)"; continue }
        $pending += $i
    }
    foreach ($i in $pending) {
        $eff = if ($i.Tipo -eq 'EXE') { 'Rede reinicia por segundos; reboot recomendado (a suite nao reinicia)' } else { 'Imediato' }
        if ($script:DryRun) { Record-Change "Oferecer: $($i.Descricao)" '-' "instalar $($i.Arquivo)" $eff; continue }
        $do = $false
        if ($null -ne $InstallerChoice) { $do = [bool]$InstallerChoice[$i.Arquivo] }
        elseif ($Yes) { $do = if ($i.Tipo -eq 'EXE') { [bool]$Install_VirtIO } else { [bool]$Install_VirtViewer } }
        else {
            Write-Host ''
            Write-Host "  Encontrado na pasta: $($i.Arquivo)" -ForegroundColor Cyan
            Write-Host "  $($i.Descricao) | $($i.Motivo) | Efeito: $eff" -ForegroundColor Gray
            if ($i.Tipo -eq 'EXE') { Write-Host '  VirtIO: troca drivers de rede/disco. A placa de rede reinicia (segundos sem rede). So e oferecido sem usuarios conectados. Reboot depois, fora do expediente.' -ForegroundColor Yellow }
            $do = Confirm-Action "  Instalar $($i.Descricao) agora?"
        }
        if (-not $do) { Add-Audit 'Instaladores' $i.Arquivo 'INFO' 'Nao instalado (nao escolhido)'; continue }
        try { Install-LocalPackage $i } catch { Add-Audit 'Instaladores' $i.Arquivo 'CRITICO' $_.Exception.Message }
    }
}

# ==============================================================================
# >>>>>>>>>>>  ISOLAMENTO DE DRIVERS DE IMPRESSAO ANTIGOS (TIPO 3)  <<<<<<<<<<<<<<<<<
# ==============================================================================
# Mesmo metodo do Gerenciamento de Impressao > Drivers > "Definir isolamento do driver":
# valor de servidor PrintDriverIsolationGroups (MS-RPRN 2.2.3.10), lido/gravado pela
# API do spooler (GetPrinterData/SetPrinterData no handle do servidor).
# Formato: grupos separados por "\\", drivers do grupo por "\".
#   grupo 1 = Nenhum (dentro do spoolsv) | grupo 2 = Compartilhado | grupo 3+ = Isolado (um processo por grupo)
function Initialize-SpoolApi {
    if ('WtsSpool' -as [type]) { return }
    Add-Type -TypeDefinition @'
using System;
using System.ComponentModel;
using System.Runtime.InteropServices;
using System.Text;
public static class WtsSpool {
    [StructLayout(LayoutKind.Sequential)]
    public struct PRINTER_DEFAULTS { public IntPtr pDatatype; public IntPtr pDevMode; public int DesiredAccess; }
    [DllImport("winspool.drv", SetLastError = true, CharSet = CharSet.Unicode, EntryPoint = "OpenPrinterW")]
    static extern bool OpenPrinter(string name, out IntPtr h, ref PRINTER_DEFAULTS d);
    [DllImport("winspool.drv", SetLastError = true)]
    static extern bool ClosePrinter(IntPtr h);
    [DllImport("winspool.drv", CharSet = CharSet.Unicode, EntryPoint = "GetPrinterDataW")]
    static extern int GetPrinterData(IntPtr h, string value, out int type, byte[] data, int size, out int needed);
    [DllImport("winspool.drv", CharSet = CharSet.Unicode, EntryPoint = "SetPrinterDataW")]
    static extern int SetPrinterData(IntPtr h, string value, int type, byte[] data, int size);
    [DllImport("winspool.drv", CharSet = CharSet.Unicode, EntryPoint = "DeletePrinterDataW")]
    static extern int DeletePrinterData(IntPtr h, string value);
    static IntPtr Open() {
        PRINTER_DEFAULTS d = new PRINTER_DEFAULTS(); d.DesiredAccess = 0x3; // SERVER_ACCESS_ADMINISTER | SERVER_ACCESS_ENUMERATE
        IntPtr h;
        if (!OpenPrinter(null, out h, ref d)) throw new Win32Exception(Marshal.GetLastWin32Error());
        return h;
    }
    public static string Get(string name) {
        IntPtr h = Open();
        try {
            int t, n;
            int r = GetPrinterData(h, name, out t, null, 0, out n);
            if (r == 2) return null;
            if (r != 0 && r != 234) throw new Win32Exception(r);
            if (n == 0) return "";
            byte[] b = new byte[n];
            r = GetPrinterData(h, name, out t, b, n, out n);
            if (r != 0) throw new Win32Exception(r);
            return Encoding.Unicode.GetString(b, 0, n).TrimEnd('\0');
        } finally { ClosePrinter(h); }
    }
    public static void Set(string name, string value) {
        IntPtr h = Open();
        try {
            byte[] b = Encoding.Unicode.GetBytes(value + "\0");
            int r = SetPrinterData(h, name, 1, b, b.Length); // REG_SZ
            if (r != 0) throw new Win32Exception(r);
        } finally { ClosePrinter(h); }
    }
    public static void Delete(string name) {
        IntPtr h = Open();
        try { int r = DeletePrinterData(h, name); if (r != 0 && r != 2) throw new Win32Exception(r); } finally { ClosePrinter(h); }
    }
}
'@
}

function ConvertFrom-IsolationGroups {
    param([string]$Text)
    $groups = New-Object System.Collections.ArrayList
    if ($Text) { foreach ($g in ($Text -split '\\\\')) { [void]$groups.Add(@($g -split '\\' | Where-Object { $_ })) } }
    while ($groups.Count -lt 2) { [void]$groups.Add(@()) }
    return , $groups
}

function ConvertTo-IsolationGroups {
    param($Groups)
    return (($Groups | ForEach-Object { @($_) -join '\' }) -join '\\')
}

function Get-DriverIsolationMode {
    param($Groups, [string]$Driver)
    for ($i = 0; $i -lt $Groups.Count; $i++) { if (@($Groups[$i]) -contains $Driver) { return $(if ($i -eq 0) { 'Nenhum' } elseif ($i -eq 1) { 'Compartilhado' } else { 'Isolado' }) } }
    return 'Padrao'
}

function Get-Type3Drivers {
    $env = if ([Environment]::Is64BitOperatingSystem) { 'Windows x64' } else { 'Windows NT x86' }
    $printers = @(Get-Printer -ErrorAction SilentlyContinue)
    return @(Get-PrinterDriver -ErrorAction Stop | Where-Object { $_.MajorVersion -eq 3 -and $_.PrinterEnvironment -eq $env -and $_.Name -notmatch '^Microsoft|Remote Desktop Easy Print' } |
        ForEach-Object { $n = $_.Name; [pscustomobject]@{ Nome = $n; Fabricante = $_.Manufacturer; Impressoras = @($printers | Where-Object { $_.DriverName -eq $n }).Count } })
}

function Opt-IsolateType3Drivers {
    $script:CurrentModule = 'Isolamento de drivers Tipo 3'
    $sp = Get-Service Spooler -ErrorAction SilentlyContinue
    if (-not $sp -or $sp.Status -ne 'Running') { Add-Warn 'Spooler parado: nao foi possivel ler/gravar o isolamento dos drivers.'; return }
    $pol = (Get-ItemProperty 'HKLM:\SOFTWARE\Policies\Microsoft\Windows NT\Printers' -Name PrintDriverIsolationExecutionPolicy -ErrorAction SilentlyContinue).PrintDriverIsolationExecutionPolicy
    if ($pol -eq 0) { Add-Warn 'A politica "Executar drivers de impressao em processos isolados" esta DESATIVADA (GPO/local). Com ela desligada o isolamento nao vale; ligue $Cfg_PrintIsolationPolicy ou ajuste a GPO.' }
    Initialize-SpoolApi
    $drivers = @(Get-Type3Drivers)
    if ($drivers.Count -eq 0) { Write-Log '  Nenhum driver de impressao Tipo 3 de terceiros instalado.' 'Green'; return }
    $old = [WtsSpool]::Get('PrintDriverIsolationGroups')
    $groups = ConvertFrom-IsolationGroups $old
    $toIsolate = @()
    foreach ($d in $drivers) {
        $mode = Get-DriverIsolationMode $groups $d.Nome
        if ($mode -eq 'Isolado') { Write-Log "  $($d.Nome): ja isolado" 'DarkGray'; continue }
        if ($mode -eq 'Nenhum' -and -not $Cfg_PrintIsolateIncludeNone) {
            Add-Audit 'Impressao' "Driver $($d.Nome)" 'INFO' 'Definido como "Nenhum" por um administrador (roda dentro do Spooler). Mantido. Use $Cfg_PrintIsolateIncludeNone para isolar tambem.'
            continue
        }
        $toIsolate += [pscustomobject]@{ Nome = $d.Nome; Antes = $mode; Impressoras = $d.Impressoras }
    }
    if ($toIsolate.Count -eq 0) { Write-Log '  Todos os drivers Tipo 3 ja estao isolados.' 'Green'; return }
    foreach ($t in $toIsolate) {
        Record-Change "Driver $($t.Nome) ($($t.Impressoras) impressora(s))" $t.Antes 'Isolado' 'Proximo reinicio do Spooler (ou reboot)'
        for ($i = 0; $i -lt $groups.Count; $i++) { $groups[$i] = @(@($groups[$i]) | Where-Object { $_ -ne $t.Nome }) }
        [void]$groups.Add(@($t.Nome))
    }
    if ($script:DryRun) { return }
    $new = ConvertTo-IsolationGroups $groups
    Add-Backup 'PrintIsolationGroups' @{ Existed = ($null -ne $old); Old = $old; New = $new }
    [WtsSpool]::Set('PrintDriverIsolationGroups', $new)
    $check = [WtsSpool]::Get('PrintDriverIsolationGroups')
    if ($check -ne $new) { throw 'O spooler nao confirmou o novo valor de PrintDriverIsolationGroups.' }
    Write-Log "  $($toIsolate.Count) driver(s) Tipo 3 marcados como Isolado (o mesmo que o Gerenciamento de Impressao faz)." 'Green'
    Write-Log '  Vale quando o Spooler reiniciar (ou no proximo reboot). A suite NAO reinicia o Spooler sozinha.' 'Yellow'
    Add-Recommendation 'Drivers Tipo 3 marcados como Isolado: vale no proximo reinicio do Spooler ou reboot. Para aplicar agora: Reparos > Reiniciar o Spooler (pede confirmacao digitada; impressoras redirecionadas somem ate o usuario reconectar).'
    $script:PrintIsoChanged = $true
}

function Offer-SpoolerRestartAfterIsolation {
    if (-not $script:PrintIsoChanged -or $script:DryRun -or $Yes) { return }
    $script:PrintIsoChanged = $false
    Write-Host ''
    Write-Host '  O isolamento dos drivers so vale depois que o Spooler reiniciar.' -ForegroundColor Yellow
    if (Confirm-Action '  Quer reiniciar o Spooler agora? (proxima tela explica o impacto e pede confirmacao)') {
        $script:Sessions = Get-SessionSummary
        Repair-SpoolerRestart
    }
}

# ==============================================================================
# >>>>>>>>>>  STORSVC (Servico de Armazenamento) COM RAM/CPU EXCESSIVA  <<<<<<<<<<<<<<
# ==============================================================================
# Procedimento validado em producao (08/12/2026). Nunca desabilita o StorSvc: so isola
# em processo proprio, volta o inicio para Manual e encerra o processo travado.
$script:StorSvcWatchTask = 'Vigia-StorSvc'
$script:StorSvcWatchFile = Join-Path $script:ConfigDir 'Vigia-StorSvc.ps1'
$script:StorSvcWatchLog  = Join-Path $logPath 'Vigia-StorSvc.log'
# Servicos que NUNCA podem cair junto (se estiverem no mesmo svchost, a correcao e cancelada)
$script:StorSvcNoKill = @('TermService', 'SessionEnv', 'RpcSs', 'RpcEptMapper', 'DcomLaunch', 'Dhcp', 'Dnscache', 'LanmanServer', 'LanmanWorkstation', 'Winmgmt', 'EventLog', 'Netlogon', 'NlaSvc', 'nsi', 'BFE', 'mpssvc', 'Schedule', 'ProfSvc', 'gpsvc', 'UserManager', 'Spooler')

function Get-StorSvcState {
    $s = Get-CimInstance Win32_Service -Filter "Name='StorSvc'" -ErrorAction SilentlyContinue
    if (-not $s) { return $null }
    $o = [ordered]@{ Svc = $s; PID = [int]$s.ProcessId; State = $s.State; StartMode = $s.StartMode; Path = ''; CmdLine = ''; Own = $false; Shared = @(); WSMB = 0; CPU = 0; Handles = 0; Start = $null; ScType = '' }
    $q = (& sc.exe qc StorSvc 2>$null) -join "`n"
    if ($q -match 'TYPE\s*:\s*(\w+)\s+(\S+)') { $o.ScType = "$($Matches[1]) $($Matches[2])"; $o.Own = ($Matches[2] -match 'OWN') }
    if ($o.PID -gt 0) {
        $pr = Get-CimInstance Win32_Process -Filter "ProcessId=$($o.PID)" -ErrorAction SilentlyContinue
        if ($pr) { $o.Path = $pr.ExecutablePath; $o.CmdLine = $pr.CommandLine }
        $o.Shared = @(Get-CimInstance Win32_Service -Filter "ProcessId=$($o.PID)" -ErrorAction SilentlyContinue | Where-Object { $_.Name -ne 'StorSvc' } | ForEach-Object { [pscustomobject]@{ Name = $_.Name; State = $_.State; DisplayName = $_.DisplayName } })
        $p = Get-Process -Id $o.PID -ErrorAction SilentlyContinue
        if ($p) { $o.WSMB = [int]($p.WorkingSet64 / 1MB); $o.CPU = [Math]::Round($p.CPU, 0); $o.Handles = $p.HandleCount; $o.Start = $p.StartTime }
    }
    return [pscustomobject]$o
}

function Diag-StorSvc {
    $sec = 'StorSvc (Servico de Armazenamento)'
    $st = Get-StorSvcState
    if (-not $st) { Add-Audit $sec 'Servico' 'INFO' 'StorSvc nao existe neste Windows'; return $null }
    $lvl = if ($st.WSMB -ge 2048) { 'CRITICO' } elseif ($st.WSMB -ge 1024) { 'ALERTA' } else { 'OK' }
    $age = if ($st.Start) { [Math]::Max(1, ((Get-Date) - $st.Start).TotalMinutes) } else { 0 }
    $cores = if ($age -gt 0) { [Math]::Round($st.CPU / ($age * 60), 2) } else { 0 }
    Add-Audit $sec 'Consumo' $lvl ("PID {0} | {1} | RAM {2:N0} MB | CPU {3:N0} s (media {4} nucleo(s) desde {5}) | handles {6}" -f $st.PID, $st.State, $st.WSMB, $st.CPU, $cores, $(if ($st.Start) { $st.Start.ToString('dd/MM HH:mm') } else { '?' }), $st.Handles)
    if ($st.WSMB -ge 1024 -and $st.Handles -lt 2000) { Add-Audit $sec 'Padrao' 'ALERTA' 'Memoria alta com poucos handles: crescimento de memoria (nao vazamento de handles), igual ao caso validado.' }
    Add-Audit $sec 'Inicio' $(if ($st.StartMode -eq 'Auto') { 'ALERTA' } else { 'OK' }) $(if ($st.StartMode -eq 'Auto') { 'Automatico (o padrao do Windows e Manual, iniciado por gatilho). Alguem ou alguma ferramenta alterou.' } else { $st.StartMode })
    if ($st.State -match 'Stop Pending') { Add-Audit $sec 'Estado' 'CRITICO' 'Preso em STOP_PENDING: Restart-Service nao resolve. Use o reparo (isolar + encerrar o processo).' }
    if ($st.PID -gt 0) {
        $legit = $st.Path -ieq "$env:SystemRoot\System32\svchost.exe" -and $st.CmdLine -match '(?i)-k\s+LocalSystemNetworkRestricted'
        Add-Audit $sec 'Processo' $(if ($legit) { 'OK' } else { 'ALERTA' }) ("{0} {1}" -f $st.Path, $(if ($st.CmdLine) { "| $($st.CmdLine)" } else { '' }))
        if ($st.Shared.Count -gt 0) {
            $names = ($st.Shared | ForEach-Object { $_.Name }) -join ', '
            Add-Audit $sec 'Processo compartilhado' 'ALERTA' "O svchost do StorSvc tambem roda: $names. Encerrar o processo derruba esses servicos por alguns segundos$(if ($names -match 'UmRdpService') { ' (UmRdpService = redirecionamento de unidades/impressoras do RDP)' })."
        } else { Add-Audit $sec 'Processo compartilhado' 'OK' 'StorSvc ja roda em processo proprio' }
    }
    Add-Audit $sec 'Tipo (sc qc)' 'INFO' $st.ScType
    try {
        $ev = @(Get-WinEvent -FilterHashtable @{ LogName = 'Microsoft-Windows-Storsvc/Diagnostic'; Id = 1003; StartTime = (Get-Date).AddHours(-24) } -ErrorAction Stop)
        if ($ev.Count -gt 0) {
            $bursts = $ev | Group-Object { $_.TimeCreated.ToString('dd/MM HH') + ':' + ([int]($_.TimeCreated.Minute / 10) * 10).ToString('00') } | Where-Object { $_.Count -ge 10 } | Sort-Object Name
            $txt = if ($bursts) { 'rajadas: ' + (($bursts | ForEach-Object { "$($_.Name) ($($_.Count))" }) -join ', ') } else { 'sem rajadas' }
            Add-Audit $sec 'Eventos 1003 (24 h)' $(if ($bursts) { 'ALERTA' } else { 'INFO' }) "$($ev.Count) evento(s); $txt. Compare com horario de backup e logoffs."
        } else { Add-Audit $sec 'Eventos 1003 (24 h)' 'OK' 'Nenhum' }
    } catch { Add-Audit $sec 'Eventos 1003' 'INFO' 'Log Microsoft-Windows-Storsvc/Diagnostic vazio ou desativado' }
    try { $null = Get-Volume -ErrorAction Stop | Select-Object -First 1; Add-Audit $sec 'Provedor WMI de armazenamento' 'OK' 'Get-Volume responde' }
    catch {
        $hr = if ($_.Exception.HResult) { '0x{0:X8}' -f $_.Exception.HResult } else { '' }
        Add-Audit $sec 'Provedor WMI de armazenamento' 'ALERTA' "Get-Volume falhou: $($_.Exception.Message) $hr (0x80041031 = propriedade invalida no provedor/volume)"
    }
    # Causa raiz (pendente): volumes, VSS, gatilhos e recuperacao
    $vols = @(Get-CimInstance Win32_Volume -ErrorAction SilentlyContinue)
    $noLetter = @($vols | Where-Object { -not $_.DriveLetter })
    Add-Audit $sec 'Volumes' $(if ($noLetter.Count -gt 10) { 'ALERTA' } else { 'INFO' }) ("{0} volume(s), {1} sem letra{2}" -f $vols.Count, $noLetter.Count, $(if ($noLetter.Count -gt 10) { '. Muitos volumes sem letra: VHDX de perfil (UPD/FSLogix) ou snapshots orfaos' } else { '' }))
    try {
        $sh = @(& vssadmin.exe list shadows 2>$null | Select-String -Pattern 'Shadow Copy Volume|Volume de c.pia de sombra').Count
        Add-Audit $sec 'Copias de sombra (VSS)' $(if ($sh -gt 20) { 'ALERTA' } else { 'INFO' }) "$sh copia(s)"
    } catch { }
    $trig = (& sc.exe qtriggerinfo StorSvc 2>$null | Where-Object { $_ -match '\S' } | Select-Object -Skip 1) -join ' | '
    if ($trig) { Add-Audit $sec 'Gatilhos (qtriggerinfo)' 'INFO' (($trig -replace '\s{2,}', ' ').Substring(0, [Math]::Min(300, ($trig -replace '\s{2,}', ' ').Length))) }
    $fail = (& sc.exe qfailure StorSvc 2>$null | Where-Object { $_ -match 'RESET|ACTIONS|REINICIA|A..ES' }) -join ' | '
    if ($fail) { Add-Audit $sec 'Recuperacao (qfailure)' 'INFO' ($fail -replace '\s{2,}', ' ') }
    $w = Get-ScheduledTask -TaskName $script:StorSvcWatchTask -TaskPath $script:ScheduleTaskPath -ErrorAction SilentlyContinue
    $old = Get-ScheduledTask -TaskName 'Vigia-StorSvc' -TaskPath '\' -ErrorAction SilentlyContinue
    Add-Audit $sec 'Vigia agendado' 'INFO' $(if ($w) { "Ativo ($($w.State)), log $($script:StorSvcWatchLog)" } elseif ($old) { 'Tarefa manual \Vigia-StorSvc encontrada (fora da suite)' } else { 'Nao instalado' })
    if ($old) {
        $act = ($old.Actions | ForEach-Object { $_.Arguments }) -join ' '
        if ($act -match '(?i)C:\\Scripts') { Add-Audit $sec 'Vigia antigo em C:\Scripts' 'ALERTA' 'A tarefa roda como SYSTEM um script em C:\Scripts. Em C:\ os usuarios comuns podem alterar subpastas: um usuario do RDS poderia trocar o script e ganhar SYSTEM. Use o vigia da suite (pasta protegida) e remova a tarefa antiga.' }
    }
    if (Test-Path -LiteralPath $script:StorSvcWatchLog) {
        $last = @(Get-Content -LiteralPath $script:StorSvcWatchLog -Tail 5 -ErrorAction SilentlyContinue)
        if ($last.Count -gt 0) { Add-Audit $sec 'Ultimas acoes do vigia' 'INFO' ($last -join ' | ') }
    }
    if ($st.WSMB -ge 1024 -or $st.State -match 'Pending') { Add-Recommendation 'StorSvc com consumo alto/travado: use Reparos > StorSvc (isola em processo proprio, volta para Manual e encerra o processo; o Windows religa por gatilho).' }
    return $st
}

function Repair-StorSvc {
    $script:CurrentModule = 'StorSvc'
    $st = Diag-StorSvc
    if (-not $st) { return }
    $block = @($st.Shared | Where-Object { $script:StorSvcNoKill -contains $_.Name })
    if ($block.Count -gt 0) { Add-Audit 'StorSvc' 'Reparo' 'CRITICO' "Cancelado: o processo tambem hospeda $($block.Name -join ', '). Encerrar derrubaria servicos criticos. Isole com sc.exe config StorSvc type= own e reinicie o servidor fora do expediente."; return }
    $sharedNames = @($st.Shared | ForEach-Object { $_.Name })
    $runningShared = @($st.Shared | Where-Object { $_.State -eq 'Running' } | ForEach-Object { $_.Name })
    $effect = if ($st.PID -le 0) { 'Nenhum (servico nao esta rodando): so ajusta a configuracao' }
              elseif ($sharedNames.Count -gt 0) { "Encerra o svchost compartilhado: $($sharedNames -join ', ') param por segundos e sao religados$(if ($sharedNames -contains 'UmRdpService') { '. UmRdpService = redirecionamento RDP: unidades/impressoras redirecionadas podem sumir para quem estiver conectado ate reconectar' })" }
              else { 'Encerra so o processo do StorSvc. Sessoes nao caem; o Windows religa o servico por gatilho' }
    Write-Host ''
    Write-Host ("  StorSvc: PID {0}, {1:N0} MB, estado {2}, inicio {3}, {4}" -f $st.PID, $st.WSMB, $st.State, $st.StartMode, $(if ($sharedNames.Count) { "processo compartilhado com $($sharedNames -join ', ')" } else { 'processo proprio' })) -ForegroundColor Cyan
    if (-not (Show-ImpactAndConfirm 'Isolar o StorSvc (type= own, start= demand) e encerrar o processo travado' $effect 'Segundos' 'Nao' $(if ($sharedNames.Count -gt 0) { 'Possivel perda momentanea de redirecionamento RDP' } else { 'Nenhum' }))) { return }
    $sess = Get-SessionSummary
    if ($st.PID -gt 0 -and $sharedNames.Count -gt 0 -and $sess.Total -gt 0) {
        if (-not (Confirm-Typed 'ISOLAR' "O processo e compartilhado e ha $($sess.Total) sessao(oes). Quem usa unidades/impressoras redirecionadas pode precisar reconectar.")) { return }
    } elseif (-not (Confirm-Action '  Confirmar o reparo do StorSvc?')) { return }
    $script:DryRun = $false
    # Backup da configuracao (tipo e inicio) para o Rollback
    $reg = Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Services\StorSvc' -ErrorAction SilentlyContinue
    Add-Backup 'SvcConfig' @{ Name = 'StorSvc'; OldType = [int]$reg.Type; OldStart = [int]$reg.Start; OldDelayed = [int]$reg.DelayedAutostart }
    $out = & sc.exe config StorSvc type= own start= demand 2>&1
    if ($LASTEXITCODE -ne 0) { throw "sc config falhou: $out" }
    Record-Change 'StorSvc tipo/inicio' ("{0} / {1}" -f $st.ScType, $st.StartMode) 'OWN_PROCESS / Manual (demand)' 'Proximo inicio do servico'
    if ($st.PID -gt 0) {
        try { Stop-Process -Id $st.PID -Force -ErrorAction Stop; Record-Change "Processo svchost PID $($st.PID)" "$($st.WSMB) MB" 'encerrado' 'Imediato' }
        catch { Write-Log "  Falha ao encerrar PID $($st.PID): $($_.Exception.Message)" 'Red' }
        Start-Sleep -Seconds 3
        foreach ($n in $runningShared) { Start-Service -Name $n -ErrorAction SilentlyContinue; Write-Log "  Servico $n religado" 'Green' }
    }
    # Validacao: 4 amostras de 15 s
    Write-Log '  Validando por 1 minuto (o Windows religa o StorSvc sozinho por gatilho)...' 'DarkGray'
    for ($i = 0; $i -lt 4; $i++) {
        Start-Sleep -Seconds 15
        $n = Get-StorSvcState
        Write-Log ("  {0:HH:mm:ss}  StorSvc {1}  PID {2}  RAM {3:N0} MB  CPU {4} s" -f (Get-Date), $n.State, $n.PID, $n.WSMB, $n.CPU) 'Gray'
    }
    $n = Get-StorSvcState
    Add-Audit 'StorSvc' 'Resultado' $(if ($n.WSMB -lt 512) { 'OK' } else { 'ALERTA' }) ("Agora: {0}, PID {1}, {2:N0} MB, inicio {3}, {4}" -f $n.State, $n.PID, $n.WSMB, $n.StartMode, $n.ScType)
    Add-Recommendation 'StorSvc mantido em Manual (nao desabilite: compartilhamento de pastas e armazenamento dependem dele). Se voltar a crescer, instale o vigia (Reparos > Vigia do StorSvc) e investigue VHDX de perfil e snapshots VSS.'
}

function Install-StorSvcWatch {
    param([int]$LimitMB = 2048, [int]$EveryMin = 5)
    $dest = $script:ConfigDir
    New-Item -ItemType Directory -Path $dest -Force | Out-Null
    Protect-SuiteFolder $dest
    $body = @'
# Vigia do StorSvc (WTS Suite). Encerra e religa o StorSvc se passar do limite.
# So age se o StorSvc estiver em processo proprio (nunca derruba outros servicos).
$limiteMB = __LIMIT__
$log = '__LOG__'
$svc = Get-CimInstance Win32_Service -Filter "Name='StorSvc'"
if ($svc.ProcessId -gt 0) {
    $p = Get-Process -Id $svc.ProcessId -ErrorAction SilentlyContinue
    if ($p -and ($p.WorkingSet64 / 1MB) -gt $limiteMB) {
        $outros = @(Get-CimInstance Win32_Service -Filter "ProcessId=$($svc.ProcessId)" | Where-Object { $_.Name -ne 'StorSvc' })
        if ($outros.Count -gt 0) {
            "{0:yyyy-MM-dd HH:mm:ss} StorSvc PID {1} com {2:N0} MB - NAO encerrado: processo compartilhado com {3}. Rode o reparo da suite." -f (Get-Date), $p.Id, ($p.WorkingSet64 / 1MB), (($outros | ForEach-Object Name) -join ', ') | Add-Content $log
        } else {
            "{0:yyyy-MM-dd HH:mm:ss} StorSvc PID {1} com {2:N0} MB - encerrado" -f (Get-Date), $p.Id, ($p.WorkingSet64 / 1MB) | Add-Content $log
            Stop-Process -Id $p.Id -Force
            Start-Sleep 5
            Start-Service StorSvc -ErrorAction SilentlyContinue
        }
    }
}
'@
    $body = $body.Replace('__LIMIT__', [string]$LimitMB).Replace('__LOG__', $script:StorSvcWatchLog)
    Set-Content -LiteralPath $script:StorSvcWatchFile -Value $body -Encoding UTF8
    Protect-SuiteFolder $dest
    $a = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$($script:StorSvcWatchFile)`""
    $t = New-ScheduledTaskTrigger -Once -At ((Get-Date).AddMinutes(1)) -RepetitionInterval (New-TimeSpan -Minutes $EveryMin) -RepetitionDuration ([TimeSpan]::FromDays(3650))
    $pr = New-ScheduledTaskPrincipal -UserId 'SYSTEM' -LogonType ServiceAccount -RunLevel Highest
    $se = New-ScheduledTaskSettingsSet -ExecutionTimeLimit (New-TimeSpan -Minutes 3) -MultipleInstances IgnoreNew -StartWhenAvailable
    Register-ScheduledTask -TaskName $script:StorSvcWatchTask -TaskPath $script:ScheduleTaskPath -Action $a -Trigger $t -Principal $pr -Settings $se -Description "WTS Suite: encerra e religa o StorSvc se passar de $LimitMB MB (so se estiver em processo proprio). Log: $($script:StorSvcWatchLog)" -Force | Out-Null
    Add-Audit 'StorSvc' 'Vigia' 'OK' "A cada $EveryMin min como SYSTEM, limite $LimitMB MB. Script em $($script:StorSvcWatchFile) (pasta protegida). Log em $($script:StorSvcWatchLog)."
    $old = Get-ScheduledTask -TaskName 'Vigia-StorSvc' -TaskPath '\' -ErrorAction SilentlyContinue
    if ($old) { Add-Recommendation 'Existe tambem a tarefa manual \Vigia-StorSvc (C:\Scripts). Remova-a para nao rodarem duas: Unregister-ScheduledTask -TaskName Vigia-StorSvc -TaskPath \ ' }
}

function Remove-StorSvcWatch {
    $t = Get-ScheduledTask -TaskName $script:StorSvcWatchTask -TaskPath $script:ScheduleTaskPath -ErrorAction SilentlyContinue
    if ($t) { Unregister-ScheduledTask -TaskName $script:StorSvcWatchTask -TaskPath $script:ScheduleTaskPath -Confirm:$false; Add-Audit 'StorSvc' 'Vigia' 'OK' 'Removido' }
    else { Add-Audit 'StorSvc' 'Vigia' 'INFO' 'Nao estava instalado' }
}

# ==============================================================================
# >>>>>>>>>>>>>>>>>>>>>>>>>>  ANALISE INTELIGENTE (12.0)  <<<<<<<<<<<<<<<<<<<<<<<<<<
# ==============================================================================
# Analisa o servidor com o que a suite ja sabe fazer: roda as auditorias e SIMULA
# cada modulo de otimizacao. Cada problema vira uma sugestao com:
#   o que esta errado, por que importa, o que sera feito, risco, quando vale e
#   se afeta quem esta conectado.
# Nada e alterado na analise. So o que o operador ACEITAR e aplicado, com backup
# (Rollback) e as mesmas travas da suite: nunca reinicia servidor, rede,
# TermService ou Spooler, e acoes de alto impacto continuam pedindo confirmacao.
# As regras levam em conta RAM, usuarios conectados, RDS ou TSplus e WinThor.
$script:SmartResult   = $null
$script:SmartDir      = Join-Path $logPath 'WTS_Analise'
$script:SmartLastFile = Join-Path $script:SmartDir 'UltimaAnalise.json'
$script:SmartSevRank  = @{ Critico = 0; Alto = 1; Medio = 2; Baixo = 3 }
$script:SmartSevPts   = @{ Critico = 15; Alto = 8; Medio = 4; Baixo = 1 }

function New-SmartFinding {
    param(
        [string]$Id, [string]$Titulo, [string]$Categoria,
        [ValidateSet('Critico', 'Alto', 'Medio', 'Baixo')][string]$Severidade,
        [string]$Problema, [string]$PorQue = '', [string]$Correcao = '',
        [ValidateSet('Seguro', 'Moderado', 'Janela de manutencao')][string]$Risco = 'Seguro',
        [string]$Usuarios = 'Nao afeta quem esta conectado', [string]$Quando = 'Imediato',
        [bool]$Automatica = $true, [bool]$Recomendada = $true, [string[]]$Detalhes = @(),
        [string]$Pagina = '', [string]$Digitar = '', [bool]$BloqueiaComSessoes = $false, [string]$Ganho = ''
    )
    return [pscustomobject]@{
        Id = $Id; Severidade = $Severidade; Titulo = $Titulo; Categoria = $Categoria
        Problema = $Problema; PorQue = $PorQue; Correcao = $Correcao
        Risco = $Risco; Usuarios = $Usuarios; Quando = $Quando
        Automatica = $Automatica; Recomendada = ($Automatica -and $Recomendada)
        Detalhes = @($Detalhes); Pagina = $Pagina; Digitar = $Digitar; BloqueiaComSessoes = $BloqueiaComSessoes
        Ordem = $script:SmartSevRank[$Severidade]; Ganho = $Ganho; Ignorada = $false; Prioridade = 0
    }
}

function Get-SmartContext {
    $cs = Get-CimInstance Win32_ComputerSystem -ErrorAction SilentlyContinue
    $script:Sessions = Get-SessionSummary
    $m = Get-QuickMetrics
    $br = @(Get-Process msedge, chrome -ErrorAction SilentlyContinue | Where-Object { $_.SessionId -gt 0 })
    return [pscustomobject]@{
        RamGB = Get-RamGB; Sessoes = $script:Sessions.Total; Ativas = $script:Sessions.Active; Desconectadas = $script:Sessions.Disconnected
        Rds = [bool](Get-RdsRoleInstalled); TSplus = [bool](Get-TSplusInfo).Installed
        WinThor = @(Get-Process PCSIS* -ErrorAction SilentlyContinue).Count
        Dominio = [bool]($cs -and $cs.PartOfDomain); PagefileAuto = [bool]($cs -and $cs.AutomaticManagedPagefile)
        Navegadores = $br.Count; NavegadoresMB = [int](($br | Measure-Object WorkingSet64 -Sum).Sum / 1MB)
        DesconectadasMB = $(if ($script:Sessions.Disconnected -gt 0) { Get-SmartDisconnectedMB } else { 0 })
        Metricas = $m
    }
}

function Get-SmartOptCatalog {
    # Modulos de otimizacao que a analise simula. Vars = flags usadas so durante o passo.
    $ram = Get-RamGB
    return @(
        @{ Id = 'opt.v7'; Titulo = 'Corrigir residuos do otimizador antigo (V7)'; Categoria = 'Rede e estabilidade'; Fn = { Opt-RepairV7 }; Vars = @{ Cfg_RepairV7Rss = $false; Cfg_RepairV7NetBIOS = $false }; Quando = 'Novas conexoes / reinicio do Spooler'
           PorQue = 'O V7 deixava autotuning TCP restrito (RDP e copias lentas), busca do Iniciar quebrada, tarefas do Defender desligadas e chaves de impressao nao documentadas que travam o Spooler.'
           Correcao = 'Devolve cada item ao padrao recomendado, com backup.' }
        @{ Id = 'opt.rdptcp'; Titulo = 'RDP somente por TCP'; Categoria = 'Sessoes RDP'; Fn = { Opt-RdpTcpOnly }; Vars = @{}; Quando = 'Novas conexoes (sessoes abertas nao caem)'
           PorQue = 'Com UDP ligado, redes e VPNs instaveis causam tela preta e congelamento da sessao. So TCP e mais estavel para ERP.'
           Correcao = 'Politica SelectTransport = 1 (Usar somente TCP).' }
        @{ Id = 'opt.fairshare'; Titulo = 'Fair Share de CPU, disco e rede'; Categoria = 'Desempenho'; Fn = { Opt-FairShare }; Vars = @{}; Quando = 'Reboot'
           PorQue = 'Desligado, um unico usuario pesado (relatorio, planilha grande) consegue deixar todos os outros lentos.'
           Correcao = 'Liga o Fair Share do RDS (divide CPU, disco e rede entre as sessoes).' }
        @{ Id = 'opt.power'; Titulo = 'Plano de energia Alto desempenho'; Categoria = 'Desempenho'; Fn = { Opt-PowerPlan }; Vars = @{}; Quando = 'Imediato'
           PorQue = 'No plano Equilibrado a CPU da VM demora a acelerar: logons e telas do ERP ficam mais lentos com varios usuarios.'
           Correcao = 'Ativa o plano Alto desempenho.' }
        @{ Id = 'opt.services'; Titulo = 'Desligar servicos inuteis em servidor RDS'; Categoria = 'Desempenho'; Fn = { Opt-Services }; Vars = @{}; Quando = 'Imediato'
           PorQue = 'Telemetria, SysMain (Superfetch), Xbox e Mapas consomem CPU, disco e RAM sem servir a nenhum usuario do RDS.'
           Correcao = 'Desativa e para esses servicos. Busca, Spooler, Windows Update e Defender sao preservados.' }
        @{ Id = 'opt.usersvc'; Titulo = 'Servicos por usuario (OneSync, Contatos, Mensagens)'; Categoria = 'Desempenho'; Fn = { Opt-UserServiceTemplates }; Vars = @{}; Quando = 'Proximo logon de cada usuario'
           PorQue = 'Cada sessao RDP cria uma copia desses servicos. Com muitos usuarios, sao dezenas de processos inuteis.'
           Correcao = 'Desativa so o modelo: vale para os proximos logons, sessoes atuais nao sao tocadas.' }
        @{ Id = 'opt.browser'; Titulo = 'Edge e Chrome sem execucao em segundo plano'; Categoria = 'Memoria'; Fn = { Opt-BrowserPolicies }; Vars = @{}; Quando = 'Proxima abertura do navegador'
           PorQue = 'Por padrao o Edge abre no logon (Startup Boost) e os dois continuam rodando depois de fechados, em cada sessao.'
           Correcao = 'Politicas de maquina: sem Startup Boost e sem modo em segundo plano.' }
        @{ Id = 'opt.cpu'; Titulo = 'Prioridade de CPU para os programas dos usuarios'; Categoria = 'Desempenho'; Fn = { Opt-CpuScheduling }; Vars = @{}; Quando = 'Imediato'
           PorQue = 'O padrao de servidor favorece servicos em segundo plano. Para RDS, a resposta das janelas dos usuarios importa mais.'
           Correcao = 'Win32PrioritySeparation = 0x26 (intervalos curtos, reforco ao primeiro plano).' }
        @{ Id = 'opt.temp'; Titulo = 'Limpar arquivos temporarios antigos'; Categoria = 'Disco'; Fn = { Opt-TempCleanup }; Vars = @{ TempDaysOld = 7 }; Quando = 'Imediato'
           PorQue = 'TEMP do Windows, relatorios de erro e TEMP de perfis deslogados acumulam gigas com o tempo.'
           Correcao = 'Apaga arquivos com mais de 7 dias. Perfis de quem esta conectado e C:\Temp nao sao tocados.' }
        @{ Id = 'opt.hiber'; Titulo = 'Desligar a hibernacao'; Categoria = 'Disco'; Fn = { Opt-Hibernation }; Vars = @{}; Quando = 'Imediato'
           PorQue = 'Servidor nao hiberna. O hiberfil.sys ocupa no disco algo proximo do tamanho da RAM.'
           Correcao = 'powercfg /hibernate off (libera o hiberfil.sys).' }
        @{ Id = 'opt.tasks'; Titulo = 'Tarefas agendadas de telemetria'; Categoria = 'Desempenho'; Fn = { Opt-ScheduledTasks }; Vars = @{}; Quando = 'Imediato'
           PorQue = 'Compatibility Appraiser, CEIP e coleta de diagnostico rodam pesado em horario aleatorio e nao servem a servidor RDS.'
           Correcao = 'Desabilita essas tarefas. Defender, Windows Update e desfragmentacao (TRIM) sao mantidos.' }
        @{ Id = 'opt.policies'; Titulo = 'Politicas de maquina (telemetria, Cortana, sugestoes)'; Categoria = 'Desempenho'; Fn = { Opt-MachinePolicies }; Vars = @{}; Quando = 'Imediato / proximo logon'
           PorQue = 'Busca na web, sugestoes de apps, animacao do primeiro logon e Server Manager abrindo deixam o logon mais lento e gastam recursos.'
           Correcao = 'Grava politicas de maquina equivalentes as de GPO.' }
        @{ Id = 'opt.heap'; Titulo = 'Desktop heap para muitas janelas (ERP)'; Categoria = 'Estabilidade'; Fn = { Opt-HeapAndSession }; Vars = @{ Heap_InteractiveKB = 0; Heap_NonInteractiveKB = 0; Heap_SessionViewSizeMB = 0; TSplus_CleanOldIniLines = $false }; Quando = 'Reboot'
           PorQue = 'Com heap pequeno, usuarios com muitas telas abertas veem janelas que nao abrem, menus em branco e "memoria insuficiente" com RAM sobrando.'
           Correcao = 'Ajusta SharedSection e SessionViewSize pelos valores calculados para a RAM deste servidor.' }
        @{ Id = 'opt.ntfs'; Titulo = 'Ajustes de NTFS'; Categoria = 'Disco'; Fn = { Opt-Ntfs }; Vars = @{ Cfg_NtfsLastAccess = $true; Cfg_NtfsMemoryUsage = ($ram -ge 16); Cfg_Ntfs8dot3 = $false }; Quando = 'Reboot'
           PorQue = 'Gravar a data de ultimo acesso a cada leitura gera escrita desnecessaria em disco virtual.'
           Correcao = 'Desliga o ultimo acesso' + $(if ($ram -ge 16) { ' e amplia o cache de metadados (RAM >= 16 GB).' } else { '.' }) }
        @{ Id = 'opt.defprofile'; Titulo = 'Perfil padrao leve para novos usuarios'; Categoria = 'Desempenho'; Fn = { Opt-DefaultUserProfile }; Vars = @{ Cfg_DefaultUserNoBgApps = $false }; Quando = 'Novos perfis'
           PorQue = 'Efeitos visuais e conteudo sugerido pesam no RDP e na CPU de cada sessao nova.'
           Correcao = 'Ajusta o perfil Default (usuarios existentes nao sao alterados). Copia da hive guardada para rollback.' }
        @{ Id = 'opt.print3'; Titulo = 'Isolar drivers de impressora antigos (Tipo 3)'; Categoria = 'Impressao'; Fn = { Opt-IsolateType3Drivers }; Vars = @{ Cfg_PrintIsolateIncludeNone = $false }; Quando = 'Proximo reinicio do Spooler ou reboot'
           PorQue = 'Driver Tipo 3 com defeito derruba o Spooler e a impressao para todos. Isolado, so ele falha.'
           Correcao = 'Marca os drivers Tipo 3 como Isolado (igual ao Gerenciamento de Impressao). A suite nao reinicia o Spooler.' }
        @{ Id = 'opt.pagefile'; Titulo = 'Pagefile fixo e dimensionado'; Categoria = 'Memoria'; Fn = { Opt-Pagefile }; Vars = @{ PagefileSizeGB = 0 }; Quando = 'Reboot'
           PorQue = 'Com memoria comprometida alta, o pagefile automatico cresce aos poucos e fragmenta; programas podem falhar por falta de memoria virtual.'
           Correcao = 'Fixa o pagefile em C: em metade da RAM (8 a 32 GB), se houver espaco.' }
    )
}

function Get-SmartFixAction {
    # Devolve o que executar para aplicar uma sugestao (sem montar codigo a partir de texto)
    param([string]$Id)
    if ($Id -like 'opt.*') {
        $e = Get-SmartOptCatalog | Where-Object { $_.Id -eq $Id } | Select-Object -First 1
        if ($e) { return @{ Titulo = $e.Titulo; Fn = $e.Fn; Vars = $e.Vars } }
        return $null
    }
    if ($Id -match '^fix\.svc\.([A-Za-z0-9_]+)$') {
        $n = $Matches[1]
        $mode = if ($n -eq 'WSearch') { 'AutomaticDelayed' } else { 'Manual' }
        return @{ Titulo = "Reativar servico $n"; Fn = { Fix-SmartServiceStart -Name $SmartSvcName -Mode $SmartSvcMode }; Vars = @{ SmartSvcName = $n; SmartSvcMode = $mode } }
    }
    switch ($Id) {
        'fix.rss'        { return @{ Titulo = 'Reativar RSS global'; Fn = { Fix-SmartRss }; Vars = @{} } }
        'fix.storsvc'    { return @{ Titulo = 'StorSvc: isolar e liberar a memoria'; Fn = { Repair-StorSvc }; Vars = @{} } }
        'fix.time'       { return @{ Titulo = 'Sincronizar a hora com o dominio'; Fn = { Repair-TimeSync }; Vars = @{} } }
        'fix.printqueue' { return @{ Titulo = 'Remover trabalhos de impressao travados'; Fn = { Repair-PrintQueue }; Vars = @{} } }
        'fix.disclimit'  { return @{ Titulo = 'Limite para sessoes desconectadas (8 h)'; Fn = { Fix-SmartDisconnectLimit }; Vars = @{} } }
        'fix.av'         { return @{ Titulo = 'Exclusoes recomendadas no Defender'; Fn = { Fix-SmartAvExclusions }; Vars = @{} } }
        'fix.redir'      { return @{ Titulo = 'Liberar clipboard e redirecionamentos do RDP'; Fn = { Fix-SmartRdpRedirection }; Vars = @{} } }
        'fix.compclean'  { return @{ Titulo = 'Limpeza do WinSxS (DISM)'; Fn = { Repair-ComponentCleanup }; Vars = @{} } }
        'fix.chkscan'    { return @{ Titulo = 'CHKDSK somente leitura'; Fn = { Repair-ChkdskReadOnly }; Vars = @{} } }
    }
    return $null
}

# ---------- correcoes novas (as demais reutilizam funcoes da suite) ----------
function Fix-SmartRss {
    $off = Get-NetOffloadGlobalSetting -ErrorAction Stop
    if ("$($off.ReceiveSideScaling)" -ne 'Disabled') { Write-Log '  = RSS ja esta ativo' 'DarkGray'; return }
    if ((Get-SessionSummary).Total -gt 0) { Add-Warn 'Ha sessoes conectadas: RSS nao foi alterado. Rode sem usuarios (alguns drivers piscam a rede na troca).'; return }
    if (-not $script:DryRun) {
        Add-Backup 'Rss' @{ OldValue = 'Disabled' }
        Set-NetOffloadGlobalSetting -ReceiveSideScaling Enabled -ErrorAction Stop
    }
    Record-Change 'RSS global' 'Disabled' 'Enabled' 'Imediato (reboot recomendado)'
}

function Fix-SmartServiceStart {
    # Volta o tipo de inicio de um servico desativado pelo V7. Nao inicia o servico agora.
    param([string]$Name, [ValidateSet('Manual', 'AutomaticDelayed')][string]$Mode = 'Manual')
    $info = Get-SvcStartInfo $Name
    if (-not $info) { Write-Log "  - $Name nao existe neste sistema" 'DarkGray'; return }
    $old = Convert-StartText $info.Start $info.Delayed
    if ($info.Start -ne 4) { Write-Log "  = $Name ja nao esta desativado ($old)" 'DarkGray'; return }
    if (-not $script:DryRun) {
        Add-Backup 'Service' @{ Name = $Name; Start = $info.Start; Delayed = $info.Delayed; WasRunning = $false; Template = $false }
        Set-SvcStartRaw -Name $Name -Mode $Mode
    }
    Record-Change "Servico $Name" $old $Mode 'Proximo uso ou boot (nao e iniciado agora)'
}

function Fix-SmartDisconnectLimit {
    $pol = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows NT\Terminal Services'
    Set-RegValue $pol 'MaxDisconnectionTime' 28800000 -Item 'Encerrar sessoes desconectadas apos 8 h' -Effect 'Novas desconexoes' | Out-Null
    Add-Recommendation 'Limite de 8 h para sessoes desconectadas gravado na politica local. Se houver GPO de dominio para isso, ela prevalece.'
}

function Fix-SmartAvExclusions {
    $items = @(Get-AvExclusionSuggestions | Where-Object { -not $_.JaExiste -and $_.Grupo -ne 'Impressao' })
    Apply-DefenderExclusions -Items $items
}

function Get-SmartRdpBlocked {
    $pol = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows NT\Terminal Services'
    $ws  = 'HKLM:\SYSTEM\CurrentControlSet\Control\Terminal Server\WinStations\RDP-Tcp'
    $out = @()
    foreach ($n in @('fDisableClip', 'fDisableCdm', 'fDisableCpm')) {
        foreach ($k in @($pol, $ws)) {
            $st = Get-RegState $k $n
            if ($st.Existed -and $st.Value -eq 1) { $out += [pscustomobject]@{ Nome = $n; Chave = $k } }
        }
    }
    return $out
}

function Fix-SmartRdpRedirection {
    $names = @{ fDisableClip = 'Clipboard'; fDisableCdm = 'Unidades'; fDisableCpm = 'Impressoras' }
    foreach ($b in Get-SmartRdpBlocked) {
        Set-RegValue $b.Chave $b.Nome 0 -Item ("Liberar {0} ({1})" -f $names[$b.Nome], $b.Nome) -Effect 'Proxima conexao de cada usuario' | Out-Null
    }
    Add-Recommendation 'Se o bloqueio de redirecionamento vier de GPO do dominio, ele volta no proximo gpupdate: ajuste a GPO.'
}

# ---------- motor ----------
function Invoke-SmartWithVars {
    # Executa um passo com flags temporarias e devolve as flags originais no fim
    param([hashtable]$Vars, [scriptblock]$Body)
    $saved = @{}
    foreach ($k in @($Vars.Keys)) {
        $saved[$k] = Get-Variable -Name $k -Scope Script -ValueOnly -ErrorAction SilentlyContinue
        Set-Variable -Name $k -Value $Vars[$k] -Scope Script
    }
    try { & $Body }
    finally { foreach ($k in @($saved.Keys)) { Set-Variable -Name $k -Value $saved[$k] -Scope Script } }
}

function Invoke-SmartDryRun {
    param([hashtable]$Entry)
    $script:DryRun = $true
    $script:ChangeLog = New-Object System.Collections.ArrayList
    $script:CurrentModule = $Entry.Titulo
    $script:ModuleWarnings = 0; $script:ModuleChanges = 0
    $err = $null
    try { Invoke-SmartWithVars $Entry.Vars $Entry.Fn } catch { $err = $_.Exception.Message }
    return [pscustomobject]@{ Changes = @($script:ChangeLog); Error = $err }
}

function Get-SmartAudit {
    param([string]$Section, [string]$Item)
    if (-not $script:Audit.Contains($Section)) { return $null }
    return @($script:Audit[$Section] | Where-Object { $_.Item -eq $Item }) | Select-Object -First 1
}

function Get-SmartScore {
    param([object[]]$Findings)
    $pts = 0
    foreach ($f in $Findings) { if (-not $f.Ignorada) { $pts += $script:SmartSevPts[[string]$f.Severidade] } }
    $score = [int][Math]::Max(0, [Math]::Min(100, 100 - $pts))
    $faixa = if ($score -ge 90) { 'Excelente' } elseif ($score -ge 75) { 'Bom' } elseif ($score -ge 55) { 'Atencao' } else { 'Critico' }
    return [pscustomobject]@{ Pontuacao = $score; Faixa = $faixa }
}

# ---------- 12.1: inteligencia extra (eventos, tendencia, ganho, prioridade, ignoradas) ----------
$script:SmartIgnoreFile = Join-Path $script:ConfigDir 'analise_ignoradas.json'

function Get-SmartEventSignals {
    # Le 7 dias de eventos do Windows e traduz os conhecidos em sinais que reforcam ou criam sugestoes
    param([int]$Days = 7)
    $sig = @{}
    $start = (Get-Date).AddDays(-$Days)
    $addSig = {
        param($Key, $Ev)
        if (-not $sig.ContainsKey($Key)) { $sig[$Key] = [pscustomobject]@{ Count = 0; Last = $Ev.TimeCreated; Sample = '' } }
        $s = $sig[$Key]; $s.Count++
        if ($Ev.TimeCreated -gt $s.Last) { $s.Last = $Ev.TimeCreated }
        if (-not $s.Sample) {
            $msg = ("$($Ev.Message)" -split "`n" | Select-Object -First 1)
            $txt = "{0} (ID {1}) {2:dd/MM HH:mm}: {3}" -f $Ev.ProviderName, $Ev.Id, $Ev.TimeCreated, ("$msg".Trim() -replace '\s+', ' ')
            $s.Sample = $txt.Substring(0, [Math]::Min(240, $txt.Length))
        }
    }
    try {
        $sys = @(Get-WinEvent -FilterHashtable @{ LogName = 'System'; Id = @(243, 129, 153, 7, 51, 55, 98, 7031, 7034, 2004, 129, 134, 36, 47, 5719, 3210, 1014, 2013); StartTime = $start } -MaxEvents 3000 -ErrorAction Stop)
    } catch { $sys = @() }
    foreach ($e in $sys) {
        $pn = "$($e.ProviderName)"
        switch -Regex ($pn) {
            '^Win32k$'                                   { if ($e.Id -eq 243) { & $addSig 'heap' $e } }
            '^(disk|viostor|vioscsi|storvsc|stornvme|storahci|iaStor\w*)$' { if ($e.Id -in 129, 153, 7, 51) { & $addSig 'disk' $e } }
            '^Ntfs$|^Microsoft-Windows-Ntfs$'             { if ($e.Id -in 55, 98 -and $e.Level -le 3) { & $addSig 'ntfs' $e } }
            '^Service Control Manager$'                  { if ($e.Id -in 7031, 7034 -and "$($e.Properties[0].Value)" -match '(?i)spool|impress') { & $addSig 'spooler' $e } }
            'Resource-Exhaustion-Detector'               { if ($e.Id -eq 2004) { & $addSig 'lowmem' $e } }
            'Time-Service'                               { if ($e.Id -in 129, 134, 36, 47) { & $addSig 'time' $e } }
            '^NETLOGON$'                                 { if ($e.Id -in 5719, 3210) { & $addSig 'dc' $e } }
            'DNS Client'                                 { if ($e.Id -eq 1014) { & $addSig 'dns' $e } }
            '^(Srv|Microsoft-Windows-SMBServer)$'        { if ($e.Id -eq 2013) { & $addSig 'diskfull' $e } }
        }
    }
    try {
        $app = @(Get-WinEvent -FilterHashtable @{ LogName = 'Application'; Id = @(1000, 1002, 1511, 1515); StartTime = $start } -MaxEvents 3000 -ErrorAction Stop)
    } catch { $app = @() }
    foreach ($e in $app) {
        $pn = "$($e.ProviderName)"
        if ($pn -match 'Application (Error|Hang)' -and "$($e.Properties[0].Value)" -match '(?i)^pcsis') { & $addSig 'erpcrash' $e }
        elseif ($pn -match 'User Profiles? Service' -and $e.Id -in 1511, 1515) { & $addSig 'tempprofile' $e }
    }
    return $sig
}

function Get-SmartDisconnectedMB {
    # RAM somada dos processos das sessoes desconectadas
    try {
        $map = Get-SessionUserMap
        $ids = @($map.Keys | Where-Object { $map[$_].State -eq 'Desconectada' })
        if ($ids.Count -eq 0) { return 0 }
        return [int]((Get-Process -ErrorAction SilentlyContinue | Where-Object { $ids -contains $_.SessionId } | Measure-Object WorkingSet64 -Sum).Sum / 1MB)
    } catch { return 0 }
}

function Get-SmartTrend {
    # Tendencia pelo historico (C:\Logs\WTS_Historico): disco livre por dia e memoria
    $rows = @(Get-SuiteHistory -Days 30 | Where-Object { $null -ne $_.DiscoLivreGB })
    $out = [ordered]@{ Pontos = $rows.Count; Dias = 0; DiscoGBDia = $null; DiscoDiasAteCheio = $null; RamInicio = $null; RamFim = $null }
    if ($rows.Count -lt 8) { return [pscustomobject]$out }
    $t0 = ($rows | Sort-Object Data | Select-Object -First 1).Data
    $span = ((($rows | Sort-Object Data | Select-Object -Last 1).Data) - $t0).TotalDays
    $out.Dias = [Math]::Round($span, 1)
    if ($span -lt 3) { return [pscustomobject]$out }
    # Regressao linear simples: GB livres x dias
    $n = $rows.Count; $sx = 0.0; $sy = 0.0; $sxx = 0.0; $sxy = 0.0
    foreach ($r in $rows) { $x = ($r.Data - $t0).TotalDays; $y = [double]$r.DiscoLivreGB; $sx += $x; $sy += $y; $sxx += $x * $x; $sxy += $x * $y }
    $den = ($n * $sxx - $sx * $sx)
    if ($den -ne 0) {
        $slope = ($n * $sxy - $sx * $sy) / $den
        $out.DiscoGBDia = [Math]::Round($slope, 2)
        $last = [double](($rows | Sort-Object Data | Select-Object -Last 1).DiscoLivreGB)
        if ($slope -lt -0.05) { $out.DiscoDiasAteCheio = [int]([Math]::Max(0, $last / -$slope)) }
    }
    $ram = @($rows | Where-Object { $null -ne $_.RAM } | Sort-Object Data)
    if ($ram.Count -ge 8) {
        $k = [Math]::Max(3, [int]($ram.Count / 5))
        $out.RamInicio = [Math]::Round((($ram | Select-Object -First $k) | Measure-Object RAM -Average).Average, 0)
        $out.RamFim = [Math]::Round((($ram | Select-Object -Last $k) | Measure-Object RAM -Average).Average, 0)
    }
    return [pscustomobject]$out
}

function Get-SmartIgnored {
    $h = @{}
    if (Test-Path -LiteralPath $script:SmartIgnoreFile) {
        try {
            $o = Get-Content -LiteralPath $script:SmartIgnoreFile -Raw -Encoding UTF8 -ErrorAction Stop | ConvertFrom-Json
            foreach ($p in $o.PSObject.Properties) { $h[$p.Name] = "$($p.Value)" }
        } catch { }
    }
    return $h
}

function Set-SmartIgnored {
    # Lembra que uma sugestao nao se aplica a este servidor (ex.: bloqueio de clipboard proposital)
    param([string]$Id, [bool]$On)
    if ($Id -notmatch '^(opt|fix|man)\.[A-Za-z0-9_.]+$') { throw "Id de sugestao invalido: $Id" }
    $h = Get-SmartIgnored
    if ($On) { $h[$Id] = "ignorada em $(Get-Date -Format 'dd/MM/yyyy HH:mm') por $env:USERDOMAIN\$env:USERNAME" } else { [void]$h.Remove($Id) }
    if (-not (Test-Path -LiteralPath $script:ConfigDir)) { New-Item -ItemType Directory -Path $script:ConfigDir -Force | Out-Null; Protect-SuiteFolder $script:ConfigDir }
    Set-Content -LiteralPath $script:SmartIgnoreFile -Value (ConvertTo-Json -InputObject $h) -Encoding UTF8
    Protect-SuiteFile $script:SmartIgnoreFile
    # Atualiza a ultima analise salva para a tela refletir na hora
    if (Test-Path -LiteralPath $script:SmartLastFile) {
        try {
            $res = Get-Content -LiteralPath $script:SmartLastFile -Raw -Encoding UTF8 | ConvertFrom-Json
            foreach ($s in @($res.Sugestoes)) {
                if ($s.Id -eq $Id) {
                    $s | Add-Member -NotePropertyName Ignorada -NotePropertyValue $On -Force
                    if ($On) { $s | Add-Member -NotePropertyName Recomendada -NotePropertyValue $false -Force }
                }
            }
            $sc = Get-SmartScore @($res.Sugestoes)
            $res.Pontuacao = $sc.Pontuacao; $res.Faixa = $sc.Faixa
            Set-Content -LiteralPath $script:SmartLastFile -Value (ConvertTo-Json -InputObject $res -Depth 5) -Encoding UTF8
            $script:GuiExtra = $res
        } catch { }
    }
    Write-Log ("Sugestao {0} {1}." -f $Id, $(if ($On) { 'ignorada: sai da pontuacao e nao volta a ser marcada' } else { 'voltou a ser considerada' })) 'Cyan'
}

function Find-SmartItem { param($List, [string]$Id) return @($List | Where-Object { $_.Id -eq $Id }) | Select-Object -First 1 }

function Set-SmartSeverity {
    # So aumenta a gravidade (nunca rebaixa)
    param($F, [string]$Sev)
    if ($script:SmartSevRank[$Sev] -lt $script:SmartSevRank[$F.Severidade]) { $F.Severidade = $Sev; $F.Ordem = $script:SmartSevRank[$Sev] }
}

function Add-SmartInsights {
    # Cruza eventos, historico e consumo com as sugestoes ja encontradas
    param($List, $Ctx, $Sig, $Trend)
    $m = $Ctx.Metricas
    $ev = { param($k) $s = $Sig[$k]; if ($s) { " Windows registrou {0} ocorrencia(s) em 7 dias (ultima {1:dd/MM HH:mm})." -f $s.Count, $s.Last } else { '' } }

    # Desktop heap: evento 243 = janela que nao abre por falta de heap
    $heap = Find-SmartItem $List 'opt.heap'
    if ($Sig['heap']) {
        if ($heap) { Set-SmartSeverity $heap 'Alto'; $heap.Problema += (& $ev 'heap') + ' Evento 243 = falha de desktop heap.' }
        else {
            [void]$List.Add((New-SmartFinding -Id 'man.heap' -Titulo 'Falhas de desktop heap mesmo com heap ajustado' -Categoria 'Estabilidade' -Severidade 'Alto' -Automatica $false -Pagina 'heap' `
                -Problema ("Evento 243 (Win32k).{0}" -f (& $ev 'heap')) -PorQue 'Usuarios veem janelas que nao abrem e menus em branco.' -Detalhes @($Sig['heap'].Sample) `
                -Correcao 'Se o ajuste de heap foi feito e o servidor ainda nao reiniciou, ele so vale apos o reboot. Se ja reiniciou, aumente o heap interativo na pagina Heap / TSplus.'))
        }
    }
    # WinThor fechando sozinho: cruza com heap e antivirus
    if ($Sig['erpcrash']) {
        $why = @()
        if ($heap -or $Sig['heap']) { $why += 'desktop heap (ver sugestao de heap)' }
        $av = Find-SmartItem $List 'fix.av'
        if ($av -and ($av.Detalhes -join ' ') -match 'WinThor|PCSIS') { $why += 'antivirus escaneando os modulos do WinThor'; Set-SmartSeverity $av 'Alto'; $av.Problema += ' O WinThor travou ou fechou nesta semana.' }
        if ($m.Commit -ge 85) { $why += "memoria comprometida em $($m.Commit)%" }
        [void]$List.Add((New-SmartFinding -Id 'man.erp' -Titulo 'WinThor travando ou fechando sozinho' -Categoria 'Estabilidade' -Severidade 'Medio' -Automatica $false -Pagina 'diag' `
            -Problema ("Erros/travamentos de modulos PCSIS.{0}" -f (& $ev 'erpcrash')) -Detalhes @($Sig['erpcrash'].Sample) `
            -PorQue $(if ($why.Count) { 'Causas provaveis encontradas neste servidor: ' + ($why -join '; ') + '.' } else { 'Nenhuma causa comum encontrada aqui (heap, antivirus, memoria): vale abrir chamado no suporte do WinThor com o log do evento.' }) `
            -Correcao 'Aplique as sugestoes ligadas as causas acima. Se continuar, use Diagnosticos > Oracle e WinThor.'))
    }
    # Spooler caindo: driver antigo e o suspeito numero 1
    if ($Sig['spooler']) {
        $p3 = Find-SmartItem $List 'opt.print3'
        if ($p3) { Set-SmartSeverity $p3 'Alto'; $p3.Recomendada = $true; $p3.Problema += (& $ev 'spooler') + ' O Spooler caiu: isolar os drivers Tipo 3 e a correcao classica.' }
        else {
            [void]$List.Add((New-SmartFinding -Id 'man.spoolcrash' -Titulo 'Spooler de impressao caindo' -Categoria 'Impressao' -Severidade 'Alto' -Automatica $false -Pagina 'repair' `
                -Problema ("Eventos 7031/7034 do Spooler.{0}" -f (& $ev 'spooler')) -PorQue 'Cada queda derruba a impressao de todos os usuarios.' -Detalhes @($Sig['spooler'].Sample) `
                -Correcao 'Nao ha drivers Tipo 3 para isolar. Veja qual driver aparece no evento e atualize para Tipo 4 ou Easy Print.'))
        }
    }
    # Sem memoria virtual
    if ($Sig['lowmem']) {
        $ram = Find-SmartItem $List 'man.ram'
        if ($ram) { Set-SmartSeverity $ram 'Critico'; $ram.Problema += (& $ev 'lowmem') + ' Evento 2004 = Windows ficou sem memoria virtual.' }
        else {
            [void]$List.Add((New-SmartFinding -Id 'man.ram' -Titulo 'Windows ficou sem memoria nesta semana' -Categoria 'Memoria' -Severidade 'Alto' -Automatica $false -Pagina 'sess' `
                -Problema ("Evento 2004 (pouca memoria virtual).{0} Agora: RAM {1}%, commit {2}%." -f (& $ev 'lowmem'), $m.RAM, $m.Commit) -Detalhes @($Sig['lowmem'].Sample) `
                -PorQue 'Nos picos os programas dos usuarios fecham sozinhos ou nao abrem.' -Correcao 'Veja no detalhe do evento quem mais consumia. Aplique as sugestoes de memoria e avalie mais RAM.'))
        }
    }
    # Disco do host com erros
    if ($Sig['disk']) {
        $dk = Find-SmartItem $List 'man.disk'
        $txt = ("Avisos de disco 129/153 (reset ou repeticao de I/O).{0}" -f (& $ev 'disk'))
        if ($dk) { Set-SmartSeverity $dk 'Critico'; $dk.Problema += ' ' + $txt }
        else {
            [void]$List.Add((New-SmartFinding -Id 'man.disk' -Titulo 'Disco virtual com erros de I/O' -Categoria 'Disco' -Severidade $(if ($Sig['disk'].Count -ge 10) { 'Alto' } else { 'Medio' }) -Automatica $false -Pagina 'diag' `
                -Problema $txt -Detalhes @($Sig['disk'].Sample) -PorQue 'O host demorou a responder ao disco: usuarios sentem congelamentos de segundos.' `
                -Correcao 'Verifique o storage do host (KVM/OCI): latencia, cache do QCOW2, versao do driver VirtIO (viostor).'))
        }
    }
    if ($Sig['ntfs']) {
        [void]$List.Add((New-SmartFinding -Id 'fix.chkscan' -Titulo 'Sistema de arquivos com erro registrado' -Categoria 'Disco' -Severidade 'Alto' `
            -Problema ("NTFS registrou corrupcao (eventos 55/98).{0}" -f (& $ev 'ntfs')) -Detalhes @($Sig['ntfs'].Sample) -PorQue 'Corrupcao nao tratada pode virar perda de arquivos ou tela azul.' `
            -Correcao 'CHKDSK somente leitura em todos os volumes (nao bloqueia nada, nao corrige: confirma o problema). Se confirmar, agende a correcao para o proximo reboot.' `
            -Risco 'Moderado' -Usuarios 'Ninguem cai; leitura de disco moderada por alguns minutos' -Quando 'Imediato (2 a 15 min por volume)' -Recomendada $false))
    }
    if ($Sig['time'] -and -not (Find-SmartItem $List 'fix.time') -and $Ctx.Dominio) {
        [void]$List.Add((New-SmartFinding -Id 'fix.time' -Titulo 'Falhas de sincronizacao de hora' -Categoria 'Dominio' -Severidade 'Medio' `
            -Problema ("Time-Service com erros.{0}" -f (& $ev 'time')) -Detalhes @($Sig['time'].Sample) -PorQue 'Relogio errado quebra o Kerberos: logons falham e mapeamentos somem.' `
            -Correcao 'Configura a fonte para a hierarquia do dominio e forca a sincronizacao (w32tm).'))
    }
    if ($Sig['dc'] -and $Ctx.Dominio) {
        [void]$List.Add((New-SmartFinding -Id 'man.dc' -Titulo 'Sem contato com o controlador de dominio' -Categoria 'Dominio' -Severidade $(if ($Sig['dc'].Count -ge 5) { 'Alto' } else { 'Medio' }) -Automatica $false -Pagina 'domain' `
            -Problema ("NETLOGON 5719/3210.{0}" -f (& $ev 'dc')) -Detalhes @($Sig['dc'].Sample) -PorQue 'Logons lentos ou negados e GPO sem aplicar.' `
            -Correcao 'Pagina Dominio e DNS: diagnostico, DNS das placas e canal seguro.'))
    }
    if ($Sig['dns'] -and $Sig['dns'].Count -ge 20 -and -not (Find-SmartItem $List 'man.dns')) {
        [void]$List.Add((New-SmartFinding -Id 'man.dns' -Titulo 'Timeouts de DNS frequentes' -Categoria 'Dominio' -Severidade 'Medio' -Automatica $false -Pagina 'domain' `
            -Problema ("DNS Client 1014.{0}" -f (& $ev 'dns')) -Detalhes @($Sig['dns'].Sample) -PorQue 'Cada timeout trava por segundos a abertura de pastas de rede, impressoras e sistemas.' `
            -Correcao 'Pagina Dominio e DNS: confira os servidores DNS das placas (devem ser os DCs).'))
    }
    if ($Sig['tempprofile']) {
        [void]$List.Add((New-SmartFinding -Id 'man.tempprofile' -Titulo 'Usuarios entrando com perfil temporario' -Categoria 'Sessoes RDP' -Severidade 'Alto' -Automatica $false -Pagina 'diag' `
            -Problema ("User Profile Service 1511/1515.{0}" -f (& $ev 'tempprofile')) -Detalhes @($Sig['tempprofile'].Sample) `
            -PorQue 'Com perfil temporario o usuario perde configuracoes e tudo que salvar na area de trabalho some no logoff.' `
            -Correcao 'Diagnosticos > Logon lento lista os perfis .bak/TEMP. Depois corrija o perfil do usuario afetado.'))
    }

    # Memoria presa em sessoes desconectadas
    $dl = Find-SmartItem $List 'fix.disclimit'
    if ($Ctx.DesconectadasMB -gt 0) {
        $gb = [Math]::Round($Ctx.DesconectadasMB / 1024, 1)
        if ($dl) {
            $dl.Problema += " Elas seguram $gb GB de RAM agora."
            $dl.Ganho = "~$gb GB de RAM (quando expirarem)"
            if ($Ctx.DesconectadasMB -ge 2048 -or ($m.RAM -ge 85 -and $Ctx.DesconectadasMB -ge 1024)) { Set-SmartSeverity $dl 'Alto' }
        }
        $ram = Find-SmartItem $List 'man.ram'
        if ($ram) { $ram.Problema += " Sessoes desconectadas seguram $gb GB." }
    }

    # Tendencia do disco e da memoria
    if ($Trend -and $null -ne $Trend.DiscoDiasAteCheio -and $Trend.DiscoDiasAteCheio -le 60) {
        $d = $Trend.DiscoDiasAteCheio
        [void]$List.Add((New-SmartFinding -Id 'man.disktrend' -Titulo "Disco do sistema deve encher em cerca de $d dia(s)" -Categoria 'Disco' `
            -Severidade $(if ($d -le 14) { 'Critico' } elseif ($d -le 30) { 'Alto' } else { 'Medio' }) -Automatica $false -Pagina 'health' `
            -Problema ("O espaco livre cai {0} GB por dia nos ultimos {1} dias ({2} coletas do historico)." -f (-$Trend.DiscoGBDia), $Trend.Dias, $Trend.Pontos) `
            -PorQue 'Disco cheio para o Windows Update, impede logons e corrompe perfis.' `
            -Correcao 'Aplique as limpezas sugeridas e descubra o que cresce (logs de aplicacao, perfis, spool, backups locais). Grafico em Saude e historico.'))
    }
    if ($Trend -and $null -ne $Trend.RamFim -and ($Trend.RamFim - $Trend.RamInicio) -ge 10 -and $Trend.RamFim -ge 75) {
        [void]$List.Add((New-SmartFinding -Id 'man.ramtrend' -Titulo 'Uso de memoria subindo' -Categoria 'Memoria' -Severidade 'Medio' -Automatica $false -Pagina 'health' `
            -Problema ("Media de RAM foi de {0}% para {1}% em {2} dias." -f $Trend.RamInicio, $Trend.RamFim, $Trend.Dias) `
            -PorQue 'Crescimento continuo sem mais usuarios costuma ser vazamento (StorSvc, rdpclip, sessoes esquecidas).' `
            -Correcao 'Use o monitor de memoria/vazamento (Diagnosticos) e compare com o numero de sessoes no grafico de Saude e historico.'))
    }
    if (-not $Trend -or $Trend.Pontos -lt 8) {
        Write-Log '  Historico ainda curto para tendencia. Cada analise grava um ponto; com os alertas ligados a coleta e a cada 15 min.' 'DarkGray'
    }
}

function Complete-SmartList {
    # Ignoradas, prioridade ("comece por aqui") e ordem final
    param($List)
    $ign = Get-SmartIgnored
    foreach ($f in $List) {
        if ($ign.ContainsKey($f.Id)) { $f.Ignorada = $true; $f.Recomendada = $false; $f.Detalhes = @($f.Detalhes) + @($ign[$f.Id]) }
    }
    $sorted = @($List | Sort-Object @{ Expression = { [int][bool]$_.Ignorada } }, Ordem, @{ Expression = { -not $_.Automatica } }, @{ Expression = { -not $_.Recomendada } }, Categoria, Titulo)
    $n = 0
    foreach ($f in $sorted) {
        if ($n -ge 3) { break }
        if ($f.Recomendada -and -not $f.Ignorada) { $n++; $f.Prioridade = $n }
    }
    return $sorted
}

function Invoke-SmartAnalysis {
    # Somente leitura. Devolve e guarda em $script:SmartResult a lista de sugestoes.
    param([switch]$WindowsUpdate)
    $prevDry = $script:DryRun
    $keepChanges = $script:ChangeLog; $keepResults = $script:ModuleResults
    $script:Audit = [ordered]@{}
    $script:Recommend = New-Object System.Collections.ArrayList
    $script:ModuleResults = New-Object System.Collections.ArrayList
    $list = New-Object System.Collections.ArrayList
    $script:QuietLog = $true
    try {
        Write-Host '  progresso: 5  coletando metricas' -ForegroundColor DarkGray
        $ctx = Get-SmartContext
        $m = $ctx.Metricas

        # 1) Auditorias da suite (somente leitura)
        Write-Host '  progresso: 15  auditorias' -ForegroundColor DarkGray
        $script:DryRun = $true
        foreach ($a in @(@('Auditoria: hardware e disco', { Aud-Hardware }), @('Auditoria: sessoes e RDS/TSplus', { Aud-Sessions }),
                         @('Auditoria: reboot pendente', { Aud-PendingReboot }), @('Auditoria: configuracao atual', { Aud-Config }),
                         @('Auditoria: eventos', { Aud-Events }), @('Auditoria: AD/DNS/hora', { if ($Aud_AD) { Aud-AD } }),
                         @('Auditoria: impressao', { Aud-Spooler }))) {
            Invoke-Module $a[0] $true $a[1]
        }
        if ($WindowsUpdate) { Invoke-Module 'Auditoria: Windows Update' $true { Aud-WindowsUpdate } }
        $health = Get-HealthScore $m
        Write-Host '  progresso: 18  eventos do Windows e historico' -ForegroundColor DarkGray
        $sig = @{}; $trend = $null
        try { $sig = Get-SmartEventSignals } catch { }
        try { $trend = Get-SmartTrend } catch { }

        # 2) Simulacao dos modulos de otimizacao
        $cat = @(Get-SmartOptCatalog)
        $i = 0
        foreach ($e in $cat) {
            $i++
            Write-Host ("  progresso: {0}  simulando: {1}" -f (20 + [int](60 * $i / $cat.Count)), $e.Titulo) -ForegroundColor DarkGray
            if ($e.Id -eq 'opt.fairshare' -and -not $ctx.Rds) { continue }
            if ($e.Id -eq 'opt.pagefile' -and -not ($ctx.PagefileAuto -and ($m.Commit -ge 75 -or $sig['lowmem']) -and $ctx.RamGB -ge 8)) { continue }
            if ($e.Id -eq 'opt.print3') { try { if (@(Get-Type3Drivers).Count -eq 0) { continue } } catch { continue } }
            $r = Invoke-SmartDryRun $e
            if ($r.Error) { Write-Log "  Analise de '$($e.Titulo)' falhou: $($r.Error)" 'DarkGray'; continue }
            $ch = @($r.Changes)
            if ($ch.Count -eq 0) { continue }
            $det = @($ch | ForEach-Object { "{0}: {1} -> {2}" -f $_.Item, $_.Antes, $_.Depois })
            try {
            $p = @{ Id = $e.Id; Titulo = $e.Titulo; Categoria = $e.Categoria; PorQue = $e.PorQue; Correcao = $e.Correcao; Quando = $e.Quando; Detalhes = $det
                    Severidade = 'Baixo'; Problema = ("{0} ajuste(s) pendente(s)." -f $ch.Count) }
            switch ($e.Id) {
                'opt.v7'       { $p.Severidade = 'Alto'; $p.Problema = "Encontrados $($ch.Count) residuo(s) de otimizacao antiga que prejudicam rede, busca ou impressao." }
                'opt.rdptcp'   {
                    $tr = Get-RdpTransportState
                    $p.Severidade = if ($tr.UdpOuvindo) { 'Alto' } else { 'Medio' }
                    $p.Problema = "Transporte RDP: $($tr.Texto)$(if ($tr.UdpOuvindo) { '. UDP 3389 esta em uso' })."
                    $p.Usuarios = 'Ninguem cai. Vale quando cada usuario conectar de novo'
                }
                'opt.fairshare' { $p.Severidade = 'Alto'; $p.Problema = 'Fair Share do RDS esta desligado.'; $p.Usuarios = 'Ninguem cai. Vale apos o reboot' }
                'opt.power'    { $p.Severidade = 'Medio'; $p.Problema = "Plano de energia ativo: $($ch[0].Antes)." }
                'opt.services' {
                    $run = @(Get-Service DiagTrack, SysMain -ErrorAction SilentlyContinue | Where-Object { $_.Status -eq 'Running' })
                    $p.Severidade = if ($run.Count -gt 0) { 'Medio' } else { 'Baixo' }
                    $p.Problema = "$($ch.Count) servico(s) desnecessario(s) ativo(s)$(if ($run.Count) { ', incluindo ' + (($run | ForEach-Object Name) -join ' e ') + ' rodando agora' })."
                }
                'opt.usersvc'  { $p.Severidade = if ($ctx.Sessoes -ge 10) { 'Medio' } else { 'Baixo' }; $p.Problema = "$($ch.Count) modelo(s) de servico por usuario ativo(s); com $($ctx.Sessoes) sessao(oes) isso multiplica processos." }
                'opt.browser'  {
                    $p.Severidade = if ($ctx.NavegadoresMB -ge 1024) { 'Alto' } elseif ($ctx.Navegadores -gt 0) { 'Medio' } else { 'Baixo' }
                    if ($ctx.NavegadoresMB -ge 100) { $p.Ganho = "~$([Math]::Round($ctx.NavegadoresMB / 1024, 1)) GB de RAM (conforme os usuarios reabrem o navegador)" }
                    $p.Problema = if ($ctx.Navegadores -gt 0) { "Agora ha $($ctx.Navegadores) processo(s) de Edge/Chrome nas sessoes usando $($ctx.NavegadoresMB) MB." } else { 'Navegadores sem as politicas que impedem execucao em segundo plano.' }
                }
                'opt.cpu'      { $p.Severidade = if ($ctx.Sessoes -ge 5) { 'Medio' } else { 'Baixo' }; $p.Problema = "Agendamento de CPU atual: $($ch[0].Antes)." }
                'opt.temp'     {
                    $mb = 0; if ("$($ch[0].Depois)" -match '([\d\.,]+)\s*MB') { $mb = [double]($Matches[1] -replace ',', '.') }
                    $p.Severidade = if ($mb -ge 5120) { 'Alto' } elseif ($mb -ge 1024) { 'Medio' } else { 'Baixo' }
                    if ($m.DiscoLivrePct -lt 15 -and $mb -ge 100) { $p.Severidade = 'Alto' }
                    $p.Problema = "$($ch[0].Antes) temporarios com mais de 7 dias, cerca de $mb MB."
                    if ($mb -ge 1) { $p.Ganho = "~$mb MB de disco" }
                }
                'opt.hiber'    {
                    $p.Severidade = if ($m.DiscoLivrePct -lt 15) { 'Medio' } else { 'Baixo' }; $p.Problema = 'Hibernacao ativa (hiberfil.sys ocupa disco).'
                    $hf = Get-Item -LiteralPath (Join-Path $env:SystemDrive 'hiberfil.sys') -Force -ErrorAction SilentlyContinue
                    if ($hf) { $p.Ganho = "~$([Math]::Round($hf.Length / 1GB, 1)) GB de disco" }
                }
                'opt.heap'     {
                    $p.Severidade = if ($ctx.WinThor -gt 0 -or $ctx.Sessoes -ge 15) { 'Medio' } else { 'Baixo' }
                    $p.Problema = "Desktop heap abaixo do recomendado para $($ctx.RamGB) GB de RAM$(if ($ctx.WinThor) { " e $($ctx.WinThor) processo(s) do WinThor abertos" })."
                    $p.Usuarios = 'Ninguem cai. Vale apos o reboot'
                }
                'opt.print3'   { $p.Severidade = 'Medio'; $p.Risco = 'Moderado'; $p.Recomendada = $false; $p.Problema = "$($ch.Count) driver(s) de impressora Tipo 3 rodando dentro do Spooler."; $p.Usuarios = 'Ninguem cai. Raramente um driver antigo nao funciona isolado: teste a impressao apos o reinicio do Spooler' }
                'opt.pagefile' { $p.Severidade = if ($m.Commit -ge 90) { 'Alto' } else { 'Medio' }; $p.Problema = "Memoria comprometida em $($m.Commit)% com pagefile automatico."; $p.Usuarios = 'Ninguem cai. Vale apos o reboot' }
                'opt.ntfs'     { $p.Severidade = 'Baixo'; $p.Problema = 'NTFS grava a data de ultimo acesso em cada leitura.' }
                'opt.defprofile' { $p.Problema = 'Perfil padrao com efeitos visuais e conteudo sugerido do Windows.'; $p.Usuarios = 'So novos perfis; usuarios atuais nao mudam' }
                'opt.policies' { $p.Problema = "$($ch.Count) politica(s) de desempenho/privacidade nao configurada(s)." }
                'opt.tasks'    { $p.Problema = "$($ch.Count) tarefa(s) de telemetria habilitada(s)." }
            }
            [void]$list.Add((New-SmartFinding @p))
            } catch { Write-Log "  Analise de '$($e.Titulo)' incompleta: $($_.Exception.Message)" 'DarkGray' }
        }
        $script:ChangeLog = New-Object System.Collections.ArrayList

        # 3) Problemas detectados que tem correcao na suite
        Write-Host '  progresso: 85  verificando problemas conhecidos' -ForegroundColor DarkGray
        try {
            if ("$((Get-NetOffloadGlobalSetting -ErrorAction Stop).ReceiveSideScaling)" -eq 'Disabled') {
                $lp = [Environment]::ProcessorCount
                [void]$list.Add((New-SmartFinding -Id 'fix.rss' -Titulo 'Reativar RSS (rede em varios nucleos)' -Categoria 'Rede e estabilidade' -Severidade $(if ($lp -ge 4) { 'Medio' } else { 'Baixo' }) `
                    -Problema "RSS global desativado com $lp vCPU (provavel residuo do V7)." -PorQue 'Sem RSS todo o trafego de rede (RDP de todos os usuarios) e processado por um unico nucleo.' `
                    -Correcao 'Set-NetOffloadGlobalSetting -ReceiveSideScaling Enabled.' -Risco 'Janela de manutencao' -Usuarios 'Alguns drivers de rede piscam a conexao na troca: so e aplicado sem usuarios conectados' `
                    -Quando 'Imediato (reboot recomendado)' -Recomendada ($ctx.Sessoes -eq 0) -BloqueiaComSessoes $true))
            }
        } catch { }

        try {
            $ss = Get-StorSvcState
            if ($ss -and ($ss.WSMB -ge 1024 -or $ss.State -match 'Pending')) {
                $shared = @($ss.Shared | ForEach-Object { $_.Name })
                $sev = if ($ss.WSMB -ge 2048 -or $ss.State -match 'Pending') { 'Critico' } else { 'Alto' }
                [void]$list.Add((New-SmartFinding -Id 'fix.storsvc' -Titulo 'StorSvc consumindo memoria (vazamento)' -Categoria 'Memoria' -Severidade $sev `
                    -Problema ("StorSvc com {0:N0} MB de RAM, estado {1}." -f $ss.WSMB, $ss.State) -PorQue 'O Servico de Armazenamento cresce sem parar neste cenario (caso ja validado nos seus servidores) e tira memoria das sessoes.' `
                    -Correcao 'Procedimento validado: isola o StorSvc em processo proprio, inicio Manual e encerra o processo; o Windows religa por gatilho.' `
                    -Risco $(if ($shared.Count) { 'Moderado' } else { 'Seguro' }) -Usuarios $(if ($shared.Count) { "Processo compartilhado com $($shared -join ', '): unidades/impressoras redirecionadas podem sumir ate o usuario reconectar" } else { 'Ninguem cai' }) `
                    -Quando 'Imediato (valida por 1 minuto)' -Digitar $(if ($shared.Count -and $ss.PID -gt 0 -and $ctx.Sessoes -gt 0) { 'ISOLAR' } else { '' }) -Recomendada $true -Ganho ("~{0:N0} MB de RAM" -f $ss.WSMB)))
            }
        } catch { }

        $svcInfo = [ordered]@{
            DoSvc          = @('Medio', 'Windows Update pode falhar ao baixar atualizacoes.', 'Manual', $true)
            WSearch        = @('Medio', 'Busca do Outlook e do menu Iniciar fica lenta ou nao funciona.', 'Automatico atrasado (a indexacao inicial pesa: prefira fora do expediente)', $false)
            WerSvc         = @('Baixo', 'Sem relatorios de falha de aplicativos, o diagnostico de travamentos fica mais dificil.', 'Manual', $true)
            RemoteRegistry = @('Baixo', 'Ferramentas de gerenciamento e inventario remoto podem falhar.', 'Manual', $true)
        }
        foreach ($n in $svcInfo.Keys) {
            $si = Get-SvcStartInfo $n
            if ($si -and $si.Start -eq 4) {
                $v = $svcInfo[$n]
                [void]$list.Add((New-SmartFinding -Id "fix.svc.$n" -Titulo "Reativar o servico $n" -Categoria 'Estabilidade' -Severidade $v[0] `
                    -Problema "$n esta desativado." -PorQue $v[1] -Correcao "Muda o inicio para $($v[2]). Nao inicia o servico agora." -Quando 'Proximo uso ou boot' -Recomendada $v[3]))
            }
        }

        if ($ctx.Dominio) {
            try {
                $src = ((& w32tm.exe /query /source 2>&1) -join ' ').Trim()
                if ($src -match 'Local CMOS|Free-running') {
                    [void]$list.Add((New-SmartFinding -Id 'fix.time' -Titulo 'Hora sem sincronizar com o dominio' -Categoria 'Dominio' -Severidade 'Medio' `
                        -Problema "Fonte de hora: $src." -PorQue 'Diferenca de mais de 5 minutos para o DC quebra o Kerberos: logons falham e mapeamentos somem.' `
                        -Correcao 'Configura a fonte para a hierarquia do dominio e forca a sincronizacao (w32tm).'))
                }
            } catch { }
            $sc = Get-SmartAudit 'Active Directory / DNS / Hora' 'Canal seguro'
            if ($sc -and $sc.Status -eq 'CRITICO') {
                [void]$list.Add((New-SmartFinding -Id 'man.secchan' -Titulo 'Relacao de confianca com o dominio quebrada' -Categoria 'Dominio' -Severidade 'Critico' -Automatica $false -Pagina 'domain' `
                    -Problema 'Test-ComputerSecureChannel falhou.' -PorQue 'Novos logons podem falhar com "a relacao de confianca falhou".' -Correcao 'Pagina Dominio e DNS > Reparar canal seguro (pede credencial de administrador do dominio).'))
            }
            $dn = Get-SmartAudit 'Active Directory / DNS / Hora' 'DNS'
            if ($dn -and $dn.Status -eq 'CRITICO') {
                [void]$list.Add((New-SmartFinding -Id 'man.dns' -Titulo 'DNS nao resolve o dominio' -Categoria 'Dominio' -Severidade 'Critico' -Automatica $false -Pagina 'domain' `
                    -Problema $dn.Detalhe -PorQue 'Logon lento, GPO sem aplicar e mapeamentos falhando.' -Correcao 'Pagina Dominio e DNS: confira os servidores DNS das placas (devem ser os DCs).'))
            }
        }

        try {
            $stuck = 0
            $lim = (Get-Date).AddHours(-$StuckJobHours)
            foreach ($pr in @(Get-Printer -ErrorAction Stop)) {
                $stuck += @(Get-PrintJob -PrinterObject $pr -ErrorAction SilentlyContinue | Where-Object { "$($_.JobStatus)" -match 'Error|Erro|Blocked|Deleting' -and $_.SubmittedTime -lt $lim }).Count
            }
            if ($stuck -gt 0) {
                [void]$list.Add((New-SmartFinding -Id 'fix.printqueue' -Titulo 'Trabalhos de impressao travados' -Categoria 'Impressao' -Severidade 'Medio' `
                    -Problema "$stuck trabalho(s) em erro ha mais de $StuckJobHours h." -PorQue 'Trabalho travado segura a fila: os seguintes nao imprimem.' `
                    -Correcao 'Remove so esses trabalhos, sem reiniciar o Spooler.'))
            }
        } catch { }
        $sp = Get-SmartAudit 'Impressao' 'Servico Spooler'
        if ($sp -and $sp.Status -eq 'CRITICO') {
            [void]$list.Add((New-SmartFinding -Id 'man.spooler' -Titulo 'Spooler de impressao parado' -Categoria 'Impressao' -Severidade 'Critico' -Automatica $false -Pagina 'repair' `
                -Problema "Spooler: $($sp.Detalhe)." -PorQue 'Ninguem imprime.' -Correcao 'Pagina Reparos do Windows > Reiniciar o Spooler (pede confirmacao digitada).'))
        }

        $pol = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows NT\Terminal Services'
        $dl = Get-RegState $pol 'MaxDisconnectionTime'
        if (-not $dl.Existed -and $ctx.Desconectadas -gt 0) {
            [void]$list.Add((New-SmartFinding -Id 'fix.disclimit' -Titulo 'Sessoes desconectadas sem limite de tempo' -Categoria 'Sessoes RDP' -Severidade $(if ($ctx.Desconectadas -ge 5) { 'Medio' } else { 'Baixo' }) `
                -Problema "$($ctx.Desconectadas) sessao(oes) desconectada(s) e nenhuma politica de limite." -PorQue 'Sessao desconectada continua com o ERP e o navegador abertos, ocupando RAM, licenca e conexoes no Oracle.' `
                -Correcao 'Politica: o Windows encerra sessoes desconectadas ha mais de 8 h. Para limpar agora, use o Gerenciador de sessoes.' -Risco 'Moderado' `
                -Usuarios 'Quem esta conectado nao e afetado. Sessao desconectada ha mais de 8 h e encerrada e o que nao foi salvo nela se perde' -Quando 'Proximas desconexoes' -Recomendada $false))
        }

        try {
            $blk = @(Get-SmartRdpBlocked)
            if ($blk.Count -gt 0) {
                $nm = @{ fDisableClip = 'clipboard'; fDisableCdm = 'unidades'; fDisableCpm = 'impressoras' }
                $what = ($blk | ForEach-Object { $nm[$_.Nome] } | Sort-Object -Unique) -join ', '
                [void]$list.Add((New-SmartFinding -Id 'fix.redir' -Titulo 'Redirecionamentos do RDP bloqueados' -Categoria 'Sessoes RDP' -Severidade 'Baixo' `
                    -Problema "Bloqueado neste servidor: $what." -PorQue 'Se o bloqueio nao for proposital, usuarios nao conseguem copiar e colar, abrir arquivos locais ou imprimir na impressora local.' `
                    -Correcao 'Libera os itens bloqueados (politica local e RDP-Tcp). Se o bloqueio for regra de seguranca, ignore.' -Quando 'Proxima conexao de cada usuario' -Recomendada $false))
            }
        } catch { }

        try {
            $avs = @(Get-AvProducts)
            $def = $avs | Where-Object { $_.Defender -and $_.Modo -match 'Normal' } | Select-Object -First 1
            $other = @($avs | Where-Object { -not $_.Defender })
            if ($def -and $other.Count -gt 0) {
                [void]$list.Add((New-SmartFinding -Id 'man.av2' -Titulo 'Dois antivirus ativos' -Categoria 'Seguranca' -Severidade 'Alto' -Automatica $false -Pagina 'av' `
                    -Problema "Defender em modo ativo junto com $($other.Nome -join ', ')." -PorQue 'Dois antivirus escaneando em tempo real dobram o custo de abrir cada arquivo e programa.' `
                    -Correcao 'Coloque o Defender em modo passivo ou desinstale o recurso (decisao de seguranca; nao e feito pela suite).'))
            }
            $merge = (Get-ItemProperty 'HKLM:\SOFTWARE\Policies\Microsoft\Windows Defender' -Name DisableLocalAdminMerge -ErrorAction SilentlyContinue).DisableLocalAdminMerge
            if ($def -and $merge -ne 1) {
                $miss = @(Get-AvExclusionSuggestions | Where-Object { -not $_.JaExiste -and $_.Grupo -ne 'Impressao' })
                if ($miss.Count -gt 0) {
                    $grp = ($miss | ForEach-Object Grupo | Sort-Object -Unique) -join ', '
                    [void]$list.Add((New-SmartFinding -Id 'fix.av' -Titulo "Exclusoes do Defender para $grp" -Categoria 'Seguranca' -Severidade 'Medio' `
                        -Problema "$($miss.Count) exclusao(oes) recomendada(s) ausente(s) no Defender." -PorQue 'O Defender escaneia cada abertura de modulo do ERP e de container de perfil, deixando telas e logons lentos.' `
                        -Correcao 'Adiciona as exclusoes listadas (com backup). Esses caminhos deixam de ser escaneados em tempo real.' -Risco 'Moderado' -Recomendada $false `
                        -Detalhes @($miss | ForEach-Object { "{0}: {1}" -f $_.Tipo, $_.Valor })))
                }
            }
        } catch { }

        # 4) Situacoes que pedem decisao ou acao fora da suite
        if ($m.DiscoLivrePct -lt 15) {
            [void]$list.Add((New-SmartFinding -Id 'fix.compclean' -Titulo 'Pouco espaco no disco do sistema' -Categoria 'Disco' -Severidade $(if ($m.DiscoLivrePct -lt 10) { 'Critico' } else { 'Alto' }) `
                -Problema ("{0} com {1} GB livres ({2}%)." -f $env:SystemDrive, $m.DiscoLivreGB, $m.DiscoLivrePct) -PorQue 'Abaixo de 10% o Windows Update falha, perfis nao carregam e o pagefile nao cresce.' `
                -Correcao 'Limpeza do WinSxS (DISM StartComponentCleanup). Some tambem as sugestoes de TEMP, hibernacao e perfis antigos.' -Risco 'Janela de manutencao' `
                -Usuarios 'Ninguem cai, mas o servidor fica mais lento por 10 a 40 minutos' -Quando 'Imediato (10 a 40 min)' -Recomendada $false))
        }
        if ($m.Commit -ge 90 -or $m.RAM -ge 90) {
            $top = (Get-Process -ErrorAction SilentlyContinue | Group-Object ProcessName | ForEach-Object { [pscustomobject]@{ N = $_.Name; MB = [int](($_.Group | Measure-Object WorkingSet64 -Sum).Sum / 1MB) } } |
                    Sort-Object MB -Descending | Select-Object -First 5 | ForEach-Object { "$($_.N) $($_.MB) MB" }) -join ', '
            [void]$list.Add((New-SmartFinding -Id 'man.ram' -Titulo 'Memoria no limite' -Categoria 'Memoria' -Severidade $(if ($m.Commit -ge 90) { 'Critico' } else { 'Alto' }) -Automatica $false -Pagina 'sess' `
                -Problema "RAM em uso $($m.RAM)%, memoria comprometida $($m.Commit)%, $($ctx.Sessoes) sessao(oes) ($([Math]::Round($ctx.RamGB * 1024 / [Math]::Max(1, $ctx.Sessoes))) MB por sessao)." `
                -PorQue 'Perto de 100% de memoria comprometida os programas comecam a fechar sozinhos.' -Detalhes @("Maiores consumidores: $top") `
                -Correcao 'Encerre sessoes desconectadas (pagina Sessoes), aplique as sugestoes de memoria acima e avalie aumentar a RAM da VM.'))
        }
        if ($m.LatenciaMs -ge 20) {
            [void]$list.Add((New-SmartFinding -Id 'man.disk' -Titulo 'Disco lento' -Categoria 'Disco' -Severidade 'Alto' -Automatica $false -Pagina 'diag' `
                -Problema "Latencia de disco de $($m.LatenciaMs) ms na coleta." -PorQue 'Acima de 20 ms logons, abertura do ERP e impressao ficam lentos para todos.' `
                -Correcao 'Verifique o storage do host: cache do QCOW2, discard, IOPS contratadas na OCI. Rode o DiskSpd fora do expediente (pagina Diagnosticos).'))
        }
        $rb = Get-SmartAudit 'Reboot pendente' 'Status'
        if (($rb -and $rb.Status -eq 'ALERTA') -or $m.UptimeDias -ge 35) {
            [void]$list.Add((New-SmartFinding -Id 'man.reboot' -Titulo 'Reiniciar fora do expediente' -Categoria 'Manutencao' -Severidade 'Medio' -Automatica $false -Pagina 'diag' `
                -Problema $(if ($rb -and $rb.Status -eq 'ALERTA') { "Reboot pendente: $($rb.Detalhe). Ligado ha $($m.UptimeDias) dias." } else { "Ligado ha $($m.UptimeDias) dias sem reboot." }) `
                -PorQue 'Atualizacoes e ajustes de Reboot (heap, Fair Share, NTFS, pagefile) so valem depois de reiniciar.' `
                -Correcao 'Programe o reboot fora do expediente. Use "E seguro reiniciar?" na pagina Diagnosticos antes. A suite nunca reinicia sozinha.'))
        }
        try {
            $stale = @(Get-StaleProfiles -Days 90)
            if ($stale.Count -gt 0) {
                [void]$list.Add((New-SmartFinding -Id 'man.profiles' -Titulo 'Perfis de usuario antigos ou temporarios' -Categoria 'Disco' -Severidade $(if ($stale.Count -ge 10 -or $m.DiscoLivrePct -lt 15) { 'Medio' } else { 'Baixo' }) -Automatica $false -Pagina 'profiles' `
                    -Problema "$($stale.Count) perfil(is) sem uso ha 90 dias, temporarios ou de contas excluidas." -PorQue 'Ocupam disco e deixam a lista de perfis e o backup maiores.' `
                    -Correcao 'Pagina Perfis de usuario: revise a lista e exclua (pede confirmacao digitada; perfis carregados nunca sao tocados).'))
            }
        } catch { }
        $ev = if ($script:Audit.Contains('Erros de sistema (48 h)')) { @($script:Audit['Erros de sistema (48 h)'] | Where-Object { $_.Status -eq 'ALERTA' }) } else { @() }
        if ($ev.Count -gt 0) {
            [void]$list.Add((New-SmartFinding -Id 'man.events' -Titulo 'Erros recorrentes no log do sistema' -Categoria 'Manutencao' -Severidade 'Baixo' -Automatica $false -Pagina 'diag' `
                -Problema "$($ev.Count) tipo(s) de erro nas ultimas 48 h." -PorQue 'Erros repetidos costumam anteceder travamentos.' -Detalhes @($ev | Select-Object -First 5 | ForEach-Object { "$($_.Item): $($_.Detalhe)" }) `
                -Correcao 'Veja o detalhe no relatorio do diagnostico completo.'))
        }

        try { Add-SmartInsights -List $list -Ctx $ctx -Sig $sig -Trend $trend } catch { Write-Log "  Cruzamento de eventos/historico incompleto: $($_.Exception.Message)" 'DarkGray' }
        $sorted = @(Complete-SmartList $list)
        $sc = Get-SmartScore $sorted
        try { Add-HistoryPoint $m 'Analise' $health.Nota } catch { }
        $res = [pscustomobject]@{
            Data = Get-Date; Servidor = $env:COMPUTERNAME; Pontuacao = $sc.Pontuacao; Faixa = $sc.Faixa
            NotaSaude = $health.Nota; Sessoes = $ctx.Sessoes; RamGB = $ctx.RamGB
            Plataforma = $(if ($ctx.TSplus) { 'TSplus' } elseif ($ctx.Rds) { 'RDS' } else { 'Sem RDS/TSplus' })
            Ignoradas = @($sorted | Where-Object { $_.Ignorada }).Count
            SinaisEventos = @($sig.Keys | Sort-Object | ForEach-Object { "$_=$($sig[$_].Count)" }) -join ', '
            Tendencia = $(if ($trend -and $trend.Pontos -ge 8) { "historico de $($trend.Dias) dias ($($trend.Pontos) coletas)" + $(if ($null -ne $trend.DiscoGBDia) { "; disco {0:+0.00;-0.00} GB/dia" -f $trend.DiscoGBDia } else { '' }) } else { 'historico curto' })
            Sugestoes = $sorted
        }
        $script:SmartResult = $res
        $script:HealthScore = $health
        try {
            if (-not (Test-Path -LiteralPath $script:SmartDir)) { New-Item -ItemType Directory -Path $script:SmartDir -Force | Out-Null }
            $json = ConvertTo-Json -InputObject $res -Depth 5
            Set-Content -LiteralPath (Join-Path $script:SmartDir "Analise_$stamp.json") -Value $json -Encoding UTF8
            Set-Content -LiteralPath $script:SmartLastFile -Value $json -Encoding UTF8
        } catch { }
        Write-Host '  progresso: 100' -ForegroundColor DarkGray
        return $res
    } finally {
        $script:QuietLog = $false
        $script:DryRun = $prevDry
        $script:ChangeLog = $keepChanges
        foreach ($r in $script:ModuleResults) { [void]$keepResults.Add($r) }
        $script:ModuleResults = $keepResults
    }
}

function Show-SmartFindings {
    param($Result)
    if (-not $Result) { return }
    $col = @{ Critico = 'Red'; Alto = 'Yellow'; Medio = 'Cyan'; Baixo = 'Gray' }
    $auto = @($Result.Sugestoes | Where-Object { $_.Automatica })
    Write-Host ''
    Write-Log ("ANALISE INTELIGENTE: pontuacao {0}/100 ({1}) | nota de saude {2} | {3} sugestao(oes), {4} com correcao automatica{5}" -f $Result.Pontuacao, $Result.Faixa, $Result.NotaSaude, $Result.Sugestoes.Count, $auto.Count, $(if ($Result.Ignoradas) { ", $($Result.Ignoradas) ignorada(s)" } else { '' })) 'Cyan'
    if ($Result.SinaisEventos -or $Result.Tendencia) { Write-Log ("  Eventos de 7 dias: {0} | Tendencia: {1}" -f $(if ($Result.SinaisEventos) { $Result.SinaisEventos } else { 'nada relevante' }), $Result.Tendencia) 'DarkGray' }
    $first = @($Result.Sugestoes | Where-Object { $_.Prioridade -gt 0 } | Sort-Object Prioridade)
    if ($first.Count) { Write-Log ("  COMECE POR AQUI: " + (($first | ForEach-Object { "$($_.Prioridade)) $($_.Titulo)" }) -join '   ')) 'Green' }
    if ($Result.Sugestoes.Count -eq 0) { Write-Log '  Nenhum problema encontrado. Servidor ja otimizado.' 'Green'; return }
    $n = 0
    foreach ($s in $Result.Sugestoes) {
        $n++
        $mark = if ($s.Ignorada) { 'I' } elseif ($s.Recomendada) { '*' } elseif ($s.Automatica) { ' ' } else { 'M' }
        if ($s.Ignorada) { Write-Log ("{0,3}I [IGNORADA] {1}" -f $n, $s.Titulo) 'DarkGray'; continue }
        Write-Log ("{0,3}{1} [{2}] {3}{4}" -f $n, $mark, ([string]$s.Severidade).ToUpper(), $s.Titulo, $(if ($s.Prioridade -gt 0) { "   <- prioridade $($s.Prioridade)" } else { '' })) $col[[string]$s.Severidade]
        Write-Log ("       Problema: {0}" -f $s.Problema) 'Gray'
        if ($s.PorQue) { Write-Log ("       Por que : {0}" -f $s.PorQue) 'DarkGray' }
        Write-Log ("       Correcao: {0}" -f $s.Correcao) 'Gray'
        if ($s.Ganho) { Write-Log ("       Ganho estimado: {0}" -f $s.Ganho) 'Green' }
        if ($s.Automatica) { Write-Log ("       Risco: {0} | Vale: {1} | Usuarios: {2}" -f $s.Risco, $s.Quando, $s.Usuarios) 'DarkGray' }
        else { Write-Log '       (manual: decisao sua ou acao fora da suite)' 'DarkGray' }
    }
    Write-Host ''
    Write-Host '  * = recomendada (segura com usuarios conectados)   M = manual   I = ignorada (nao conta na pontuacao)' -ForegroundColor DarkGray
}

function Get-SmartHtml {
    param($Result)
    if (-not $Result) { return '' }
    $sb = New-Object System.Text.StringBuilder
    $col = switch ($Result.Faixa) { 'Excelente' { '#3fb950' } 'Bom' { '#3fb950' } 'Atencao' { '#d29922' } default { '#f85149' } }
    $sevCls = @{ Critico = 'CRITICO'; Alto = 'ALERTA'; Medio = 'INFO'; Baixo = 'IGNORADO' }
    [void]$sb.Append("<h2>Analise inteligente</h2><div class='box'><span style='font-size:30px;font-weight:700;color:$col'>$($Result.Pontuacao)</span> / 100 <b style='color:$col'>$($Result.Faixa)</b> | $($Result.Sugestoes.Count) sugestao(oes) | $($Result.Plataforma), $($Result.Sessoes) sessao(oes), $($Result.RamGB) GB RAM$(if ($Result.Ignoradas) { " | $($Result.Ignoradas) ignorada(s)" })<br><small>Eventos de 7 dias: $(HtmlEnc $(if ($Result.SinaisEventos) { $Result.SinaisEventos } else { 'nada relevante' })) | Tendencia: $(HtmlEnc $Result.Tendencia)</small></div>")
    if ($Result.Sugestoes.Count -eq 0) { [void]$sb.Append("<p>Nenhum problema encontrado.</p>"); return $sb.ToString() }
    [void]$sb.Append("<table><tr><th>Gravidade</th><th>Sugestao</th><th>Problema e por que importa</th><th>Correcao</th><th>Risco / quando vale / usuarios</th></tr>")
    foreach ($f in $Result.Sugestoes) {
        $det = if (@($f.Detalhes).Count -gt 0) { '<br><small>' + ((@($f.Detalhes) | Select-Object -First 12 | ForEach-Object { HtmlEnc $_ }) -join '<br>') + '</small>' } else { '' }
        $how = if ($f.Automatica) { "$(HtmlEnc $f.Risco)<br>$(HtmlEnc $f.Quando)<br><small>$(HtmlEnc $f.Usuarios)</small>" } else { 'Manual' }
        if ($f.Ganho) { $how += "<br><span class='OK'>Ganho: $(HtmlEnc $f.Ganho)</span>" }
        $tag = if ($f.Ignorada) { ' | IGNORADA' } elseif ($f.Prioridade -gt 0) { " | <span class='OK'>comece por aqui ($($f.Prioridade))</span>" } elseif ($f.Recomendada) { ' | recomendada' } else { '' }
        [void]$sb.Append("<tr><td class='$($sevCls[$f.Severidade])'>$($f.Severidade)</td><td><b>$(HtmlEnc $f.Titulo)</b><br><small>$(HtmlEnc $f.Categoria)$tag</small></td><td>$(HtmlEnc $f.Problema)<br><small>$(HtmlEnc $f.PorQue)</small></td><td>$(HtmlEnc $f.Correcao)$det</td><td>$how</td></tr>")
    }
    [void]$sb.Append('</table>')
    return $sb.ToString()
}

function Invoke-SmartApply {
    # Aplica as sugestoes escolhidas, com backup unico para o Rollback
    param([string[]]$Ids)
    $sess = Get-SessionSummary
    $script:Sessions = $sess
    $script:DryRun = $false
    $script:SnapBefore = Get-PerfSnapshot
    $n = 0
    foreach ($id in $Ids) {
        $n++
        Write-Host ("  progresso: {0}  {1}" -f [int](100 * ($n - 1) / [Math]::Max(1, $Ids.Count)), $id) -ForegroundColor DarkGray
        $a = Get-SmartFixAction $id
        if (-not $a) { Register-ModuleResult $id 'ERRO' 'Sugestao desconhecida nesta versao'; continue }
        if ($id -eq 'fix.rss' -and $sess.Total -gt 0) { Register-ModuleResult $a.Titulo 'IGNORADO' "Ha $($sess.Total) sessao(oes): aplique sem usuarios conectados"; continue }
        $script:DryRun = $false
        $smartFixTitle = $a.Titulo; $smartFixFn = $a.Fn
        Invoke-SmartWithVars $a.Vars { Invoke-Module $smartFixTitle $true $smartFixFn } | Out-Null
    }
    $script:DryRun = $false
    $script:SnapAfter = Get-PerfSnapshot
    $script:SnapTitle = 'Antes x depois (imediato; ajustes de reboot/logon valem depois)'
    $real = @($script:ChangeLog | Where-Object { -not $_.Simulado })
    if ($real.Count -gt 0) {
        try { Save-OptimizationSnapshots } catch { }
        try { Add-HistoryPoint (Get-QuickMetrics) 'Analise inteligente' } catch { }
    }
}

function Run-SmartAnalysis {
    param([switch]$WindowsUpdate)
    $script:RunTitle = 'Analise inteligente'
    Show-Banner $script:RunTitle
    Write-Log 'Analisando o servidor. Somente leitura: nada e alterado (1 a 3 minutos).' 'Cyan'
    $r = Invoke-SmartAnalysis -WindowsUpdate:$WindowsUpdate
    Show-SmartFindings $r
    $script:GuiExtra = $r
    Show-FinalSummary
}

function Run-SmartApply {
    param([string[]]$Ids)
    $script:RunTitle = 'Analise inteligente - correcoes aplicadas'
    Show-Banner $script:RunTitle
    $prev = $null
    if (Test-Path -LiteralPath $script:SmartLastFile) { try { $prev = Get-Content -LiteralPath $script:SmartLastFile -Raw -Encoding UTF8 -ErrorAction Stop | ConvertFrom-Json } catch { } }
    $Ids = @($Ids | Where-Object { $_ } | Select-Object -Unique)
    if ($Ids.Count -eq 0) { Write-Log 'Nenhuma sugestao escolhida.' 'Yellow'; return }
    Write-Log ("Aplicando {0} correcao(oes) aceitas. Backup para rollback: {1}" -f $Ids.Count, $backupFileNew) 'Cyan'
    $Yes = $true   # o operador ja aceitou a lista; acoes de alto impacto ainda pedem confirmacao digitada
    Invoke-SmartApply -Ids $Ids
    Write-Log 'Reanalisando para conferir o resultado...' 'DarkGray'
    # A reanalise refaz as auditorias: guarda o que os reparos registraram para o relatorio
    $applyAudit = $script:Audit; $applyRec = @($script:Recommend)
    $r = Invoke-SmartAnalysis
    foreach ($k in @($applyAudit.Keys)) { if (-not $script:Audit.Contains($k)) { $script:Audit[$k] = $applyAudit[$k] } }
    foreach ($t in $applyRec) { Add-Recommendation $t }
    if ($prev) {
        Add-Audit 'Resultado da analise' 'Pontuacao' $(if ($r.Pontuacao -ge $prev.Pontuacao) { 'OK' } else { 'ALERTA' }) ("{0} -> {1} ({2})" -f $prev.Pontuacao, $r.Pontuacao, $r.Faixa)
    }
    $pend = @($script:ChangeLog | Where-Object { -not $_.Simulado -and $_.Efeito -match 'Reboot|reboot|Spooler|logon' })
    if ($pend.Count -gt 0) { Add-Recommendation "$($pend.Count) ajuste(s) aplicados valem so apos reboot, reinicio do Spooler ou novo logon. A suite nao reinicia nada sozinha." }
    Show-SmartFindings $r
    $script:GuiExtra = $r
    Show-FinalSummary
}

function Show-SmartConsole {
    Run-SmartAnalysis
    $r = $script:SmartResult
    if (-not $r -or $r.Sugestoes.Count -eq 0) { return }
    $sug = @($r.Sugestoes)
    Write-Host ''
    Write-Host '  R = aplicar as recomendadas (*)   1,3,5 = escolher pelos numeros   ENTER = sair sem alterar' -ForegroundColor Cyan
    Write-Host '  I 3,5 = ignorar (nao se aplica aqui; sai da pontuacao)   V 3 = voltar a considerar' -ForegroundColor DarkGray
    $ans = Read-Host '  Escolha'
    if ($ans -match '^\s*([iIvV])\s*([\d,; ]+)$') {
        $on = ($Matches[1] -match '[iI]')
        foreach ($p in ($Matches[2] -split '[,; ]+')) {
            if ($p -match '^\d+$' -and [int]$p -ge 1 -and [int]$p -le $sug.Count) { Set-SmartIgnored -Id $sug[[int]$p - 1].Id -On $on }
        }
        return
    }
    $ids = @()
    if ($ans -match '^\s*[rR]\s*$') { $ids = @($sug | Where-Object { $_.Recomendada -and -not $_.Ignorada } | ForEach-Object Id) }
    elseif ($ans -match '\d') {
        foreach ($p in ($ans -split '[,; ]+')) {
            if ($p -match '^\d+$' -and [int]$p -ge 1 -and [int]$p -le $sug.Count) {
                $s = $sug[[int]$p - 1]
                if ($s.Automatica) { $ids += $s.Id } else { Write-Host "  $p : '$($s.Titulo)' e manual. $($s.Correcao)" -ForegroundColor Yellow }
            }
        }
    }
    $ids = @($ids | Select-Object -Unique)
    if ($ids.Count -eq 0) { Write-Host '  Nada aplicado.' -ForegroundColor Gray; return }
    Write-Host ''
    foreach ($id in $ids) { $s = $sug | Where-Object { $_.Id -eq $id }; Write-Host ("   - {0}  [{1}; vale: {2}]" -f $s.Titulo, $s.Risco, $s.Quando) -ForegroundColor Gray }
    if (-not (Confirm-Action "  Aplicar $($ids.Count) correcao(oes) agora (com backup)?")) { Write-Host '  Cancelado.' -ForegroundColor Yellow; return }
    Reset-RunState
    Run-SmartApply -Ids $ids
}

# ==============================================================================
# EXECUCAO
# ==============================================================================
if ($Acao -ne 'Biblioteca') {
    try { [console]::OutputEncoding = [System.Text.Encoding]::UTF8 } catch { }
    if ($Acao -eq 'Alertas') {
        # Tarefa frequente: um log unico e pequeno, sem criar arquivo novo a cada execucao
        $logFile = Join-Path $logPath 'WTS_Alertas.log'
        if ((Test-Path -LiteralPath $logFile) -and (Get-Item -LiteralPath $logFile).Length -gt 5MB) { Move-Item -LiteralPath $logFile -Destination ($logFile + '.old') -Force }
    }
    Write-Log "WTS Suite $($script:SuiteVersion) iniciada. Acao: $Acao" 'DarkGray'
    if ($Perfil -and $Acao -in @('Simular', 'Otimizar', 'HeapSimular', 'Heap')) { Use-OptimizationProfile $Perfil }
    switch ($Acao) {
        'Menu'        { Show-MainMenu }
        'Diagnostico' { Run-Diagnostics }
        'Analisar'    {
            Run-SmartAnalysis -WindowsUpdate:$ComWindowsUpdate
            if ($Yes -and $script:SmartResult) {
                $ids = @($script:SmartResult.Sugestoes | Where-Object { $_.Recomendada } | ForEach-Object Id)
                if ($ids.Count -gt 0) {
                    $stamp = Get-Date -Format 'yyyyMMdd_HHmmss'
                    $htmlFile = Join-Path $logPath "WTS_Relatorio_$stamp.html"
                    $backupFileNew = Join-Path $backupDir "Backup_$stamp.json"
                    Reset-RunState
                    Run-SmartApply -Ids $ids
                }
            }
        }
        'Simular'     { Run-Optimization -Simulate $true }
        'Otimizar'    { Run-Optimization -Simulate $false }
        'HeapSimular' { Run-Heap -Simulate $true }
        'Heap'        { Run-Heap -Simulate $false }
        'Rollback'    { $script:RunTitle = 'Rollback'; Show-Banner 'ROLLBACK'; Invoke-Rollback $BackupFile; Show-FinalSummary }
        'Agendado'    { Run-Scheduled }
        'Alertas'     { Run-Alerts }
        'RelatorioCliente' { Run-ClientReport }
        'Suporte'     { $script:RunTitle = 'Pacote para suporte'; Show-Banner $script:RunTitle; Invoke-Module 'Pacote para suporte' $true { New-SupportPackage }; Show-FinalSummary }
    }
    Write-Log 'WTS Suite finalizada.' 'DarkGray'
}
