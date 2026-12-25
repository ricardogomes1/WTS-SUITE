#requires -version 3.0
<#
==============================================================================
 WTS SUITE V11 - GERENCIADOR DE SESSOES (janela WinForms, sem instalar nada)
 Baseado no GerenciadorTS.ps1 do Ricardo, adaptado ao padrao da suite.

 - Lista as sessoes pela API nativa (wtsapi32.dll): nao depende do idioma do
   Windows (quser/qwinsta mudam de texto em PT/EN).
 - Mostra usuario, estado, logon, tempo ocioso/desconectado, maquina cliente,
   processos e memoria de cada sessao.
 - Mensagem, desconectar, logoff (selecao ou desconectadas ha mais de N min),
   reset e processos por sessao.

 REGRAS DE SEGURANCA (as mesmas da suite)
   - A sua propria sessao, a sessao 0 (servicos), o Listener (RDP-Tcp) e a
     console sem usuario NUNCA podem sofrer logoff, reset ou desconexao.
   - Logoff e reset pedem confirmacao digitada (LOGOFF / RESET).
   - Antes de agir, confere de novo que o ID ainda e do mesmo usuario
     (IDs de sessao sao reaproveitados pelo Windows).
   - Processos do sistema e da sessao (csrss, winlogon, explorer...) bloqueados.
   - Toda acao vai para C:\Logs\WTS_Sessoes_acoes.log

 USO
   ABRIR_GERENCIADOR_SESSOES.bat   (pede elevacao sozinho)
   ou pela suite: GUI > Sessoes e processos > Gerenciador de sessoes
                  console > opcao 21
==============================================================================
#>
param()

# ------------------------------------------------------------------------------
# Elevacao e STA (WinForms precisa de STA)
# ------------------------------------------------------------------------------
$principal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
$isAdmin = $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
$isSta = ([Threading.Thread]::CurrentThread.GetApartmentState() -eq 'STA')
if (-not $isAdmin -or -not $isSta) {
    $a = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-STA', '-WindowStyle', 'Hidden', '-File', "`"$PSCommandPath`"")
    if (-not $isAdmin) { Start-Process powershell.exe -Verb RunAs -ArgumentList $a } else { Start-Process powershell.exe -ArgumentList $a }
    exit
}

Add-Type -AssemblyName System.Windows.Forms, System.Drawing, Microsoft.VisualBasic
[System.Windows.Forms.Application]::EnableVisualStyles()

$LogRoot = 'C:\Logs'
$ActionLog = Join-Path $LogRoot 'WTS_Sessoes_acoes.log'
if (-not (Test-Path -LiteralPath $LogRoot)) { try { New-Item -ItemType Directory -Path $LogRoot -Force | Out-Null } catch { } }

# ------------------------------------------------------------------------------
# API nativa WTS (compilada uma vez por processo; reabrir nao duplica o tipo)
# ------------------------------------------------------------------------------
$wtsApiCode = @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;

namespace WtsSuite {
    public class SessionRow {
        public int SessionId { get; set; }
        public string UserName { get; set; }
        public string Domain { get; set; }
        public string WinStation { get; set; }
        public int StateCode { get; set; }
        public string ClientName { get; set; }
        public DateTime LogonTime { get; set; }
        public DateTime DisconnectTime { get; set; }
        public DateTime LastInputTime { get; set; }
        public DateTime CurrentTime { get; set; }
    }

    public static class SessionApi {
        [DllImport("wtsapi32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        static extern bool WTSEnumerateSessionsW(IntPtr hServer, int reserved, int version, out IntPtr ppSessionInfo, out int pCount);

        [DllImport("wtsapi32.dll")]
        static extern void WTSFreeMemory(IntPtr pMemory);

        [DllImport("wtsapi32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        static extern bool WTSQuerySessionInformationW(IntPtr hServer, int sessionId, int infoClass, out IntPtr ppBuffer, out int pBytesReturned);

        [DllImport("wtsapi32.dll", SetLastError = true)]
        static extern bool WTSLogoffSession(IntPtr hServer, int sessionId, bool bWait);

        [DllImport("wtsapi32.dll", SetLastError = true)]
        static extern bool WTSDisconnectSession(IntPtr hServer, int sessionId, bool bWait);

        [DllImport("kernel32.dll")]
        static extern int WTSGetActiveConsoleSessionId();

        [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
        struct WTS_SESSION_INFO {
            public int SessionId;
            [MarshalAs(UnmanagedType.LPWStr)] public string pWinStationName;
            public int State;
        }

        [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
        struct WTSINFOW {
            public int State;
            public int SessionId;
            public int IncomingBytes;
            public int OutgoingBytes;
            public int IncomingFrames;
            public int OutgoingFrames;
            public int IncomingCompressedBytes;
            public int OutgoingCompressedBytes;
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string WinStationName;
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 17)] public string Domain;
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 21)] public string UserName;
            public long ConnectTime;
            public long DisconnectTime;
            public long LastInputTime;
            public long LogonTime;
            public long CurrentTime;
        }

        const int WTSUserName = 5;
        const int WTSDomainName = 7;
        const int WTSClientName = 10;
        const int WTSSessionInfo = 24;

        static string QueryString(int sessionId, int infoClass) {
            IntPtr buf; int bytes;
            if (!WTSQuerySessionInformationW(IntPtr.Zero, sessionId, infoClass, out buf, out bytes)) return "";
            try { return Marshal.PtrToStringUni(buf) ?? ""; } finally { WTSFreeMemory(buf); }
        }

        static DateTime FromFt(long ft) {
            if (ft <= 0) return DateTime.MinValue;
            try { return DateTime.FromFileTime(ft); } catch { return DateTime.MinValue; }
        }

        public static List<SessionRow> GetSessions() {
            List<SessionRow> list = new List<SessionRow>();
            IntPtr pInfo; int count;
            if (!WTSEnumerateSessionsW(IntPtr.Zero, 0, 1, out pInfo, out count)) return list;
            try {
                int size = Marshal.SizeOf(typeof(WTS_SESSION_INFO));
                for (int i = 0; i < count; i++) {
                    IntPtr p = new IntPtr(pInfo.ToInt64() + (long)i * size);
                    WTS_SESSION_INFO si = (WTS_SESSION_INFO)Marshal.PtrToStructure(p, typeof(WTS_SESSION_INFO));
                    SessionRow r = new SessionRow();
                    r.SessionId = si.SessionId;
                    r.WinStation = si.pWinStationName ?? "";
                    r.StateCode = si.State;
                    r.UserName = QueryString(si.SessionId, WTSUserName);
                    r.Domain = QueryString(si.SessionId, WTSDomainName);
                    r.ClientName = QueryString(si.SessionId, WTSClientName);
                    r.LogonTime = DateTime.MinValue; r.DisconnectTime = DateTime.MinValue;
                    r.LastInputTime = DateTime.MinValue; r.CurrentTime = DateTime.Now;
                    IntPtr buf; int bytes;
                    if (WTSQuerySessionInformationW(IntPtr.Zero, si.SessionId, WTSSessionInfo, out buf, out bytes)) {
                        try {
                            WTSINFOW wi = (WTSINFOW)Marshal.PtrToStructure(buf, typeof(WTSINFOW));
                            r.LogonTime = FromFt(wi.LogonTime);
                            r.DisconnectTime = FromFt(wi.DisconnectTime);
                            r.LastInputTime = FromFt(wi.LastInputTime);
                            DateTime cur = FromFt(wi.CurrentTime);
                            if (cur != DateTime.MinValue) r.CurrentTime = cur;
                        } finally { WTSFreeMemory(buf); }
                    }
                    list.Add(r);
                }
            } finally { WTSFreeMemory(pInfo); }
            return list;
        }

        public static string GetUser(int sessionId) { return QueryString(sessionId, WTSUserName); }
        public static int ConsoleSessionId() { return WTSGetActiveConsoleSessionId(); }

        public static int Logoff(int sessionId) {
            if (WTSLogoffSession(IntPtr.Zero, sessionId, false)) return 0;
            return Marshal.GetLastWin32Error();
        }
        public static int Disconnect(int sessionId) {
            if (WTSDisconnectSession(IntPtr.Zero, sessionId, false)) return 0;
            return Marshal.GetLastWin32Error();
        }
    }
}
'@
if (-not ('WtsSuite.SessionApi' -as [type])) {
    try { Add-Type -TypeDefinition $wtsApiCode -Language CSharp -ErrorAction Stop }
    catch {
        [System.Windows.Forms.MessageBox]::Show("Falha ao compilar a API WTS (Add-Type).`n`n$($_.Exception.Message)", 'WTS Suite - Sessoes', 'OK', 'Error') | Out-Null
        exit 1
    }
}

# ------------------------------------------------------------------------------
# Regras e utilitarios
# ------------------------------------------------------------------------------
$script:MySessionId = [System.Diagnostics.Process]::GetCurrentProcess().SessionId
$script:MyUser = $env:USERNAME
$StateNames = @{ 0 = 'Ativa'; 1 = 'Conectada'; 2 = 'Conectando'; 3 = 'Sombra'; 4 = 'Desconectada'; 5 = 'Ociosa'; 6 = 'Listener'; 7 = 'Reset'; 8 = 'Inativa'; 9 = 'Iniciando' }
$CriticalProcs = @('csrss', 'winlogon', 'lsass', 'services', 'smss', 'wininit', 'svchost', 'explorer', 'spoolsv', 'dwm', 'LogonUI', 'System', 'Idle', 'rdpinit', 'rdpshell', 'fontdrvhost', 'sihost', 'ctfmon', 'taskhostw', 'RuntimeBroker', 'TSplus*')

function Write-ActionLog {
    param([string]$Text)
    try { Add-Content -LiteralPath $ActionLog -Value ("{0} - [{1}] {2}" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $script:MyUser, $Text) -Encoding UTF8 } catch { }
}

function Format-Span {
    param([TimeSpan]$t)
    if ($t.TotalSeconds -lt 60) { return '-' }
    if ($t.TotalHours -lt 1) { return ('{0} min' -f [int][Math]::Floor($t.TotalMinutes)) }
    if ($t.TotalDays -lt 1) { return ('{0}h{1:00}' -f [int][Math]::Floor($t.TotalHours), $t.Minutes) }
    return ('{0}d {1}h' -f [int][Math]::Floor($t.TotalDays), $t.Hours)
}

function Get-ProtectionReason {
    # Devolve o motivo do bloqueio ('' = pode agir)
    param($Row)
    if ($Row.Id -eq $script:MySessionId) { return 'e a SUA sessao (voce perderia a conexao)' }
    if ($Row.Id -eq 0) { return 'e a sessao 0 (servicos do Windows)' }
    if ($Row.StateCode -eq 6) { return 'e o Listener do RDP (derrubaria novas conexoes)' }
    if ([string]::IsNullOrEmpty($Row.Usuario)) { return 'nao tem usuario (sessao de sistema/console)' }
    return ''
}

function Get-QuserIdleMap {
    # So o tempo ocioso, por ID (o texto do estado muda com o idioma; o ID e o ocioso nao)
    $m = @{}
    try {
        foreach ($l in (& quser.exe 2>$null | Select-Object -Skip 1)) {
            if ($l -match '^\s*>?(\S+)\s+(?:(\S+)\s+)?(\d+)\s+(\S+)\s+(\S+)\s+') {
                $sid = [int]$Matches[3]; $v = $Matches[5]
                if ($v -eq '.' -or $v -match '^(none|nenhum|nenhuma|aucun)$') { $v = '-' }
                elseif ($v -match '^\d+$') { $v = "$v min" }
                $m[$sid] = $v
            }
        }
    } catch { }
    return $m
}

function Get-SessionData {
    $idle = $null
    $procs = @(Get-Process -ErrorAction SilentlyContinue)
    $bySess = @{}
    foreach ($g in ($procs | Group-Object SessionId)) {
        $bySess[[int]$g.Name] = @{ N = $g.Count; Ram = [Math]::Round((($g.Group | Measure-Object WorkingSet64 -Sum).Sum) / 1MB) }
    }
    $rows = New-Object System.Collections.ArrayList
    foreach ($s in [WtsSuite.SessionApi]::GetSessions()) {
        $user = [string]$s.UserName
        $estado = if ($StateNames.ContainsKey($s.StateCode)) { $StateNames[$s.StateCode] } else { "Estado $($s.StateCode)" }
        $tempo = '-'
        if ($s.StateCode -eq 4 -and $s.DisconnectTime -ne [DateTime]::MinValue) { $tempo = 'desc. ha ' + (Format-Span ($s.CurrentTime - $s.DisconnectTime)) }
        elseif ($s.StateCode -eq 0 -and $s.LastInputTime -ne [DateTime]::MinValue) { $tempo = Format-Span ($s.CurrentTime - $s.LastInputTime) }
        elseif ($s.StateCode -eq 0 -and $user) {
            # Algumas versoes nao preenchem LastInputTime: usa o ocioso do quser
            if ($null -eq $idle) { $idle = Get-QuserIdleMap }
            if ($idle.ContainsKey($s.SessionId)) { $tempo = $idle[$s.SessionId] }
        }
        $discMin = if ($s.StateCode -eq 4 -and $s.DisconnectTime -ne [DateTime]::MinValue) { [int]($s.CurrentTime - $s.DisconnectTime).TotalMinutes } else { -1 }
        $p = if ($bySess.ContainsKey($s.SessionId)) { $bySess[$s.SessionId] } else { @{ N = 0; Ram = 0 } }
        $r = [pscustomobject]@{
            Id = $s.SessionId; Usuario = $user; Dominio = [string]$s.Domain; Sessao = [string]$s.WinStation
            Estado = $estado; StateCode = $s.StateCode
            Logon = $(if ($s.LogonTime -ne [DateTime]::MinValue) { $s.LogonTime.ToString('dd/MM HH:mm') } else { '' })
            Ocioso = $tempo; DiscMin = $discMin; Cliente = [string]$s.ClientName; Processos = $p.N; RamMB = $p.Ram
            Protegida = ''
        }
        $r.Protegida = Get-ProtectionReason $r
        [void]$rows.Add($r)
    }
    return $rows
}

# ------------------------------------------------------------------------------
# Tema (mesma paleta da GUI da suite - identidade Mais Dados)
# ------------------------------------------------------------------------------
function HexColor { param([string]$h) return [System.Drawing.ColorTranslator]::FromHtml($h) }
function Pad { param([int]$l, [int]$t, [int]$r, [int]$b) return (New-Object System.Windows.Forms.Padding($l, $t, $r, $b)) }
$BrandName = 'Mais Dados'
# Segue o tema claro/escuro escolhido na janela principal
$DarkMode = $false
try { $pf = Join-Path $env:LOCALAPPDATA 'WTS_Suite\tema.txt'; if (Test-Path -LiteralPath $pf) { $DarkMode = ((Get-Content -LiteralPath $pf -Raw) -match 'escuro') } } catch { }
if ($DarkMode) {
    $Pal = @{
        Bg = HexColor '#131B2E'; Panel = HexColor '#222D47'; Panel2 = HexColor '#2A3654'; Header = HexColor '#0D2A60'; Header2 = HexColor '#17246C'
        Border = HexColor '#3B4968'; BorderSoft = HexColor '#2F3B58'; Text = HexColor '#E2E8F1'; Strong = HexColor '#FFFFFF'; Dim = HexColor '#ABB7CE'; Faint = HexColor '#8E9BB6'
        Accent = HexColor '#2F5FE0'; AccentHover = HexColor '#4474F2'; AccentText = HexColor '#8CB1FF'; Select = HexColor '#2F5FE0'
        Green = HexColor '#4FD08F'; Red = HexColor '#C93A40'; RedHover = HexColor '#DB4A50'; Yellow = HexColor '#99690A'; YellowHover = HexColor '#AE7A14'
        Btn = HexColor '#2D3A5A'; BtnHover = HexColor '#364569'
        RowActive = HexColor '#1B3B33'; RowDisc = HexColor '#222D47'; RowMine = HexColor '#263A6B'; RowSys = HexColor '#1B253C'
    }
} else {
    $Pal = @{
        Bg = HexColor '#F7F9FD'; Panel = HexColor '#FFFFFF'; Panel2 = HexColor '#EEF3FA'; Header = HexColor '#13408F'; Header2 = HexColor '#2B299C'
        Border = HexColor '#D5DEEC'; BorderSoft = HexColor '#DDE5F1'; Text = HexColor '#2B3654'; Strong = HexColor '#141D38'; Dim = HexColor '#56627F'; Faint = HexColor '#6B7792'
        Accent = HexColor '#1E44D8'; AccentHover = HexColor '#3359EA'; AccentText = HexColor '#1E44D8'; Select = HexColor '#1E44D8'
        Green = HexColor '#1B7F50'; Red = HexColor '#C6262E'; RedHover = HexColor '#D9414A'; Yellow = HexColor '#A85A00'; YellowHover = HexColor '#BF6B0C'
        Btn = HexColor '#FFFFFF'; BtnHover = HexColor '#F3F6FC'
        RowActive = HexColor '#E5F6ED'; RowDisc = HexColor '#FFFFFF'; RowMine = HexColor '#E6EDFE'; RowSys = HexColor '#F1F5FB'
    }
}
$FontUi = New-Object System.Drawing.Font('Segoe UI', 9.5)
$FontBold = New-Object System.Drawing.Font('Segoe UI Semibold', 9.5)
$FontHead = New-Object System.Drawing.Font('Segoe UI Semibold', 9)

function New-Btn {
    param([string]$Text, [int]$W = 110, $Color = $null, $Hover = $null)
    $b = New-Object System.Windows.Forms.Button
    $b.Text = $Text; $b.Width = $W; $b.Height = 32; $b.Margin = (Pad 0 0 6 0)
    $b.FlatStyle = 'Flat'; $b.Font = $FontBold
    $b.BackColor = if ($Color) { $Color } else { $Pal.Btn }; $b.ForeColor = if ($Color) { [System.Drawing.Color]::White } else { $Pal.Text }
    $b.FlatAppearance.BorderColor = if ($Color) { $Color } else { $Pal.Border }
    $b.FlatAppearance.MouseOverBackColor = if ($Hover) { $Hover } elseif ($Color) { $Color } else { $Pal.BtnHover }
    $b.FlatAppearance.MouseDownBackColor = $Pal.Panel2
    $b.Cursor = [System.Windows.Forms.Cursors]::Hand
    return $b
}

function Set-GridTheme {
    param($g)
    $g.BackgroundColor = $Pal.Bg; $g.GridColor = $Pal.BorderSoft; $g.BorderStyle = 'None'
    $g.CellBorderStyle = 'SingleHorizontal'
    $g.EnableHeadersVisualStyles = $false
    $g.ColumnHeadersDefaultCellStyle.BackColor = $Pal.Panel2
    $g.ColumnHeadersDefaultCellStyle.ForeColor = $Pal.Dim
    $g.ColumnHeadersDefaultCellStyle.SelectionBackColor = $Pal.Panel2
    $g.ColumnHeadersDefaultCellStyle.Font = $FontHead
    $g.ColumnHeadersDefaultCellStyle.Padding = (Pad 6 0 6 0)
    $g.ColumnHeadersBorderStyle = 'None'
    $g.ColumnHeadersHeightSizeMode = 'DisableResizing'; $g.ColumnHeadersHeight = 36
    $g.RowTemplate.Height = 30
    $g.DefaultCellStyle.BackColor = $Pal.Panel; $g.DefaultCellStyle.ForeColor = $Pal.Text
    $g.DefaultCellStyle.SelectionBackColor = $Pal.Select; $g.DefaultCellStyle.SelectionForeColor = [System.Drawing.Color]::White
    $g.DefaultCellStyle.Font = $FontUi
    $g.DefaultCellStyle.Padding = (Pad 6 0 6 0)
    $g.RowHeadersVisible = $false; $g.AllowUserToAddRows = $false; $g.AllowUserToDeleteRows = $false
    $g.AllowUserToResizeRows = $false; $g.ReadOnly = $true; $g.SelectionMode = 'FullRowSelect'
    $g.AutoSizeColumnsMode = 'Fill'; $g.Dock = 'Fill'
    # Sem piscar ao atualizar a cada 5 s
    try { $g.GetType().GetProperty('DoubleBuffered', [Reflection.BindingFlags]'Instance,NonPublic').SetValue($g, $true, $null) } catch { }
}

function New-BrandHeader {
    # Faixa superior com a marca "mais dados" desenhada (sem arquivo de imagem) e o nome do servidor
    param([string]$Subtitle)
    $h = New-Object System.Windows.Forms.Panel
    $h.Dock = 'Top'; $h.Height = 60; $h.BackColor = $Pal.Header; $h.Tag = $Subtitle
    try { $h.GetType().GetProperty('DoubleBuffered', [Reflection.BindingFlags]'Instance,NonPublic').SetValue($h, $true, $null) } catch { }
    $h.Add_Paint({
        param($s, $e)
        $gr = $e.Graphics
        $gr.SmoothingMode = 'AntiAlias'; $gr.TextRenderingHint = 'ClearTypeGridFit'
        if ($s.Width -gt 0) {
            $full = New-Object System.Drawing.Rectangle(0, 0, $s.Width, $s.Height)
            $hb = New-Object System.Drawing.Drawing2D.LinearGradientBrush($full, $Pal.Header, $Pal.Header2, [System.Drawing.Drawing2D.LinearGradientMode]::Horizontal)
            $gr.FillRectangle($hb, $full); $hb.Dispose()
        }
        $x = 16; $y = 12; $sz = 36
        $rect = New-Object System.Drawing.Rectangle($x, $y, $sz, $sz)
        $path = New-Object System.Drawing.Drawing2D.GraphicsPath
        $r = 9
        $path.AddArc($x, $y, $r * 2, $r * 2, 180, 90); $path.AddArc($x + $sz - $r * 2, $y, $r * 2, $r * 2, 270, 90)
        $path.AddArc($x + $sz - $r * 2, $y + $sz - $r * 2, $r * 2, $r * 2, 0, 90); $path.AddArc($x, $y + $sz - $r * 2, $r * 2, $r * 2, 90, 90)
        $path.CloseFigure()
        $lg = New-Object System.Drawing.Drawing2D.LinearGradientBrush($rect, (HexColor '#2F8CFF'), (HexColor '#16B8A6'), [System.Drawing.Drawing2D.LinearGradientMode]::ForwardDiagonal)
        $gr.FillPath($lg, $path)
        $u = $sz / 40.0
        $wb = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(235, 255, 255, 255))
        foreach ($bar in @(@(9, 10), @(16, 16), @(23, 22))) { $gr.FillRectangle($wb, [float]($x + $bar[0] * $u), [float]($y + (31 - $bar[1]) * $u), [float](5 * $u), [float]($bar[1] * $u)) }
        $gr.FillRectangle([System.Drawing.Brushes]::White, [float]($x + 29.5 * $u), [float]($y + 6 * $u), [float](3 * $u), [float](11 * $u))
        $gr.FillRectangle([System.Drawing.Brushes]::White, [float]($x + 25.5 * $u), [float]($y + 10 * $u), [float](11 * $u), [float](3 * $u))
        $f1 = New-Object System.Drawing.Font('Segoe UI', 15, [System.Drawing.FontStyle]::Bold)
        $f2 = New-Object System.Drawing.Font('Segoe UI Light', 15)
        $tx = $x + $sz + 10
        $w1 = $gr.MeasureString('mais', $f1).Width
        $gr.DrawString('mais', $f1, (New-Object System.Drawing.SolidBrush([System.Drawing.Color]::White)), [float]$tx, [float]15)
        $gr.DrawString('dados', $f2, (New-Object System.Drawing.SolidBrush((HexColor '#A9C6FF'))), [float]($tx + $w1 - 6), [float]15)
        $sep = $tx + $w1 + $gr.MeasureString('dados', $f2).Width + 6
        $gr.FillRectangle((New-Object System.Drawing.SolidBrush((HexColor '#6F8FD0'))), [float]$sep, [float]18, [float]1, [float]24)
        $f3 = New-Object System.Drawing.Font('Segoe UI Semibold', 11)
        $gr.DrawString([string]$s.Tag, $f3, (New-Object System.Drawing.SolidBrush([System.Drawing.Color]::White)), [float]($sep + 12), [float]19)
        $f4 = New-Object System.Drawing.Font('Segoe UI', 9)
        $right = "Servidor  $env:COMPUTERNAME"
        $rw = $gr.MeasureString($right, $f4).Width
        $gr.DrawString($right, $f4, (New-Object System.Drawing.SolidBrush((HexColor '#D5E0F7'))), [float]($s.Width - $rw - 18), [float]22)
        foreach ($o in @($lg, $wb, $f1, $f2, $f3, $f4, $path)) { try { $o.Dispose() } catch { } }
    })
    $h.Add_Resize({ param($s, $e) $s.Invalidate() })
    return $h
}

function Ask-Typed {
    param([string]$Word, [string]$Text)
    $r = [Microsoft.VisualBasic.Interaction]::InputBox("$Text`n`nPara confirmar, digite exatamente: $Word", 'WTS Suite - confirmacao forte', '')
    return ($r -ceq $Word)
}
function Show-Info { param([string]$Text, [string]$Icon = 'Information') [System.Windows.Forms.MessageBox]::Show($script:Form, $Text, 'WTS Suite - Sessoes', 'OK', $Icon) | Out-Null }
function Ask-YesNo { param([string]$Text) return ([System.Windows.Forms.MessageBox]::Show($script:Form, $Text, 'WTS Suite - confirmar', 'YesNo', 'Warning') -eq 'Yes') }

# ------------------------------------------------------------------------------
# Janela de processos de uma sessao
# ------------------------------------------------------------------------------
function Show-ProcessesWindow {
    param([int]$SessionId, [string]$UserName)

    $f = New-Object System.Windows.Forms.Form
    $f.Text = "Processos - sessao $SessionId ($UserName)"
    $f.Size = New-Object System.Drawing.Size(900, 560); $f.StartPosition = 'CenterParent'
    $f.BackColor = $Pal.Bg; $f.ForeColor = $Pal.Text; $f.Font = $FontUi
    if ($script:Form.Icon) { $f.Icon = $script:Form.Icon }

    $top = New-Object System.Windows.Forms.FlowLayoutPanel
    $top.Dock = 'Top'; $top.Height = 50; $top.Padding = (Pad 12 9 12 0); $top.BackColor = $Pal.Panel
    $btnRef = New-Btn 'Atualizar' 96
    $btnKill = New-Btn 'Encerrar processo' 150 $Pal.Red $Pal.RedHover
    $lbl = New-Object System.Windows.Forms.Label
    $lbl.AutoSize = $true; $lbl.ForeColor = $Pal.Dim; $lbl.Margin = (Pad 10 8 0 0)
    $lbl.Text = 'Processos do sistema e da sessao ficam bloqueados. Encerrar pede ENCERRAR.'
    $top.Controls.AddRange(@($btnRef, $btnKill, $lbl))

    $g = New-Object System.Windows.Forms.DataGridView
    Set-GridTheme $g
    $g.MultiSelect = $false
    $f.Controls.Add($g); $f.Controls.Add($top); $f.Controls.Add((New-BrandHeader "Processos da sessao $SessionId  -  $UserName"))

    $load = {
        $list = New-Object System.Collections.ArrayList
        foreach ($p in (Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.SessionId -eq $SessionId } | Sort-Object PrivateMemorySize64 -Descending)) {
            $cpu = 0; try { $cpu = [Math]::Round($p.TotalProcessorTime.TotalSeconds, 1) } catch { }
            [void]$list.Add([pscustomobject]@{
                Nome = $p.ProcessName; PID = $p.Id
                RamMB = [Math]::Round($p.WorkingSet64 / 1MB, 1); PrivadaMB = [Math]::Round($p.PrivateMemorySize64 / 1MB, 1)
                CPUs = $cpu; Handles = $p.HandleCount; Threads = $p.Threads.Count
            })
        }
        $g.DataSource = $list
        $f.Text = "Processos - sessao $SessionId ($UserName) - $($list.Count) processo(s)"
    }

    $btnRef.Add_Click($load)
    $btnKill.Add_Click({
        if ($g.SelectedRows.Count -eq 0) { Show-Info 'Selecione um processo.' 'Warning'; return }
        $procId = [int]$g.SelectedRows[0].Cells['PID'].Value
        $p = Get-Process -Id $procId -ErrorAction SilentlyContinue
        if (-not $p -or $p.SessionId -ne $SessionId) { Show-Info 'O processo ja nao existe nesta sessao. Atualize a lista.' 'Warning'; & $load; return }
        foreach ($c in $CriticalProcs) {
            if ($p.ProcessName -like $c) { Show-Info "$($p.ProcessName) e processo do sistema ou da sessao. Encerrar derruba a sessao ou o servidor. Bloqueado." 'Error'; return }
        }
        $eff = if ($p.ProcessName -eq 'rdpclip') { 'O clipboard deste usuario para ate ele reconectar. A sessao NAO cai.' } else { 'O usuario perde o que nao salvou neste programa.' }
        if (-not (Ask-Typed 'ENCERRAR' "Encerrar $($p.ProcessName) (PID $($p.Id)) de $UserName?`n$eff")) { return }
        try {
            Stop-Process -Id $p.Id -Force -ErrorAction Stop
            Write-ActionLog "Processo $($p.ProcessName) PID $($p.Id) encerrado (sessao $SessionId, $UserName)"
        } catch { Show-Info "Erro ao encerrar: $($_.Exception.Message)" 'Error' }
        & $load
    })

    $f.Add_Shown($load)
    [void]$f.ShowDialog($script:Form)
    $f.Dispose()
}

# ------------------------------------------------------------------------------
# Janela principal
# ------------------------------------------------------------------------------
$script:Form = New-Object System.Windows.Forms.Form
$Form.Text = "$BrandName  |  WTS Suite - Gerenciador de sessoes  ($env:COMPUTERNAME)"
$Form.Size = New-Object System.Drawing.Size(1240, 720); $Form.MinimumSize = New-Object System.Drawing.Size(980, 460)
$Form.StartPosition = 'CenterScreen'; $Form.BackColor = $Pal.Bg; $Form.ForeColor = $Pal.Text; $Form.Font = $FontUi
try {
    # Icone da janela com a marca (gerado em memoria, sem arquivo .ico)
    $bmp = New-Object System.Drawing.Bitmap(32, 32)
    $gi = [System.Drawing.Graphics]::FromImage($bmp); $gi.SmoothingMode = 'AntiAlias'
    $lg = New-Object System.Drawing.Drawing2D.LinearGradientBrush((New-Object System.Drawing.Rectangle(0, 0, 32, 32)), (HexColor '#2F8CFF'), (HexColor '#16B8A6'), [System.Drawing.Drawing2D.LinearGradientMode]::ForwardDiagonal)
    $gi.FillRectangle($lg, 0, 0, 32, 32)
    foreach ($bar in @(@(7, 8), @(13, 13), @(19, 18))) { $gi.FillRectangle([System.Drawing.Brushes]::White, $bar[0], 25 - $bar[1], 4, $bar[1]) }
    $gi.FillRectangle([System.Drawing.Brushes]::White, 24, 4, 2, 9); $gi.FillRectangle([System.Drawing.Brushes]::White, 21, 7, 8, 2)
    $gi.Dispose(); $lg.Dispose()
    $Form.Icon = [System.Drawing.Icon]::FromHandle($bmp.GetHicon())
} catch { try { $Form.Icon = [System.Drawing.Icon]::ExtractAssociatedIcon((Get-Process -Id $PID).Path) } catch { } }

# Linha 1: filtros
$bar1 = New-Object System.Windows.Forms.FlowLayoutPanel
$bar1.Dock = 'Top'; $bar1.Height = 52; $bar1.Padding = (Pad 12 10 12 0); $bar1.BackColor = $Pal.Panel; $bar1.WrapContents = $false
$btnRefresh = New-Btn 'Atualizar' 96 $Pal.Accent $Pal.AccentHover
$chkAuto = New-Object System.Windows.Forms.CheckBox
$chkAuto.Text = 'Auto (5 s)'; $chkAuto.AutoSize = $true; $chkAuto.Margin = (Pad 8 8 14 0); $chkAuto.ForeColor = $Pal.Text
$lblS = New-Object System.Windows.Forms.Label
$lblS.Text = 'Pesquisar:'; $lblS.AutoSize = $true; $lblS.Margin = (Pad 6 9 6 0); $lblS.ForeColor = $Pal.Dim
$txtSearch = New-Object System.Windows.Forms.TextBox
$txtSearch.Width = 200; $txtSearch.Margin = (Pad 0 6 14 0); $txtSearch.BackColor = $Pal.Bg; $txtSearch.ForeColor = $Pal.Strong; $txtSearch.BorderStyle = 'FixedSingle'
$chkSys = New-Object System.Windows.Forms.CheckBox
$chkSys.Text = 'Mostrar sessoes de sistema (0, Listener, console)'; $chkSys.AutoSize = $true; $chkSys.Margin = (Pad 6 8 10 0); $chkSys.ForeColor = $Pal.Dim
$bar1.Controls.AddRange(@($btnRefresh, $chkAuto, $lblS, $txtSearch, $chkSys))

# Linha 2: acoes
$bar2 = New-Object System.Windows.Forms.FlowLayoutPanel
$bar2.Dock = 'Top'; $bar2.Height = 52; $bar2.Padding = (Pad 12 10 12 0); $bar2.BackColor = $Pal.Bg; $bar2.WrapContents = $false
$btnProc = New-Btn 'Ver processos' 116
$btnMsg = New-Btn 'Mensagem' 96
$btnMsgAll = New-Btn 'Mensagem p/ todos' 138
$btnDisc = New-Btn 'Desconectar' 106
$btnLogoff = New-Btn 'Logoff selecao' 120 $Pal.Red $Pal.RedHover
$btnLogoffDisc = New-Btn 'Logoff desconectadas' 158 $Pal.Yellow $Pal.YellowHover
$lblMin = New-Object System.Windows.Forms.Label
$lblMin.Text = 'ha mais de'; $lblMin.AutoSize = $true; $lblMin.Margin = (Pad 4 9 4 0); $lblMin.ForeColor = $Pal.Dim
$numMin = New-Object System.Windows.Forms.NumericUpDown
$numMin.Minimum = 0; $numMin.Maximum = 10080; $numMin.Value = 60; $numMin.Width = 64; $numMin.Margin = (Pad 0 6 4 0)
$numMin.BackColor = $Pal.Bg; $numMin.ForeColor = $Pal.Strong; $numMin.BorderStyle = 'FixedSingle'
$lblMin2 = New-Object System.Windows.Forms.Label
$lblMin2.Text = 'min'; $lblMin2.AutoSize = $true; $lblMin2.Margin = (Pad 0 9 14 0); $lblMin2.ForeColor = $Pal.Dim
$btnReset = New-Btn 'Reset sessao' 112 (HexColor '#8E1F27') (HexColor '#A52B34')
$bar2.Controls.AddRange(@($btnProc, $btnMsg, $btnMsgAll, $btnDisc, $btnLogoff, $btnLogoffDisc, $lblMin, $numMin, $lblMin2, $btnReset))

# Rodape
$bottom = New-Object System.Windows.Forms.Panel
$bottom.Dock = 'Bottom'; $bottom.Height = 52; $bottom.BackColor = $Pal.Panel2
$lblStatus = New-Object System.Windows.Forms.Label
$lblStatus.Text = 'Pronto'; $lblStatus.Location = New-Object System.Drawing.Point(14, 8); $lblStatus.Size = New-Object System.Drawing.Size(640, 18)
$lblStatus.Font = $FontBold; $lblStatus.ForeColor = $Pal.Text
$progress = New-Object System.Windows.Forms.ProgressBar
$progress.Location = New-Object System.Drawing.Point(660, 10); $progress.Size = New-Object System.Drawing.Size(550, 12); $progress.Visible = $false
$progress.Anchor = 'Top, Left, Right'
$lblLegend = New-Object System.Windows.Forms.Label
$lblLegend.Location = New-Object System.Drawing.Point(14, 29); $lblLegend.Size = New-Object System.Drawing.Size(1200, 18); $lblLegend.ForeColor = $Pal.Faint
$lblLegend.Anchor = 'Top, Left, Right'
$lblLegend.Text = "Verde = ativa   |   Cinza = desconectada   |   Azul = SUA sessao (protegida)   |   Sessao 0, Listener e console sem usuario nunca sofrem logoff/reset.   Log: $ActionLog"
$bottom.Controls.AddRange(@($lblStatus, $progress, $lblLegend))

# Tabela
$grid = New-Object System.Windows.Forms.DataGridView
Set-GridTheme $grid
$grid.MultiSelect = $true
$dt = New-Object System.Data.DataTable
foreach ($c in @(@('Usuario', [string]), @('Dominio', [string]), @('ID', [int]), @('Sessao', [string]), @('Estado', [string]), @('Logon', [string]),
                 @('Ocioso', [string]), @('Cliente', [string]), @('Processos', [int]), @('RamMB', [int]), @('Protegida', [string]), @('StateCode', [int]))) {
    [void]$dt.Columns.Add($c[0], $c[1])
}
$grid.DataSource = $dt

$Form.Controls.Add($grid); $Form.Controls.Add($bar2); $Form.Controls.Add($bar1); $Form.Controls.Add((New-BrandHeader 'Gerenciador de sessoes')); $Form.Controls.Add($bottom)

$timer = New-Object System.Windows.Forms.Timer
$timer.Interval = 5000
$script:Busy = $false

# ------------------------------------------------------------------------------
# Logica da tela
# ------------------------------------------------------------------------------
function Apply-GridColors {
    foreach ($row in $grid.Rows) {
        $id = [int]$row.Cells['ID'].Value
        $code = [int]$row.Cells['StateCode'].Value
        $st = $row.DefaultCellStyle
        if ($id -eq $script:MySessionId) { $st.BackColor = $Pal.RowMine; $st.ForeColor = $Pal.AccentText }
        elseif ($row.Cells['Protegida'].Value) { $st.BackColor = $Pal.RowSys; $st.ForeColor = $Pal.Dim }
        elseif ($code -eq 0) { $st.BackColor = $Pal.RowActive; $st.ForeColor = $Pal.Green }
        elseif ($code -eq 4) { $st.BackColor = $Pal.RowDisc; $st.ForeColor = $Pal.Dim }
        else { $st.BackColor = $Pal.Panel; $st.ForeColor = $Pal.Text }
    }
}

function Update-SessionsGrid {
    if ($script:Busy) { return }
    $keep = @{}
    foreach ($r in $grid.SelectedRows) { $keep[[int]$r.Cells['ID'].Value] = $true }
    $term = $txtSearch.Text.Trim()
    try { $data = Get-SessionData } catch { $lblStatus.Text = "Erro ao listar sessoes: $($_.Exception.Message)"; return }
    $dt.Rows.Clear()
    $act = 0; $disc = 0
    foreach ($s in $data) {
        if ($s.StateCode -eq 0 -and $s.Usuario) { $act++ }
        if ($s.StateCode -eq 4 -and $s.Usuario) { $disc++ }
        $isSystem = ($s.Id -eq 0 -or $s.StateCode -eq 6 -or [string]::IsNullOrEmpty($s.Usuario))
        if ($isSystem -and -not $chkSys.Checked) { continue }
        if ($term) {
            $hay = "$($s.Usuario) $($s.Cliente) $($s.Dominio)"
            if ($hay.IndexOf($term, [StringComparison]::OrdinalIgnoreCase) -lt 0) { continue }
        }
        $row = $dt.NewRow()
        $row['Usuario'] = $(if ($s.Id -eq $script:MySessionId) { "$($s.Usuario)  (voce)" } else { $s.Usuario })
        $row['Dominio'] = $s.Dominio; $row['ID'] = $s.Id; $row['Sessao'] = $s.Sessao; $row['Estado'] = $s.Estado
        $row['Logon'] = $s.Logon; $row['Ocioso'] = $s.Ocioso; $row['Cliente'] = $s.Cliente
        $row['Processos'] = $s.Processos; $row['RamMB'] = $s.RamMB; $row['Protegida'] = $s.Protegida; $row['StateCode'] = $s.StateCode
        $dt.Rows.Add($row)
    }
    $script:LastData = $data
    if ($grid.Columns.Contains('StateCode')) { $grid.Columns['StateCode'].Visible = $false }
    if ($grid.Columns.Contains('Protegida')) { $grid.Columns['Protegida'].HeaderText = 'Protegida (motivo)' }
    if ($grid.Columns.Contains('RamMB')) { $grid.Columns['RamMB'].HeaderText = 'RAM (MB)' }
    if ($grid.Columns.Contains('Ocioso')) { $grid.Columns['Ocioso'].HeaderText = 'Ocioso / desconectada' }
    $grid.ClearSelection()
    foreach ($r in $grid.Rows) { if ($keep.ContainsKey([int]$r.Cells['ID'].Value)) { $r.Selected = $true } }
    Apply-GridColors
    $lblStatus.Text = ("{0} ativa(s) | {1} desconectada(s) | atualizado {2}" -f $act, $disc, (Get-Date -Format 'HH:mm:ss'))
}

function Get-SelectedTargets {
    # Linhas selecionadas -> alvos com ID e usuario (sem o sufixo "(voce)")
    $list = @()
    foreach ($r in $grid.SelectedRows) {
        $id = [int]$r.Cells['ID'].Value
        $d = $script:LastData | Where-Object { $_.Id -eq $id } | Select-Object -First 1
        if ($d) { $list += $d }
    }
    return $list
}

function Split-Protected {
    param($Targets)
    $ok = @(); $blocked = @()
    foreach ($t in $Targets) { if ($t.Protegida) { $blocked += $t } else { $ok += $t } }
    return @{ Ok = $ok; Blocked = $blocked }
}

function Invoke-SessionBatch {
    # Executa a acao sessao a sessao, conferindo que o ID ainda e do mesmo usuario
    param($Targets, [string]$Verb, [scriptblock]$Action)
    $script:Busy = $true; $timer.Stop()
    $Form.Cursor = [System.Windows.Forms.Cursors]::WaitCursor
    foreach ($b in @($bar1, $bar2)) { $b.Enabled = $false }
    $progress.Maximum = [Math]::Max(1, $Targets.Count); $progress.Value = 0; $progress.Visible = $true
    $done = 0; $fail = @(); $i = 0
    try {
        foreach ($t in $Targets) {
            $i++
            $lblStatus.Text = "$Verb ($i de $($Targets.Count)): $($t.Usuario) (ID $($t.Id))..."
            $progress.Value = $i
            [System.Windows.Forms.Application]::DoEvents()
            $now = [WtsSuite.SessionApi]::GetUser($t.Id)
            if ($now -ne $t.Usuario) { $fail += "$($t.Usuario) (ID $($t.Id)): a sessao mudou de dono, pulada"; continue }
            if ($t.Id -eq $script:MySessionId -or $t.Id -eq 0) { $fail += "ID $($t.Id): protegida"; continue }
            $err = & $Action $t
            if ($err) { $fail += "$($t.Usuario) (ID $($t.Id)): $err"; Write-ActionLog "$Verb FALHOU: $($t.Usuario) sessao $($t.Id) - $err" }
            else { $done++; Write-ActionLog "${Verb}: $($t.Usuario) sessao $($t.Id) ($($t.Estado), cliente $($t.Cliente))" }
        }
    } finally {
        foreach ($b in @($bar1, $bar2)) { $b.Enabled = $true }
        $progress.Visible = $false
        $Form.Cursor = [System.Windows.Forms.Cursors]::Default
        $script:Busy = $false
        Start-Sleep -Milliseconds 600
        Update-SessionsGrid
        if ($chkAuto.Checked) { $timer.Start() }
    }
    $lblStatus.Text = "$Verb concluido: $done de $($Targets.Count)." + $(if ($fail.Count) { " $($fail.Count) falha(s)." } else { '' })
    if ($fail.Count) { Show-Info ("Nao foi possivel em {0} sessao(oes):`n`n{1}" -f $fail.Count, ($fail -join "`n")) 'Warning' }
}

function Get-ActionTargets {
    # Selecao -> alvos validos; avisa sobre os protegidos
    param([string]$Verb)
    $sel = @(Get-SelectedTargets)
    if ($sel.Count -eq 0) { Show-Info 'Selecione uma ou mais sessoes na tabela.' 'Warning'; return @() }
    $sp = Split-Protected $sel
    if ($sp.Blocked.Count -gt 0) {
        $txt = ($sp.Blocked | ForEach-Object { "- ID $($_.Id) $($_.Usuario): $($_.Protegida)" }) -join "`n"
        Show-Info "Estas sessoes ficam de fora ($Verb bloqueado):`n`n$txt" 'Warning'
    }
    return @($sp.Ok)
}

# ------------------------------------------------------------------------------
# Eventos
# ------------------------------------------------------------------------------
$Form.Add_Shown({ Update-SessionsGrid })
$btnRefresh.Add_Click({ Update-SessionsGrid })
$chkAuto.Add_CheckedChanged({ if ($chkAuto.Checked) { $timer.Start() } else { $timer.Stop() } })
$timer.Add_Tick({ Update-SessionsGrid })
$txtSearch.Add_TextChanged({ Update-SessionsGrid })
$chkSys.Add_CheckedChanged({ Update-SessionsGrid })
$grid.Add_Sorted({ Apply-GridColors })
$grid.Add_CellDoubleClick({ param($s, $e) if ($e.RowIndex -ge 0) { $btnProc.PerformClick() } })
$Form.Add_FormClosing({ $timer.Stop(); $timer.Dispose() })

$btnProc.Add_Click({
    $sel = @(Get-SelectedTargets)
    if ($sel.Count -ne 1) { Show-Info 'Selecione UMA sessao para ver os processos.' 'Warning'; return }
    $timer.Stop()
    Show-ProcessesWindow -SessionId $sel[0].Id -UserName $sel[0].Usuario
    Update-SessionsGrid
    if ($chkAuto.Checked) { $timer.Start() }
})

$btnMsg.Add_Click({
    $sel = @(Get-SelectedTargets | Where-Object { $_.Usuario -and $_.Id -gt 0 })
    if ($sel.Count -eq 0) { Show-Info 'Selecione uma ou mais sessoes com usuario.' 'Warning'; return }
    $nomes = ($sel | ForEach-Object { $_.Usuario }) -join ', '
    $txt = [Microsoft.VisualBasic.Interaction]::InputBox("Mensagem para: $nomes", 'Enviar mensagem', 'Por favor, salve seu trabalho.')
    if (-not $txt) { return }
    foreach ($t in $sel) { & msg.exe $t.Id /TIME:300 $txt 2>&1 | Out-Null }
    Write-ActionLog "Mensagem para $nomes : $txt"
    $lblStatus.Text = "Mensagem enviada para $($sel.Count) sessao(oes)."
})

$btnMsgAll.Add_Click({
    $txt = [Microsoft.VisualBasic.Interaction]::InputBox('Mensagem para TODOS os usuarios conectados:', 'Mensagem para todos', 'Aviso: manutencao programada hoje as 22h. Salve seu trabalho.')
    if (-not $txt) { return }
    if (-not (Ask-YesNo "Enviar para todos os usuarios?`n`n$txt")) { return }
    & msg.exe * /TIME:300 $txt 2>&1 | Out-Null
    Write-ActionLog "Mensagem para todos: $txt"
    $lblStatus.Text = 'Mensagem enviada para todos.'
})

$btnDisc.Add_Click({
    $sel = @(Get-ActionTargets 'desconectar')
    if ($sel.Count -eq 0) { return }
    $ok = @($sel | Where-Object { $_.StateCode -eq 0 -or $_.StateCode -eq 1 })
    if ($ok.Count -eq 0) { Show-Info 'As sessoes selecionadas ja estao desconectadas.'; return }
    $nomes = ($ok | ForEach-Object { $_.Usuario }) -join ', '
    if (-not (Ask-YesNo "Desconectar $($ok.Count) sessao(oes)? ($nomes)`n`nA sessao continua aberta no servidor (programas seguem rodando). O usuario reconecta normalmente.")) { return }
    Invoke-SessionBatch $ok 'Desconectar' { param($t) $e = [WtsSuite.SessionApi]::Disconnect($t.Id); if ($e) { "erro Win32 $e" } }
})

$btnLogoff.Add_Click({
    $ok = @(Get-ActionTargets 'logoff')
    if ($ok.Count -eq 0) { return }
    $ativos = @($ok | Where-Object { $_.StateCode -eq 0 }).Count
    $nomes = ($ok | Select-Object -First 15 | ForEach-Object { "$($_.Usuario) ($($_.Estado))" }) -join ', '
    if ($ok.Count -gt 15) { $nomes += ", ... (+$($ok.Count - 15))" }
    $aviso = if ($ativos -gt 0) { "`n`nATENCAO: $ativos sessao(oes) ATIVA(S) - o usuario esta trabalhando agora." } else { '' }
    if (-not (Ask-Typed 'LOGOFF' "Fazer LOGOFF de $($ok.Count) sessao(oes)?`n$nomes`n`nTudo que nao foi salvo nos programas sera PERDIDO.$aviso")) { $lblStatus.Text = 'Logoff cancelado.'; return }
    Invoke-SessionBatch $ok 'Logoff' { param($t) $e = [WtsSuite.SessionApi]::Logoff($t.Id); if ($e) { "erro Win32 $e" } }
})

$btnLogoffDisc.Add_Click({
    Update-SessionsGrid
    $min = [int]$numMin.Value
    $all = @($script:LastData | Where-Object { $_.StateCode -eq 4 -and $_.Usuario -and -not $_.Protegida })
    $ok = @($all | Where-Object { $_.DiscMin -ge $min })
    if ($ok.Count -eq 0) {
        Show-Info ("Nenhuma sessao desconectada ha mais de {0} min. ({1} desconectada(s) no total.)" -f $min, $all.Count)
        return
    }
    $nomes = ($ok | Select-Object -First 15 | ForEach-Object { "$($_.Usuario) ($($_.Ocioso))" }) -join ', '
    if ($ok.Count -gt 15) { $nomes += ", ... (+$($ok.Count - 15))" }
    if (-not (Ask-Typed 'LOGOFF' "Fazer LOGOFF de $($ok.Count) sessao(oes) DESCONECTADA(S) ha mais de $min min?`n$nomes`n`nProgramas abertos nessas sessoes serao fechados sem salvar.")) { $lblStatus.Text = 'Logoff cancelado.'; return }
    Invoke-SessionBatch $ok 'Logoff (desconectada)' {
        param($t)
        # Se o usuario reconectou neste meio tempo, nao derruba
        $now = [WtsSuite.SessionApi]::GetSessions() | Where-Object { $_.SessionId -eq $t.Id } | Select-Object -First 1
        if ($now -and $now.StateCode -ne 4) { return 'o usuario reconectou, pulada' }
        $e = [WtsSuite.SessionApi]::Logoff($t.Id); if ($e) { "erro Win32 $e" }
    }
})

$btnReset.Add_Click({
    $ok = @(Get-ActionTargets 'reset')
    if ($ok.Count -eq 0) { return }
    $nomes = ($ok | ForEach-Object { "$($_.Usuario) ($($_.Estado))" }) -join ', '
    if (-not (Ask-Typed 'RESET' "RESET (rwinsta) de $($ok.Count) sessao(oes)?`n$nomes`n`nFinaliza TODOS os processos da sessao na hora, sem logoff limpo (pode corromper perfil/arquivos abertos). Use so para sessao travada que nao aceita logoff.")) { $lblStatus.Text = 'Reset cancelado.'; return }
    Invoke-SessionBatch $ok 'Reset' {
        param($t)
        $out = & rwinsta.exe $t.Id 2>&1
        if ($LASTEXITCODE -ne 0) { "rwinsta saiu com codigo $LASTEXITCODE $out" }
    }
})

[void]$Form.ShowDialog()
$Form.Dispose()
