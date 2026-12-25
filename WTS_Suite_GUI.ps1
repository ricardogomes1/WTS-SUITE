#requires -version 3.0
<#
==============================================================================
 MAIS DADOS | WTS SUITE - INTERFACE GRAFICA (WPF, sem instalar nada)
 Usa o WTS_Suite.ps1 da mesma pasta como motor. Tarefas longas rodam em
 segundo plano (runspace): a janela nunca trava.
 Modo console continua disponivel: ABRIR_WTS_SUITE_CONSOLE.bat

 Identidade visual
   - Cores: tabela $Theme logo abaixo (um lugar so para trocar a paleta).
   - Logo: Configuracoes > Empresa > Logo (PNG/JPG). Sem logo configurado, usa
     logo.png / logo_maisdados.png da pasta da suíte; sem nenhum, desenha a
     marca "mais dados" em vetor.
   - Tema claro ou escuro (botao da lua na barra superior; fica salvo por usuario).
   - Sem sombras nem animacoes: leve para rodar dentro de RDP.
==============================================================================
#>
param()

# ------------------------------------------------------------------------------
# Elevacao e STA
# ------------------------------------------------------------------------------
$principal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
$isAdmin = $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
$isSta = ([Threading.Thread]::CurrentThread.GetApartmentState() -eq 'STA')
if (-not $isAdmin -or -not $isSta) {
    $a = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-STA', '-WindowStyle', 'Hidden', '-File', "`"$PSCommandPath`"")
    if (-not $isAdmin) { Start-Process powershell.exe -Verb RunAs -ArgumentList $a } else { Start-Process powershell.exe -ArgumentList $a }
    exit
}

Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Xaml, Microsoft.VisualBasic

$LibPath = Join-Path $PSScriptRoot 'WTS_Suite.ps1'
$LogRoot = 'C:\Logs'
if (-not (Test-Path -LiteralPath $LibPath)) {
    [System.Windows.MessageBox]::Show("WTS_Suite.ps1 não encontrado em $PSScriptRoot. Mantenha os dois arquivos na mesma pasta.", 'WTS Suite', 'OK', 'Error') | Out-Null
    exit 1
}
if (-not (Test-Path -LiteralPath $LogRoot)) { New-Item -ItemType Directory -Path $LogRoot -Force | Out-Null }

# Valores padrao das flags lidos do proprio WTS_Suite.ps1
$libText = Get-Content -LiteralPath $LibPath -Raw
$Defaults = @{}
foreach ($m in [regex]::Matches($libText, '(?m)^\$(Cfg_\w+|Aud_\w+|Run_DiskSpd)\s*=\s*\$(true|false)')) { $Defaults[$m.Groups[1].Value] = ($m.Groups[2].Value -eq 'true') }
$LocalVersion = if ($libText -match "(?m)^\`$script:SuiteVersion\s*=\s*'([\d.]+)'") { $Matches[1] } else { '0' }

$sync = [hashtable]::Synchronized(@{
    Queue = New-Object 'System.Collections.Concurrent.ConcurrentQueue[object]'
    LastHtml = ''; LastZip = ''; Extra = $null
})

# ------------------------------------------------------------------------------
# Tema (paleta unica: troque aqui para ajustar as cores da marca)
# ------------------------------------------------------------------------------
$PrefFile = Join-Path $env:LOCALAPPDATA 'WTS_Suite\tema.txt'
$DarkMode = $false
try { if (Test-Path -LiteralPath $PrefFile) { $DarkMode = ((Get-Content -LiteralPath $PrefFile -Raw) -match 'escuro') } } catch { }
$Theme = [ordered]@{
    Bg          = '#F7F9FD'   # fundo da area de conteudo
    Frame       = '#EEF3FA'   # moldura dos blocos
    Surface     = '#FFFFFF'   # miolo dos blocos
    Surface2    = '#F1F5FB'   # cabecalho de tabela, hover
    RowAlt      = '#FAFBFE'   # linha alternada de tabela
    Raised      = '#FFFFFF'   # botoes secundarios
    RaisedHover = '#F3F6FC'
    Track       = '#E3E9F4'   # trilho das barras
    Border      = '#D5DEEC'
    BorderSoft  = '#DDE5F1'
    Text        = '#2B3654'
    TextStrong  = '#141D38'
    TextDim     = '#56627F'
    TextFaint   = '#6B7792'
    Accent      = '#1E44D8'   # azul da marca
    AccentHover = '#3359EA'
    AccentDeep  = '#1735B0'
    Primary     = '#1E44D8'   # botao principal
    PrimaryHover = '#3359EA'
    AccentSoft  = '#E6EDFE'
    Accent2     = '#16B8A6'   # verde-agua (segunda cor da marca)
    Area        = '#DDE3F9'   # area sob a linha do grafico
    Ok          = '#1B7F50'   # texto; os *Fill sao para barras, rosca e pontos
    Warn        = '#A85A00'
    Crit        = '#C6262E'
    Info        = '#1F63C8'
    OkFill      = '#2FAE74'
    WarnFill    = '#EDA100'
    CritFill    = '#E5484D'
    InfoFill    = '#4A8CF0'
    LowFill     = '#9AA8C4'
    OkSoft      = '#E5F6ED'
    WarnSoft    = '#FFF3E2'
    CritSoft    = '#FEECEB'
    InfoSoft    = '#E8F1FD'
    DangerBg    = '#FEECEB'
    DangerHover = '#FBDAD8'
    DangerLine  = '#F0A9A6'
    DangerText  = '#B3202A'
    LogBg       = '#101B3C'
    Side1 = '#0A1659'; Side2 = '#13408F'; Side3 = '#1963B7'; Side4 = '#21339A'; Side5 = '#2B299C'
}
if ($DarkMode) {
    $dk = @{
        Bg = '#131B2E'; Frame = '#1B253C'; Surface = '#222D47'; Surface2 = '#2A3654'; RowAlt = '#253049'; Raised = '#2D3A5A'; RaisedHover = '#364569'; Track = '#34415F'
        Border = '#3B4968'; BorderSoft = '#2F3B58'; Text = '#E2E8F1'; TextStrong = '#FFFFFF'; TextDim = '#ABB7CE'; TextFaint = '#8E9BB6'
        Accent = '#6C9BFF'; AccentHover = '#8CB1FF'; AccentDeep = '#2F5FE0'; Primary = '#2F5FE0'; PrimaryHover = '#4474F2'; AccentSoft = '#263A6B'; Area = '#2A3A66'
        Ok = '#4FD08F'; Warn = '#F2B84B'; Crit = '#FF8286'; Info = '#7FB2FF'
        OkSoft = '#1B3B33'; WarnSoft = '#40331F'; CritSoft = '#432736'; InfoSoft = '#243A62'
        DangerBg = '#432736'; DangerHover = '#543042'; DangerLine = '#8A4650'; DangerText = '#FFB4B0'; LogBg = '#0C1326'
        Side1 = '#070E38'; Side2 = '#0D2A60'; Side3 = '#11437E'; Side4 = '#17246C'; Side5 = '#1D1C6C'
    }
    foreach ($k in @($dk.Keys)) { $Theme[$k] = $dk[$k] }
}
$Pal = $Theme
$BrandName = 'Mais Dados'

# Icones em vetor (Lucide, licenca ISC). Nao dependem de fonte: aparecem iguais do Server 2012 em diante.
$IconPaths = @{
    house    = 'M15 21 V13 A1 1 0 0 0 14 12 H10 A1 1 0 0 0 9 13 V21 M3 10 A2 2 0 0 1 3.709 8.472 L10.709 2.472 A2 2 0 0 1 13.291 2.472 L20.291 8.472 A2 2 0 0 1 21 10 V19 A2 2 0 0 1 19 21 H5 A2 2 0 0 1 3 19 Z'
    spark    = 'M11.017 2.814 A1 1 0 0 1 12.983 2.814 L14.034 8.372 A2 2 0 0 0 15.628 9.966 L21.186 11.017 A1 1 0 0 1 21.186 12.983 L15.628 14.034 A2 2 0 0 0 14.034 15.628 L12.983 21.186 A1 1 0 0 1 11.017 21.186 L9.966 15.628 A2 2 0 0 0 8.372 14.034 L2.814 12.983 A1 1 0 0 1 2.814 11.017 L8.372 9.966 A2 2 0 0 0 9.966 8.372 Z M20 2 V6 M22 4 H18 M2 20 A2 2 0 1 0 6 20 A2 2 0 1 0 2 20 Z'
    pulse    = 'M22 12 H19.52 A2 2 0 0 0 17.59 13.46 L15.24 21.82 A0.25 0.25 0 0 1 14.76 21.82 L9.24 2.18 A0.25 0.25 0 0 0 8.76 2.18 L6.41 10.54 A2 2 0 0 1 4.49 12 H2'
    users    = 'M16 21 V19 A4 4 0 0 0 12 15 H6 A4 4 0 0 0 2 19 V21 M16 3.128 A4 4 0 0 1 16 10.872 M22 21 V19 A4 4 0 0 0 19 15.13 M5 7 A4 4 0 1 0 13 7 A4 4 0 1 0 5 7 Z'
    zap      = 'M15.914 4 A1.5 1.5 0 0 0 13.44 2.439 L4.44 11.439 A1.5 1.5 0 0 0 5.5 14 H9.502 A0.5 0.5 0 0 1 9.973 14.666 L8.086 20 A1.5 1.5 0 0 0 10.561 21.56 L19.561 12.56 A1.5 1.5 0 0 0 18.5 10 H14.503 A0.5 0.5 0 0 1 14.031 9.333 Z'
    layers   = 'M12.83 2.18 A2 2 0 0 0 11.17 2.18 L2.6 6.08 A1 1 0 0 0 2.6 7.91 L11.18 11.82 A2 2 0 0 0 12.84 11.82 L21.42 7.92 A1 1 0 0 0 21.42 6.09 Z M2 12 A1 1 0 0 0 2.58 12.91 L11.18 16.82 A2 2 0 0 0 12.83 16.82 L21.41 12.92 A1 1 0 0 0 22 12 M2 17 A1 1 0 0 0 2.58 17.91 L11.18 21.82 A2 2 0 0 0 12.83 21.82 L21.41 17.92 A1 1 0 0 0 22 17'
    wrench   = 'M14.7 6.3 A1 1 0 0 0 14.7 7.7 L16.3 9.3 A1 1 0 0 0 17.7 9.3 L20.806 6.195 C21.126 5.873 21.669 5.975 21.789 6.413 A6 6 0 0 1 13.53 13.47 L5.62 21.38 A1 1 0 0 1 2.621 18.38 L10.531 10.47 A6 6 0 0 1 17.588 2.211 C18.026 2.331 18.128 2.873 17.807 3.195 Z'
    globe    = 'M2 12 A10 10 0 1 0 22 12 A10 10 0 1 0 2 12 Z M12 2 A14.5 14.5 0 0 0 12 22 A14.5 14.5 0 0 0 12 2 M2 12 H22'
    search   = 'M21 21 L16.66 16.66 M3 11 A8 8 0 1 0 19 11 A8 8 0 1 0 3 11 Z'
    shield   = 'M20 13 C20 18 16.5 20.5 12.34 21.95 A1 1 0 0 1 11.67 21.94 C7.5 20.5 4 18 4 13 V6 A1 1 0 0 1 5 5 C7 5 9.5 3.8 11.24 2.28 A1.17 1.17 0 0 1 12.76 2.28 C14.51 3.81 17 5 19 5 A1 1 0 0 1 20 6 Z M9 12 L11 14 L15 10'
    usercog  = 'M14.305 19.53 L15.228 19.148 M15.228 16.852 L14.305 16.469 M16.852 15.228 L16.469 14.305 M16.852 20.772 L16.469 21.696 M19.148 15.228 L19.531 14.305 M19.53 21.696 L19.148 20.772 M2 21 A8 8 0 0 1 12.434 13.38 M20.772 16.852 L21.696 16.469 M20.772 19.148 L21.696 19.531 M5 8 A5 5 0 1 0 15 8 A5 5 0 1 0 5 8 Z M15 18 A3 3 0 1 0 21 18 A3 3 0 1 0 15 18 Z'
    tools    = 'M3 3 H21 A1 1 0 0 1 22 4 V7 A1 1 0 0 1 21 8 H3 A1 1 0 0 1 2 7 V4 A1 1 0 0 1 3 3 Z M4 8 V19 A2 2 0 0 0 6 21 H18 A2 2 0 0 0 20 19 V8 M10 12 H14'
    gear     = 'M9.671 4.136 A2.34 2.34 0 0 1 14.33 4.136 A2.34 2.34 0 0 0 17.649 6.051 A2.34 2.34 0 0 1 19.979 10.084 A2.34 2.34 0 0 0 19.979 13.915 A2.34 2.34 0 0 1 17.649 17.948 A2.34 2.34 0 0 0 14.33 19.863 A2.34 2.34 0 0 1 9.671 19.863 A2.34 2.34 0 0 0 6.351 17.948 A2.34 2.34 0 0 1 4.021 13.915 A2.34 2.34 0 0 0 4.021 10.084 A2.34 2.34 0 0 1 6.35 6.051 A2.34 2.34 0 0 0 9.669 4.136 M9 12 A3 3 0 1 0 15 12 A3 3 0 1 0 9 12 Z'
    left     = 'M15 18 L9 12 L15 6'
    right    = 'M9 18 L15 12 L9 6'
    up       = 'M18 15 L12 9 L6 15'
    down     = 'M6 9 L12 15 L18 9'
    moon     = 'M20.985 12.486 A9 9 0 1 1 11.512 3.014 C11.917 2.992 12.129 3.474 11.914 3.817 A6 6 0 0 0 20.182 12.085 C20.526 11.87 21.007 12.081 20.985 12.486'
    sun      = 'M8 12 A4 4 0 1 0 16 12 A4 4 0 1 0 8 12 Z M12 2 V4 M12 20 V22 M4.93 4.93 L6.34 6.34 M17.66 17.66 L19.07 19.07 M2 12 H4 M20 12 H22 M6.34 17.66 L4.93 19.07 M19.07 4.93 L17.66 6.34'
    bell     = 'M10.268 21 A2 2 0 0 0 13.732 21 M3.262 15.326 A1 1 0 0 0 4 17 H20 A1 1 0 0 0 20.74 15.327 C19.41 13.956 18 12.499 18 8 A6 6 0 0 0 6 8 C6 12.499 4.589 13.956 3.262 15.326'
    warn     = 'M21.73 18 L13.73 4 A2 2 0 0 0 10.25 4 L2.25 18 A2 2 0 0 0 4 21 H20 A2 2 0 0 0 21.73 18 M12 9 V13 M12 17 H12.01'
    target   = 'M2 12 A10 10 0 1 0 22 12 A10 10 0 1 0 2 12 Z M6 12 A6 6 0 1 0 18 12 A6 6 0 1 0 6 12 Z M10 12 A2 2 0 1 0 14 12 A2 2 0 1 0 10 12 Z'
    server   = 'M4 2 H20 A2 2 0 0 1 22 4 V8 A2 2 0 0 1 20 10 H4 A2 2 0 0 1 2 8 V4 A2 2 0 0 1 4 2 Z M4 14 H20 A2 2 0 0 1 22 16 V20 A2 2 0 0 1 20 22 H4 A2 2 0 0 1 2 20 V16 A2 2 0 0 1 4 14 Z M6 6 L6.01 6 M6 18 L6.01 18'
    refresh  = 'M21 12 A9 9 0 1 1 12 3 C14.52 3 16.93 4 18.74 5.74 L21 8 M21 3 V8 H16'
    download = 'M12 15 V3 M21 15 V19 A2 2 0 0 1 19 21 H5 A2 2 0 0 1 3 19 V15 M7 10 L12 15 L17 10'
    file     = 'M6 22 A2 2 0 0 1 4 20 V4 A2 2 0 0 1 6 2 H14 A2.4 2.4 0 0 1 15.704 2.706 L19.292 6.294 A2.4 2.4 0 0 1 20 8 V20 A2 2 0 0 1 18 22 Z M14 2 V7 A1 1 0 0 0 15 8 H20 M10 9 H8 M16 13 H8 M16 17 H8'
    term     = 'M12 19 H20 M4 17 L10 11 L4 5'
    info     = 'M2 12 A10 10 0 1 0 22 12 A10 10 0 1 0 2 12 Z M12 16 V12 M12 8 H12.01'
    cpu      = 'M12 20 V22 M12 2 V4 M17 20 V22 M17 2 V4 M2 12 H4 M2 17 H4 M2 7 H4 M20 12 H22 M20 17 H22 M20 7 H22 M7 20 V22 M7 2 V4 M6 4 H18 A2 2 0 0 1 20 6 V18 A2 2 0 0 1 18 20 H6 A2 2 0 0 1 4 18 V6 A2 2 0 0 1 6 4 Z M9 8 H15 A1 1 0 0 1 16 9 V15 A1 1 0 0 1 15 16 H9 A1 1 0 0 1 8 15 V9 A1 1 0 0 1 9 8 Z'
    check    = 'M2 12 A10 10 0 1 0 22 12 A10 10 0 1 0 2 12 Z M16 9 L10.5 14.5 L8 12'
    power    = 'M12 2 V12 M18.4 6.6 A9 9 0 1 1 5.63 6.64'
    save     = 'M15.2 3 A2 2 0 0 1 16.6 3.6 L20.4 7.4 A2 2 0 0 1 21 8.8 V19 A2 2 0 0 1 19 21 H5 A2 2 0 0 1 3 19 V5 A2 2 0 0 1 5 3 Z M17 21 V14 A1 1 0 0 0 16 13 H8 A1 1 0 0 0 7 14 V21 M7 3 V7 A1 1 0 0 0 8 8 H15'
    monitor  = 'M4 3 H20 A2 2 0 0 1 22 5 V15 A2 2 0 0 1 20 17 H4 A2 2 0 0 1 2 15 V5 A2 2 0 0 1 4 3 Z M8 21 L16 21 M12 17 L12 21'
    chat     = 'M22 17 A2 2 0 0 1 20 19 H6.828 A2 2 0 0 0 5.414 19.586 L3.212 21.788 A0.71 0.71 0 0 1 2 21.286 V5 A2 2 0 0 1 4 3 H20 A2 2 0 0 1 22 5 Z'
    off      = 'M16 17 L21 12 L16 7 M21 12 H9 M9 21 H5 A2 2 0 0 1 3 19 V5 A2 2 0 0 1 5 3 H9'
    trash    = 'M10 11 V17 M14 11 V17 M19 6 V20 A2 2 0 0 1 17 22 H7 A2 2 0 0 1 5 20 V6 M3 6 H21 M8 6 V4 A2 2 0 0 1 10 2 H14 A2 2 0 0 1 16 4 V6'
}

# ------------------------------------------------------------------------------
# XAML da janela principal (cores entram pelos marcadores @@Nome@@)
# ------------------------------------------------------------------------------
$xaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="WTS Suite" Width="1480" Height="920" MinWidth="1060" MinHeight="640"
        WindowStartupLocation="CenterScreen" Background="@@Bg@@" Foreground="@@Text@@"
        FontFamily="Segoe UI" FontSize="13" UseLayoutRounding="True" SnapsToDevicePixels="True"
        TextOptions.TextFormattingMode="Display">
  <Window.Resources>
    <SolidColorBrush x:Key="BrBg" Color="@@Bg@@"/>
    <SolidColorBrush x:Key="BrSurface" Color="@@Surface@@"/>
    <SolidColorBrush x:Key="BrSurface2" Color="@@Surface2@@"/>
    <SolidColorBrush x:Key="BrRaised" Color="@@Raised@@"/>
    <SolidColorBrush x:Key="BrRaisedHover" Color="@@RaisedHover@@"/>
    <SolidColorBrush x:Key="BrBorder" Color="@@Border@@"/>
    <SolidColorBrush x:Key="BrText" Color="@@Text@@"/>
    <SolidColorBrush x:Key="BrTextStrong" Color="@@TextStrong@@"/>
    <SolidColorBrush x:Key="BrTextDim" Color="@@TextDim@@"/>
    <SolidColorBrush x:Key="BrAccent" Color="@@Accent@@"/>
    <SolidColorBrush x:Key="BrAccentSoft" Color="@@AccentSoft@@"/>

    <!-- Botao padrao (secundario) -->
    <Style x:Key="Act" TargetType="Button">
      <Setter Property="Foreground" Value="@@Text@@"/>
      <Setter Property="Background" Value="@@Raised@@"/>
      <Setter Property="BorderBrush" Value="@@Border@@"/>
      <Setter Property="Padding" Value="16,0"/>
      <Setter Property="MinHeight" Value="34"/>
      <Setter Property="Margin" Value="0,0,8,8"/>
      <Setter Property="FontWeight" Value="SemiBold"/>
      <Setter Property="FontSize" Value="12.5"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="FocusVisualStyle" Value="{x:Null}"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="b" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}"
                    BorderThickness="1" CornerRadius="8" Padding="{TemplateBinding Padding}" MinHeight="{TemplateBinding MinHeight}">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True">
                <Setter TargetName="b" Property="BorderBrush" Value="@@Accent@@"/>
                <Setter TargetName="b" Property="Background" Value="@@RaisedHover@@"/>
              </Trigger>
              <Trigger Property="IsPressed" Value="True"><Setter TargetName="b" Property="Background" Value="@@Surface2@@"/></Trigger>
              <Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="b" Property="BorderBrush" Value="@@Accent@@"/></Trigger>
              <Trigger Property="IsEnabled" Value="False"><Setter TargetName="b" Property="Opacity" Value="0.38"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <!-- Botao principal (azul da marca) -->
    <Style x:Key="Primary" TargetType="Button" BasedOn="{StaticResource Act}">
      <Setter Property="Background" Value="@@Primary@@"/>
      <Setter Property="BorderBrush" Value="@@Primary@@"/>
      <Setter Property="Foreground" Value="#FFFFFF"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="b" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}"
                    BorderThickness="1" CornerRadius="8" Padding="{TemplateBinding Padding}" MinHeight="{TemplateBinding MinHeight}">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="b" Property="Background" Value="@@PrimaryHover@@"/></Trigger>
              <Trigger Property="IsPressed" Value="True"><Setter TargetName="b" Property="Background" Value="@@AccentDeep@@"/></Trigger>
              <Trigger Property="IsEnabled" Value="False"><Setter TargetName="b" Property="Opacity" Value="0.38"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <!-- Botao de acao de risco -->
    <Style x:Key="Danger" TargetType="Button" BasedOn="{StaticResource Act}">
      <Setter Property="Background" Value="@@DangerBg@@"/>
      <Setter Property="BorderBrush" Value="@@DangerLine@@"/>
      <Setter Property="Foreground" Value="@@DangerText@@"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="b" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}"
                    BorderThickness="1" CornerRadius="8" Padding="{TemplateBinding Padding}" MinHeight="{TemplateBinding MinHeight}">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="b" Property="Background" Value="@@DangerHover@@"/></Trigger>
              <Trigger Property="IsPressed" Value="True"><Setter TargetName="b" Property="Background" Value="@@DangerHover@@"/></Trigger>
              <Trigger Property="IsEnabled" Value="False"><Setter TargetName="b" Property="Opacity" Value="0.38"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <!-- Item do menu lateral: aba clara que se funde ao conteudo quando selecionada (Tag = "sel") -->
    <Style x:Key="Nav" TargetType="Button">
      <Setter Property="Foreground" Value="#DDE6F8"/>
      <Setter Property="Height" Value="34"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="FocusVisualStyle" Value="{x:Null}"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Grid Background="Transparent">
              <Border x:Name="hov" CornerRadius="17" Margin="0,1,14,1"/>
              <Grid x:Name="tab" Visibility="Collapsed">
                <Border Background="@@Bg@@" CornerRadius="17,0,0,17"/>
                <Path Fill="@@Bg@@" Data="M16,0 L16,16 L0,16 A16,16 0 0 0 16,0 Z" Width="16" Height="16" HorizontalAlignment="Right" VerticalAlignment="Top" Margin="0,-16,0,0" IsHitTestVisible="False"/>
                <Path Fill="@@Bg@@" Data="M0,0 L16,0 L16,16 A16,16 0 0 0 0,0 Z" Width="16" Height="16" HorizontalAlignment="Right" VerticalAlignment="Bottom" Margin="0,0,0,-16" IsHitTestVisible="False"/>
              </Grid>
              <ContentPresenter Margin="12,0,8,0" HorizontalAlignment="Left" VerticalAlignment="Center"/>
            </Grid>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True">
                <Setter TargetName="hov" Property="Background" Value="#22FFFFFF"/>
                <Setter Property="Foreground" Value="#FFFFFF"/>
              </Trigger>
              <Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="hov" Property="Background" Value="#33FFFFFF"/></Trigger>
              <Trigger Property="Tag" Value="sel">
                <Setter TargetName="tab" Property="Visibility" Value="Visible"/>
                <Setter TargetName="hov" Property="Visibility" Value="Collapsed"/>
                <Setter Property="Foreground" Value="@@Accent@@"/>
                <Setter Property="FontWeight" Value="SemiBold"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style x:Key="SideBtn" TargetType="Button">
      <Setter Property="FocusVisualStyle" Value="{x:Null}"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="b" Background="#1CFFFFFF" BorderBrush="#40FFFFFF" BorderThickness="1" CornerRadius="7"><ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border>
            <ControlTemplate.Triggers><Trigger Property="IsMouseOver" Value="True"><Setter TargetName="b" Property="Background" Value="#38FFFFFF"/></Trigger></ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <!-- Botao arredondado da barra superior -->
    <Style x:Key="Pill" TargetType="Button">
      <Setter Property="Foreground" Value="@@Text@@"/>
      <Setter Property="FontSize" Value="12.5"/>
      <Setter Property="Height" Value="32"/>
      <Setter Property="Padding" Value="13,0"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="FocusVisualStyle" Value="{x:Null}"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="b" Background="@@Surface@@" BorderBrush="@@Border@@" BorderThickness="1" CornerRadius="16" Padding="{TemplateBinding Padding}"><ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="b" Property="BorderBrush" Value="@@Accent@@"/></Trigger>
              <Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="b" Property="BorderBrush" Value="@@Accent@@"/></Trigger>
              <Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value="0.5"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style x:Key="LogBtn" TargetType="Button">
      <Setter Property="Foreground" Value="#D5DFF5"/>
      <Setter Property="FontSize" Value="12"/>
      <Setter Property="Height" Value="28"/>
      <Setter Property="Padding" Value="11,0"/>
      <Setter Property="Margin" Value="2,0,0,0"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="FocusVisualStyle" Value="{x:Null}"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="b" Background="Transparent" CornerRadius="8" Padding="{TemplateBinding Padding}"><ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="b" Property="Background" Value="#2B3A68"/></Trigger>
              <Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="b" Property="Background" Value="#2B3A68"/></Trigger>
              <Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value="0.35"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <!-- Link azul no cabecalho dos blocos -->
    <Style x:Key="Link" TargetType="Button">
      <Setter Property="Foreground" Value="@@Accent@@"/>
      <Setter Property="FontSize" Value="12.5"/>
      <Setter Property="FontWeight" Value="SemiBold"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="VerticalAlignment" Value="Center"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="b" Background="Transparent" Padding="4,2"><ContentPresenter VerticalAlignment="Center"/></Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter Property="Foreground" Value="@@AccentHover@@"/></Trigger>
              <Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value="0.4"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <!-- Seletor segmentado pequeno (24 h | 7 dias | 30 dias) -->
    <Style x:Key="Seg" TargetType="RadioButton">
      <Setter Property="Foreground" Value="@@TextDim@@"/>
      <Setter Property="FontSize" Value="12"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="FocusVisualStyle" Value="{x:Null}"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="RadioButton">
            <Border x:Name="b" CornerRadius="7" BorderThickness="1" BorderBrush="Transparent" Background="Transparent" Padding="9,3"><ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter Property="Foreground" Value="@@TextStrong@@"/></Trigger>
              <Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="b" Property="BorderBrush" Value="@@Accent@@"/></Trigger>
              <Trigger Property="IsChecked" Value="True">
                <Setter TargetName="b" Property="Background" Value="@@Surface@@"/>
                <Setter TargetName="b" Property="BorderBrush" Value="@@Border@@"/>
                <Setter Property="Foreground" Value="@@TextStrong@@"/>
                <Setter Property="FontWeight" Value="SemiBold"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <!-- Barra de rolagem fina -->
    <Style x:Key="ScrollThumb" TargetType="Thumb">
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Thumb">
            <Border x:Name="t" Background="@@Border@@" CornerRadius="4"/>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="t" Property="Background" Value="@@TextFaint@@"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style TargetType="ScrollBar">
      <Setter Property="Background" Value="Transparent"/>
      <Setter Property="Width" Value="10"/>
      <Setter Property="MinWidth" Value="10"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="ScrollBar">
            <Grid Background="Transparent">
              <Track x:Name="PART_Track" IsDirectionReversed="True" Margin="2">
                <Track.Thumb><Thumb Style="{StaticResource ScrollThumb}" MinHeight="30"/></Track.Thumb>
              </Track>
            </Grid>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
      <Style.Triggers>
        <Trigger Property="Orientation" Value="Horizontal">
          <Setter Property="Width" Value="Auto"/>
          <Setter Property="MinWidth" Value="0"/>
          <Setter Property="Height" Value="10"/>
          <Setter Property="MinHeight" Value="10"/>
          <Setter Property="Template">
            <Setter.Value>
              <ControlTemplate TargetType="ScrollBar">
                <Grid Background="Transparent">
                  <Track x:Name="PART_Track" IsDirectionReversed="False" Margin="2">
                    <Track.Thumb><Thumb Style="{StaticResource ScrollThumb}" MinWidth="30"/></Track.Thumb>
                  </Track>
                </Grid>
              </ControlTemplate>
            </Setter.Value>
          </Setter>
        </Trigger>
      </Style.Triggers>
    </Style>
    <!-- Caixa de marcar -->
    <Style TargetType="CheckBox">
      <Setter Property="Foreground" Value="@@Text@@"/>
      <Setter Property="Margin" Value="0,4,12,4"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="FocusVisualStyle" Value="{x:Null}"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="CheckBox">
            <Grid Background="Transparent">
              <Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
              <Border x:Name="box" Width="18" Height="18" CornerRadius="5" BorderThickness="1.5" BorderBrush="@@TextFaint@@" Background="@@Surface@@" VerticalAlignment="Center">
                <Path x:Name="chk" Data="M 3.5,9 L 7.5,13 L 14.5,5" Stroke="#FFFFFF" StrokeThickness="2.2" Visibility="Collapsed"
                      StrokeStartLineCap="Round" StrokeEndLineCap="Round" StrokeLineJoin="Round" Margin="-1,-1,0,0"/>
              </Border>
              <ContentPresenter Grid.Column="1" Margin="9,0,0,0" VerticalAlignment="Center" RecognizesAccessKey="True"/>
            </Grid>
            <ControlTemplate.Triggers>
              <Trigger Property="IsChecked" Value="True">
                <Setter TargetName="box" Property="Background" Value="@@Accent@@"/>
                <Setter TargetName="box" Property="BorderBrush" Value="@@Accent@@"/>
                <Setter TargetName="chk" Property="Visibility" Value="Visible"/>
              </Trigger>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="box" Property="BorderBrush" Value="@@Accent@@"/></Trigger>
              <Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value="0.45"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <!-- Seletor segmentado (perfis Leve / Padrao / Maximo) -->
    <Style TargetType="RadioButton">
      <Setter Property="Foreground" Value="@@TextDim@@"/>
      <Setter Property="Margin" Value="0,0,8,0"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="FontWeight" Value="SemiBold"/>
      <Setter Property="FocusVisualStyle" Value="{x:Null}"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="RadioButton">
            <Border x:Name="b" CornerRadius="8" BorderThickness="1" BorderBrush="@@Border@@" Background="@@Bg@@" Padding="18,8">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="b" Property="BorderBrush" Value="@@Accent@@"/></Trigger>
              <Trigger Property="IsChecked" Value="True">
                <Setter TargetName="b" Property="Background" Value="@@AccentSoft@@"/>
                <Setter TargetName="b" Property="BorderBrush" Value="@@Accent@@"/>
                <Setter Property="Foreground" Value="@@TextStrong@@"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style TargetType="TextBox">
      <Setter Property="Background" Value="@@Bg@@"/>
      <Setter Property="Foreground" Value="@@TextStrong@@"/>
      <Setter Property="BorderBrush" Value="@@Border@@"/>
      <Setter Property="CaretBrush" Value="@@TextStrong@@"/>
      <Setter Property="SelectionBrush" Value="@@Accent@@"/>
      <Setter Property="Padding" Value="8,0"/>
      <Setter Property="Height" Value="32"/>
      <Setter Property="VerticalContentAlignment" Value="Center"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="TextBox">
            <Border x:Name="b" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="1" CornerRadius="8">
              <ScrollViewer x:Name="PART_ContentHost" Margin="{TemplateBinding Padding}" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="b" Property="BorderBrush" Value="@@TextFaint@@"/></Trigger>
              <Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="b" Property="BorderBrush" Value="@@Accent@@"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <!-- ComboBox no tema da suíte -->
    <Style x:Key="ComboToggle" TargetType="ToggleButton">
      <Setter Property="FocusVisualStyle" Value="{x:Null}"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="ToggleButton">
            <Border x:Name="b" Background="@@Bg@@" BorderBrush="@@Border@@" BorderThickness="1" CornerRadius="8">
              <Path HorizontalAlignment="Right" VerticalAlignment="Center" Margin="0,0,12,0" Data="M 0,0 L 4,4 L 8,0"
                    Stroke="@@TextDim@@" StrokeThickness="1.6" StrokeStartLineCap="Round" StrokeEndLineCap="Round"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="b" Property="BorderBrush" Value="@@Accent@@"/></Trigger>
              <Trigger Property="IsChecked" Value="True"><Setter TargetName="b" Property="BorderBrush" Value="@@Accent@@"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style TargetType="ComboBox">
      <Setter Property="Foreground" Value="@@TextStrong@@"/>
      <Setter Property="Height" Value="32"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="ComboBox">
            <Grid>
              <ToggleButton Style="{StaticResource ComboToggle}" Focusable="False"
                            IsChecked="{Binding IsDropDownOpen, Mode=TwoWay, RelativeSource={RelativeSource TemplatedParent}}"/>
              <ContentPresenter Margin="10,0,30,0" VerticalAlignment="Center" HorizontalAlignment="Left" IsHitTestVisible="False"
                                Content="{TemplateBinding SelectionBoxItem}" ContentTemplate="{TemplateBinding SelectionBoxItemTemplate}"/>
              <Popup x:Name="PART_Popup" IsOpen="{Binding IsDropDownOpen, Mode=TwoWay, RelativeSource={RelativeSource TemplatedParent}}" Placement="Bottom" AllowsTransparency="False" Focusable="False" PopupAnimation="None">
                <Border Background="@@Surface@@" BorderBrush="@@Border@@" BorderThickness="1" Margin="0,2,0,0"
                        MinWidth="{Binding ActualWidth, RelativeSource={RelativeSource TemplatedParent}}" MaxHeight="320">
                  <ScrollViewer VerticalScrollBarVisibility="Auto"><ItemsPresenter/></ScrollViewer>
                </Border>
              </Popup>
            </Grid>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style TargetType="ComboBoxItem">
      <Setter Property="Foreground" Value="@@Text@@"/>
      <Setter Property="Padding" Value="10,7"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="ComboBoxItem">
            <Border x:Name="b" Background="Transparent" Padding="{TemplateBinding Padding}"><ContentPresenter/></Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsHighlighted" Value="True"><Setter TargetName="b" Property="Background" Value="@@AccentSoft@@"/></Trigger>
              <Trigger Property="IsSelected" Value="True"><Setter Property="Foreground" Value="@@TextStrong@@"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style TargetType="ListBox">
      <Setter Property="Background" Value="@@Bg@@"/>
      <Setter Property="BorderBrush" Value="@@Border@@"/>
      <Setter Property="Foreground" Value="@@Text@@"/>
    </Style>
    <Style TargetType="ListBoxItem">
      <Setter Property="Padding" Value="10,7"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="ListBoxItem">
            <Border x:Name="b" Background="Transparent" Padding="{TemplateBinding Padding}"><ContentPresenter/></Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="b" Property="Background" Value="@@Surface2@@"/></Trigger>
              <Trigger Property="IsSelected" Value="True"><Setter TargetName="b" Property="Background" Value="@@AccentSoft@@"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style TargetType="ToolTip">
      <Setter Property="Background" Value="@@Surface2@@"/>
      <Setter Property="Foreground" Value="@@Text@@"/>
      <Setter Property="BorderBrush" Value="@@Border@@"/>
      <Setter Property="Padding" Value="10,6"/>
      <Setter Property="MaxWidth" Value="420"/>
      <Setter Property="ContentTemplate">
        <Setter.Value><DataTemplate><TextBlock Text="{Binding}" TextWrapping="Wrap"/></DataTemplate></Setter.Value>
      </Setter>
    </Style>
    <Style TargetType="DataGrid">
      <Setter Property="Background" Value="@@Bg@@"/>
      <Setter Property="Foreground" Value="@@Text@@"/>
      <Setter Property="RowBackground" Value="@@Surface@@"/>
      <Setter Property="AlternatingRowBackground" Value="@@RowAlt@@"/>
      <Setter Property="BorderBrush" Value="@@Border@@"/>
      <Setter Property="BorderThickness" Value="1"/>
      <Setter Property="GridLinesVisibility" Value="Horizontal"/>
      <Setter Property="HorizontalGridLinesBrush" Value="@@BorderSoft@@"/>
      <Setter Property="HeadersVisibility" Value="Column"/>
      <Setter Property="IsReadOnly" Value="True"/>
      <Setter Property="CanUserAddRows" Value="False"/>
      <Setter Property="SelectionUnit" Value="FullRow"/>
      <Setter Property="RowHeight" Value="30"/>
      <Setter Property="ColumnHeaderHeight" Value="34"/>
    </Style>
    <Style TargetType="DataGridColumnHeader">
      <Setter Property="Background" Value="@@Surface2@@"/>
      <Setter Property="Foreground" Value="@@TextDim@@"/>
      <Setter Property="FontWeight" Value="SemiBold"/>
      <Setter Property="FontSize" Value="12"/>
      <Setter Property="Padding" Value="10,0"/>
      <Setter Property="BorderBrush" Value="@@Border@@"/>
      <Setter Property="BorderThickness" Value="0,0,1,1"/>
    </Style>
    <Style TargetType="DataGridRow">
      <Style.Triggers>
        <Trigger Property="IsMouseOver" Value="True"><Setter Property="Background" Value="@@Surface2@@"/></Trigger>
      </Style.Triggers>
    </Style>
    <Style TargetType="DataGridCell">
      <Setter Property="BorderThickness" Value="0"/>
      <Setter Property="Padding" Value="10,0"/>
      <Setter Property="VerticalContentAlignment" Value="Center"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="DataGridCell">
            <Border Background="{TemplateBinding Background}" Padding="{TemplateBinding Padding}">
              <ContentPresenter VerticalAlignment="Center"/>
            </Border>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
      <Style.Triggers>
        <Trigger Property="IsSelected" Value="True">
          <Setter Property="Background" Value="@@AccentDeep@@"/>
          <Setter Property="Foreground" Value="#FFFFFF"/>
        </Trigger>
      </Style.Triggers>
    </Style>
  </Window.Resources>

  <Grid>
    <Grid.Background>
      <LinearGradientBrush StartPoint="0,0" EndPoint="0,1">
        <GradientStop Color="@@Side1@@" Offset="0"/>
        <GradientStop Color="@@Side2@@" Offset="0.24"/>
        <GradientStop Color="@@Side3@@" Offset="0.52"/>
        <GradientStop Color="@@Side4@@" Offset="0.8"/>
        <GradientStop Color="@@Side5@@" Offset="1"/>
      </LinearGradientBrush>
    </Grid.Background>
    <Grid.ColumnDefinitions>
      <ColumnDefinition x:Name="ColSide" Width="232"/>
      <ColumnDefinition Width="*"/>
    </Grid.ColumnDefinitions>

    <!-- MENU LATERAL -->
    <DockPanel Grid.Column="0">
      <DockPanel DockPanel.Dock="Top" Margin="16,20,14,8">
        <Button x:Name="BtnCollapse" DockPanel.Dock="Right" Style="{StaticResource SideBtn}" Width="26" Height="26" VerticalAlignment="Center" ToolTip="Recolher ou abrir o menu"/>
        <StackPanel x:Name="BrandBox" Orientation="Horizontal">
          <ContentControl x:Name="BrandHost" Height="36" VerticalAlignment="Center"/>
          <StackPanel Margin="11,0,0,0" VerticalAlignment="Center">
            <TextBlock Text="WTS Suite" Foreground="#FFFFFF" FontSize="16" FontWeight="SemiBold"/>
            <TextBlock x:Name="TxtVersion" Text="" Foreground="#C9D6F2" FontSize="11.5" Margin="0,1,0,0"/>
          </StackPanel>
        </StackPanel>
      </DockPanel>
      <Border x:Name="HostCard" DockPanel.Dock="Bottom" Margin="12,8,14,14" Padding="13,9" CornerRadius="12" Background="#1CFFFFFF" BorderBrush="#33FFFFFF" BorderThickness="1">
        <StackPanel Orientation="Horizontal">
          <ContentControl x:Name="HostIcon" VerticalAlignment="Center" Margin="0,0,11,0"/>
          <StackPanel x:Name="HostTexts">
            <TextBlock x:Name="TxtHostChip" Text="" Foreground="#FFFFFF" FontSize="12.5" FontWeight="SemiBold" MaxWidth="140" TextTrimming="CharacterEllipsis"/>
            <TextBlock x:Name="TxtHostSub" Text="" Foreground="#C9D6F2" FontSize="11" MaxWidth="140" TextTrimming="CharacterEllipsis" Margin="0,1,0,0"/>
          </StackPanel>
        </StackPanel>
      </Border>
      <ScrollViewer VerticalScrollBarVisibility="Hidden" HorizontalScrollBarVisibility="Disabled" Focusable="False">
        <StackPanel x:Name="NavPanel" Margin="12,0,0,18"/>
      </ScrollViewer>
    </DockPanel>

    <!-- CONTEUDO -->
    <Border Grid.Column="1" Margin="0,10,10,10" CornerRadius="22" Background="@@Bg@@">
      <Grid>
        <Grid.RowDefinitions>
          <RowDefinition Height="Auto"/>
          <RowDefinition Height="*"/>
          <RowDefinition Height="Auto"/>
          <RowDefinition x:Name="RowLog" Height="Auto"/>
        </Grid.RowDefinitions>

        <Border Grid.Row="0" Margin="22,0,22,0" Padding="0,12,0,12" BorderBrush="@@Border@@" BorderThickness="0,0,0,1">
          <DockPanel>
            <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Center">
              <Border x:Name="StatusPill" Background="@@Surface@@" BorderBrush="@@Border@@" BorderThickness="1" CornerRadius="16" Padding="12,0" Height="32">
                <StackPanel Orientation="Horizontal">
                  <Ellipse x:Name="BusyDot" Width="8" Height="8" Fill="@@OkFill@@" Margin="0,0,8,0" VerticalAlignment="Center"/>
                  <TextBlock x:Name="TxtTask" Text="Pronto" Foreground="@@Text@@" FontSize="12.5" VerticalAlignment="Center" MaxWidth="300" TextTrimming="CharacterEllipsis"/>
                </StackPanel>
              </Border>
              <Button x:Name="BtnReport" Style="{StaticResource Pill}" Margin="9,0,0,0" IsEnabled="False" ToolTip="Abre o último relatório gerado nesta janela"/>
              <Button x:Name="BtnTheme" Style="{StaticResource Pill}" Width="32" Padding="0" Margin="9,0,0,0" ToolTip="Alternar tema claro e escuro"/>
              <Grid Margin="9,0,0,0">
                <Button x:Name="BtnBell" Style="{StaticResource Pill}" Width="32" Padding="0" ToolTip="Avisos deste servidor"/>
                <Border x:Name="BellBadge" Visibility="Collapsed" IsHitTestVisible="False" Background="@@CritFill@@" CornerRadius="8" MinWidth="16" Height="16" Padding="4,0" HorizontalAlignment="Right" VerticalAlignment="Top" Margin="0,-4,-4,0">
                  <TextBlock x:Name="TxtBell" Foreground="#FFFFFF" FontSize="10" FontWeight="Bold" HorizontalAlignment="Center" VerticalAlignment="Center"/>
                </Border>
                <Popup x:Name="PopBell" PlacementTarget="{Binding ElementName=BtnBell}" Placement="Bottom" VerticalOffset="6" StaysOpen="False" AllowsTransparency="False" PopupAnimation="None">
                  <Border Background="@@Surface@@" BorderBrush="@@Border@@" BorderThickness="1" Width="340" Padding="16,14,16,6">
                    <StackPanel x:Name="BellList"/>
                  </Border>
                </Popup>
              </Grid>
            </StackPanel>
            <StackPanel x:Name="CrumbBox" Orientation="Horizontal" VerticalAlignment="Center" Background="Transparent">
              <TextBlock Text="WTS Suite" Foreground="@@TextDim@@" FontSize="13"/>
              <Path Data="M0,0 L4,4 L0,8" Stroke="@@TextFaint@@" StrokeThickness="1.4" Margin="11,1,11,0" VerticalAlignment="Center"/>
              <TextBlock x:Name="TxtCrumb" Text="" Foreground="@@TextDim@@" FontSize="13"/>
              <Path Data="M0,0 L4,4 L0,8" Stroke="@@TextFaint@@" StrokeThickness="1.4" Margin="11,1,11,0" VerticalAlignment="Center"/>
              <TextBlock x:Name="TxtPageTitle" Text="" Foreground="@@TextStrong@@" FontSize="13" FontWeight="SemiBold"/>
            </StackPanel>
          </DockPanel>
        </Border>

        <ScrollViewer Grid.Row="1" x:Name="PageHost" VerticalScrollBarVisibility="Auto" Padding="22,16,12,4" Margin="0,0,2,0" Focusable="False"/>

        <GridSplitter Grid.Row="2" x:Name="LogSplit" Height="6" HorizontalAlignment="Stretch" Background="@@Bg@@" ShowsPreview="False" ResizeBehavior="PreviousAndNext" Visibility="Collapsed"/>

        <!-- CONSOLE: recolhido por padrao; abre sozinho quando uma tarefa comeca -->
        <Border Grid.Row="3" Background="@@LogBg@@" CornerRadius="0,0,22,22" MinHeight="38">
          <DockPanel>
            <DockPanel DockPanel.Dock="Top" Margin="18,5,12,5">
              <StackPanel DockPanel.Dock="Right" Orientation="Horizontal">
                <Button x:Name="BtnLogs" Content="Pasta de logs" Style="{StaticResource LogBtn}"/>
                <Button x:Name="BtnClear" Content="Limpar" Style="{StaticResource LogBtn}"/>
                <Button x:Name="BtnCancel" Content="Cancelar tarefa" Style="{StaticResource LogBtn}" Foreground="#FFB4B0" IsEnabled="False"/>
                <Button x:Name="BtnLogToggle" Style="{StaticResource LogBtn}" Width="30" Padding="0" ToolTip="Abrir ou recolher o console"/>
              </StackPanel>
              <ContentControl x:Name="LogIcon" VerticalAlignment="Center" Margin="0,0,9,0"/>
              <TextBlock Text="Console de atividades" Foreground="#E2E8F1" FontWeight="SemiBold" FontSize="12" VerticalAlignment="Center" Margin="0,0,16,0"/>
              <Grid Margin="0,0,16,0">
                <TextBlock x:Name="TxtLogLast" Foreground="#9FB0D3" FontSize="11.5" VerticalAlignment="Center" TextTrimming="CharacterEllipsis"/>
                <ProgressBar x:Name="Progress" Height="4" VerticalAlignment="Center" Background="#24325C" Foreground="#4A8CF0" BorderThickness="0" Maximum="100" Visibility="Collapsed"/>
              </Grid>
            </DockPanel>
            <RichTextBox x:Name="LogBox" IsReadOnly="True" Background="@@LogBg@@" Foreground="#E2E8F1" BorderThickness="0" Margin="0,0,8,12" Visibility="Collapsed"
                         FontFamily="Cascadia Mono, Consolas" FontSize="12" VerticalScrollBarVisibility="Auto" Padding="14,2"/>
          </DockPanel>
        </Border>
      </Grid>
    </Border>
  </Grid>
</Window>
'@
foreach ($k in $Theme.Keys) { $xaml = $xaml.Replace("@@$k@@", $Theme[$k]) }

try {
    $Window = [Windows.Markup.XamlReader]::Parse($xaml)
} catch {
    [System.Windows.MessageBox]::Show("Erro ao montar a janela: $($_.Exception.Message)", 'WTS Suite', 'OK', 'Error') | Out-Null
    exit 1
}
$UI = @{}
foreach ($n in 'ColSide', 'NavPanel', 'BrandBox', 'BrandHost', 'BtnCollapse', 'TxtVersion', 'HostCard', 'HostIcon', 'HostTexts', 'TxtHostChip', 'TxtHostSub', 'CrumbBox', 'TxtCrumb', 'TxtPageTitle',
               'StatusPill', 'BusyDot', 'TxtTask', 'BtnReport', 'BtnTheme', 'BtnBell', 'BellBadge', 'TxtBell', 'PopBell', 'BellList', 'PageHost', 'LogSplit', 'RowLog', 'LogIcon', 'TxtLogLast',
               'BtnLogs', 'BtnClear', 'BtnCancel', 'BtnLogToggle', 'Progress', 'LogBox') { $UI[$n] = $Window.FindName($n) }
$UI.LogBox.Document.Blocks.Clear()
$UI.LogBox.Document.PageWidth = 4000
$Window.Title = "$BrandName  |  WTS Suite $LocalVersion  -  $env:COMPUTERNAME"
# Cabe na area de trabalho (RDP em telas menores)
$wa = [System.Windows.SystemParameters]::WorkArea
$Window.Width = [Math]::Max($Window.MinWidth, [Math]::Min(1480, $wa.Width - 20)); $Window.Height = [Math]::Max($Window.MinHeight, [Math]::Min(920, $wa.Height - 20))
$UI.TxtVersion.Text = "$BrandName · $LocalVersion"
$UI.TxtHostChip.Text = $env:COMPUTERNAME
$UI.TxtHostSub.Text = "$env:USERNAME"

# ------------------------------------------------------------------------------
# Helpers de interface
# ------------------------------------------------------------------------------
$BrushConv = New-Object System.Windows.Media.BrushConverter
$BrushCache = @{}
function Get-Brush {
    param([string]$Hex)
    if (-not $BrushCache.ContainsKey($Hex)) { $b = $BrushConv.ConvertFromString($Hex); try { $b.Freeze() } catch { }; $BrushCache[$Hex] = $b }
    return $BrushCache[$Hex]
}
$ColorMap = @{
    # o console tem fundo escuro nos dois temas
    Green = '#4FD08F'; Yellow = '#F2B84B'; Red = '#FF8286'; Cyan = '#7CC4FF'; Magenta = '#C4A1FF'
    DarkGray = '#8E9BB6'; Gray = '#E2E8F1'; White = '#FFFFFF'; DarkYellow = '#D3A53A'; DarkCyan = '#3CCBBB'
}

# ---------- Marca (logo) ----------
function Get-BrandLogoPath {
    # 1) logo configurado no relatorio do cliente  2) logo.png / logo_maisdados.png na pasta da suite
    $cands = @()
    try {
        $cf = Join-Path $env:ProgramData 'WTS_Suite\WTS_Suite.config.json'
        if (Test-Path -LiteralPath $cf) { $l = (Get-Content -LiteralPath $cf -Raw | ConvertFrom-Json).Empresa.Logo; if ($l) { $cands += [string]$l } }
    } catch { }
    foreach ($n in 'logo_maisdados.png', 'logo-maisdados.png', 'logo.png', 'logo.jpg') { $cands += (Join-Path $PSScriptRoot $n) }
    foreach ($p in $cands) { if ($p -match '\.(png|jpe?g|gif|bmp)$' -and (Test-Path -LiteralPath $p)) { return $p } }
    return $null
}

function New-BrandMark {
    # Marca desenhada em vetor: quadrado com gradiente azul > verde-agua, sinal de "+" e tres barras de dados
    param([double]$Size = 40)
    $g = New-Object System.Windows.Controls.Grid
    $g.Width = $Size; $g.Height = $Size
    $bg = New-Object System.Windows.Controls.Border
    $bg.CornerRadius = New-Object System.Windows.CornerRadius ($Size * 0.24)
    $lg = New-Object System.Windows.Media.LinearGradientBrush
    $lg.StartPoint = New-Object System.Windows.Point(0, 0); $lg.EndPoint = New-Object System.Windows.Point(1, 1)
    [void]$lg.GradientStops.Add((New-Object System.Windows.Media.GradientStop(([System.Windows.Media.ColorConverter]::ConvertFromString('#2F8CFF')), 0)))
    [void]$lg.GradientStops.Add((New-Object System.Windows.Media.GradientStop(([System.Windows.Media.ColorConverter]::ConvertFromString($Pal.Accent2)), 1)))
    $bg.Background = $lg
    [void]$g.Children.Add($bg)
    $cv = New-Object System.Windows.Controls.Canvas
    $cv.Width = $Size; $cv.Height = $Size
    $u = $Size / 40
    # barras de dados (embaixo, da esquerda para a direita)
    foreach ($bar in @(@(9, 10), @(16, 16), @(23, 22))) {
        $r = New-Object System.Windows.Shapes.Rectangle
        $r.Width = 5 * $u; $r.Height = $bar[1] * $u; $r.RadiusX = 1.5 * $u; $r.RadiusY = 1.5 * $u
        $r.Fill = Get-Brush '#FFFFFF'; $r.Opacity = 0.92
        [System.Windows.Controls.Canvas]::SetLeft($r, $bar[0] * $u); [System.Windows.Controls.Canvas]::SetTop($r, (31 - $bar[1]) * $u)
        [void]$cv.Children.Add($r)
    }
    # sinal de "+" (canto superior direito)
    foreach ($pl in @(@(29.5, 6, 3, 11), @(25.5, 10, 11, 3))) {
        $r = New-Object System.Windows.Shapes.Rectangle
        $r.Width = $pl[2] * $u; $r.Height = $pl[3] * $u; $r.RadiusX = 1.2 * $u; $r.RadiusY = 1.2 * $u
        $r.Fill = Get-Brush '#FFFFFF'
        [System.Windows.Controls.Canvas]::SetLeft($r, $pl[0] * $u); [System.Windows.Controls.Canvas]::SetTop($r, $pl[1] * $u)
        [void]$cv.Children.Add($r)
    }
    [void]$g.Children.Add($cv)
    return $g
}

function Set-BrandHeader {
    $logo = Get-BrandLogoPath
    if ($logo) {
        try {
            $bmp = New-Object System.Windows.Media.Imaging.BitmapImage
            $bmp.BeginInit(); $bmp.CacheOption = 'OnLoad'; $bmp.UriSource = New-Object System.Uri($logo); $bmp.EndInit()
            $img = New-Object System.Windows.Controls.Image
            $img.Source = $bmp; $img.Height = 36; $img.MaxWidth = 64; $img.Stretch = 'Uniform'; $img.HorizontalAlignment = 'Left'
            [System.Windows.Media.RenderOptions]::SetBitmapScalingMode($img, 'HighQuality')
            $UI.BrandHost.Content = $img
            return
        } catch { }
    }
    $UI.BrandHost.Content = New-BrandMark 36
}

function Set-WindowIcon {
    # Icone da janela/barra de tarefas gerado a partir da marca vetorial (sem arquivo .ico)
    try {
        $m = New-BrandMark 64
        $m.Measure((New-Object System.Windows.Size(64, 64))); $m.Arrange((New-Object System.Windows.Rect(0, 0, 64, 64)))
        $rt = New-Object System.Windows.Media.Imaging.RenderTargetBitmap(64, 64, 96, 96, [System.Windows.Media.PixelFormats]::Pbgra32)
        $rt.Render($m)
        $Window.Icon = $rt
    } catch { }
}
Set-BrandHeader
Set-WindowIcon

function New-TB {
    param([string]$Text, [double]$Size = 13, [string]$Color = $Pal.Text, [switch]$Bold, [string]$Margin = '0')
    $t = New-Object System.Windows.Controls.TextBlock
    $t.Text = $Text; $t.FontSize = $Size; $t.Foreground = Get-Brush $Color
    $t.TextWrapping = 'Wrap'; $t.Margin = $Margin
    if ($Bold) { $t.FontWeight = [System.Windows.FontWeights]::SemiBold }
    return $t
}

function New-Icon {
    # Icone vetorial 24x24 redimensionado. Sem cor informada, acompanha a cor do texto do botao que o contem.
    param([string]$Name, [double]$Size = 16, [string]$Color = '', [double]$Thick = 2)
    $vb = New-Object System.Windows.Controls.Viewbox
    $vb.Width = $Size; $vb.Height = $Size; $vb.VerticalAlignment = 'Center'
    $cv = New-Object System.Windows.Controls.Canvas
    $cv.Width = 24; $cv.Height = 24
    $pt = New-Object System.Windows.Shapes.Path
    $pt.Data = [System.Windows.Media.Geometry]::Parse($IconPaths[$Name])
    $pt.StrokeThickness = $Thick; $pt.StrokeStartLineCap = 'Round'; $pt.StrokeEndLineCap = 'Round'; $pt.StrokeLineJoin = 'Round'
    if ($Color) { $pt.Stroke = Get-Brush $Color }
    else {
        $bd = New-Object System.Windows.Data.Binding 'Foreground'
        $bd.RelativeSource = New-Object System.Windows.Data.RelativeSource([System.Windows.Data.RelativeSourceMode]::FindAncestor, [System.Windows.Controls.Control], 1)
        [void]$pt.SetBinding([System.Windows.Shapes.Shape]::StrokeProperty, $bd)
    }
    [void]$cv.Children.Add($pt)
    $vb.Child = $cv
    return $vb
}

function New-IconText {
    # Icone + texto para o conteudo de um botao (o texto herda a cor do botao)
    param([string]$Icon, [string]$Text, [double]$Size = 14)
    $sp = New-Object System.Windows.Controls.StackPanel
    $sp.Orientation = 'Horizontal'
    $ic = New-Icon $Icon $Size
    $ic.Margin = '0,0,8,0'
    [void]$sp.Children.Add($ic)
    $tx = New-Object System.Windows.Controls.TextBlock
    $tx.Text = $Text; $tx.VerticalAlignment = 'Center'
    [void]$sp.Children.Add($tx)
    return $sp
}

function New-ColDef { param([string]$Width) $cd = New-Object System.Windows.Controls.ColumnDefinition; $cd.Width = $Width; return $cd }

function New-Frame {
    # Bloco padrao: moldura azul-clara com titulo e acoes, e miolo branco
    param([string]$Title, [string]$Padding = '16,14,16,14')
    $b = New-Object System.Windows.Controls.Border
    $b.Background = Get-Brush $Pal.Frame; $b.BorderBrush = Get-Brush $Pal.BorderSoft; $b.BorderThickness = '1'
    $b.CornerRadius = '14'; $b.Padding = '6'; $b.Margin = '0,0,0,16'
    $dp = New-Object System.Windows.Controls.DockPanel
    $b.Child = $dp
    $hd = New-Object System.Windows.Controls.DockPanel
    $hd.Margin = '10,3,6,9'; $hd.MinHeight = 28
    [System.Windows.Controls.DockPanel]::SetDock($hd, 'Top')
    $rt = New-Object System.Windows.Controls.StackPanel
    $rt.Orientation = 'Horizontal'; $rt.VerticalAlignment = 'Center'
    [System.Windows.Controls.DockPanel]::SetDock($rt, 'Right')
    [void]$hd.Children.Add($rt)
    $lf = New-Object System.Windows.Controls.StackPanel
    $lf.Orientation = 'Horizontal'; $lf.VerticalAlignment = 'Center'
    $tt = New-TB $Title 14 $Pal.TextStrong -Bold
    $tt.VerticalAlignment = 'Center'
    [void]$lf.Children.Add($tt)
    [void]$hd.Children.Add($lf)
    [void]$dp.Children.Add($hd)
    $in = New-Object System.Windows.Controls.Border
    $in.Background = Get-Brush $Pal.Surface; $in.BorderBrush = Get-Brush $Pal.BorderSoft; $in.BorderThickness = '1'
    $in.CornerRadius = '10'; $in.Padding = $Padding
    $sp = New-Object System.Windows.Controls.StackPanel
    $in.Child = $sp
    [void]$dp.Children.Add($in)
    return @{ Border = $b; Panel = $sp; Right = $rt; Left = $lf; Inner = $in }
}

function New-Section {
    # Secao das paginas: bloco padrao com a descricao no topo do miolo
    param([string]$Title, [string]$Desc = '')
    $f = New-Frame $Title '18,14,18,8'
    if ($Desc) { [void]$f.Panel.Children.Add((New-TB $Desc 12.5 $Pal.TextDim -Margin '0,0,0,12')) }
    return $f
}

function New-Hint {
    # Nota de rodape de secao com icone de informacao
    param([string]$Text, [string]$Margin = '0,2,0,6')
    $sp = New-Object System.Windows.Controls.DockPanel
    $sp.Margin = $Margin
    $ic = New-Icon 'info' 13 $Pal.TextFaint
    $ic.Margin = '0,2,8,0'; $ic.VerticalAlignment = 'Top'
    [void]$sp.Children.Add($ic)
    [void]$sp.Children.Add((New-TB $Text 11.5 $Pal.TextDim))
    return $sp
}

function New-Pill {
    # Etiqueta com fundo suave: crit, warn, info, ok ou neutral
    param([string]$Text, [string]$Level = 'neutral')
    $fg = $Pal.TextDim; $bgc = $Pal.Surface2
    switch ($Level) { 'crit' { $fg = $Pal.Crit; $bgc = $Pal.CritSoft } 'warn' { $fg = $Pal.Warn; $bgc = $Pal.WarnSoft } 'info' { $fg = $Pal.Info; $bgc = $Pal.InfoSoft } 'ok' { $fg = $Pal.Ok; $bgc = $Pal.OkSoft } }
    $b = New-Object System.Windows.Controls.Border
    $b.CornerRadius = '7'; $b.Padding = '9,2,9,3'; $b.VerticalAlignment = 'Center'; $b.HorizontalAlignment = 'Left'
    $b.Background = Get-Brush $bgc
    $tx = New-TB $Text 11.5 $fg -Bold
    $tx.TextWrapping = 'NoWrap'
    $b.Child = $tx
    return $b
}

function New-LinkButton {
    param([string]$Text, [scriptblock]$OnClick)
    $b = New-Object System.Windows.Controls.Button
    $b.Content = $Text; $b.Style = $Window.FindResource('Link')
    $b.Add_Click($OnClick)
    return $b
}

function New-SegBar {
    # Seletor segmentado. Items: @(@('chave','texto'), ...). Ao escolher, chama a funcao $Handler com a chave.
    param($Items, [string]$Group, [string]$Selected, [string]$Handler)
    $b = New-Object System.Windows.Controls.Border
    $b.BorderBrush = Get-Brush $Pal.Border; $b.BorderThickness = '1'; $b.CornerRadius = '9'; $b.Padding = '1'; $b.VerticalAlignment = 'Center'
    $sp = New-Object System.Windows.Controls.StackPanel
    $sp.Orientation = 'Horizontal'
    $b.Child = $sp
    $map = @{}
    foreach ($i in $Items) {
        $r = New-Object System.Windows.Controls.RadioButton
        $r.Style = $Window.FindResource('Seg'); $r.GroupName = $Group; $r.Content = $i[1]; $r.Tag = @($Handler, $i[0])
        $r.IsChecked = ($i[0] -eq $Selected)
        $r.Add_Click({ param($s, $e) & ([string]$s.Tag[0]) ([string]$s.Tag[1]) })
        $map[$i[0]] = $r
        [void]$sp.Children.Add($r)
    }
    return @{ Border = $b; Map = $map }
}

function New-Row { $w = New-Object System.Windows.Controls.WrapPanel; $w.Margin = '0,2,0,2'; return $w }

$script:ActionButtons = New-Object System.Collections.ArrayList
function New-ActionButton {
    param([string]$Text, [string]$Key, [string]$Style = 'Act', [string]$Tip = '')
    $b = New-Object System.Windows.Controls.Button
    $b.Content = $Text; $b.Style = $Window.FindResource($Style); $b.Tag = $Key
    if ($Tip) { $b.ToolTip = $Tip }
    $b.Add_Click({ param($s, $e) Invoke-ActionKey ([string]$s.Tag) })
    [void]$script:ActionButtons.Add($b)
    return $b
}

function New-PlainButton {
    param([string]$Text, [scriptblock]$OnClick, [string]$Style = 'Act')
    $b = New-Object System.Windows.Controls.Button
    $b.Content = $Text; $b.Style = $Window.FindResource($Style)
    $b.Add_Click($OnClick)
    return $b
}

function New-Field {
    param([string]$Label, [string]$Value, [int]$Width = 90)
    $sp = New-Object System.Windows.Controls.StackPanel
    $sp.Orientation = 'Horizontal'; $sp.Margin = '0,0,22,8'
    $l = New-TB $Label 13 $Pal.Text -Margin '0,4,8,0'
    $tb = New-Object System.Windows.Controls.TextBox
    $tb.Text = $Value; $tb.Width = $Width
    [void]$sp.Children.Add($l); [void]$sp.Children.Add($tb)
    return @{ Panel = $sp; Box = $tb }
}

function New-Check {
    param([string]$Text, [bool]$Checked = $false, [string]$Tip = '')
    $c = New-Object System.Windows.Controls.CheckBox
    $c.Content = $Text; $c.IsChecked = $Checked
    if ($Tip) { $c.ToolTip = $Tip }
    return $c
}

function New-Grid {
    param([int]$MaxHeight = 380, [switch]$Multi)
    $g = New-Object System.Windows.Controls.DataGrid
    $g.MaxHeight = $MaxHeight; $g.MinHeight = 140; $g.AutoGenerateColumns = $true; $g.Margin = '0,6,0,10'
    $g.SelectionMode = if ($Multi) { 'Extended' } else { 'Single' }
    return $g
}

function Show-Msg { param([string]$Text, [string]$Icon = 'Information') [System.Windows.MessageBox]::Show($Window, $Text, "$BrandName | WTS Suite", 'OK', $Icon) | Out-Null }
function Ask-YesNo { param([string]$Text) return ([System.Windows.MessageBox]::Show($Window, $Text, "$BrandName | WTS Suite - confirmar", 'YesNo', 'Warning') -eq 'Yes') }
function Ask-Typed {
    param([string]$Word, [string]$Text)
    $r = [Microsoft.VisualBasic.Interaction]::InputBox("$Text`n`nPara confirmar, digite exatamente: $Word", 'WTS Suite - confirmação forte', '')
    return ($r -ceq $Word)
}

function Add-LogLine {
    param([string]$Text, [string]$Color = 'Gray')
    $hex = $ColorMap[$Color]; if (-not $hex) { $hex = $ColorMap.Gray }
    $p = New-Object System.Windows.Documents.Paragraph
    $p.Margin = '0'
    $r = New-Object System.Windows.Documents.Run($Text)
    $r.Foreground = Get-Brush $hex
    $p.Inlines.Add($r)
    $UI.LogBox.Document.Blocks.Add($p)
    if ($Text.Trim()) { $UI.TxtLogLast.Text = $Text.Trim() }
    while ($UI.LogBox.Document.Blocks.Count -gt 4000) { $UI.LogBox.Document.Blocks.Remove($UI.LogBox.Document.Blocks.FirstBlock) }
}

function Write-GuiAction {
    param([string]$Text, [string]$Color = 'Cyan')
    Add-LogLine ("{0}  {1}" -f (Get-Date -Format 'HH:mm:ss'), $Text) $Color
    $UI.LogBox.ScrollToEnd()
    try { Add-Content -LiteralPath (Join-Path $LogRoot 'WTS_GUI_acoes.log') -Value ("{0} - {1}" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Text) -Encoding UTF8 } catch { }
}

# ------------------------------------------------------------------------------
# Execucao em segundo plano (runspace)
# ------------------------------------------------------------------------------
$RunnerScript = @'
param($sync, $LibPath, $Body, $Answers, $Typed, $Vars)
function Write-Host {
    param([Parameter(Position = 0, ValueFromRemainingArguments = $true)]$Object, $ForegroundColor = 'Gray', $BackgroundColor, [switch]$NoNewline, $Separator = ' ')
    $txt = if ($null -eq $Object) { '' } else { (@($Object) | ForEach-Object { "$_" }) -join ' ' }
    $sync.Queue.Enqueue(@($txt, "$ForegroundColor"))
}
function Clear-Host { }
function Read-Host { param($Prompt) $sync.Queue.Enqueue(@("  (pergunta sem resposta na interface: $Prompt)", 'DarkGray')); return '' }
try {
    . $LibPath -Acao Biblioteca
    $script:NoAutoOpen = $true
    $script:GuiAnswers = New-Object System.Collections.Queue
    foreach ($a in @($Answers)) { $script:GuiAnswers.Enqueue([bool]$a) }
    $script:GuiTyped = @($Typed)
    $script:GuiExtra = $null
    function Confirm-Action {
        param([string]$Question)
        $ans = $false
        if ($script:GuiAnswers.Count -gt 0) { $ans = [bool]$script:GuiAnswers.Dequeue() }
        Write-Host ("  {0} -> {1}" -f $Question.Trim(), $(if ($ans) { 'SIM' } else { 'NAO' })) -ForegroundColor DarkGray
        return $ans
    }
    function Confirm-Typed {
        param([string]$Word, [string]$Message)
        $ok = ($script:GuiTyped -contains $Word)
        if (-not $ok) { Write-Host "  $Message -> NAO executado pela interface (use o modo console para esta acao)." -ForegroundColor Yellow }
        return $ok
    }
    function Show-ImpactAndConfirm {
        param([string]$Name, [string]$Impact, [string]$Duration, [string]$Reboot, [string]$UsersEffect)
        Write-Host "  >> $Name" -ForegroundColor Cyan
        Write-Host "     Impacto: $Impact | Duracao: $Duration | Reboot: $Reboot | Usuarios: $UsersEffect" -ForegroundColor Gray
        return $true
    }
    function Get-Credential { param([string]$Message) return $Vars['Credential'] }
    foreach ($k in @($Vars.Keys)) { if ($k -ne 'Credential') { Set-Variable -Name $k -Value $Vars[$k] } }
    Reset-RunState
    . ([scriptblock]::Create($Body))
} catch {
    $sync.Queue.Enqueue(@("ERRO: $($_.Exception.Message)", 'Red'))
} finally {
    $sync.LastHtml = $script:LastHtml
    $sync.LastZip = $script:LastSupportZip
    $sync.Extra = $script:GuiExtra
}
'@

$script:Task = $null

function Set-LogOpen {
    # Abre ou recolhe o console de atividades (rodape)
    param([bool]$Open)
    $script:LogOpen = $Open
    if ($Open) {
        $UI.RowLog.Height = New-Object System.Windows.GridLength($script:LogHeight); $UI.RowLog.MinHeight = 110
        $UI.LogBox.Visibility = 'Visible'; $UI.LogSplit.Visibility = 'Visible'
        $UI.BtnLogToggle.Content = New-Icon 'down' 16
        $UI.LogBox.ScrollToEnd()
    } else {
        if ($UI.RowLog.Height.IsAbsolute) { $script:LogHeight = [Math]::Max(140, $UI.RowLog.Height.Value) }
        $UI.LogBox.Visibility = 'Collapsed'; $UI.LogSplit.Visibility = 'Collapsed'
        $UI.RowLog.MinHeight = 0; $UI.RowLog.Height = [System.Windows.GridLength]::Auto
        $UI.BtnLogToggle.Content = New-Icon 'up' 16
    }
}
$script:LogHeight = 220
$script:LogOpen = $false

function Set-Busy {
    param([bool]$Busy, [string]$Title = '')
    foreach ($b in $script:ActionButtons) { $b.IsEnabled = -not $Busy }
    $UI.BtnCancel.IsEnabled = $Busy
    $UI.Progress.Visibility = $(if ($Busy) { 'Visible' } else { 'Collapsed' }); $UI.TxtLogLast.Visibility = $(if ($Busy) { 'Collapsed' } else { 'Visible' })
    if ($Busy) {
        $UI.BusyDot.Fill = Get-Brush $Pal.WarnFill
        $UI.StatusPill.Background = Get-Brush $Pal.WarnSoft
        $UI.TxtTask.Text = "Executando: $Title"
        $UI.Progress.IsIndeterminate = $true
        if (-not $script:LogOpen) { Set-LogOpen $true }
    } else {
        $UI.BusyDot.Fill = Get-Brush $Pal.OkFill
        $UI.StatusPill.Background = Get-Brush $Pal.Surface
        $UI.Progress.IsIndeterminate = $false
    }
}

function Start-SuiteTask {
    param([string]$Title, [string]$Body, [object[]]$Answers = @(), [string[]]$Typed = @(), [hashtable]$Vars = @{}, [scriptblock]$After = $null, [switch]$Raw)
    if ($script:Task) { Show-Msg 'Já existe uma tarefa em execução. Aguarde ou cancele.' 'Warning'; return }
    $fullBody = if ($Raw) { $Body } else { "`$script:RunTitle = '$($Title -replace "'", "''")'; Show-Banner `$script:RunTitle; $Body; Show-FinalSummary" }
    $sync.LastHtml = ''; $sync.Extra = $null
    $rs = [runspacefactory]::CreateRunspace()
    $rs.ApartmentState = 'STA'; $rs.ThreadOptions = 'ReuseThread'
    $rs.Open()
    $ps = [powershell]::Create()
    $ps.Runspace = $rs
    [void]$ps.AddScript($RunnerScript, $false)
    [void]$ps.AddParameters(@{ sync = $sync; LibPath = $LibPath; Body = $fullBody; Answers = $Answers; Typed = $Typed; Vars = $Vars })
    $handle = $ps.BeginInvoke()
    $script:Task = @{ PS = $ps; RS = $rs; Handle = $handle; Title = $Title; After = $After; Start = Get-Date }
    Add-LogLine '' 'Gray'
    Add-LogLine ("===== {0} | {1} =====" -f (Get-Date -Format 'HH:mm:ss'), $Title) 'Cyan'
    Set-Busy $true $Title
}

function Complete-Task {
    $t = $script:Task
    try { $t.PS.EndInvoke($t.Handle) | Out-Null } catch { Add-LogLine "ERRO: $($_.Exception.Message)" 'Red' }
    foreach ($e in $t.PS.Streams.Error) { Add-LogLine "ERRO: $($e.ToString())" 'Red' }
    try { $t.PS.Dispose(); $t.RS.Close(); $t.RS.Dispose() } catch { }
    $script:Task = $null
    $dur = [int]((Get-Date) - $t.Start).TotalSeconds
    Set-Busy $false
    $UI.TxtTask.Text = ("Concluído: {0} ({1} s)" -f $t.Title, $dur)
    $UI.Progress.Value = 100
    if ($sync.LastHtml -and (Test-Path -LiteralPath $sync.LastHtml)) { $UI.BtnReport.IsEnabled = $true; $script:LastHtml = $sync.LastHtml }
    if ($t.After) { try { & $t.After } catch { Add-LogLine "Falha ao atualizar a tela: $($_.Exception.Message)" 'Yellow' } }
    $UI.LogBox.ScrollToEnd()
    Start-DashRefresh
    Start-HistRefresh
}

# ------------------------------------------------------------------------------
# Painel: coleta em segundo plano
# ------------------------------------------------------------------------------
$DashScript = @'
$o = @{}
try {
    $os = Get-CimInstance Win32_OperatingSystem
    $cs = Get-CimInstance Win32_ComputerSystem
    $o.Host = $env:COMPUTERNAME; $o.OS = $os.Caption; $o.Domain = $cs.Domain
    $o.CPU = [Math]::Round((Get-CimInstance Win32_Processor | Measure-Object LoadPercentage -Average).Average, 0)
    $o.Cores = [Environment]::ProcessorCount
    $o.RamTotal = [Math]::Round($os.TotalVisibleMemorySize / 1MB, 1)
    $o.RamFree = [Math]::Round($os.FreePhysicalMemory / 1MB, 1)
    $o.RamPct = [Math]::Round((1 - $os.FreePhysicalMemory / $os.TotalVisibleMemorySize) * 100, 0)
    $m = Get-CimInstance Win32_PerfFormattedData_PerfOS_Memory -ErrorAction SilentlyContinue
    $o.Commit = if ($m -and $m.CommitLimit) { [Math]::Round($m.CommittedBytes / $m.CommitLimit * 100, 0) } else { $null }
    $c = Get-CimInstance Win32_LogicalDisk -Filter "DeviceID='$env:SystemDrive'"
    $o.DiskFree = [Math]::Round($c.FreeSpace / 1GB, 1); $o.DiskSize = [Math]::Round($c.Size / 1GB, 0)
    $o.DiskPct = [Math]::Round($c.FreeSpace / $c.Size * 100, 0)
    $dk = Get-CimInstance Win32_PerfFormattedData_PerfDisk_PhysicalDisk -ErrorAction SilentlyContinue | Where-Object { $_.Name -eq '_Total' } | Select-Object -First 1
    $o.DiskLat = if ($dk) { [Math]::Round($dk.AvgDisksecPerTransfer * 1000, 1) } else { $null }
    $act = 0; $disc = 0; $map = @{}
    foreach ($l in (& qwinsta.exe 2>$null)) {
        if ($l -match '^\s*>?(\S+\s+)?(\S+)\s+(\d+)\s+(Active|Ativo|Ativa|Disc|Desc\w*)\b' -and [int]$Matches[3] -gt 0) {
            $l0 = $Matches[3]; $u0 = $Matches[2]
            $isDisc = ($Matches[4] -match '^(Disc|Desc)')
            $map[[int]$l0] = @($u0, $isDisc)
            if ($isDisc) { $disc++ } else { $act++ }
        }
    }
    $o.SessAct = $act; $o.SessDisc = $disc
    $pend = @()
    if (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending') { $pend += 'CBS' }
    if (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired') { $pend += 'Windows Update' }
    $pfr = (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager' -Name PendingFileRenameOperations -ErrorAction SilentlyContinue).PendingFileRenameOperations
    if ($pfr) { $pend += 'Arquivos' }
    $o.Pending = $pend -join ', '
    $o.UptimeDays = [Math]::Round(((Get-Date) - $os.LastBootUpTime).TotalDays, 1)
    $ts = (Test-Path "${env:ProgramFiles(x86)}\TSplus") -or (Test-Path "$env:ProgramFiles\TSplus")
    $o.Platform = if ($ts) { 'TSplus' } elseif (Test-Path 'HKLM:\SYSTEM\CurrentControlSet\Services\TSFairShare') { 'RDS Session Host' } else { 'Sem RDS/TSplus' }
    $f = 'C:\Logs\WTS_Snapshots\UltimaOtimizacao.json'
    $o.LastOpt = if (Test-Path $f) { (Get-Item $f).LastWriteTime.ToString('dd/MM/yyyy HH:mm') } else { 'nunca' }
    $o.WinThor = @(Get-Process PCSIS* -ErrorAction SilentlyContinue).Count
    $nf = 'C:\Logs\WTS_Historico\UltimaNota.json'
    if (Test-Path $nf) { try { $n = Get-Content $nf -Raw | ConvertFrom-Json; $o.Nota = $n.Nota; $o.Faixa = $n.Faixa; $o.NotaData = $n.Data; $o.Criticos = $n.Criticos; $o.Alertas = $n.Alertas } catch { } }
    $at = Get-ScheduledTask -TaskName 'WTS Suite - Alertas' -TaskPath '\WTS Suite\' -ErrorAction SilentlyContinue
    $o.AlertTask = if ($at) { "$($at.State)" } else { '' }
    # Status do agendamento coletado aqui (fora da thread da janela) para nao travar a tela a cada 15 s
    $st = Get-ScheduledTask -TaskName 'WTS Suite - Diagnostico e limpeza' -TaskPath '\WTS Suite\' -ErrorAction SilentlyContinue
    if ($st) {
        $si = Get-ScheduledTaskInfo -InputObject $st -ErrorAction SilentlyContinue
        $sr = if ($si.LastTaskResult -eq 0) { 'ok' } elseif ($si.LastTaskResult -eq 267011) { 'ainda nao rodou' } else { "codigo $($si.LastTaskResult)" }
        $o.Schedule = "{0}; ultima: {1} ({2}); proxima: {3}" -f $st.State, $si.LastRunTime, $sr, $si.NextRunTime
    }
    $o.AlertOn = $false
    $cf = Join-Path $env:ProgramData 'WTS_Suite\WTS_Suite.config.json'
    if (Test-Path $cf) { try { $cj = Get-Content $cf -Raw -Encoding UTF8 | ConvertFrom-Json; $o.AlertOn = [bool]$cj.Alertas.Ativo; $o.Client = $cj.Empresa.Cliente } catch { } }
    # Sessoes que mais usam memoria
    $grp = @{}
    foreach ($p in (Get-Process -ErrorAction SilentlyContinue)) {
        $sid = [int]$p.SessionId
        if (-not $map.ContainsKey($sid)) { continue }
        if (-not $grp.ContainsKey($sid)) { $grp[$sid] = @{ User = $map[$sid][0]; Disc = $map[$sid][1]; MB = 0.0; Procs = 0 } }
        $grp[$sid].MB += $p.WorkingSet64 / 1MB; $grp[$sid].Procs++
    }
    $o.Users = @($grp.Values | ForEach-Object { New-Object psobject -Property @{ User = $_.User; Disc = $_.Disc; MB = [int]$_.MB; Procs = $_.Procs } } | Sort-Object MB -Descending | Select-Object -First 4)
    # Ultimas atividades: acoes em sessoes, relatorios e ajustes aplicados
    $acts = @()
    foreach ($lf in 'C:\Logs\WTS_GUI_acoes.log', 'C:\Logs\WTS_Sessoes_acoes.log') {
        if (-not (Test-Path -LiteralPath $lf)) { continue }
        foreach ($l in (Get-Content -LiteralPath $lf -Tail 5 -Encoding UTF8)) {
            $w = [datetime]::MinValue
            if ($l.Length -gt 22 -and [datetime]::TryParseExact($l.Substring(0, 19), 'yyyy-MM-dd HH:mm:ss', [Globalization.CultureInfo]::InvariantCulture, 'None', [ref]$w)) {
                $acts += New-Object psobject -Property @{ When = $w; Kind = 'sess'; Title = 'Ação em sessão'; Detail = $l.Substring(22) }
            }
        }
    }
    foreach ($h in (Get-ChildItem 'C:\Logs\WTS_Relatorio_*.html' -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 3)) { $acts += New-Object psobject -Property @{ When = $h.LastWriteTime; Kind = 'rep'; Title = 'Relatório gerado'; Detail = $h.Name } }
    foreach ($h in (Get-ChildItem 'C:\Logs\WTS_Backup\Backup_*.json' -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 3)) { $acts += New-Object psobject -Property @{ When = $h.LastWriteTime; Kind = 'opt'; Title = 'Ajustes aplicados'; Detail = 'Backup salvo para desfazer' } }
    $o.Acts = @($acts | Sort-Object When -Descending | Select-Object -First 5)
} catch { $o.Error = $_.Exception.Message }
$o
'@

$script:Dash = $null
$script:DashTask = $null
$script:LiveRows = New-Object System.Collections.ArrayList   # leituras desta janela (grafico "Ao vivo")
function Start-DashRefresh {
    if ($script:DashTask) { return }
    $ps = [powershell]::Create()
    [void]$ps.AddScript($DashScript)
    $script:DashTask = @{ PS = $ps; Handle = $ps.BeginInvoke() }
}

# Historico do grafico do Painel: lido e resumido fora da thread da janela (o CSV pode ter 30 mil linhas)
$HistScript = @'
param([string]$File, [string]$CfgFile)
$inv = [Globalization.CultureInfo]::InvariantCulture
$o = @{ Series = @{}; Limits = @{ CPU = 90; RAM = 92; Commit = 90; DiscoLivrePct = 15; LatenciaMs = 25 }; Notas = @() }
try {
    if (Test-Path -LiteralPath $CfgFile) {
        $al = (Get-Content -LiteralPath $CfgFile -Raw | ConvertFrom-Json).Alertas
        foreach ($p in @(@('CPU', 'CpuMaxPct'), @('RAM', 'RamMaxPct'), @('Commit', 'CommitMaxPct'), @('DiscoLivrePct', 'DiscoLivreMinPct'), @('LatenciaMs', 'LatenciaDiscoMaxMs'), @('Sessoes', 'SessoesMax'))) {
            if ($al -and $al.($p[1])) { $o.Limits[$p[0]] = [double]$al.($p[1]) }
        }
    }
} catch { }
try {
    if (-not (Test-Path -LiteralPath $File)) { return $o }
    $fs = New-Object System.IO.FileStream($File, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::ReadWrite)
    $sr = New-Object System.IO.StreamReader($fs, [Text.Encoding]::UTF8)
    $names = @($sr.ReadLine().Split(';'))
    $now = Get-Date
    $cut = $now.AddDays(-30).ToString('yyyy-MM-dd HH:mm')
    $want = 'CPU', 'RAM', 'Commit', 'DiscoLivrePct', 'LatenciaMs', 'Sessoes', 'Nota'
    $idx = @{}; foreach ($n in $want) { $idx[$n] = [Array]::IndexOf($names, $n) }
    $ranges = @{ d1 = 1.0; d7 = 7.0; d30 = 30.0 }
    $acc = @{}; foreach ($rk in $ranges.Keys) { $acc[$rk] = @{}; foreach ($n in $want) { $acc[$rk][$n] = @{ B = New-Object 'System.Collections.Generic.SortedDictionary[int,double[]]'; Min = $null; Max = $null; Last = $null } } }
    $nt = New-Object System.Collections.ArrayList
    while ($null -ne ($line = $sr.ReadLine())) {
        if ($line.Length -lt 16 -or [string]::CompareOrdinal($line, 0, $cut, 0, 16) -lt 0) { continue }
        $c = $line.Split(';')
        $d = [datetime]::MinValue
        if (-not [datetime]::TryParseExact($c[0], 'yyyy-MM-dd HH:mm', $inv, 'None', [ref]$d)) { continue }
        $age = ($now - $d).TotalDays
        foreach ($n in $want) {
            $i = $idx[$n]; $v = 0.0
            if ($i -lt 0 -or $i -ge $c.Length -or -not [double]::TryParse($c[$i], [Globalization.NumberStyles]::Float, $inv, [ref]$v)) { continue }
            if ($n -eq 'Nota') { [void]$nt.Add(@($d, $v)) }
            foreach ($rk in $ranges.Keys) {
                $len = $ranges[$rk]
                if ($age -gt $len) { continue }
                $a = $acc[$rk][$n]
                if ($null -eq $a.Min -or $v -lt $a.Min) { $a.Min = $v }
                if ($null -eq $a.Max -or $v -gt $a.Max) { $a.Max = $v }
                $a.Last = $v
                # ate 168 faixas de tempo por periodo; cada ponto e a media da faixa
                $k = [int][Math]::Floor(($len - $age) / $len * 168)
                $x = [double]$d.Ticks
                if ($a.B.ContainsKey($k)) { $q = $a.B[$k]; $q[0] += $v; $q[1] += 1; $q[2] = $x } else { $a.B[$k] = [double[]]@($v, 1, $x) }
            }
        }
    }
    foreach ($rk in $ranges.Keys) {
        $o.Series[$rk] = @{}
        foreach ($n in $want) {
            $a = $acc[$rk][$n]
            $o.Series[$rk][$n] = @{ X = [double[]]@($a.B.Values | ForEach-Object { $_[2] }); Y = [double[]]@($a.B.Values | ForEach-Object { $_[0] / $_[1] }); Min = $a.Min; Max = $a.Max; Last = $a.Last }
        }
    }
    $o.Notas = $nt.ToArray()
} catch { $o.Error = $_.Exception.Message } finally { if ($sr) { $sr.Dispose() } elseif ($fs) { $fs.Dispose() } }
$o
'@
$script:Hist = $null
$script:HistTask = $null
$script:LastHistStart = [datetime]::MinValue
function Start-HistRefresh {
    if ($script:HistTask) { return }
    $script:LastHistStart = Get-Date
    $ps = [powershell]::Create()
    [void]$ps.AddScript($HistScript)
    [void]$ps.AddParameters(@{ File = $HistoryFile; CfgFile = (Join-Path $env:ProgramData 'WTS_Suite\WTS_Suite.config.json') })
    $script:HistTask = @{ PS = $ps; Handle = $ps.BeginInvoke() }
}

# ------------------------------------------------------------------------------
# Paginas
# ------------------------------------------------------------------------------
$Pages = [ordered]@{}
$DashUi = @{}

# Indicadores do grafico: rotulo, unidade, campo da leitura ao vivo, texto do limite
$ChartMetrics = [ordered]@{
    RAM           = @('Memória em uso', '%', 'RamPct', 'Limite')
    CPU           = @('Processador', '%', 'CPU', 'Limite')
    Commit        = @('Memória virtual', '%', 'Commit', 'Limite')
    DiscoLivrePct = @('Disco livre', '%', 'DiskPct', 'Mínimo')
    LatenciaMs    = @('Latência do disco', ' ms', 'DiskLat', 'Limite')
    Sessoes       = @('Sessões RDP', '', 'SessTotal', 'Limite')
    Nota          = @('Nota de saúde', '', '', 'Nível bom')
}
$script:ChartMetric = 'RAM'
$script:ChartRange = 'live'
$script:ChartPicked = $false
$script:ChartDraw = $null

# ---------- PAINEL ----------
function New-Kpi {
    param([string]$Key, [string]$Title, [string]$Icon, [string]$Level, [bool]$First)
    $b = New-Object System.Windows.Controls.Border
    $b.BorderBrush = Get-Brush $Pal.Border; $b.BorderThickness = $(if ($First) { '0' } else { '1,0,0,0' })
    $b.Padding = $(if ($First) { '0,0,10,0' } else { '18,0,10,0' })
    $sp = New-Object System.Windows.Controls.StackPanel
    $b.Child = $sp
    $hd = New-Object System.Windows.Controls.StackPanel
    $hd.Orientation = 'Horizontal'
    $tile = New-Object System.Windows.Controls.Border
    $tile.Width = 28; $tile.Height = 28; $tile.CornerRadius = '8'; $tile.Margin = '0,0,10,0'
    [void]$hd.Children.Add($tile)
    $tt = New-TB $Title 13 $Pal.TextDim
    $tt.VerticalAlignment = 'Center'
    [void]$hd.Children.Add($tt)
    [void]$sp.Children.Add($hd)
    $v = New-TB '--' 26 $Pal.TextStrong -Bold -Margin '0,7,0,0'
    $s = New-TB '' 12 $Pal.TextDim -Margin '0,3,0,0'
    [void]$sp.Children.Add($v); [void]$sp.Children.Add($s)
    $DashUi["kpi_$Key"] = @{ Value = $v; Sub = $s; Tile = $tile; Icon = $Icon }
    Set-Kpi $Key '--' 'coletando...' $Level
    return $b
}

function Set-Kpi {
    param([string]$Key, [string]$Value, [string]$Sub, [string]$Level)
    $q = $DashUi["kpi_$Key"]; if (-not $q) { return }
    $q.Value.Text = $Value; $q.Sub.Text = $Sub
    if ($q.Level -ne $Level) {
        $fg = $Pal.Info; $bgc = $Pal.InfoSoft
        switch ($Level) { 'crit' { $fg = $Pal.Crit; $bgc = $Pal.CritSoft } 'warn' { $fg = $Pal.Warn; $bgc = $Pal.WarnSoft } 'ok' { $fg = $Pal.Ok; $bgc = $Pal.OkSoft } }
        $q.Tile.Background = Get-Brush $bgc
        $q.Tile.Child = New-Icon $q.Icon 16 $fg
        $q.Level = $Level
    }
}

function New-Meter {
    param([string]$Key, [string]$Title)
    $sp = New-Object System.Windows.Controls.StackPanel
    $sp.Margin = '0,0,0,12'
    $hd = New-Object System.Windows.Controls.DockPanel
    $v = New-TB '--' 12.5 $Pal.TextStrong -Bold
    [System.Windows.Controls.DockPanel]::SetDock($v, 'Right')
    [void]$hd.Children.Add($v)
    [void]$hd.Children.Add((New-TB $Title 12.5 $Pal.TextDim))
    [void]$sp.Children.Add($hd)
    $g = New-Object System.Windows.Controls.Grid
    $g.Height = 6; $g.Margin = '0,6,0,0'
    $fill = New-ColDef '0*'; $rest = New-ColDef '100*'
    [void]$g.ColumnDefinitions.Add($fill); [void]$g.ColumnDefinitions.Add($rest)
    $tr = New-Object System.Windows.Controls.Border
    $tr.Background = Get-Brush $Pal.Track; $tr.CornerRadius = '3'
    [System.Windows.Controls.Grid]::SetColumnSpan($tr, 2)
    $fl = New-Object System.Windows.Controls.Border
    $fl.Background = Get-Brush $Pal.InfoFill; $fl.CornerRadius = '3'
    [void]$g.Children.Add($tr); [void]$g.Children.Add($fl)
    [void]$sp.Children.Add($g)
    $DashUi["bar_$Key"] = @{ Value = $v; Fill = $fill; Rest = $rest; Bar = $fl; Box = $sp }
    return $sp
}

function Set-Meter {
    param([string]$Key, $Pct, [double]$WarnAt, [double]$CritAt)
    $q = $DashUi["bar_$Key"]; if (-not $q) { return }
    if ($null -eq $Pct) { $q.Value.Text = 'n/d'; $Pct = 0 } else { $q.Value.Text = "$Pct%" }
    $n = [Math]::Max(0, [Math]::Min(100, [double]$Pct))
    $q.Fill.Width = New-Object System.Windows.GridLength($n, [System.Windows.GridUnitType]::Star)
    $q.Rest.Width = New-Object System.Windows.GridLength((100 - $n), [System.Windows.GridUnitType]::Star)
    $q.Bar.Background = Get-Brush $(if ($n -gt $CritAt) { $Pal.CritFill } elseif ($n -gt $WarnAt) { $Pal.WarnFill } else { $Pal.InfoFill })
}

function New-ListRow {
    # Linha titulo + detalhe a esquerda e valor a direita, com divisoria opcional
    param([string]$Title, [string]$Sub, [string]$Right, [bool]$Line, [string]$RightColor = '')
    $b = New-Object System.Windows.Controls.Border
    $b.Padding = '14,9,14,10'; $b.BorderBrush = Get-Brush $Pal.Border
    if ($Line) { $b.BorderThickness = '0,1,0,0' }
    $dp = New-Object System.Windows.Controls.DockPanel
    $b.Child = $dp
    $r = New-TB $Right 12 $(if ($RightColor) { $RightColor } else { $Pal.TextDim }) -Bold:([bool]$RightColor) -Margin '8,0,0,0'
    $r.VerticalAlignment = 'Center'; $r.MaxWidth = 130; $r.TextAlignment = 'Right'
    [System.Windows.Controls.DockPanel]::SetDock($r, 'Right')
    [void]$dp.Children.Add($r)
    $sp = New-Object System.Windows.Controls.StackPanel
    $sp.VerticalAlignment = 'Center'
    $tt = New-TB $Title 13 $Pal.TextStrong -Bold
    $tt.TextWrapping = 'NoWrap'; $tt.TextTrimming = 'CharacterEllipsis'
    [void]$sp.Children.Add($tt)
    if ($Sub) { [void]$sp.Children.Add((New-TB $Sub 11.5 $Pal.TextDim -Margin '0,1,0,0')) }
    [void]$dp.Children.Add($sp)
    return $b
}

function Build-PageDashboard {
    $root = New-Object System.Windows.Controls.Grid
    $root.Margin = '0,0,8,0'
    $cMain = New-ColDef '*'; $cSide = New-ColDef '290'
    [void]$root.ColumnDefinitions.Add($cMain); [void]$root.ColumnDefinitions.Add($cSide)
    foreach ($i in 1, 2) { $rd = New-Object System.Windows.Controls.RowDefinition; $rd.Height = 'Auto'; [void]$root.RowDefinitions.Add($rd) }
    $main = New-Object System.Windows.Controls.StackPanel
    $sideBox = New-Object System.Windows.Controls.Border
    $sideBox.BorderBrush = Get-Brush $Pal.Border; $sideBox.BorderThickness = '1,0,0,0'; $sideBox.Margin = '18,0,0,0'; $sideBox.Padding = '18,0,0,0'
    $side = New-Object System.Windows.Controls.StackPanel
    $sideBox.Child = $side
    [System.Windows.Controls.Grid]::SetColumn($sideBox, 1)
    [void]$root.Children.Add($main); [void]$root.Children.Add($sideBox)
    $DashUi.SideBox = $sideBox; $DashUi.SideCol = $cSide; $DashUi.Stacked = $false
    # Janela estreita (RDP em tela pequena): a coluna da direita desce para baixo do conteudo
    $root.Add_SizeChanged({
        param($s, $e)
        $st = ($e.NewSize.Width -lt 900)
        if ($DashUi.MidCol) { $DashUi.MidCol.Width = $(if ($e.NewSize.Width -lt 780) { '236' } else { '290' }) }
        if ($st -eq $DashUi.Stacked) { return }
        $DashUi.Stacked = $st
        if ($st) {
            $DashUi.SideCol.Width = '0'; $DashUi.SideBox.Margin = '0'; $DashUi.SideBox.Padding = '0'; $DashUi.SideBox.BorderThickness = '0'
            [System.Windows.Controls.Grid]::SetColumn($DashUi.SideBox, 0); [System.Windows.Controls.Grid]::SetRow($DashUi.SideBox, 1)
        } else {
            $DashUi.SideCol.Width = '290'; $DashUi.SideBox.Margin = '18,0,0,0'; $DashUi.SideBox.Padding = '18,0,0,0'; $DashUi.SideBox.BorderThickness = '1,0,0,0'
            [System.Windows.Controls.Grid]::SetColumn($DashUi.SideBox, 1); [System.Windows.Controls.Grid]::SetRow($DashUi.SideBox, 0)
        }
    })

    # Aviso de versao nova
    $script:UpdBanner = New-Object System.Windows.Controls.Border
    $script:UpdBanner.Background = Get-Brush $Pal.AccentSoft; $script:UpdBanner.BorderBrush = Get-Brush $Pal.Accent; $script:UpdBanner.BorderThickness = '1'
    $script:UpdBanner.CornerRadius = '10'; $script:UpdBanner.Padding = '14,8'; $script:UpdBanner.Margin = '0,0,0,14'; $script:UpdBanner.Visibility = 'Collapsed'
    $ub = New-Object System.Windows.Controls.DockPanel
    $ubBtn = New-ActionButton 'Atualizar' 'upd_apply' 'Primary'
    $ubBtn.Margin = '0'
    [System.Windows.Controls.DockPanel]::SetDock($ubBtn, 'Right')
    [void]$ub.Children.Add($ubBtn)
    $script:UpdText = New-TB '' 13 $Pal.TextStrong
    $script:UpdText.VerticalAlignment = 'Center'
    [void]$ub.Children.Add($script:UpdText)
    $script:UpdBanner.Child = $ub
    [void]$main.Children.Add($script:UpdBanner)

    # 1) Saude do servidor
    $f = New-Frame 'Saúde do servidor' '18,16,8,16'
    $DashUi.HealthPill = New-Object System.Windows.Controls.ContentControl
    $DashUi.HealthPill.Margin = '10,0,0,0'; $DashUi.HealthPill.VerticalAlignment = 'Center'; $DashUi.HealthPill.Focusable = $false
    $DashUi.HealthWhen = New-TB '' 12.5 $Pal.TextDim -Margin '10,0,0,0'
    $DashUi.HealthWhen.VerticalAlignment = 'Center'
    [void]$f.Left.Children.Add($DashUi.HealthPill); [void]$f.Left.Children.Add($DashUi.HealthWhen)
    $b1 = New-ActionButton '' 'client_report' 'Act' 'Roda o diagnóstico e gera o relatório para o cliente (não altera nada)'
    $b1.Content = New-IconText 'download' 'Relatório'
    $b2 = New-ActionButton 'Diagnóstico completo' 'diag_full' 'Act' 'Atualiza a nota de saúde. Só leitura.'
    $b3 = New-ActionButton '' 'smart_run' 'Primary' 'Análise inteligente: encontra problemas e sugere correções. Só leitura.'
    $b3.Content = New-IconText 'refresh' 'Analisar agora'
    foreach ($x in $b1, $b2, $b3) { $x.Margin = '8,0,0,0'; $x.MinHeight = 30; $x.Padding = '12,0'; [void]$f.Right.Children.Add($x) }
    $kg = New-Object System.Windows.Controls.Primitives.UniformGrid
    $kg.Columns = 4
    [void]$kg.Children.Add((New-Kpi 'nota' 'Nota de saúde' 'target' 'info' $true))
    [void]$kg.Children.Add((New-Kpi 'crit' 'Críticos' 'warn' 'crit' $false))
    [void]$kg.Children.Add((New-Kpi 'alert' 'Alertas' 'bell' 'warn' $false))
    [void]$kg.Children.Add((New-Kpi 'sess' 'Sessões RDP' 'users' 'info' $false))
    [void]$f.Panel.Children.Add($kg)
    [void]$main.Children.Add($f.Border)

    # 2) Grafico + rosca
    $mid = New-Object System.Windows.Controls.Grid
    [void]$mid.ColumnDefinitions.Add((New-ColDef '*')); [void]$mid.ColumnDefinitions.Add((New-ColDef '16')); $DashUi.MidCol = New-ColDef '290'; [void]$mid.ColumnDefinitions.Add($DashUi.MidCol)
    $fc = New-Frame 'Uso no tempo' '16,12,16,10'
    $DashUi.ChartCombo = New-Object System.Windows.Controls.ComboBox
    $DashUi.ChartCombo.Width = 142; $DashUi.ChartCombo.Height = 28; $DashUi.ChartCombo.Margin = '0,0,8,0'; $DashUi.ChartCombo.FontSize = 12
    foreach ($k in $ChartMetrics.Keys) { [void]$DashUi.ChartCombo.Items.Add($ChartMetrics[$k][0]) }
    $DashUi.ChartCombo.SelectedIndex = 0
    $DashUi.ChartCombo.Add_SelectionChanged({
        $script:ChartMetric = @($ChartMetrics.Keys)[$DashUi.ChartCombo.SelectedIndex]
        if ($script:ChartMetric -eq 'Nota' -and $script:ChartRange -eq 'live') { $DashUi.ChartSeg.Map['d30'].IsChecked = $true; $script:ChartRange = 'd30' }
        Update-DashChart
    })
    [void]$fc.Right.Children.Add($DashUi.ChartCombo)
    $DashUi.ChartSeg = New-SegBar @(@('live', 'Ao vivo'), @('d1', '24 h'), @('d7', '7 dias'), @('d30', '30 dias')) 'dashRange' $script:ChartRange 'Set-ChartRange'
    [void]$fc.Right.Children.Add($DashUi.ChartSeg.Border)
    $st = New-Object System.Windows.Controls.Primitives.UniformGrid
    $st.Columns = 3; $st.Margin = '0,0,0,10'
    $first = $true
    foreach ($k in @(@('now', 'Agora'), @('min', 'Mais baixa'), @('max', 'Mais alta'))) {
        $bx = New-Object System.Windows.Controls.Border
        $bx.BorderBrush = Get-Brush $Pal.Border; $bx.BorderThickness = $(if ($first) { '0' } else { '1,0,0,0' }); $bx.Padding = $(if ($first) { '0' } else { '14,0,0,0' })
        $sx = New-Object System.Windows.Controls.StackPanel
        [void]$sx.Children.Add((New-TB $k[1] 12 $Pal.TextDim))
        $DashUi["st_$($k[0])"] = New-TB '--' 17 $Pal.TextStrong -Bold -Margin '0,1,0,0'
        [void]$sx.Children.Add($DashUi["st_$($k[0])"])
        $bx.Child = $sx
        [void]$st.Children.Add($bx)
        $first = $false
    }
    [void]$fc.Panel.Children.Add($st)
    $lgBox = New-Object System.Windows.Controls.Border
    $lgBox.BorderBrush = Get-Brush $Pal.Border; $lgBox.BorderThickness = '0,1,0,0'; $lgBox.Padding = '0,8,0,2'
    $lgd = New-Object System.Windows.Controls.StackPanel
    $lgd.Orientation = 'Horizontal'; $lgd.HorizontalAlignment = 'Right'
    foreach ($k in 'line', 'limit') {
        $ln = New-Object System.Windows.Shapes.Line
        $ln.X1 = 0; $ln.X2 = 16; $ln.Y1 = 1; $ln.Y2 = 1; $ln.StrokeThickness = 2; $ln.VerticalAlignment = 'Center'; $ln.Margin = '14,0,6,0'
        $ln.Stroke = Get-Brush $(if ($k -eq 'line') { $Pal.Accent } else { $Pal.TextDim })
        if ($k -eq 'limit') { $ln.StrokeThickness = 1.4; $ln.StrokeDashArray = [System.Windows.Media.DoubleCollection]::Parse('3 2') }
        $DashUi["lgl_$k"] = $ln
        $DashUi["lg_$k"] = New-TB '' 11.5 $Pal.TextDim
        [void]$lgd.Children.Add($ln); [void]$lgd.Children.Add($DashUi["lg_$k"])
    }
    $lgBox.Child = $lgd
    [void]$fc.Panel.Children.Add($lgBox)
    $DashUi.Chart = New-Object System.Windows.Controls.Canvas
    $DashUi.Chart.Height = 258; $DashUi.Chart.Background = [System.Windows.Media.Brushes]::Transparent; $DashUi.Chart.ClipToBounds = $true
    $DashUi.Chart.Add_SizeChanged({ Update-DashChart })
    $DashUi.Chart.Add_MouseMove({ param($s, $e) Show-ChartTip $e.GetPosition($s).X })
    $DashUi.Chart.Add_MouseLeave({ Hide-ChartTip })
    [void]$fc.Panel.Children.Add($DashUi.Chart)
    [void]$mid.Children.Add($fc.Border)

    $fd = New-Frame 'Sugestões por gravidade' '0,16,0,10'
    $DashUi.Donut = New-Object System.Windows.Controls.Canvas
    $DashUi.Donut.Width = 156; $DashUi.Donut.Height = 156; $DashUi.Donut.HorizontalAlignment = 'Center'; $DashUi.Donut.Margin = '0,2,0,16'
    [void]$fd.Panel.Children.Add($DashUi.Donut)
    $lb = New-Object System.Windows.Controls.Border
    $lb.BorderBrush = Get-Brush $Pal.Border; $lb.BorderThickness = '0,1,0,0'; $lb.Padding = '14,10,14,2'
    $DashUi.DonutList = New-Object System.Windows.Controls.StackPanel
    $lb.Child = $DashUi.DonutList
    [void]$fd.Panel.Children.Add($lb)
    $DashUi.CallBox = New-Object System.Windows.Controls.Border
    $DashUi.CallBox.CornerRadius = '9'; $DashUi.CallBox.Padding = '12,7,8,7'; $DashUi.CallBox.Margin = '10,6,10,0'
    [void]$fd.Panel.Children.Add($DashUi.CallBox)
    [System.Windows.Controls.Grid]::SetColumn($fd.Border, 2)
    [void]$mid.Children.Add($fd.Border)
    [void]$main.Children.Add($mid)

    # 3) Tabela de sugestoes
    $ft = New-Frame 'Sugestões da análise' '0'
    $DashUi.SugFrame = $ft
    [void]$main.Children.Add($ft.Border)

    # 4) Acoes rapidas (as que nao estao no topo)
    $fa = New-Frame 'Ações rápidas' '16,14,8,6'
    $row = New-Row
    [void]$row.Children.Add((New-ActionButton 'Simular otimização (perfil Padrão)' 'opt_sim_padrao' 'Act' 'Mostra o que mudaria. Não altera nada.'))
    [void]$row.Children.Add((New-ActionButton 'É seguro reiniciar?' 'boot_risk'))
    [void]$row.Children.Add((New-ActionButton 'Gerar pacote para suporte' 'support'))
    [void]$fa.Panel.Children.Add($row)
    [void]$main.Children.Add($fa.Border)

    # Coluna da direita
    $fm = New-Frame 'Saúde da máquina' '16,14,16,12'
    [void]$fm.Right.Children.Add((New-LinkButton 'Histórico' { Show-Page 'health' }))
    [void]$fm.Panel.Children.Add((New-Meter 'cpu' 'CPU em uso'))
    [void]$fm.Panel.Children.Add((New-Meter 'ram' 'Memória em uso'))
    [void]$fm.Panel.Children.Add((New-Meter 'commit' 'Memória virtual em uso'))
    [void]$fm.Panel.Children.Add((New-Meter 'disk' "Disco $env:SystemDrive em uso"))
    $DashUi['bar_commit'].Box.ToolTip = 'Acima de 90% os programas começam a falhar'
    $DashUi.MachineInfo = New-TB 'Coletando...' 12 $Pal.TextDim
    [void]$fm.Panel.Children.Add($DashUi.MachineInfo)
    [void]$side.Children.Add($fm.Border)

    $fs = New-Frame 'Situação' '0'
    $DashUi.SitList = $fs.Panel
    [void]$side.Children.Add($fs.Border)

    $fe = New-Frame 'Últimas atividades' '14,14,14,4'
    [void]$fe.Right.Children.Add((New-LinkButton 'Ver logs' { Start-Process explorer.exe $LogRoot }))
    $DashUi.ActList = $fe.Panel
    [void]$side.Children.Add($fe.Border)

    $fu = New-Frame 'Sessões por memória' '0'
    [void]$fu.Right.Children.Add((New-LinkButton 'Ver sessões' { Show-Page 'sess' }))
    $DashUi.UserList = $fu.Panel
    [void]$side.Children.Add($fu.Border)
    $DashUi.Ready = $true
    return $root
}

function Set-ChartRange { param([string]$Key) $script:ChartRange = $Key; $script:ChartPicked = $true; Update-DashChart }

function Get-ChartSeries {
    $m = $script:ChartMetric
    if ($script:ChartRange -ne 'live') {
        if ($script:Hist -and $script:Hist.Series[$script:ChartRange]) { return $script:Hist.Series[$script:ChartRange][$m] }
        return $null
    }
    $fld = $ChartMetrics[$m][2]
    if (-not $fld) { return $null }
    $xs = New-Object 'System.Collections.Generic.List[double]'; $ys = New-Object 'System.Collections.Generic.List[double]'
    foreach ($q in $script:LiveRows) { if ($null -ne $q[$fld]) { $xs.Add([double]$q.When.Ticks); $ys.Add([double]$q[$fld]) } }
    if ($ys.Count -eq 0) { return $null }
    $mm = $ys | Measure-Object -Minimum -Maximum
    return @{ X = $xs.ToArray(); Y = $ys.ToArray(); Min = $mm.Minimum; Max = $mm.Maximum; Last = $ys[$ys.Count - 1] }
}

function Add-CanvasText {
    param($Canvas, [string]$Text, [double]$Left, [double]$Top, [double]$Width = 0, [string]$Align = 'Left')
    $lb = New-TB $Text 11 $Pal.TextDim
    $lb.TextWrapping = 'NoWrap'
    if ($Width -gt 0) { $lb.Width = $Width; $lb.TextAlignment = $Align }
    [System.Windows.Controls.Canvas]::SetLeft($lb, $Left); [System.Windows.Controls.Canvas]::SetTop($lb, $Top)
    [void]$Canvas.Children.Add($lb)
}

function Update-DashChart {
    if (-not $DashUi.Ready) { return }
    $cv = $DashUi.Chart
    $cv.Children.Clear(); $script:ChartDraw = $null
    $wid = $cv.ActualWidth; $hei = $cv.Height
    if ($wid -lt 120) { return }
    $meta = $ChartMetrics[$script:ChartMetric]; $unit = $meta[1]
    $lim = if ($script:ChartMetric -eq 'Nota') { 75 } elseif ($script:Hist) { $script:Hist.Limits[$script:ChartMetric] } else { $null }
    $DashUi.lg_line.Text = $meta[0]
    $DashUi.lg_limit.Text = if ($lim) { "$($meta[3]) ($(Format-Num $lim)$unit)" } else { '' }
    $DashUi.lgl_limit.Visibility = if ($lim) { 'Visible' } else { 'Collapsed' }
    $ser = Get-ChartSeries
    foreach ($k in @(@('now', 'Last'), @('min', 'Min'), @('max', 'Max'))) {
        $DashUi["st_$($k[0])"].Text = if ($ser -and $null -ne $ser[$k[1]]) { "$(Format-Num $ser[$k[1]])$unit" } else { '--' }
    }
    $padL = 34.0; $padT = 10.0; $padB = 24.0; $padR = 8.0
    $pw = $wid - $padL - $padR; $ph = $hei - $padT - $padB
    $top = 100.0
    if ($unit -ne '%' -and $script:ChartMetric -ne 'Nota') {
        $top = 4.0
        foreach ($cand in @($(if ($ser -and $null -ne $ser.Max) { $ser.Max } else { 0 }), $(if ($lim) { $lim } else { 0 }))) { $top = [Math]::Max($top, [Math]::Ceiling([double]$cand * 1.15 / 4) * 4) }
    }
    foreach ($q in 0, 0.25, 0.5, 0.75, 1) {
        $y = $padT + $ph - $q * $ph
        $ln = New-Object System.Windows.Shapes.Line
        $ln.X1 = $padL; $ln.X2 = $wid - $padR; $ln.Y1 = $y; $ln.Y2 = $y; $ln.Stroke = Get-Brush $Pal.BorderSoft; $ln.StrokeThickness = 1
        [void]$cv.Children.Add($ln)
        Add-CanvasText $cv ([string][Math]::Round($top * $q)) 0 ($y - 8)
    }
    if (-not $ser -or @($ser.Y).Count -lt 2) {
        $msg = if ($script:ChartRange -eq 'live') { if ($script:ChartMetric -eq 'Nota') { 'A nota de saúde só aparece em 24 h, 7 ou 30 dias.' } else { 'Coletando: o gráfico aparece a partir da segunda leitura (15 s).' } } else { 'Sem histórico neste período. Ligue a tarefa de alertas em Configurações para registrar a cada poucos minutos.' }
        $tb = New-TB $msg 12.5 $Pal.TextDim
        $tb.Width = [Math]::Min(340, $pw - 20); $tb.TextAlignment = 'Center'; $tb.Background = Get-Brush $Pal.Surface; $tb.Padding = '8,6'
        [System.Windows.Controls.Canvas]::SetLeft($tb, $padL + ($pw - $tb.Width) / 2); [System.Windows.Controls.Canvas]::SetTop($tb, $padT + $ph / 2 - 22)
        [void]$cv.Children.Add($tb)
        return
    }
    $x0 = [double]$ser.X[0]; $cnt = @($ser.X).Count; $span = [Math]::Max(1.0, [double]$ser.X[$cnt - 1] - $x0)
    $pts = New-Object System.Windows.Media.PointCollection
    for ($i = 0; $i -lt $cnt; $i++) {
        $pts.Add((New-Object System.Windows.Point(($padL + ([double]$ser.X[$i] - $x0) / $span * $pw), ($padT + $ph - [Math]::Min(1.0, [double]$ser.Y[$i] / $top) * $ph))))
    }
    $ar = New-Object System.Windows.Shapes.Polygon
    $ap = $pts.Clone()
    $ap.Add((New-Object System.Windows.Point(($padL + $pw), ($padT + $ph)))); $ap.Add((New-Object System.Windows.Point($padL, ($padT + $ph))))
    $ar.Points = $ap; $ar.Fill = Get-Brush $Pal.Area; $ar.Opacity = 0.75
    [void]$cv.Children.Add($ar)
    if ($lim) {
        $y = $padT + $ph - [Math]::Min(1.0, [double]$lim / $top) * $ph
        $ln = New-Object System.Windows.Shapes.Line
        $ln.X1 = $padL; $ln.X2 = $padL + $pw; $ln.Y1 = $y; $ln.Y2 = $y; $ln.Stroke = Get-Brush $Pal.TextDim; $ln.StrokeThickness = 1.3
        $ln.StrokeDashArray = [System.Windows.Media.DoubleCollection]::Parse('4 3')
        [void]$cv.Children.Add($ln)
    }
    $pl = New-Object System.Windows.Shapes.Polyline
    $pl.Points = $pts; $pl.Stroke = Get-Brush $Pal.Accent; $pl.StrokeThickness = 2; $pl.StrokeLineJoin = 'Round'
    [void]$cv.Children.Add($pl)
    $fmt = if ($script:ChartRange -in 'live', 'd1') { 'HH:mm' } else { 'dd/MM' }
    $ticks = [Math]::Max(2, [Math]::Min(7, [int][Math]::Floor($pw / 78)))
    $prev = ''
    for ($i = 0; $i -lt $ticks; $i++) {
        $q = $i / ($ticks - 1)
        $lbl = (New-Object datetime ([long]($x0 + $span * $q))).ToString($fmt)
        if ($lbl -eq $prev) { continue }
        $prev = $lbl
        $al = if ($i -eq 0) { 'Left' } elseif ($i -eq $ticks - 1) { 'Right' } else { 'Center' }
        $lx = $padL + $q * $pw - $(if ($i -eq 0) { 0 } elseif ($i -eq $ticks - 1) { 60 } else { 30 })
        Add-CanvasText $cv $lbl $lx ($hei - 16) 60 $al
    }
    # Marcador e balao (aparecem com o mouse)
    $mk = New-Object System.Windows.Shapes.Ellipse
    $mk.Width = 10; $mk.Height = 10; $mk.Fill = Get-Brush $Pal.Surface; $mk.Stroke = Get-Brush $Pal.Accent; $mk.StrokeThickness = 2; $mk.Visibility = 'Hidden'
    [void]$cv.Children.Add($mk)
    $tip = New-Object System.Windows.Controls.Border
    $tip.Background = Get-Brush $Pal.Surface; $tip.BorderBrush = Get-Brush $Pal.Border; $tip.BorderThickness = '1'; $tip.CornerRadius = '8'; $tip.Padding = '10,6'; $tip.Width = 158; $tip.Visibility = 'Hidden'; $tip.IsHitTestVisible = $false
    $ts = New-Object System.Windows.Controls.StackPanel
    $t1 = New-TB '' 11.5 $Pal.TextStrong -Bold; $t2 = New-TB '' 11.5 $Pal.TextDim -Margin '0,1,0,0'
    [void]$ts.Children.Add($t1); [void]$ts.Children.Add($t2)
    $tip.Child = $ts
    [void]$cv.Children.Add($tip)
    $script:ChartDraw = @{ Pts = $pts; Ser = $ser; Mk = $mk; Tip = $tip; T1 = $t1; T2 = $t2; Name = $meta[0]; Unit = $unit; Wid = $wid }
}

function Show-ChartTip {
    param([double]$MouseX)
    $q = $script:ChartDraw; if (-not $q) { return }
    $best = 0; $bd = [double]::MaxValue
    for ($i = 0; $i -lt $q.Pts.Count; $i++) { $dd = [Math]::Abs($q.Pts[$i].X - $MouseX); if ($dd -lt $bd) { $bd = $dd; $best = $i } }
    $p = $q.Pts[$best]
    [System.Windows.Controls.Canvas]::SetLeft($q.Mk, $p.X - 5); [System.Windows.Controls.Canvas]::SetTop($q.Mk, $p.Y - 5)
    $q.T1.Text = (New-Object datetime ([long]$q.Ser.X[$best])).ToString("dd/MM 'às' HH:mm")
    $q.T2.Text = "$($q.Name): $(Format-Num $q.Ser.Y[$best])$($q.Unit)"
    $lx = $p.X + 12; if ($lx + 160 -gt $q.Wid) { $lx = $p.X - 170 }
    $ly = $p.Y + 10; if ($ly -gt 160) { $ly = $p.Y - 56 }
    [System.Windows.Controls.Canvas]::SetLeft($q.Tip, [Math]::Max(0, $lx)); [System.Windows.Controls.Canvas]::SetTop($q.Tip, [Math]::Max(0, $ly))
    $q.Mk.Visibility = 'Visible'; $q.Tip.Visibility = 'Visible'
}
function Hide-ChartTip { if ($script:ChartDraw) { $script:ChartDraw.Mk.Visibility = 'Hidden'; $script:ChartDraw.Tip.Visibility = 'Hidden' } }

# ---------- Rosca e tabela de sugestoes (ultima analise inteligente) ----------
$SevInfo = [ordered]@{ Critico = @('Críticas', 'Crítica', 'crit', 'CritFill'); Alto = @('Altas', 'Alta', 'warn', 'WarnFill'); Medio = @('Médias', 'Média', 'info', 'InfoFill'); Baixo = @('Baixas', 'Baixa', 'neutral', 'LowFill') }
$script:SugFilter = 'all'
function Set-SugFilter { param([string]$Key) $script:SugFilter = $Key; Update-DashTable }

function Get-ArcGeometry {
    # Fatia da rosca de $A0 a $A1 (0 a 1, sentido horario a partir do topo)
    param([double]$A0, [double]$A1, [double]$Ctr, [double]$Rad)
    $p0 = $A0 * 2 * [Math]::PI; $p1 = $A1 * 2 * [Math]::PI
    $inv = [Globalization.CultureInfo]::InvariantCulture
    $big = if (($A1 - $A0) -gt 0.5) { 1 } else { 0 }
    return [System.Windows.Media.Geometry]::Parse([string]::Format($inv, 'M{0:0.###},{1:0.###} A{2},{2} 0 {3} 1 {4:0.###},{5:0.###}',
        ($Ctr + $Rad * [Math]::Sin($p0)), ($Ctr - $Rad * [Math]::Cos($p0)), $Rad, $big, ($Ctr + $Rad * [Math]::Sin($p1)), ($Ctr - $Rad * [Math]::Cos($p1))))
}

function Get-OpenFindings { if (-not $script:SmartData) { return @() }; return @($script:SmartData.Sugestoes | Where-Object { $_ -and -not $_.Ignorada }) }

function Update-DashSmart {
    if (-not $script:SmartData -and (Test-Path -LiteralPath $SmartLastFile)) {
        try { $script:SmartData = Get-Content -LiteralPath $SmartLastFile -Raw -Encoding UTF8 | ConvertFrom-Json } catch { }
    }
    $open = @(Get-OpenFindings); $tot = $open.Count
    Set-NavBadge 'smart' $tot
    if (-not $DashUi.Ready) { return }
    $cv = $DashUi.Donut; $cv.Children.Clear()
    $cnt = @{}; foreach ($k in $SevInfo.Keys) { $cnt[$k] = @($open | Where-Object { $_.Severidade -eq $k }).Count }
    $parts = @($SevInfo.Keys | Where-Object { $cnt[$_] -gt 0 })
    if ($parts.Count -le 1) {
        $el = New-Object System.Windows.Shapes.Ellipse
        $el.Width = 152; $el.Height = 152; $el.StrokeThickness = 14
        $el.Stroke = Get-Brush $(if ($parts.Count -eq 1) { $Pal[$SevInfo[$parts[0]][3]] } elseif ($script:SmartData) { $Pal.OkFill } else { $Pal.Track })
        [System.Windows.Controls.Canvas]::SetLeft($el, 2); [System.Windows.Controls.Canvas]::SetTop($el, 2)
        [void]$cv.Children.Add($el)
    } else {
        $at = 0.0
        foreach ($k in $parts) {
            $len = $cnt[$k] / $tot
            $pt = New-Object System.Windows.Shapes.Path
            $pt.Data = Get-ArcGeometry ($at + 0.008) ($at + $len - 0.008) 78 69
            $pt.Stroke = Get-Brush $Pal[$SevInfo[$k][3]]; $pt.StrokeThickness = 14
            [void]$cv.Children.Add($pt)
            $at += $len
        }
    }
    $ct = New-Object System.Windows.Controls.StackPanel
    $ct.Width = 116
    $c1 = New-TB 'Em aberto' 12 $Pal.TextDim; $c1.TextAlignment = 'Center'
    $c2 = New-TB $(if ($script:SmartData) { "$tot" } else { '--' }) 25 $Pal.TextStrong -Bold; $c2.TextAlignment = 'Center'
    [void]$ct.Children.Add($c1); [void]$ct.Children.Add($c2)
    [System.Windows.Controls.Canvas]::SetLeft($ct, 20); [System.Windows.Controls.Canvas]::SetTop($ct, 50)
    [void]$cv.Children.Add($ct)

    $DashUi.DonutList.Children.Clear()
    foreach ($k in $SevInfo.Keys) {
        $g = New-Object System.Windows.Controls.Grid
        $g.Margin = '0,0,0,8'
        foreach ($w in '18', '*', 'Auto', '44') { [void]$g.ColumnDefinitions.Add((New-ColDef $w)) }
        $dot = New-Object System.Windows.Shapes.Ellipse
        $dot.Width = 9; $dot.Height = 9; $dot.HorizontalAlignment = 'Left'; $dot.VerticalAlignment = 'Center'; $dot.Fill = Get-Brush $Pal[$SevInfo[$k][3]]
        [void]$g.Children.Add($dot)
        $pct = if ($tot) { [Math]::Round($cnt[$k] / $tot * 100) } else { 0 }
        $col = 1
        foreach ($tb in (New-TB $SevInfo[$k][0] 12.5 $Pal.Text), (New-TB "$($cnt[$k])" 12.5 $Pal.TextStrong -Bold), (New-TB "$pct%" 12 $Pal.TextDim)) {
            if ($col -eq 3) { $tb.HorizontalAlignment = 'Right' }
            [System.Windows.Controls.Grid]::SetColumn($tb, $col); [void]$g.Children.Add($tb); $col++
        }
        [void]$DashUi.DonutList.Children.Add($g)
    }

    $crit = $cnt.Critico
    if (-not $script:SmartData) { $lv = 'Info'; $ic = 'info'; $tx = 'Ainda sem análise'; $lk = 'Analisar' }
    elseif ($crit -gt 0) { $lv = 'Crit'; $ic = 'warn'; $tx = $(if ($crit -eq 1) { '1 item crítico' } else { "$crit itens críticos" }); $lk = 'Corrigir' }
    elseif ($tot -gt 0) { $lv = 'Warn'; $ic = 'info'; $tx = $(if ($tot -eq 1) { '1 sugestão em aberto' } else { "$tot sugestões em aberto" }); $lk = 'Revisar' }
    else { $lv = 'Ok'; $ic = 'check'; $tx = 'Nada a corrigir'; $lk = 'Abrir' }
    $DashUi.CallBox.Background = Get-Brush $Pal["${lv}Soft"]
    $dp = New-Object System.Windows.Controls.DockPanel
    $go = New-LinkButton $lk { if ($script:SmartData) { Show-Page 'smart' } else { Invoke-ActionKey 'smart_run' } }
    $go.Foreground = Get-Brush $Pal[$lv]
    [System.Windows.Controls.DockPanel]::SetDock($go, 'Right')
    [void]$dp.Children.Add($go)
    $ii = New-Icon $ic 15 $Pal[$lv]; $ii.Margin = '0,0,9,0'
    [void]$dp.Children.Add($ii)
    $tb = New-TB $tx 12.5 $Pal.Text; $tb.VerticalAlignment = 'Center'
    [void]$dp.Children.Add($tb)
    $DashUi.CallBox.Child = $dp

    $rt = $DashUi.SugFrame.Right; $rt.Children.Clear()
    if ($tot -gt 0) {
        if ($script:SugFilter -ne 'all' -and -not $cnt[$script:SugFilter]) { $script:SugFilter = 'all' }
        $its = @(, @('all', "Todas $tot"))
        foreach ($k in $parts) { $its += , @($k, "$($SevInfo[$k][0]) $($cnt[$k])") }
        [void]$rt.Children.Add((New-SegBar $its 'dashSug' $script:SugFilter 'Set-SugFilter').Border)
    }
    Update-DashTable
}

function New-SugRow {
    param($Cells, [bool]$Head, $Finding)
    $b = New-Object System.Windows.Controls.Border
    $b.BorderBrush = Get-Brush $Pal.Border; $b.BorderThickness = $(if ($Head) { '0' } else { '0,1,0,0' })
    $b.Padding = $(if ($Head) { '14,9' } else { '14,9,14,10' })
    $g = New-Object System.Windows.Controls.Grid
    foreach ($w in '86', '112', '1.25*', '*') { [void]$g.ColumnDefinitions.Add((New-ColDef $w)) }
    for ($i = 0; $i -lt 4; $i++) {
        $el = $Cells[$i]
        if ($el -is [string]) { $el = New-TB $el 12 $Pal.TextDim; $el.VerticalAlignment = 'Center' }
        $el.Margin = '0,0,14,0'
        [System.Windows.Controls.Grid]::SetColumn($el, $i); [void]$g.Children.Add($el)
    }
    $b.Child = $g
    return $b
}

function Update-DashTable {
    $pn = $DashUi.SugFrame.Panel; $pn.Children.Clear()
    $open = @(Get-OpenFindings)
    if ($open.Count -eq 0) {
        $msg = if ($script:SmartData) { 'Nenhum problema em aberto na última análise.' } else { 'Clique em "Analisar agora". A análise só lê o servidor e leva de 1 a 3 minutos.' }
        [void]$pn.Children.Add((New-TB $msg 13 $Pal.TextDim -Margin '16,16,16,16'))
        return
    }
    [void]$pn.Children.Add((New-SugRow @('Gravidade', 'Categoria', 'Sugestão', 'Correção') $true))
    $rows = @($open | Where-Object { $script:SugFilter -eq 'all' -or $_.Severidade -eq $script:SugFilter })
    foreach ($f in ($rows | Select-Object -First 8)) {
        $si = $SevInfo[[string]$f.Severidade]
        $cat = New-TB ([string]$f.Categoria) 12.5 $Pal.Text; $cat.VerticalAlignment = 'Center'
        $sp = New-Object System.Windows.Controls.StackPanel
        [void]$sp.Children.Add((New-TB ([string]$f.Titulo) 13 $Pal.TextStrong -Bold)); [void]$sp.Children.Add((New-TB ([string]$f.Problema) 11.5 $Pal.TextDim -Margin '0,1,0,0'))
        [void]$pn.Children.Add((New-SugRow @((New-Pill $si[1] $si[2]), $cat, $sp, [string]$f.Correcao) $false))
    }
    $ft = New-Object System.Windows.Controls.Border
    $ft.BorderBrush = Get-Brush $Pal.Border; $ft.BorderThickness = '0,1,0,0'; $ft.Padding = '10,7'
    $more = $rows.Count - 8
    $lk = New-LinkButton $(if ($more -gt 0) { "Ver mais $more e aplicar correções" } else { 'Revisar e aplicar correções' }) { Show-Page 'smart' }
    $lk.HorizontalAlignment = 'Left'
    $ft.Child = $lk
    [void]$pn.Children.Add($ft)
}

function Get-Notices {
    param($D)
    $n = @()
    if (-not $D) { return $n }
    if ($D.Pending) { $n += , @('warn', 'Reinício pendente', "$($D.Pending). Programe fora do expediente.") }
    if ($D.DiskPct -lt 15) { $n += , @($(if ($D.DiskPct -lt 10) { 'crit' } else { 'warn' }), 'Disco do sistema cheio', "$(Format-Num $D.DiskFree) GB livres ($($D.DiskPct)%).") }
    if ($D.RamPct -gt 90) { $n += , @('crit', 'Memória no limite', "$($D.RamPct)% em uso.") }
    if ($null -ne $D.Commit -and $D.Commit -gt 90) { $n += , @('crit', 'Memória virtual no limite', "$($D.Commit)% em uso. Acima disso os programas começam a falhar.") }
    if ($D.SessDisc -gt 10) { $n += , @('warn', "$($D.SessDisc) sessões desconectadas", 'Ocupam memória. Veja a página Sessões.') }
    if ($D.UptimeDays -gt 35) { $n += , @('warn', "Ligado há $([Math]::Floor($D.UptimeDays)) dias", 'Um reinício programado libera memória presa.') }
    if ($script:UpdBanner -and $script:UpdBanner.Visibility -eq 'Visible') { $n += , @('info', 'Nova versão disponível', 'Use o botão Atualizar no Painel.') }
    return $n
}

function Update-Notices {
    $ns = @(Get-Notices $script:Dash)
    $UI.BellBadge.Visibility = if ($ns.Count) { 'Visible' } else { 'Collapsed' }
    $UI.TxtBell.Text = "$($ns.Count)"
    $UI.BellList.Children.Clear()
    [void]$UI.BellList.Children.Add((New-TB 'Avisos deste servidor' 13.5 $Pal.TextStrong -Bold -Margin '0,0,0,10'))
    if ($ns.Count -eq 0) { [void]$UI.BellList.Children.Add((New-TB $(if ($script:Dash) { 'Nenhum aviso no momento.' } else { 'Coletando...' }) 12.5 $Pal.TextDim -Margin '0,0,0,10')) }
    foreach ($q in $ns) {
        $dp = New-Object System.Windows.Controls.DockPanel
        $dp.Margin = '0,0,0,12'
        $cl = switch ($q[0]) { 'crit' { $Pal.Crit } 'warn' { $Pal.Warn } default { $Pal.Info } }
        $ic = New-Icon $(if ($q[0] -eq 'info') { 'info' } else { 'warn' }) 15 $cl; $ic.VerticalAlignment = 'Top'; $ic.Margin = '0,2,10,0'
        [void]$dp.Children.Add($ic)
        $sp = New-Object System.Windows.Controls.StackPanel
        [void]$sp.Children.Add((New-TB $q[1] 12.5 $Pal.TextStrong -Bold)); [void]$sp.Children.Add((New-TB $q[2] 12 $Pal.TextDim -Margin '0,1,0,0'))
        [void]$dp.Children.Add($sp)
        [void]$UI.BellList.Children.Add($dp)
    }
}

$PtBr = [Globalization.CultureInfo]::GetCultureInfo('pt-BR')
function Format-Num { param($Value) return ([double]$Value).ToString('0.#', $PtBr) }
function Format-When { param([datetime]$When) if ($When.Date -eq (Get-Date).Date) { return $When.ToString('HH:mm') } else { return $When.ToString('dd/MM') } }

function Update-Activities {
    param($Items)
    $pn = $DashUi.ActList; $pn.Children.Clear()
    $list = @($Items | Where-Object { $_ })
    if ($list.Count -eq 0) { [void]$pn.Children.Add((New-TB 'Nenhuma atividade registrada ainda.' 12.5 $Pal.TextDim -Margin '0,0,0,10')); return }
    for ($i = 0; $i -lt $list.Count; $i++) {
        $a = $list[$i]
        $lv = switch ($a.Kind) { 'sess' { 'Warn' } 'opt' { 'Ok' } default { 'Info' } }
        $icn = switch ($a.Kind) { 'sess' { 'users' } 'opt' { 'shield' } default { 'file' } }
        $g = New-Object System.Windows.Controls.Grid
        foreach ($w in '38', '*', 'Auto') { [void]$g.ColumnDefinitions.Add((New-ColDef $w)) }
        if ($i -lt $list.Count - 1) {
            $vl = New-Object System.Windows.Controls.Border
            $vl.Width = 1; $vl.Background = Get-Brush $Pal.Border; $vl.HorizontalAlignment = 'Left'; $vl.Margin = '13,30,0,0'
            [void]$g.Children.Add($vl)
        }
        $ci = New-Object System.Windows.Controls.Border
        $ci.Width = 27; $ci.Height = 27; $ci.CornerRadius = '14'; $ci.BorderThickness = '1'; $ci.HorizontalAlignment = 'Left'; $ci.VerticalAlignment = 'Top'
        $ci.Background = Get-Brush $Pal["${lv}Soft"]; $ci.BorderBrush = Get-Brush $Pal[$lv]; $ci.Child = New-Icon $icn 13 $Pal[$lv]
        [void]$g.Children.Add($ci)
        $sp = New-Object System.Windows.Controls.StackPanel
        $sp.Margin = '0,0,6,14'
        [void]$sp.Children.Add((New-TB $a.Title 12.5 $Pal.TextStrong -Bold)); [void]$sp.Children.Add((New-TB $a.Detail 11.5 $Pal.TextDim -Margin '0,1,0,0'))
        [System.Windows.Controls.Grid]::SetColumn($sp, 1); [void]$g.Children.Add($sp)
        $wh = New-TB (Format-When $a.When) 11.5 $Pal.TextDim -Margin '0,1,0,0'
        [System.Windows.Controls.Grid]::SetColumn($wh, 2); [void]$g.Children.Add($wh)
        [void]$pn.Children.Add($g)
    }
}

function Update-Dashboard {
    $d = $script:Dash
    if (-not $d) { return }
    if ($d.Error) { if ($DashUi.Ready) { $DashUi.MachineInfo.Text = "Falha na coleta: $($d.Error)"; foreach ($k in 'nota', 'crit', 'alert', 'sess') { if ($DashUi["kpi_$k"].Sub.Text -eq 'coletando...') { Set-Kpi $k '--' 'coleta falhou' 'info' } } }; return }
    $UI.TxtHostChip.Text = "$($d.Host)"
    $UI.TxtHostSub.Text = $(if ($d.Client) { "$($d.Client)" } else { "$($d.Platform)" })
    $UI.HostCard.ToolTip = "$($d.OS)`n$($d.Domain)`n$($d.Cores) vCPU, $($d.RamTotal) GB RAM`nOperador: $env:USERDOMAIN\$env:USERNAME`nLogs e backups: $LogRoot"
    Set-NavBadge 'sess' ([int]$d.SessAct + [int]$d.SessDisc)
    Update-Notices
    if (-not $DashUi.Ready) { return }
    # Nota do ultimo diagnostico
    if ($null -ne $d.Nota) {
        $lv = if ($d.Nota -ge 75) { 'ok' } elseif ($d.Nota -ge 55) { 'warn' } else { 'crit' }
        $fx = switch ("$($d.Faixa)") { 'Atencao' { 'Atenção' } 'Critico' { 'Crítico' } default { "$($d.Faixa)" } }
        $DashUi.HealthPill.Content = New-Pill $fx $lv
        $DashUi.HealthWhen.Text = "Último diagnóstico $($d.NotaData)"
        $old = $null
        if ($script:Hist) { $old = @($script:Hist.Notas | Where-Object { $_ -and [int]$_[1] -ne [int]$d.Nota }) | Select-Object -Last 1 -Property @{ n = 'W'; e = { $_[0] } }, @{ n = 'V'; e = { $_[1] } } }
        Set-Kpi 'nota' "$($d.Nota)" $(if ($old) { "era $([int]$old.V) em $($old.W.ToString('dd/MM'))" } else { 'de 0 a 100' }) $lv
        $nc = [int]$d.Criticos; $na = [int]$d.Alertas
        Set-Kpi 'crit' "$nc" $(if ($nc) { 'pedem ação imediata' } else { 'nada urgente' }) $(if ($nc) { 'crit' } else { 'ok' })
        Set-Kpi 'alert' "$na" $(if ($na) { 'pedem atenção' } else { 'nenhum alerta' }) $(if ($na) { 'warn' } else { 'ok' })
    } else {
        $DashUi.HealthPill.Content = $null; $DashUi.HealthWhen.Text = 'Ainda sem diagnóstico'
        Set-Kpi 'nota' '--' 'rode o diagnóstico' 'info'; Set-Kpi 'crit' '--' 'sem diagnóstico' 'info'; Set-Kpi 'alert' '--' 'sem diagnóstico' 'info'
    }
    Set-Kpi 'sess' "$($d.SessAct)" "ativas · $($d.SessDisc) $(if ($d.SessDisc -eq 1) { 'desconectada' } else { 'desconectadas' })" $(if ($d.SessDisc -gt 10) { 'warn' } else { 'info' })
    Set-Meter 'cpu' $d.CPU 65 85
    Set-Meter 'ram' $d.RamPct 80 90
    Set-Meter 'commit' $d.Commit 80 90
    Set-Meter 'disk' $(if ($null -ne $d.DiskPct) { 100 - $d.DiskPct } else { $null }) 85 90
    $upt = [Math]::Floor([double]$d.UptimeDays)
    $DashUi.MachineInfo.Text = "Ligado há $(if ($upt -eq 1) { '1 dia' } else { "$upt dias" }) · $($d.Cores) vCPU · $(Format-Num $d.RamTotal) GB`nDisco: $(Format-Num $d.DiskFree) GB livres$(if ($null -ne $d.DiskLat) { " · latência $(Format-Num $d.DiskLat) ms" })"

    $pn = $DashUi.SitList; $pn.Children.Clear()
    [void]$pn.Children.Add((New-ListRow 'Reinício' $(if ($d.Pending) { $d.Pending } else { '' }) $(if ($d.Pending) { 'Pendente' } else { 'Em dia' }) $false $(if ($d.Pending) { $Pal.Warn } else { $Pal.Ok })))
    [void]$pn.Children.Add((New-ListRow 'Alertas automáticos' $(if ($d.AlertOn -and -not $d.AlertTask) { 'falta criar a tarefa em Configurações' } else { '' }) $(if ($d.AlertOn) { 'Ligados' } else { 'Desligados' }) $true $(if ($d.AlertOn -and $d.AlertTask) { $Pal.Ok } else { $Pal.TextDim })))
    [void]$pn.Children.Add((New-ListRow 'Plataforma' $(if ($d.WinThor -gt 0) { "WinThor: $($d.WinThor) processos" } else { '' }) $d.Platform $true))
    [void]$pn.Children.Add((New-ListRow 'Última otimização' '' ("$($d.LastOpt)" -split ' ')[0] $true))
    [void]$pn.Children.Add((New-ListRow 'Agendamento' $d.Schedule $(if ($d.Schedule) { '' } else { 'Nenhum' }) $true))

    Update-Activities $d.Acts
    $pn = $DashUi.UserList; $pn.Children.Clear()
    $first = $true
    foreach ($u in @($d.Users | Where-Object { $_ })) {
        $mem = if ($u.MB -ge 1024) { "$(Format-Num ($u.MB / 1024)) GB" } else { "$($u.MB) MB" }
        [void]$pn.Children.Add((New-ListRow $u.User "$(if ($u.Disc) { 'Desconectada' } else { 'Ativa' }) · $($u.Procs) processos" $mem (-not $first)))
        $first = $false
    }
    if ($first) { [void]$pn.Children.Add((New-TB 'Nenhuma sessão de usuário aberta.' 12.5 $Pal.TextDim -Margin '14,12,14,12')) }
}

# ---------- SESSOES ----------
$script:PrevCpu = @{}; $script:PrevCpuTime = Get-Date
function Get-SessionMapGui {
    $map = @{}
    foreach ($l in (& qwinsta.exe 2>$null)) {
        if ($l -match '^\s*>?(\S+\s+)?(\S+)\s+(\d+)\s+(Active|Ativo|Ativa|Disc|Desc\w*)\b') {
            $id = [int]$Matches[3]
            if ($id -gt 0) { $map[$id] = @{ User = $Matches[2]; State = $(if ($Matches[4] -match '^(Disc|Desc)') { 'Desconectada' } else { 'Ativa' }); Idle = ''; Logon = '' } }
        }
    }
    foreach ($l in (& quser.exe 2>$null)) {
        if ($l -match '^\s*>?(\S+)\s+(?:(\S+)\s+)?(\d+)\s+(\S+)\s+(\S+)\s+(.+?)\s*$') {
            $id = [int]$Matches[3]
            if ($map.ContainsKey($id)) { $map[$id].Idle = $Matches[5]; $map[$id].Logon = $Matches[6] }
        }
    }
    return $map
}

function Get-CpuPctMap {
    param($Procs)
    $now = Get-Date
    $el = [Math]::Max(0.5, ($now - $script:PrevCpuTime).TotalSeconds)
    $cores = [Environment]::ProcessorCount
    $res = @{}; $new = @{}
    foreach ($p in $Procs) {
        try {
            $t = $p.TotalProcessorTime.TotalSeconds
            $new[$p.Id] = $t
            if ($script:PrevCpu.ContainsKey($p.Id)) { $res[$p.Id] = [Math]::Max([double]0, ($t - $script:PrevCpu[$p.Id]) / $el / $cores * 100) }
        } catch { }
    }
    $script:PrevCpu = $new; $script:PrevCpuTime = $now
    return $res
}

function Refresh-Sessions {
    $map = Get-SessionMapGui
    $procs = @(Get-Process -ErrorAction SilentlyContinue)
    $cpu = Get-CpuPctMap $procs
    $view = $script:SessView.SelectedIndex
    $rows = New-Object System.Collections.ArrayList
    if ($view -eq 0) {
        foreach ($g in ($procs | Where-Object { $_.SessionId -gt 0 } | Group-Object SessionId)) {
            $sid = [int]$g.Name
            if (-not $map.ContainsKey($sid)) { continue }
            $m = $map[$sid]
            $c = 0; foreach ($p in $g.Group) { if ($cpu.ContainsKey($p.Id)) { $c += $cpu[$p.Id] } }
            $clip = $g.Group | Where-Object { $_.ProcessName -eq 'rdpclip' } | Select-Object -First 1
            [void]$rows.Add([pscustomobject]@{
                Sessao = $sid; Usuario = $m.User; Estado = $m.State; Ocioso = $m.Idle; Logon = $m.Logon
                Processos = $g.Count; 'CPUpct' = [Math]::Round($c, 1)
                'RamMB' = [Math]::Round((($g.Group | Measure-Object WorkingSet64 -Sum).Sum) / 1MB)
                'PrivadaMB' = [Math]::Round((($g.Group | Measure-Object PrivateMemorySize64 -Sum).Sum) / 1MB)
                Handles = ($g.Group | Measure-Object HandleCount -Sum).Sum
                'HandlesClip' = $(if ($clip) { $clip.HandleCount } else { 'sem rdpclip' })
            })
        }
        $sorted = @($rows | Sort-Object 'PrivadaMB' -Descending)
    } elseif ($view -eq 1) {
        foreach ($p in ($procs | Sort-Object PrivateMemorySize64 -Descending | Select-Object -First 60)) {
            $u = if ($map.ContainsKey([int]$p.SessionId)) { $map[[int]$p.SessionId].User } elseif ($p.SessionId -eq 0) { '(servicos)' } else { "(sessão $($p.SessionId))" }
            [void]$rows.Add([pscustomobject]@{
                Processo = $p.ProcessName; PID = $p.Id; Sessao = $p.SessionId; Usuario = $u
                'CPUpct' = $(if ($cpu.ContainsKey($p.Id)) { [Math]::Round($cpu[$p.Id], 1) } else { 0 })
                'PrivadaMB' = [Math]::Round($p.PrivateMemorySize64 / 1MB); 'RamMB' = [Math]::Round($p.WorkingSet64 / 1MB)
                Handles = $p.HandleCount; Threads = $p.Threads.Count
                Alerta = $(if ($p.PrivateMemorySize64 -gt 1500MB -or $p.HandleCount -gt 50000 -or $p.Threads.Count -gt 500) { 'possível vazamento' } else { '' })
            })
        }
        $sorted = @($rows)
    } else {
        foreach ($p in ($procs | Where-Object { $_.ProcessName -eq 'rdpclip' } | Sort-Object HandleCount -Descending)) {
            $u = if ($map.ContainsKey([int]$p.SessionId)) { $map[[int]$p.SessionId].User } else { "(sessão $($p.SessionId))" }
            [void]$rows.Add([pscustomobject]@{
                Usuario = $u; Sessao = $p.SessionId; PID = $p.Id; Handles = $p.HandleCount; 'RamMB' = [Math]::Round($p.WorkingSet64 / 1MB, 1)
                Situacao = $(if ($p.HandleCount -gt 5000) { 'CRÍTICO: clipboard deve estar travado' } elseif ($p.HandleCount -gt 2000) { 'alto' } else { 'normal' })
            })
        }
        $sorted = @($rows)
    }
    $script:SessGrid.ItemsSource = $sorted
    $script:SessStatus.Text = ("{0} sessão(ões) | atualizado {1}" -f $map.Count, (Get-Date -Format 'HH:mm:ss'))
}

function Get-SelectedRow {
    $r = $script:SessGrid.SelectedItem
    if (-not $r) { Show-Msg 'Selecione uma linha na tabela.' 'Warning' }
    return $r
}

$script:MySessionId = [System.Diagnostics.Process]::GetCurrentProcess().SessionId
function Test-SessionTarget {
    # Bloqueia a propria sessao e a sessao 0, e confere que o ID ainda e do mesmo usuario (o Windows reaproveita IDs)
    param($Row, [string]$Verb)
    $sid = [int]$Row.Sessao
    if ($sid -lt 1) { Show-Msg "Sessão $sid é de serviços do Windows. $Verb bloqueado." 'Warning'; return $false }
    if ($sid -eq $script:MySessionId) { Show-Msg "A sessão $sid é a SUA. $Verb derrubaria a sua própria conexão. Bloqueado." 'Warning'; return $false }
    $now = Get-SessionMapGui
    if (-not $now.ContainsKey($sid) -or $now[$sid].User -ne $Row.Usuario) { Show-Msg "A sessão $sid mudou (usuário saiu ou o ID foi reaproveitado). Atualize a lista." 'Warning'; Refresh-Sessions; return $false }
    return $true
}

function Build-PageSessions {
    $root = New-Object System.Windows.Controls.StackPanel
    $s = New-Section 'Sessões e processos' 'Consumo por usuário em tempo real. Mensagem, desconexão, logoff e encerrar processo sempre pedem confirmação.'
    $row = New-Row
    $script:SessView = New-Object System.Windows.Controls.ComboBox
    $script:SessView.Width = 260; $script:SessView.Margin = '0,0,12,8'
    foreach ($v in 'Usuários conectados (por sessão)', 'Processos (memória privada, top 60)', 'rdpclip por usuário (clipboard)') { [void]$script:SessView.Items.Add($v) }
    $script:SessView.SelectedIndex = 0
    $script:SessView.Add_SelectionChanged({ Refresh-Sessions })
    [void]$row.Children.Add($script:SessView)
    $script:SessAuto = New-Check 'Atualizar a cada 5 s' $true
    $script:SessAuto.Margin = '0,6,16,8'
    [void]$row.Children.Add($script:SessAuto)
    [void]$row.Children.Add((New-PlainButton 'Atualizar agora' { Refresh-Sessions }))
    $bMgr = New-PlainButton 'Gerenciador de sessões...' {
        $p = Join-Path $PSScriptRoot 'WTS_Sessoes.ps1'
        if (-not (Test-Path -LiteralPath $p)) { Show-Msg "WTS_Sessoes.ps1 não encontrado em $PSScriptRoot." 'Warning'; return }
        Start-Process powershell.exe -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-STA', '-WindowStyle', 'Hidden', '-File', "`"$p`"")
        Write-GuiAction 'Gerenciador de sessões aberto'
    }
    $bMgr.Margin = '12,0,0,8'
    $bMgr.ToolTip = 'Janela separada: várias sessões de uma vez, logoff de desconectadas há mais de N min, reset, processos por sessão. Sua sessão e as de sistema ficam protegidas.'
    [void]$row.Children.Add($bMgr)
    [void]$s.Panel.Children.Add($row)
    $script:SessGrid = New-Grid 420
    [void]$s.Panel.Children.Add($script:SessGrid)
    $script:SessStatus = New-TB '' 11 $Pal.TextDim -Margin '0,0,0,8'
    [void]$s.Panel.Children.Add($script:SessStatus)

    $act = New-Row
    [void]$act.Children.Add((New-PlainButton 'Enviar mensagem' {
        $r = Get-SelectedRow; if (-not $r) { return }
        $txt = [Microsoft.VisualBasic.Interaction]::InputBox("Mensagem para $($r.Usuario) (sessão $($r.Sessao)):", 'Enviar mensagem', 'Por favor, salve seu trabalho.')
        if (-not $txt) { return }
        & msg.exe $r.Sessao /TIME:300 $txt 2>&1 | Out-Null
        Write-GuiAction "Mensagem enviada para $($r.Usuario) (sessão $($r.Sessao)): $txt"
    }))
    [void]$act.Children.Add((New-PlainButton 'Mensagem para todos' {
        $txt = [Microsoft.VisualBasic.Interaction]::InputBox('Mensagem para TODOS os usuários conectados:', 'Mensagem para todos', 'Aviso: manutenção programada hoje às 22h. Salve seu trabalho.')
        if (-not $txt) { return }
        if (-not (Ask-YesNo "Enviar para todos os usuários?`n`n$txt")) { return }
        & msg.exe * /TIME:300 $txt 2>&1 | Out-Null
        Write-GuiAction "Mensagem enviada para todos: $txt"
    }))
    [void]$act.Children.Add((New-PlainButton 'Desconectar' {
        $r = Get-SelectedRow; if (-not $r) { return }
        if (-not $r.Usuario -or -not (Test-SessionTarget $r 'Desconectar')) { return }
        if (-not (Ask-YesNo "Desconectar $($r.Usuario) (sessão $($r.Sessao))?`n`nA sessão continua aberta no servidor (programas seguem rodando). O usuário reconecta normalmente.")) { return }
        & tsdiscon.exe $r.Sessao 2>&1 | Out-Null
        Write-GuiAction "Sessão $($r.Sessao) de $($r.Usuario) desconectada" 'Yellow'
        Refresh-Sessions
    }))
    [void]$act.Children.Add((New-PlainButton 'Fazer logoff' {
        $r = Get-SelectedRow; if (-not $r) { return }
        if (-not (Test-SessionTarget $r 'Logoff')) { return }
        if (-not (Ask-Typed 'LOGOFF' "Fazer LOGOFF de $($r.Usuario) (sessão $($r.Sessao))?`nTudo que não foi salvo nos programas dele será PERDIDO.")) { Write-GuiAction 'Logoff cancelado' 'DarkGray'; return }
        if (-not (Test-SessionTarget $r 'Logoff')) { return }
        & logoff.exe $r.Sessao 2>&1 | Out-Null
        Write-GuiAction "LOGOFF da sessão $($r.Sessao) de $($r.Usuario)" 'Yellow'
        Refresh-Sessions
    } 'Danger'))
    [void]$act.Children.Add((New-PlainButton 'Encerrar processo' {
        $r = Get-SelectedRow; if (-not $r) { return }
        if (-not $r.PID) { Show-Msg 'Escolha a visao "Processos" ou "rdpclip" e selecione um processo.' 'Warning'; return }
        $p = Get-Process -Id $r.PID -ErrorAction SilentlyContinue
        if (-not $p) { Show-Msg 'O processo já não existe.'; return }
        $critical = @('csrss', 'winlogon', 'lsass', 'services', 'smss', 'wininit', 'svchost', 'explorer', 'spoolsv', 'dwm', 'LogonUI', 'System', 'Idle', 'rdpinit', 'rdpshell',
                      'fontdrvhost', 'sihost', 'ctfmon', 'taskhostw', 'RuntimeBroker', 'Registry', 'MemCompression')
        if ($critical -contains $p.ProcessName -or $p.ProcessName -like 'TSplus*' -or ($p.SessionId -eq $script:MySessionId -and $p.Id -eq $PID)) { Show-Msg "$($p.ProcessName) é processo do sistema ou da sessão. Encerrar derruba a sessão ou o servidor. Bloqueado." 'Error'; return }
        $eff = if ($p.ProcessName -eq 'rdpclip') { 'O clipboard deste usuário para até ele reconectar. A sessão NÃO cai.' } else { 'O usuário perde o que não salvou neste programa.' }
        if (-not (Ask-Typed 'ENCERRAR' "Encerrar $($p.ProcessName) (PID $($p.Id)) de $($r.Usuario)?`n$eff")) { return }
        try { Stop-Process -Id $p.Id -Force -ErrorAction Stop; Write-GuiAction "Processo $($p.ProcessName) PID $($p.Id) de $($r.Usuario) encerrado" 'Yellow' } catch { Show-Msg $_.Exception.Message 'Error' }
        Refresh-Sessions
    } 'Danger'))
    [void]$s.Panel.Children.Add($act)
    [void]$root.Children.Add($s.Border)
    return $root
}

# ---------- OTIMIZACAO ----------
$OptFlags = @(
    @('Cfg_PowerPlan', 'Plano de energia Alto desempenho', 'imediato'),
    @('Cfg_DisableHibernation', 'Desligar hibernação (libera hiberfil.sys)', 'imediato'),
    @('Cfg_Services', 'Parar e desativar telemetria, Mapas, Xbox, SysMain', 'imediato'),
    @('Cfg_UserServiceTemplates', 'Serviços por usuário (OneSync, PimIndex, Messaging)', 'próximo logon'),
    @('Cfg_ScheduledTasks', 'Tarefas de telemetria e Compatibility Appraiser', 'imediato'),
    @('Cfg_MachinePolicies', 'Políticas: telemetria, busca sem web, sem sugestões', 'imediato / logon'),
    @('Cfg_BrowserPolicies', 'Edge/Chrome sem Startup Boost e sem 2o plano', 'próxima abertura'),
    @('Cfg_RdpTcpOnly', 'RDP só por TCP (SelectTransport=1): evita tela preta por UDP', 'novas conexões; ninguém cai'),
    @('Cfg_CpuScheduling', 'Prioridade de CPU para programas (0x26)', 'imediato'),
    @('Cfg_FairShare', 'Garantir Fair Share do RDS', 'reboot'),
    @('Cfg_NtfsLastAccess', 'NTFS: desligar "último acesso"', 'reboot'),
    @('Cfg_NtfsMemoryUsage', 'NTFS: MemoryUsage=2 (só RAM >= 16 GB)', 'reboot'),
    @('Cfg_Ntfs8dot3', 'NTFS: desligar nomes 8.3 (cuidado: apps legados)', 'novos arquivos'),
    @('Cfg_DefaultUserProfile', 'Perfil Default: efeitos visuais leves', 'novos perfis'),
    @('Cfg_DefaultUserNoBgApps', 'Perfil Default: apps UWP sem 2o plano (pode afetar novo Teams)', 'novos perfis'),
    @('Cfg_TempCleanup', 'Limpar TEMP antigo (só perfis deslogados)', 'imediato'),
    @('Cfg_RepairV7', 'Desfazer ajustes ruins do V7 (autotuning, SearchApp, Defender)', 'imediato'),
    @('Cfg_RepairV7Rss', 'Reativar RSS (fazer com o servidor vazio)', 'reboot'),
    @('Cfg_RepairV7NetBIOS', 'Restaurar NetBIOS/LLMNR', 'imediato'),
    @('Cfg_PrintIsolationPolicy', 'Política: permitir isolamento de drivers de impressão', 'reinício do Spooler'),
    @('Cfg_PrintIsolateType3', 'Drivers de impressora ANTIGOS (Tipo 3) em modo Isolado', 'reinício do Spooler ou reboot'),
    @('Cfg_Pagefile', 'Pagefile fixo (tamanho calculado pela RAM)', 'reboot')
)
$script:OptChecks = @{}

function Get-ProfileValues {
    param([string]$Name)
    $ram = if ($script:Dash) { [double]$script:Dash.RamTotal } else { [Math]::Round((Get-CimInstance Win32_ComputerSystem).TotalPhysicalMemory / 1GB, 1) }
    $users = if ($script:Dash) { [int]$script:Dash.SessAct + [int]$script:Dash.SessDisc } else { 0 }
    $h = @{}
    foreach ($f in $OptFlags) { $h[$f[0]] = $false }
    foreach ($k in 'Cfg_PowerPlan', 'Cfg_DisableHibernation', 'Cfg_Services', 'Cfg_ScheduledTasks', 'Cfg_MachinePolicies', 'Cfg_BrowserPolicies', 'Cfg_RdpTcpOnly', 'Cfg_FairShare', 'Cfg_TempCleanup', 'Cfg_RepairV7') { $h[$k] = $true }
    $h.TempDaysOld = 14; $h.PagefileSizeGB = 0
    if ($Name -in 'Padrao', 'Maximo') {
        foreach ($k in 'Cfg_UserServiceTemplates', 'Cfg_CpuScheduling', 'Cfg_NtfsLastAccess', 'Cfg_DefaultUserProfile') { $h[$k] = $true }
        $h.Cfg_NtfsMemoryUsage = ($ram -ge 16); $h.TempDaysOld = 7
    }
    if ($Name -eq 'Maximo') {
        $h.Cfg_DefaultUserNoBgApps = $true; $h.Cfg_PrintIsolationPolicy = $true; $h.Cfg_PrintIsolateType3 = $true; $h.TempDaysOld = 3
        $h.Cfg_Pagefile = ($ram -ge 8)
        $h.PagefileSizeGB = if ($ram -le 16) { [int][Math]::Max(8, $ram) } else { [int][Math]::Min([Math]::Max([Math]::Ceiling($ram / 2), 16), 32) }
        $h.Cfg_RepairV7Rss = ($users -eq 0)
    }
    $h.Desc = switch ($Name) {
        'Leve'   { "LEVE: só ajustes imediatos e reversíveis. TEMP > 14 dias. Ideal para testar em produção." }
        'Padrao' { "PADRÃO (recomendado): Leve + serviços por usuário, prioridade de CPU, NTFS, perfil Default, TEMP > 7 dias." }
        'Maximo' { "MÁXIMO: Padrão + pagefile fixo de $($h.PagefileSizeGB) GB, drivers de impressora Tipo 3 isolados, UWP sem 2o plano, TEMP > 3 dias." + $(if ($h.Cfg_RepairV7Rss) { ' Reativa RSS (servidor vazio).' } else { ' RSS fica de fora porque há usuários conectados.' }) }
    }
    $h.Desc += "  (Calculado para $ram GB de RAM e $users sessão(ões).)"
    return $h
}

function Apply-ProfileToUi {
    param([string]$Name)
    $h = Get-ProfileValues $Name
    foreach ($f in $OptFlags) { $script:OptChecks[$f[0]].IsChecked = [bool]$h[$f[0]] }
    $script:OptTemp.Box.Text = "$($h.TempDaysOld)"
    $script:OptPfSize = $h.PagefileSizeGB
    $script:OptDesc.Text = $h.Desc
}

function Get-OptVars {
    $v = @{}
    foreach ($f in $OptFlags) { $v[$f[0]] = [bool]$script:OptChecks[$f[0]].IsChecked }
    $d = 7; [void][int]::TryParse($script:OptTemp.Box.Text, [ref]$d); $v.TempDaysOld = [Math]::Max(1, $d)
    $v.PagefileSizeGB = [int]$script:OptPfSize
    $ic = @{}
    if ($script:InstChecks) { foreach ($k in $script:InstChecks.Keys) { $ic[$k] = [bool]$script:InstChecks[$k].IsChecked } }
    $v.InstallerChoice = $ic
    return $v
}

function Build-PageOptimize {
    $root = New-Object System.Windows.Controls.StackPanel
    $s = New-Section 'Perfil de otimização' 'Escolha um perfil: os ajustes são marcados abaixo com valores calculados pela RAM e pelo número de usuários. Você pode desmarcar o que quiser. Sempre rode Simular primeiro.'
    $row = New-Row
    foreach ($p in 'Leve', 'Padrao', 'Maximo') {
        $rb = New-Object System.Windows.Controls.RadioButton
        $rb.Content = $(if ($p -eq 'Padrao') { 'Padrão (recomendado)' } elseif ($p -eq 'Maximo') { 'Máximo' } else { 'Leve' })
        $rb.GroupName = 'perfil'; $rb.Tag = $p; $rb.FontSize = 14
        if ($p -eq 'Padrao') { $rb.IsChecked = $true }
        $rb.Add_Checked({ param($sd, $e) Apply-ProfileToUi ([string]$sd.Tag) })
        [void]$row.Children.Add($rb)
    }
    [void]$s.Panel.Children.Add($row)
    $script:OptDesc = New-TB '' 12 $Pal.Accent -Margin '0,10,0,6'
    [void]$s.Panel.Children.Add($script:OptDesc)
    [void]$root.Children.Add($s.Border)

    $s2 = New-Section 'Ajustes' 'Entre parênteses: quando o ajuste passa a valer. Nada aqui reinicia servidor, rede, TermService ou Spooler.'
    $grid = New-Object System.Windows.Controls.Primitives.UniformGrid
    $grid.Columns = 2
    foreach ($f in $OptFlags) {
        $c = New-Check ("{0}  ({1})" -f $f[1], $f[2]) $false
        $script:OptChecks[$f[0]] = $c
        [void]$grid.Children.Add($c)
    }
    [void]$s2.Panel.Children.Add($grid)
    $script:OptTemp = New-Field 'Apagar TEMP com mais de (dias):' '7' 60
    $script:OptTemp.Panel.Margin = '0,10,0,8'
    [void]$s2.Panel.Children.Add($script:OptTemp.Panel)
    # Instaladores deixados na pasta da suite (virt-viewer*.msi e virtio-win-guest-tools*.exe)
    $script:InstChecks = @{}
    $inst = @(Get-ChildItem -LiteralPath $PSScriptRoot -File -ErrorAction SilentlyContinue | Where-Object { $_.Name -like 'virt-viewer*.msi' -or $_.Name -like 'virtio-win-guest-tools*.exe' } | Sort-Object Name)
    [void]$s2.Panel.Children.Add((New-TB 'Instaladores encontrados na pasta da suíte' 13 $Pal.TextStrong -Bold -Margin '0,10,0,2'))
    if ($inst.Count -eq 0) {
        [void]$s2.Panel.Children.Add((New-Hint "Nenhum. Para oferecer a instalação, deixe virt-viewer*.msi e/ou virtio-win-guest-tools*.exe em $PSScriptRoot." '0,0,0,8'))
    } else {
        foreach ($f in $inst) {
            $txt = if ($f.Extension -eq '.msi') { "Instalar $($f.Name)  (imediato; não derruba sessões)" } else { "Instalar $($f.Name)  (drivers VirtIO: a placa de rede reinicia e o RDP CAI por segundos; só instala SEM usuários conectados; reboot recomendado depois)" }
            $c = New-Check $txt $false 'A suíte confere antes se já está instalado (e, no VirtIO, se é VM KVM e se não há sessões). Se não puder, só avisa no relatório.'
            $script:InstChecks[$f.Name] = $c
            [void]$s2.Panel.Children.Add($c)
        }
        [void]$s2.Panel.Children.Add((New-Hint 'Os marcados são instalados ao final do Aplicar. No Simular, aparecem como "Oferecer".' '0,0,0,8'))
    }
    $row2 = New-Row
    [void]$row2.Children.Add((New-ActionButton 'Simular (não altera nada)' 'opt_sim' 'Act'))
    [void]$row2.Children.Add((New-ActionButton 'Aplicar otimização' 'opt_apply' 'Primary'))
    [void]$s2.Panel.Children.Add($row2)
    [void]$s2.Panel.Children.Add((New-Hint 'Isolamento dos drivers Tipo 3: o mesmo que Gerenciamento de Impressão > Drivers > Definir isolamento > Isolado. A suíte não reinicia o Spooler; para valer na hora, use Reparos > Reiniciar o Spooler (confirmação digitada).' '0,0,0,4'))
    [void]$s2.Panel.Children.Add((New-Hint 'Ao aplicar: backup de tudo em C:\Logs\WTS_Backup (desfaz em Ferramentas > Rollback) e medição antes x depois no relatório.' '0,0,0,6'))
    [void]$root.Children.Add($s2.Border)
    return $root
}

# ---------- HEAP / TSPLUS ----------
function Build-PageHeap {
    $root = New-Object System.Windows.Controls.StackPanel
    $s = New-Section 'Desktop heap e SessionViewSize' 'Para janelas que não abrem, menus em branco ou "memória insuficiente" com RAM sobrando (comum em ERPs com muitas janelas). Vale após o REBOOT. Detecta TSplus automaticamente; sem TSplus aplica só o heap.'
    $row = New-Row
    $script:HeapI = New-Field 'Heap interativo (KB, 0 = auto):' '0' 80
    $script:HeapN = New-Field 'Heap não interativo (KB, 0 = manter):' '0' 80
    $script:HeapV = New-Field 'SessionViewSize (MB, 0 = auto):' '0' 70
    $script:HeapU = New-Field 'Usuários esperados (0 = atuais):' '0' 60
    foreach ($x in $script:HeapI, $script:HeapN, $script:HeapV, $script:HeapU) { [void]$row.Children.Add($x.Panel) }
    [void]$s.Panel.Children.Add($row)
    $script:HeapTs = New-Check 'TSplus: remover do config.ini as linhas antigas HighDensityMode/UseLightShell (com backup)' $false
    [void]$s.Panel.Children.Add($script:HeapTs)
    $script:HeapRec = New-TB '' 12 $Pal.Accent -Margin '0,8,0,8'
    [void]$s.Panel.Children.Add($script:HeapRec)
    $row2 = New-Row
    [void]$row2.Children.Add((New-PlainButton 'Usar valores recomendados' {
        $ram = if ($script:Dash) { [double]$script:Dash.RamTotal } else { 8 }
        $u = if ($script:Dash) { [int]$script:Dash.SessAct + [int]$script:Dash.SessDisc } else { 0 }
        if ($ram -ge 32 -and $u -ge 40) { $script:HeapI.Box.Text = '40960'; $script:HeapV.Box.Text = '160' }
        elseif ($ram -ge 8) { $script:HeapI.Box.Text = '30720'; $script:HeapV.Box.Text = '128' }
        else { $script:HeapI.Box.Text = '20480'; $script:HeapV.Box.Text = '104' }
        $script:HeapRec.Text = "Recomendado para $ram GB e $u sessão(ões): interativo $($script:HeapI.Box.Text) KB, SessionViewSize $($script:HeapV.Box.Text) MB. O não interativo fica como está."
    }))
    [void]$row2.Children.Add((New-ActionButton 'Simular' 'heap_sim'))
    [void]$row2.Children.Add((New-ActionButton 'Aplicar (vale após reboot)' 'heap_apply' 'Primary'))
    [void]$s.Panel.Children.Add($row2)
    [void]$root.Children.Add($s.Border)
    return $root
}

function Get-HeapVars {
    $v = @{}
    foreach ($p in @(@('Heap_InteractiveKB', $script:HeapI), @('Heap_NonInteractiveKB', $script:HeapN), @('Heap_SessionViewSizeMB', $script:HeapV), @('Heap_ExpectedUsers', $script:HeapU))) {
        $n = 0; [void][int]::TryParse($p[1].Box.Text, [ref]$n); $v[$p[0]] = $n
    }
    $v.TSplus_CleanOldIniLines = [bool]$script:HeapTs.IsChecked
    return $v
}

# ---------- REPAROS ----------
function Build-PageRepair {
    $root = New-Object System.Windows.Controls.StackPanel
    $s = New-Section 'Verificações (somente leitura)' 'Rodam em prioridade baixa e não alteram nada.'
    $r = New-Row
    [void]$r.Children.Add((New-ActionButton 'Saúde rápida' 'rep_quick'))
    [void]$r.Children.Add((New-ActionButton 'DISM CheckHealth + ScanHealth' 'rep_dismcheck'))
    [void]$r.Children.Add((New-ActionButton 'CHKDSK somente leitura' 'rep_chkro'))
    [void]$r.Children.Add((New-ActionButton 'SFC /verifyonly' 'rep_sfcverify'))
    [void]$s.Panel.Children.Add($r); [void]$root.Children.Add($s.Border)

    $s2 = New-Section 'Reparos do sistema' 'Pesados em CPU/disco, mas não derrubam sessões. Melhor fora do horário de pico.'
    $r2 = New-Row
    [void]$r2.Children.Add((New-ActionButton 'DISM RestoreHealth' 'rep_dismrestore'))
    [void]$r2.Children.Add((New-ActionButton 'SFC /scannow' 'rep_sfc'))
    [void]$r2.Children.Add((New-ActionButton 'DISM + SFC (sequência recomendada)' 'rep_seq' 'Primary'))
    [void]$r2.Children.Add((New-ActionButton 'Limpeza do WinSxS' 'rep_winsxs'))
    [void]$s2.Panel.Children.Add($r2); [void]$root.Children.Add($s2.Border)

    $s3 = New-Section 'Serviços e componentes' 'WMI: diagnóstico, salvage se o repositório estiver inconsistente e reconstrução de contadores. Reset do repositório e reinício do WMI ficam só no modo console.'
    $r3 = New-Row
    [void]$r3.Children.Add((New-ActionButton 'WMI: diagnosticar e reparar' 'rep_wmi'))
    [void]$r3.Children.Add((New-ActionButton 'Reparar Windows Update' 'rep_wu'))
    $script:RepCatroot = New-Check 'também limpar catroot2 (para o CryptSvc por segundos)' $false
    $script:RepCatroot.Margin = '0,8,16,8'
    [void]$r3.Children.Add($script:RepCatroot)
    [void]$s3.Panel.Children.Add($r3)
    $r4 = New-Row
    [void]$r4.Children.Add((New-ActionButton 'Remover trabalhos de impressão travados' 'rep_printq'))
    [void]$s3.Panel.Children.Add($r4); [void]$root.Children.Add($s3.Border)

    $sS = New-Section 'StorSvc (Serviço de Armazenamento) com RAM/CPU alta' 'Sintoma: "Host de Serviço: Sistema Local (Restrito à Rede) > Serviço de Armazenamento" com GBs de RAM e vários núcleos; Restart-Service trava em STOP_PENDING. O reparo isola o StorSvc em processo próprio, volta o início para Manual (nunca desabilita) e encerra o processo travado; o Windows religa sozinho. Se o processo for compartilhado (ex.: UmRdpService, redirecionamento RDP), esses serviços param por segundos e são religados.'
    $rS = New-Row
    [void]$rS.Children.Add((New-ActionButton 'Diagnosticar StorSvc' 'stor_diag'))
    [void]$rS.Children.Add((New-ActionButton 'Reparar StorSvc' 'stor_fix' 'Danger'))
    [void]$sS.Panel.Children.Add($rS)
    $rS2 = New-Row
    $script:StorLimit = New-Field 'Vigia: limite (MB):' '2048' 70
    [void]$rS2.Children.Add($script:StorLimit.Panel)
    [void]$rS2.Children.Add((New-ActionButton 'Instalar vigia (a cada 5 min)' 'stor_watch'))
    [void]$rS2.Children.Add((New-ActionButton 'Remover vigia' 'stor_unwatch'))
    [void]$sS.Panel.Children.Add($rS2)
    [void]$sS.Panel.Children.Add((New-Hint 'O vigia roda como SYSTEM a partir de C:\ProgramData\WTS_Suite (pasta protegida) e só encerra o StorSvc se ele estiver em processo próprio. Log: C:\Logs\Vigia-StorSvc.log.' '0,0,0,6'))
    [void]$root.Children.Add($sS.Border)

    $s4 = New-Section 'Ações de alto impacto' 'Pedem confirmação digitada.'
    $r5 = New-Row
    [void]$r5.Children.Add((New-ActionButton 'Reiniciar o Spooler' 'rep_spooler' 'Danger'))
    $script:RepSpoolClean = New-Check 'apagar arquivos da fila com mais de 4 h' $false
    $script:RepSpoolClean.Margin = '0,8,16,8'
    [void]$r5.Children.Add($script:RepSpoolClean)
    [void]$r5.Children.Add((New-ActionButton 'Agendar CHKDSK no próximo boot' 'rep_chkboot' 'Danger'))
    [void]$s4.Panel.Children.Add($r5); [void]$root.Children.Add($s4.Border)
    return $root
}

# ---------- DOMINIO ----------
function Build-PageDomain {
    $root = New-Object System.Windows.Controls.StackPanel
    $s = New-Section 'Domínio, canal seguro e hora' 'Diagnóstico completo: DC, canal seguro, portas 53/88/389/445, diferença de hora, DNS de cada placa e MTU.'
    $r = New-Row
    [void]$r.Children.Add((New-ActionButton 'Diagnosticar domínio' 'dom_diag' 'Primary'))
    [void]$r.Children.Add((New-ActionButton 'Reparar canal seguro' 'dom_sc'))
    [void]$r.Children.Add((New-ActionButton 'Resetar senha da conta de computador' 'dom_pwd'))
    [void]$r.Children.Add((New-ActionButton 'Ressincronizar hora' 'dom_time'))
    [void]$r.Children.Add((New-ActionButton 'Limpar cache DNS' 'dom_flush'))
    [void]$s.Panel.Children.Add($r); [void]$root.Children.Add($s.Border)

    $s2 = New-Section 'DNS da placa de rede' 'Troca apenas os servidores DNS da placa escolhida. Não reinicia a placa nem o serviço. Com backup (desfaz pelo Rollback).'
    $r2 = New-Row
    $script:DnsIf = New-Object System.Windows.Controls.ComboBox
    $script:DnsIf.Width = 380; $script:DnsIf.Margin = '0,0,12,8'
    [void]$r2.Children.Add($script:DnsIf)
    [void]$r2.Children.Add((New-PlainButton 'Recarregar placas' { Load-DnsInterfaces }))
    [void]$s2.Panel.Children.Add($r2)
    $script:DnsIps = New-Field 'Novos DNS (IPs dos DCs, separados por vírgula):' '' 260
    [void]$s2.Panel.Children.Add($script:DnsIps.Panel)
    $r3 = New-Row
    [void]$r3.Children.Add((New-ActionButton 'Aplicar DNS' 'dom_dns' 'Primary'))
    [void]$s2.Panel.Children.Add($r3)
    [void]$root.Children.Add($s2.Border)
    [void]$root.Children.Add((New-Hint 'Re-ingressar no domínio exige reboot e não está aqui de propósito. Se canal seguro + senha não resolverem, faça em janela de manutenção.' '0,0,0,6'))
    return $root
}

function Load-DnsInterfaces {
    $script:DnsIf.Items.Clear()
    try {
        foreach ($a in Get-DnsClientServerAddress -AddressFamily IPv4 -ErrorAction Stop | Where-Object { $_.InterfaceAlias -notmatch 'Loopback|isatap' }) {
            $up = (Get-NetAdapter -InterfaceIndex $a.InterfaceIndex -ErrorAction SilentlyContinue).Status -eq 'Up'
            if (-not $up) { continue }
            $item = New-Object System.Windows.Controls.ComboBoxItem
            $item.Content = "$($a.InterfaceAlias)   (atual: $($a.ServerAddresses -join ', '))"
            $item.Tag = $a.InterfaceAlias
            [void]$script:DnsIf.Items.Add($item)
        }
        if ($script:DnsIf.Items.Count -gt 0) { $script:DnsIf.SelectedIndex = 0 }
    } catch { }
}

# ---------- DIAGNOSTICOS ----------
function Build-PageDiag {
    $root = New-Object System.Windows.Controls.StackPanel
    $s = New-Section 'Diagnóstico completo do servidor' 'Hardware, sessões, RDS/TSplus, reboot pendente, configuração, eventos, AD, impressão, Oracle e Windows Update. Compara com a última otimização.'
    $r = New-Row
    $script:DiagWU = New-Check 'incluir Windows Update (pode levar minutos)' $true
    $script:DiagWU.Margin = '0,8,16,8'
    $script:DiagDS = New-Check 'incluir DiskSpd (pesado; só sem usuários)' $false
    $script:DiagDS.Margin = '0,8,16,8'
    [void]$r.Children.Add((New-ActionButton 'Rodar diagnóstico completo' 'diag_full' 'Primary'))
    [void]$r.Children.Add($script:DiagWU); [void]$r.Children.Add($script:DiagDS)
    [void]$s.Panel.Children.Add($r); [void]$root.Children.Add($s.Border)

    $s2 = New-Section 'Problemas específicos' ''
    $r2 = New-Row
    [void]$r2.Children.Add((New-ActionButton 'Logon lento ou travando' 'diag_logon' 'Act' 'Tempo de GPO por usuário, perfis temporários, NTUSER grandes, AppReadiness, DC/DNS + zip para análise'))
    [void]$r2.Children.Add((New-ActionButton 'Telas azuis e travamentos' 'diag_crash' 'Act' 'BugChecks, desligamentos inesperados, WHEA, dumps, drivers e dispositivos com erro'))
    [void]$r2.Children.Add((New-ActionButton 'Oracle e WinThor' 'diag_oracle' 'Act' 'Oracle Client 32/64 bits x WinThor, tnsnames, sqlnet, DNS, porta e latência até o banco, módulos travados'))
    [void]$r2.Children.Add((New-ActionButton 'É seguro reiniciar?' 'boot_risk'))
    [void]$s2.Panel.Children.Add($r2); [void]$root.Children.Add($s2.Border)

    $s3 = New-Section 'RDP: clipboard e redirecionamentos' 'Mostra o que está bloqueado (clipboard, unidades, impressoras, portas) e quem está sem rdpclip. Liberar vale na próxima conexão; ninguém cai.'
    $r3 = New-Row
    [void]$r3.Children.Add((New-ActionButton 'Diagnosticar' 'rdp_diag'))
    [void]$r3.Children.Add((New-ActionButton 'Liberar redirecionamentos bloqueados' 'rdp_fix' 'Primary'))
    $script:RdpIdle = New-Check 'remover também limites de ociosidade/desconexão da política local' $false
    $script:RdpIdle.Margin = '0,8,16,8'
    [void]$r3.Children.Add($script:RdpIdle)
    [void]$s3.Panel.Children.Add($r3); [void]$root.Children.Add($s3.Border)
    return $root
}

# ---------- PERFIS DE USUARIO ----------
function Build-PageProfiles {
    $root = New-Object System.Windows.Controls.StackPanel
    $s = New-Section 'Perfis de usuário antigos e temporários' 'Lista perfis sem uso há X dias, temporários, de contas excluídas ou com a pasta faltando. Perfis carregados, de usuários conectados, do Administrador (-500) e o seu nunca aparecem, e tudo é conferido de novo antes de excluir. A exclusão é permanente (pasta + registro).'
    $r = New-Row
    $script:ProfDays = New-Field 'Sem uso há mais de (dias):' '90' 60
    [void]$r.Children.Add($script:ProfDays.Panel)
    $script:ProfSize = New-Check 'calcular tamanho (mais lento)' $true
    $script:ProfSize.Margin = '0,6,16,8'
    [void]$r.Children.Add($script:ProfSize)
    [void]$r.Children.Add((New-ActionButton 'Listar candidatos' 'prof_list' 'Primary'))
    [void]$s.Panel.Children.Add($r)
    $script:ProfGrid = New-Grid 360 -Multi
    [void]$s.Panel.Children.Add($script:ProfGrid)
    $script:ProfInfo = New-TB 'Selecione as linhas (Ctrl/Shift para várias) e clique em Excluir.' 11 $Pal.TextDim -Margin '0,0,0,8'
    [void]$s.Panel.Children.Add($script:ProfInfo)
    $r2 = New-Row
    [void]$r2.Children.Add((New-ActionButton 'Excluir selecionados' 'prof_delete' 'Danger'))
    [void]$s.Panel.Children.Add($r2)
    [void]$root.Children.Add($s.Border)
    return $root
}

# ---------- FERRAMENTAS ----------
function Get-ScheduleStatusText {
    $t = Get-ScheduledTask -TaskName 'WTS Suite - Diagnostico e limpeza' -TaskPath '\WTS Suite\' -ErrorAction SilentlyContinue
    if (-not $t) { return 'nenhum' }
    $i = Get-ScheduledTaskInfo -InputObject $t -ErrorAction SilentlyContinue
    $res = if ($i.LastTaskResult -eq 0) { 'ok' } elseif ($i.LastTaskResult -eq 267011) { 'ainda não rodou' } else { "código $($i.LastTaskResult)" }
    return ("{0}; última: {1} ({2}); próxima: {3}" -f $t.State, $i.LastRunTime, $res, $i.NextRunTime)
}

function Load-Backups {
    $script:BkList.Items.Clear()
    foreach ($f in (Get-ChildItem -LiteralPath (Join-Path $LogRoot 'WTS_Backup') -Filter 'Backup_*.json' -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 40)) {
        $n = 0
        try { $n = @(ConvertFrom-Json (Get-Content -LiteralPath $f.FullName -Raw)).Count } catch { }
        $item = New-Object System.Windows.Controls.ListBoxItem
        $item.Content = ("{0}    {1} alteração(ões)    {2}" -f $f.LastWriteTime.ToString('dd/MM/yyyy HH:mm'), $n, $f.Name)
        $item.Tag = $f.FullName
        $item.Foreground = Get-Brush $Pal.Text
        [void]$script:BkList.Items.Add($item)
    }
}

function Build-PageTools {
    $root = New-Object System.Windows.Controls.StackPanel
    $s = New-Section 'Agendamento (madrugada)' 'Cria uma tarefa como SYSTEM que limpa TEMP antigo e roda o diagnóstico com relatório em C:\Logs. Não reinicia nada. A suíte é copiada para C:\ProgramData\WTS_Suite. Apaga logs da suíte com mais de 60 dias (backups ficam).'
    $r = New-Row
    $script:SchTime = New-Field 'Horário (HH:mm):' '03:00' 72
    [void]$r.Children.Add($script:SchTime.Panel)
    $script:SchFreq = New-Object System.Windows.Controls.ComboBox
    $script:SchFreq.Width = 170; $script:SchFreq.Margin = '0,0,16,8'
    [void]$script:SchFreq.Items.Add('Diário'); [void]$script:SchFreq.Items.Add('Semanal (domingo)'); $script:SchFreq.SelectedIndex = 0
    [void]$r.Children.Add($script:SchFreq)
    $script:SchWU = New-Check 'incluir Windows Update' $false
    $script:SchWU.Margin = '0,6,16,8'
    [void]$r.Children.Add($script:SchWU)
    [void]$s.Panel.Children.Add($r)
    $r2 = New-Row
    [void]$r2.Children.Add((New-ActionButton 'Criar / atualizar agendamento' 'sch_create' 'Primary'))
    [void]$r2.Children.Add((New-ActionButton 'Remover agendamento' 'sch_remove'))
    [void]$r2.Children.Add((New-PlainButton 'Ver status' { $script:SchStatus.Text = Get-ScheduleStatusText }))
    [void]$s.Panel.Children.Add($r2)
    $script:SchStatus = New-TB (Get-ScheduleStatusText) 12 $Pal.TextDim -Margin '0,0,0,8'
    [void]$s.Panel.Children.Add($script:SchStatus)
    [void]$root.Children.Add($s.Border)

    $s2 = New-Section 'Pacote para suporte' 'Gera um zip com logs, relatórios, backups (JSON), antes x depois, systeminfo, serviços, programas, hotfixes, rede e eventos. Revise antes de enviar: contêm nomes do servidor e de usuários. Não inclui hives nem senhas.'
    $r3 = New-Row
    $script:SupDays = New-Field 'Arquivos dos últimos (dias):' '7' 50
    [void]$r3.Children.Add($script:SupDays.Panel)
    [void]$r3.Children.Add((New-ActionButton 'Gerar pacote' 'support' 'Primary'))
    [void]$r3.Children.Add((New-PlainButton 'Mostrar o zip na pasta' {
        if ($sync.LastZip -and (Test-Path -LiteralPath $sync.LastZip)) { Start-Process explorer.exe "/select,`"$($sync.LastZip)`"" } else { Start-Process explorer.exe $LogRoot }
    }))
    [void]$s2.Panel.Children.Add($r3)
    [void]$root.Children.Add($s2.Border)

    $s3 = New-Section 'Rollback' 'Cada otimização, troca de DNS ou liberação de RDP gera um backup. Desfazer volta exatamente aos valores anteriores (NTFS, heap e Fair Share voltam a valer após reboot).'
    $script:BkList = New-Object System.Windows.Controls.ListBox
    $script:BkList.MaxHeight = 200; $script:BkList.Background = Get-Brush $Pal.Bg; $script:BkList.BorderBrush = Get-Brush $Pal.Border; $script:BkList.Margin = '0,0,0,10'
    [void]$s3.Panel.Children.Add($script:BkList)
    $r4 = New-Row
    [void]$r4.Children.Add((New-PlainButton 'Atualizar lista' { Load-Backups }))
    [void]$r4.Children.Add((New-ActionButton 'Desfazer o backup selecionado' 'rollback' 'Danger'))
    [void]$s3.Panel.Children.Add($r4)
    [void]$root.Children.Add($s3.Border)

    $s4 = New-Section 'Modo console' 'O menu clássico continua disponível (inclui reset do repositório WMI e reinício do serviço WMI, que exigem confirmação digitada no console).'
    $r5 = New-Row
    [void]$r5.Children.Add((New-PlainButton 'Abrir modo console' { Start-Process powershell.exe -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$LibPath`"") }))
    [void]$s4.Panel.Children.Add($r5)
    [void]$root.Children.Add($s4.Border)
    return $root
}

# ---------- SAUDE E HISTORICO ----------
$HistoryFile = Join-Path $LogRoot ("WTS_Historico\Historico_{0}.csv" -f $env:COMPUTERNAME)
$ScoreFile = Join-Path $LogRoot 'WTS_Historico\UltimaNota.json'
$Inv = [Globalization.CultureInfo]::InvariantCulture

function Read-HistoryGui {
    param([int]$Days = 30)
    if (-not (Test-Path -LiteralPath $HistoryFile)) { return @() }
    $limit = (Get-Date).AddDays(-$Days)
    $rows = New-Object System.Collections.ArrayList
    foreach ($r in (Import-Csv -LiteralPath $HistoryFile -Delimiter ';' -Encoding UTF8)) {
        $d = [datetime]::MinValue
        if (-not [datetime]::TryParseExact($r.Data, 'yyyy-MM-dd HH:mm', $Inv, 'None', [ref]$d) -or $d -lt $limit) { continue }
        $o = @{ Data = $d }
        foreach ($f in 'CPU', 'RAM', 'Commit', 'DiscoLivrePct', 'LatenciaMs', 'Sessoes') {
            $v = 0.0
            $o[$f] = if ([double]::TryParse([string]$r.$f, [Globalization.NumberStyles]::Float, $Inv, [ref]$v)) { $v } else { $null }
        }
        [void]$rows.Add($o)
    }
    return $rows
}

function New-TrendChart {
    # Uma serie por grafico (sem legenda); linha de limite tracejada; passar o mouse mostra o valor
    param($Rows, [string]$Field, [string]$Title, [string]$Unit = '', $Threshold = $null, [string]$ThresholdLabel = '', [double]$FixedMax = 0)
    $pts = @($Rows | Where-Object { $_ -and $null -ne $_[$Field] })
    $b = New-Object System.Windows.Controls.Border
    $b.Background = Get-Brush $Pal.Surface; $b.BorderBrush = Get-Brush $Pal.Border; $b.BorderThickness = '1'
    $b.CornerRadius = '8'; $b.Padding = '12,10'; $b.Margin = '0,0,12,12'
    $sp = New-Object System.Windows.Controls.StackPanel
    $b.Child = $sp
    $head = New-Object System.Windows.Controls.DockPanel
    $cur = New-TB $(if ($pts.Count) { "atual: {0}{1}" -f [Math]::Round([double]$pts[-1][$Field], 1), $Unit } else { '' }) 12 $Pal.TextDim
    [System.Windows.Controls.DockPanel]::SetDock($cur, 'Right')
    [void]$head.Children.Add($cur)
    [void]$head.Children.Add((New-TB $Title 13 $Pal.TextStrong -Bold))
    [void]$sp.Children.Add($head)
    $hover = New-TB ' ' 11 $Pal.TextDim -Margin '0,2,0,2'
    [void]$sp.Children.Add($hover)
    $W = 330; $H = 130; $L = 34; $T = 6; $padB = 18   # nao usar B: o PowerShell nao diferencia de b (o bloco)
    $cv = New-Object System.Windows.Controls.Canvas
    $cv.Width = $W; $cv.Height = $H; $cv.Background = [System.Windows.Media.Brushes]::Transparent; $cv.ClipToBounds = $true
    [void]$sp.Children.Add($cv)
    if ($pts.Count -lt 2) { $hover.Text = 'Sem dados suficientes ainda. Rode o diagnóstico ou crie a tarefa de alertas.'; return $b }
    # Reduz para no maximo 300 pontos
    if ($pts.Count -gt 300) { $k = [Math]::Ceiling($pts.Count / 300); $pts = @(for ($i = 0; $i -lt $pts.Count; $i++) { if ($i % $k -eq 0 -or $i -eq $pts.Count - 1) { $pts[$i] } }) }
    $vals = @($pts | ForEach-Object { [double]$_[$Field] })
    $max = if ($FixedMax -gt 0) { $FixedMax } else { [Math]::Max(1, [Math]::Ceiling(($vals | Measure-Object -Maximum).Maximum * 1.15)) }
    if ($null -ne $Threshold -and $FixedMax -le 0) { $max = [Math]::Max($max, [Math]::Ceiling([double]$Threshold * 1.15)) }
    $pw = $W - $L - 4; $ph = $H - $T - $padB
    $t0 = $pts[0].Data.Ticks; $span = [Math]::Max([double]1, [double]($pts[-1].Data.Ticks - $t0))
    foreach ($f in 0, 0.5, 1) {
        $y = $T + $ph - $f * $ph
        $ln = New-Object System.Windows.Shapes.Line
        $ln.X1 = $L; $ln.X2 = $W - 4; $ln.Y1 = $y; $ln.Y2 = $y; $ln.Stroke = Get-Brush $Pal.BorderSoft; $ln.StrokeThickness = 1
        [void]$cv.Children.Add($ln)
        $lb = New-TB ([string][Math]::Round($max * $f)) 10 $Pal.TextDim
        [System.Windows.Controls.Canvas]::SetLeft($lb, 0); [System.Windows.Controls.Canvas]::SetTop($lb, $y - 7)
        [void]$cv.Children.Add($lb)
    }
    if ($null -ne $Threshold) {
        $y = $T + $ph - [Math]::Min([double]1, [double]$Threshold / $max) * $ph
        $ln = New-Object System.Windows.Shapes.Line
        $ln.X1 = $L; $ln.X2 = $W - 4; $ln.Y1 = $y; $ln.Y2 = $y; $ln.Stroke = Get-Brush $Pal.WarnFill; $ln.StrokeThickness = 1.4
        $ln.StrokeDashArray = [System.Windows.Media.DoubleCollection]::Parse('4 3')
        [void]$cv.Children.Add($ln)
        $lb = New-TB $ThresholdLabel 10 $Pal.TextDim
        [System.Windows.Controls.Canvas]::SetRight($lb, 6); [System.Windows.Controls.Canvas]::SetTop($lb, [Math]::Max(0, $y - 15))
        [void]$cv.Children.Add($lb)
    }
    $pl = New-Object System.Windows.Shapes.Polyline
    $pl.Stroke = Get-Brush $Pal.Accent; $pl.StrokeThickness = 2; $pl.StrokeLineJoin = 'Round'
    $xs = New-Object 'System.Collections.Generic.List[double]'
    $pc = New-Object System.Windows.Media.PointCollection
    for ($i = 0; $i -lt $pts.Count; $i++) {
        $x = $L + ($pts[$i].Data.Ticks - $t0) / $span * $pw
        $y = $T + $ph - [Math]::Min([double]1, [double]($vals[$i] / $max)) * $ph
        $pc.Add((New-Object System.Windows.Point($x, $y))); $xs.Add($x)
    }
    $pl.Points = $pc
    [void]$cv.Children.Add($pl)
    $mk = New-Object System.Windows.Shapes.Ellipse
    $mk.Width = 8; $mk.Height = 8; $mk.Fill = Get-Brush $Pal.Accent; $mk.Stroke = Get-Brush $Pal.Surface; $mk.StrokeThickness = 2
    [System.Windows.Controls.Canvas]::SetLeft($mk, $pc[$pc.Count - 1].X - 4); [System.Windows.Controls.Canvas]::SetTop($mk, $pc[$pc.Count - 1].Y - 4)
    [void]$cv.Children.Add($mk)
    $d0 = New-TB $pts[0].Data.ToString('dd/MM') 10 $Pal.TextDim
    [System.Windows.Controls.Canvas]::SetLeft($d0, $L); [System.Windows.Controls.Canvas]::SetTop($d0, $H - 14)
    [void]$cv.Children.Add($d0)
    $d1 = New-TB $pts[-1].Data.ToString('dd/MM HH:mm') 10 $Pal.TextDim
    [System.Windows.Controls.Canvas]::SetRight($d1, 4); [System.Windows.Controls.Canvas]::SetTop($d1, $H - 14)
    [void]$cv.Children.Add($d1)
    $cv.Tag = @{ Xs = $xs; Pc = $pc; Pts = $pts; Vals = $vals; Hover = $hover; Marker = $mk; Unit = $Unit }
    $cv.Add_MouseMove({
        param($s, $e)
        $t = $s.Tag; $x = $e.GetPosition($s).X
        $best = 0; $bd = [double]::MaxValue
        for ($i = 0; $i -lt $t.Xs.Count; $i++) { $dd = [Math]::Abs($t.Xs[$i] - $x); if ($dd -lt $bd) { $bd = $dd; $best = $i } }
        [System.Windows.Controls.Canvas]::SetLeft($t.Marker, $t.Pc[$best].X - 4); [System.Windows.Controls.Canvas]::SetTop($t.Marker, $t.Pc[$best].Y - 4)
        $t.Hover.Text = "{0}:  {1}{2}" -f $t.Pts[$best].Data.ToString('dd/MM/yyyy HH:mm'), [Math]::Round($t.Vals[$best], 1), $t.Unit
    })
    return $b
}

function Refresh-Trends {
    $days = @(1, 7, 30, 90)[[Math]::Max(0, $script:TrendDays.SelectedIndex)]
    $rows = @(Read-HistoryGui $days)
    $c = $script:CfgCache
    $a = if ($c) { $c.Alertas } else { $null }
    $thr = { param($n, $d) if ($a -and $null -ne $a.$n) { [double]$a.$n } else { $d } }
    $script:TrendGrid.Children.Clear()
    $cpuT = & $thr 'CpuMaxPct' 90; $ramT = & $thr 'RamMaxPct' 92; $comT = & $thr 'CommitMaxPct' 90; $dkT = & $thr 'DiscoLivreMinPct' 15; $latT = & $thr 'LatenciaDiscoMaxMs' 25
    [void]$script:TrendGrid.Children.Add((New-TrendChart $rows 'CPU' 'CPU' '%' $cpuT "limite $cpuT%" 100))
    [void]$script:TrendGrid.Children.Add((New-TrendChart $rows 'RAM' 'Memória em uso' '%' $ramT "limite $ramT%" 100))
    [void]$script:TrendGrid.Children.Add((New-TrendChart $rows 'Commit' 'Commit (memória virtual)' '%' $comT "limite $comT%" 100))
    [void]$script:TrendGrid.Children.Add((New-TrendChart $rows 'DiscoLivrePct' "Disco $env:SystemDrive livre" '%' $dkT "mínimo $dkT%" 100))
    [void]$script:TrendGrid.Children.Add((New-TrendChart $rows 'LatenciaMs' 'Latência de disco' ' ms' $latT "limite $latT ms"))
    $sMax = if ($a -and $a.SessoesMax -gt 0) { [double]$a.SessoesMax } else { $null }
    [void]$script:TrendGrid.Children.Add((New-TrendChart $rows 'Sessoes' 'Sessões RDP' '' $sMax 'limite'))
    $script:TrendInfo.Text = "{0} coleta(s) nos últimos {1} dia(s). Coletas vêm do diagnóstico, da execução agendada e da tarefa de alertas (a cada X min)." -f $rows.Count, $days
}

function Update-ScoreView {
    if (-not $script:ScoreBig) { return }
    if (Test-Path -LiteralPath $ScoreFile) {
        try {
            $n = Get-Content -LiteralPath $ScoreFile -Raw | ConvertFrom-Json
            $col = switch ($n.Faixa) { 'Excelente' { $Pal.Ok } 'Bom' { $Pal.Ok } 'Atencao' { $Pal.Warn } default { $Pal.Crit } }
            $script:ScoreBig.Text = "$($n.Nota)"; $script:ScoreBig.Foreground = Get-Brush $col
            $script:ScoreTxt.Text = "$(switch ("$($n.Faixa)") { 'Atencao' { 'Atenção' } 'Critico' { 'Crítico' } default { "$($n.Faixa)" } })  |  calculada em $($n.Data)  |  $($n.Criticos) crítico(s), $($n.Alertas) alerta(s)"
        } catch { }
    } else { $script:ScoreBig.Text = '--'; $script:ScoreTxt.Text = 'Ainda sem nota. Rode o diagnóstico completo ou gere o relatório para o cliente.' }
}

function Build-PageHealth {
    $root = New-Object System.Windows.Controls.StackPanel
    $s = New-Section 'Nota de saúde (0 a 100)' 'Parte de 100 e desconta pontos por itens críticos e de atenção do diagnóstico e por uso alto de recursos. O detalhe do cálculo sai no relatório.'
    $row = New-Row
    $script:ScoreBig = New-TB '--' 44 $Pal.TextStrong -Bold -Margin '0,0,22,0'
    [void]$row.Children.Add($script:ScoreBig)
    $script:ScoreTxt = New-TB '' 13 $Pal.Text -Margin '0,22,0,0'
    [void]$row.Children.Add($script:ScoreTxt)
    [void]$s.Panel.Children.Add($row)
    $r2 = New-Row
    [void]$r2.Children.Add((New-ActionButton 'Gerar relatório para o cliente' 'client_report' 'Primary' 'Roda o diagnóstico, calcula a nota e gera um HTML claro, com logo, pronto para imprimir em PDF'))
    [void]$r2.Children.Add((New-ActionButton 'Recalcular (diagnóstico completo)' 'diag_full'))
    [void]$s.Panel.Children.Add($r2)
    [void]$s.Panel.Children.Add((New-Hint 'Logo, nome da empresa e do cliente: página Configurações. No relatório, use o botão "Imprimir / salvar em PDF".' '0,0,0,6'))
    [void]$root.Children.Add($s.Border)

    $s2 = New-Section 'Tendência' 'Uma linha por indicador. Linha tracejada = limite dos alertas. Passe o mouse sobre o gráfico para ver cada coleta.'
    $r3 = New-Row
    $script:TrendDays = New-Object System.Windows.Controls.ComboBox
    $script:TrendDays.Width = 150; $script:TrendDays.Margin = '0,0,12,8'
    foreach ($d in 'Últimas 24 horas', 'Últimos 7 dias', 'Últimos 30 dias', 'Últimos 90 dias') { [void]$script:TrendDays.Items.Add($d) }
    $script:TrendDays.SelectedIndex = 2
    $script:TrendDays.Add_SelectionChanged({ Refresh-Trends })
    [void]$r3.Children.Add($script:TrendDays)
    [void]$r3.Children.Add((New-PlainButton 'Atualizar' { Refresh-Trends; Update-ScoreView }))
    [void]$r3.Children.Add((New-PlainButton 'Abrir CSV' { if (Test-Path -LiteralPath $HistoryFile) { Start-Process explorer.exe "/select,`"$HistoryFile`"" } else { Show-Msg 'Ainda não há histórico.' } }))
    [void]$s2.Panel.Children.Add($r3)
    $script:TrendGrid = New-Object System.Windows.Controls.WrapPanel
    [void]$s2.Panel.Children.Add($script:TrendGrid)
    $script:TrendInfo = New-TB '' 11 $Pal.TextDim -Margin '0,0,0,6'
    [void]$s2.Panel.Children.Add($script:TrendInfo)
    [void]$root.Children.Add($s2.Border)
    return $root
}

# ---------- ANTIVIRUS ----------
function Build-PageAv {
    $root = New-Object System.Windows.Controls.StackPanel
    $s = New-Section 'Exclusões sugeridas para o antivírus' 'Detecta o antivírus e sugere exclusões para FSLogix (lista oficial da Microsoft), WinThor, TSplus e fila de impressão, conforme o que existe neste servidor. Nada é aplicado sozinho: no Microsoft Defender, só as linhas que você selecionar e confirmar; outros antivírus só aparecem no relatório para configurar no console deles.'
    $r = New-Row
    [void]$r.Children.Add((New-ActionButton 'Detectar antivírus e listar sugestões' 'av_list' 'Primary'))
    [void]$s.Panel.Children.Add($r)
    $script:AvGrid = New-Grid 360 -Multi
    [void]$s.Panel.Children.Add($script:AvGrid)
    $script:AvInfo = New-TB 'Selecione as linhas (Ctrl/Shift) e clique em Aplicar. Linhas com JaExiste = True já estão no Defender.' 11 $Pal.TextDim -Margin '0,0,0,8'
    [void]$s.Panel.Children.Add($script:AvInfo)
    $r2 = New-Row
    [void]$r2.Children.Add((New-ActionButton 'Aplicar selecionadas no Defender' 'av_apply' 'Danger'))
    [void]$s.Panel.Children.Add($r2)
    [void]$root.Children.Add($s.Border)
    return $root
}

# ---------- CONFIGURACOES ----------
$script:CfgCache = $null
$script:CfgFields = @{}

function Load-ConfigGui {
    # Le a configuracao pelo proprio motor (com os valores padrao preenchidos)
    try {
        $ps = [powershell]::Create()
        [void]$ps.AddScript("function Write-Host {}; `$null = . '$($LibPath -replace "'", "''")' -Acao Biblioteca; ConvertTo-Json -InputObject (Get-SuiteConfig) -Depth 8")
        $out = $ps.Invoke()
        $ps.Dispose()
        $script:CfgCache = ($out -join "`n") | ConvertFrom-Json
    } catch { $script:CfgCache = $null }
    return $script:CfgCache
}

function Add-CfgField {
    param($Panel, [string]$Key, [string]$Label, $Value, [int]$Width = 90)
    $f = New-Field $Label ([string]$Value) $Width
    $script:CfgFields[$Key] = $f.Box
    [void]$Panel.Children.Add($f.Panel)
}

function Add-CfgCheck {
    param($Panel, [string]$Key, [string]$Label, $Value)
    $c = New-Check $Label ([bool]$Value)
    $c.Margin = '0,4,22,8'
    $script:CfgFields[$Key] = $c
    [void]$Panel.Children.Add($c)
}

function Build-PageConfig {
    $c = Load-ConfigGui
    $root = New-Object System.Windows.Controls.StackPanel
    if (-not $c) { [void]$root.Children.Add((New-TB 'Não foi possível ler a configuração. Veja o log.' 13 $Pal.Crit)); return $root }
    [void]$root.Children.Add((New-Hint "Arquivo: $env:ProgramData\WTS_Suite\WTS_Suite.config.json (acesso só Administradores e SYSTEM). Nenhuma senha fica no arquivo nem no script." '0,0,0,10'))

    $s = New-Section 'Empresa e relatório para o cliente' 'Aparecem no cabeçalho e no rodapé do relatório. Logo: PNG, JPG ou SVG até 2 MB (fica embutido no HTML).'
    $r = New-Row
    Add-CfgField $r 'Empresa.Nome' 'Sua empresa:' $c.Empresa.Nome 220
    Add-CfgField $r 'Empresa.Cliente' 'Cliente:' $c.Empresa.Cliente 220
    Add-CfgField $r 'Empresa.Contato' 'Contato (rodapé):' $c.Empresa.Contato 240
    [void]$s.Panel.Children.Add($r)
    $r2 = New-Row
    Add-CfgField $r2 'Empresa.Logo' 'Logo:' $c.Empresa.Logo 420
    [void]$r2.Children.Add((New-PlainButton 'Procurar...' {
        $dlg = New-Object Microsoft.Win32.OpenFileDialog
        $dlg.Filter = 'Imagens|*.png;*.jpg;*.jpeg;*.svg;*.gif'
        if ($dlg.ShowDialog($Window)) { $script:CfgFields['Empresa.Logo'].Text = $dlg.FileName }
    }))
    [void]$s.Panel.Children.Add($r2)
    [void]$root.Children.Add($s.Border)

    $a = $c.Alertas
    $s2 = New-Section 'Alertas' 'A tarefa de alertas roda como SYSTEM a cada X minutos: grava o histórico e, com "Enviar alertas" ligado, avisa no Teams e/ou e-mail quando um limite é passado (repete só depois do intervalo de repetição) e quando volta ao normal. Somente leitura: não altera nada no servidor.'
    $r3 = New-Row
    Add-CfgCheck $r3 'Alertas.Ativo' 'Enviar alertas' $a.Ativo
    Add-CfgField $r3 'Alertas.IntervaloMin' 'Coletar a cada (min):' $a.IntervaloMin 50
    Add-CfgField $r3 'Alertas.RepetirAposHoras' 'Repetir o mesmo alerta após (h):' $a.RepetirAposHoras 50
    [void]$s2.Panel.Children.Add($r3)
    $r4 = New-Row
    Add-CfgField $r4 'Alertas.CpuMaxPct' 'CPU max %:' $a.CpuMaxPct 50
    Add-CfgField $r4 'Alertas.RamMaxPct' 'RAM max %:' $a.RamMaxPct 50
    Add-CfgField $r4 'Alertas.CommitMaxPct' 'Commit max %:' $a.CommitMaxPct 50
    Add-CfgField $r4 'Alertas.DiscoLivreMinPct' 'Disco livre min %:' $a.DiscoLivreMinPct 50
    Add-CfgField $r4 'Alertas.DiscoLivreMinGB' 'Disco livre min GB:' $a.DiscoLivreMinGB 50
    Add-CfgField $r4 'Alertas.LatenciaDiscoMaxMs' 'Latência max ms:' $a.LatenciaDiscoMaxMs 50
    Add-CfgField $r4 'Alertas.SessoesMax' 'Sessões max (0 = sem):' $a.SessoesMax 50
    Add-CfgField $r4 'Alertas.ServicosCriticos' 'Serviços que não podem parar:' (@($a.ServicosCriticos) -join ', ') 220
    [void]$s2.Panel.Children.Add($r4)
    $r5 = New-Row
    Add-CfgField $r5 'Alertas.Teams.WebhookUrl' 'Teams (URL do webhook do Workflows):' $a.Teams.WebhookUrl 520
    [void]$s2.Panel.Children.Add($r5)
    $r6 = New-Row
    Add-CfgField $r6 'Alertas.Email.Servidor' 'SMTP:' $a.Email.Servidor 180
    Add-CfgField $r6 'Alertas.Email.Porta' 'Porta:' $a.Email.Porta 64
    Add-CfgCheck $r6 'Alertas.Email.Ssl' 'SSL/TLS' $a.Email.Ssl
    Add-CfgCheck $r6 'Alertas.Email.UsarCredencial' 'Exige login' $a.Email.UsarCredencial
    [void]$s2.Panel.Children.Add($r6)
    $r7 = New-Row
    Add-CfgField $r7 'Alertas.Email.De' 'Remetente:' $a.Email.De 220
    Add-CfgField $r7 'Alertas.Email.Para' 'Destinatários (vírgula):' (@($a.Email.Para) -join ', ') 320
    [void]$s2.Panel.Children.Add($r7)
    $r8 = New-Row
    [void]$r8.Children.Add((New-ActionButton 'Salvar credencial SMTP' 'cfg_smtp' 'Act' 'Pede usuário e senha e guarda criptografado (DPAPI desta máquina). A senha nunca vai para o arquivo de configuração.'))
    [void]$r8.Children.Add((New-ActionButton 'Enviar alerta de teste' 'alert_test'))
    [void]$r8.Children.Add((New-ActionButton 'Criar/atualizar tarefa de alertas' 'alert_task' 'Primary'))
    [void]$r8.Children.Add((New-ActionButton 'Remover tarefa de alertas' 'alert_remove'))
    [void]$s2.Panel.Children.Add($r8)
    [void]$s2.Panel.Children.Add((New-Hint 'Salve a configuração antes de testar ou criar a tarefa. Teams: crie no canal um fluxo do Workflows "Enviar alertas de webhook para um canal" e cole a URL.' '0,0,0,6'))
    [void]$root.Children.Add($s2.Border)

    $u = $c.Atualizacao
    $s3 = New-Section 'Atualização da suíte' "Versão instalada: $LocalVersion. A suíte só busca na pasta configurada (ex.: \\servidor\TI\WTS_Suite) e sempre pede confirmação antes de atualizar. Antes de copiar, confere a sintaxe e, se marcado, a assinatura digital. Os arquivos antigos vão para o backup (Rollback)."
    $r9 = New-Row
    Add-CfgField $r9 'Atualizacao.Origem' 'Pasta de origem:' $u.Origem 380
    Add-CfgCheck $r9 'Atualizacao.VerificarAoAbrir' 'Verificar ao abrir' $u.VerificarAoAbrir
    Add-CfgCheck $r9 'Atualizacao.ExigirAssinatura' 'Exigir assinatura digital valida' $u.ExigirAssinatura
    [void]$s3.Panel.Children.Add($r9)
    $r10 = New-Row
    [void]$r10.Children.Add((New-ActionButton 'Verificar agora' 'upd_check'))
    [void]$r10.Children.Add((New-ActionButton 'Atualizar' 'upd_apply' 'Primary'))
    [void]$s3.Panel.Children.Add($r10)
    [void]$root.Children.Add($s3.Border)

    $o = $c.Oracle
    $s4 = New-Section 'Oracle e WinThor' 'Limites usados na checagem de latência até o banco. Aliases: deixe vazio para testar todos do tnsnames.ora (até 15).'
    $r11 = New-Row
    Add-CfgField $r11 'Oracle.Aliases' 'Aliases (vírgula):' (@($o.Aliases) -join ', ') 240
    Add-CfgField $r11 'Oracle.LatenciaAlertaMs' 'Alerta a partir de (ms):' $o.LatenciaAlertaMs 50
    Add-CfgField $r11 'Oracle.LatenciaCriticaMs' 'Crítico a partir de (ms):' $o.LatenciaCriticaMs 50
    [void]$s4.Panel.Children.Add($r11)
    [void]$root.Children.Add($s4.Border)

    $r12 = New-Row
    [void]$r12.Children.Add((New-ActionButton 'Salvar configuração' 'cfg_save' 'Primary'))
    [void]$r12.Children.Add((New-PlainButton 'Recarregar' { $Pages.Remove('cfg'); Show-Page 'cfg' }))
    [void]$root.Children.Add($r12)
    return $root
}

function Get-ConfigFromUi {
    $f = $script:CfgFields
    $num = {
        param($k, [double]$min, [double]$max)
        $v = 0.0
        if (-not [double]::TryParse(($f[$k].Text -replace ',', '.'), [Globalization.NumberStyles]::Float, $Inv, [ref]$v) -or $v -lt $min -or $v -gt $max) { throw "Valor inválido em '$k' (use de $min a $max)." }
        return $v
    }
    $list = { param($k) @($f[$k].Text -split '[,;]+' | ForEach-Object { $_.Trim() } | Where-Object { $_ }) }
    $to = & $list 'Alertas.Email.Para'
    foreach ($m in $to) { if ($m -notmatch '^[^@\s]+@[^@\s]+\.[^@\s]+$') { throw "E-mail inválido: $m" } }
    if ($f['Alertas.Email.De'].Text -and $f['Alertas.Email.De'].Text -notmatch '^[^@\s]+@[^@\s]+\.[^@\s]+$') { throw 'Remetente inválido.' }
    $url = $f['Alertas.Teams.WebhookUrl'].Text.Trim()
    if ($url -and $url -notmatch '^https://') { throw 'A URL do Teams precisa começar com https://' }
    return [ordered]@{
        Empresa = [ordered]@{ Nome = $f['Empresa.Nome'].Text.Trim(); Logo = $f['Empresa.Logo'].Text.Trim(); Contato = $f['Empresa.Contato'].Text.Trim(); Cliente = $f['Empresa.Cliente'].Text.Trim() }
        Alertas = [ordered]@{
            Ativo = [bool]$f['Alertas.Ativo'].IsChecked; IntervaloMin = [int](& $num 'Alertas.IntervaloMin' 5 1440); RepetirAposHoras = (& $num 'Alertas.RepetirAposHoras' 0 168)
            DiscoLivreMinPct = (& $num 'Alertas.DiscoLivreMinPct' 1 90); DiscoLivreMinGB = (& $num 'Alertas.DiscoLivreMinGB' 0 10000)
            RamMaxPct = (& $num 'Alertas.RamMaxPct' 10 100); CommitMaxPct = (& $num 'Alertas.CommitMaxPct' 10 100); CpuMaxPct = (& $num 'Alertas.CpuMaxPct' 10 100)
            LatenciaDiscoMaxMs = (& $num 'Alertas.LatenciaDiscoMaxMs' 1 5000); SessoesMax = [int](& $num 'Alertas.SessoesMax' 0 5000)
            ServicosCriticos = @(& $list 'Alertas.ServicosCriticos')
            Teams = [ordered]@{ WebhookUrl = $url }
            Email = [ordered]@{ Servidor = $f['Alertas.Email.Servidor'].Text.Trim(); Porta = [int](& $num 'Alertas.Email.Porta' 1 65535); Ssl = [bool]$f['Alertas.Email.Ssl'].IsChecked
                                De = $f['Alertas.Email.De'].Text.Trim(); Para = @($to); UsarCredencial = [bool]$f['Alertas.Email.UsarCredencial'].IsChecked }
        }
        Atualizacao = [ordered]@{ Origem = $f['Atualizacao.Origem'].Text.Trim(); ExigirAssinatura = [bool]$f['Atualizacao.ExigirAssinatura'].IsChecked; VerificarAoAbrir = [bool]$f['Atualizacao.VerificarAoAbrir'].IsChecked }
        Oracle = [ordered]@{ Aliases = @(& $list 'Oracle.Aliases'); LatenciaAlertaMs = (& $num 'Oracle.LatenciaAlertaMs' 1 1000); LatenciaCriticaMs = (& $num 'Oracle.LatenciaCriticaMs' 1 5000) }
    }
}

# ---------- VERIFICACAO DE ATUALIZACAO AO ABRIR (segundo plano) ----------
$UpdScript = @'
param($cfgFile)
$r = @{}
try {
    if (Test-Path -LiteralPath $cfgFile) {
        $c = Get-Content -LiteralPath $cfgFile -Raw | ConvertFrom-Json
        if ($c.Atualizacao.VerificarAoAbrir -ne $false -and $c.Atualizacao.Origem) {
            $f = Join-Path $c.Atualizacao.Origem 'WTS_Suite.ps1'
            if (Test-Path -LiteralPath $f) {
                foreach ($l in (Get-Content -LiteralPath $f -TotalCount 400)) { if ($l -match "^\`$script:SuiteVersion\s*=\s*'([\d.]+)'") { $r.Remote = $Matches[1]; break } }
            }
        }
    }
} catch { }
$r
'@
$script:UpdTask = $null
function Start-UpdateCheck {
    $ps = [powershell]::Create()
    [void]$ps.AddScript($UpdScript).AddArgument((Join-Path $env:ProgramData 'WTS_Suite\WTS_Suite.config.json'))
    $script:UpdTask = @{ PS = $ps; Handle = $ps.BeginInvoke() }
}

# ------------------------------------------------------------------------------
# Acoes (o que cada botao executa)
# ------------------------------------------------------------------------------
# ---------- ANALISE INTELIGENTE ----------
$SmartLastFile = Join-Path $LogRoot 'WTS_Analise\UltimaAnalise.json'
$script:SmartChecks = New-Object System.Collections.ArrayList
$script:SmartData = $null
$SmartRiskLevel = @{ 'Seguro' = 'ok'; 'Moderado' = 'warn'; 'Janela de manutencao' = 'crit' }

function Build-PageSmart {
    $root = New-Object System.Windows.Controls.StackPanel
    $s = New-Section 'Análise inteligente' 'Examina o servidor com tudo o que a suíte sabe verificar, simula cada otimização e mostra o que está errado, por que importa e como corrigir. A análise não altera nada: só o que você marcar é aplicado, com backup para desfazer.'
    $row = New-Row
    [void]$row.Children.Add((New-ActionButton 'Analisar o servidor' 'smart_run' 'Primary' 'Somente leitura. Leva de 1 a 3 minutos.'))
    $script:SmartWU = New-Check 'Incluir Windows Update (mais lento)' $false 'Consulta atualizações pendentes; pode levar vários minutos'
    $script:SmartWU.Margin = '8,8,0,0'
    [void]$row.Children.Add($script:SmartWU)
    [void]$s.Panel.Children.Add($row)
    $sum = New-Object System.Windows.Controls.StackPanel
    $sum.Orientation = 'Horizontal'; $sum.Margin = '0,8,0,4'
    $script:SmartScore = New-TB '--' 40 $Pal.TextStrong -Bold -Margin '0,0,18,0'
    [void]$sum.Children.Add($script:SmartScore)
    $script:SmartSummary = New-TB 'Ainda sem análise. Clique em "Analisar o servidor".' 13 $Pal.Text -Margin '0,8,0,0'
    $script:SmartSummary.MaxWidth = 900
    [void]$sum.Children.Add($script:SmartSummary)
    [void]$s.Panel.Children.Add($sum)
    [void]$s.Panel.Children.Add((New-Hint 'Pontuação de 0 a 100: parte de 100 e desconta por sugestão em aberto (crítico 15, alto 8, médio 4, baixo 1). Ajustes de reboot ou logon contam como resolvidos assim que gravados.'))
    [void]$root.Children.Add($s.Border)

    $s2 = New-Section 'Sugestões' 'As recomendadas já vem marcadas: são seguras com usuários conectados. Itens Moderado ou Janela de manutenção ficam desmarcados para você decidir. Itens manuais mostram onde resolver.'
    $bar = New-Row
    [void]$bar.Children.Add((New-PlainButton 'Marcar recomendadas' { Set-SmartChecks 'rec' }))
    [void]$bar.Children.Add((New-PlainButton 'Marcar todas' { Set-SmartChecks 'all' }))
    [void]$bar.Children.Add((New-PlainButton 'Desmarcar todas' { Set-SmartChecks 'none' }))
    [void]$bar.Children.Add((New-ActionButton 'Aplicar selecionadas' 'smart_apply' 'Primary' 'Aplica com backup (Rollback na página Ferramentas). Nada reinicia servidor, rede, TermService ou Spooler.'))
    [void]$s2.Panel.Children.Add($bar)
    $script:SmartSelInfo = New-TB '' 12 $Pal.TextDim -Margin '0,0,0,8'
    [void]$s2.Panel.Children.Add($script:SmartSelInfo)
    $script:SmartList = New-Object System.Windows.Controls.StackPanel
    [void]$s2.Panel.Children.Add($script:SmartList)
    [void]$root.Children.Add($s2.Border)
    return $root
}

function Set-SmartChecks {
    param([string]$Mode)
    foreach ($c in $script:SmartChecks) {
        $f = $c.Tag
        $c.IsChecked = switch ($Mode) { 'rec' { [bool]$f.Recomendada } 'all' { $true } default { $false } }
    }
    Update-SmartSelInfo
}

function Update-SmartSelInfo {
    if (-not $script:SmartSelInfo) { return }
    $sel = @($script:SmartChecks | Where-Object { $_.IsChecked })
    $risky = @($sel | Where-Object { $_.Tag.Risco -ne 'Seguro' })
    $script:SmartSelInfo.Text = ("{0} de {1} correção(ões) automática(s) marcada(s){2}" -f $sel.Count, $script:SmartChecks.Count, $(if ($risky.Count) { ", $($risky.Count) com risco moderado ou que pede janela de manutenção" } else { '' }))
}

function New-SmartCard {
    param($F)
    $si = $SevInfo[[string]$F.Severidade]; if (-not $si) { $si = $SevInfo.Baixo }
    $sevFill = $Pal[$si[3]]
    $card = New-Object System.Windows.Controls.Border
    $card.Background = Get-Brush $Pal.Surface; $card.BorderBrush = Get-Brush $Pal.Border; $card.BorderThickness = '1'
    $card.CornerRadius = '10'; $card.Padding = '10,10,14,10'; $card.Margin = '0,0,0,10'
    $dock = New-Object System.Windows.Controls.DockPanel
    $card.Child = $dock
    $stripe = New-Object System.Windows.Controls.Border
    $stripe.Width = 4; $stripe.CornerRadius = '2'; $stripe.Background = Get-Brush $sevFill; $stripe.Margin = '0,0,14,0'
    [System.Windows.Controls.DockPanel]::SetDock($stripe, 'Left')
    [void]$dock.Children.Add($stripe)

    $left = New-Object System.Windows.Controls.StackPanel
    $left.Width = 34; $left.Margin = '0,2,6,0'
    [System.Windows.Controls.DockPanel]::SetDock($left, 'Left')
    if ($F.Ignorada) { $card.Opacity = 0.55 }
    if ($F.Automatica -and -not $F.Ignorada) {
        $cb = New-Object System.Windows.Controls.CheckBox
        $cb.IsChecked = [bool]$F.Recomendada; $cb.Tag = $F
        $cb.ToolTip = 'Marque para aplicar esta correção'
        $cb.Add_Click({ Update-SmartSelInfo })
        [void]$script:SmartChecks.Add($cb)
        [void]$left.Children.Add($cb)
    } else {
        [void]$left.Children.Add((New-TB 'M' 13 $Pal.TextFaint -Bold -Margin '4,1,0,0'))
    }
    [void]$dock.Children.Add($left)

    $body = New-Object System.Windows.Controls.StackPanel
    $hd = New-Object System.Windows.Controls.WrapPanel
    $pill = New-Pill $si[1] $si[2]; $pill.Margin = '0,0,10,0'
    [void]$hd.Children.Add($pill)
    [void]$hd.Children.Add((New-TB ([string]$F.Titulo) 14 $Pal.TextStrong -Bold -Margin '0,0,10,0'))
    [void]$hd.Children.Add((New-TB ([string]$F.Categoria) 11.5 $Pal.TextFaint -Margin '0,3,0,0'))
    if ($F.Ignorada) { [void]$hd.Children.Add((New-TB '   ignorada (não conta na pontuação)' 11.5 $Pal.TextFaint -Margin '0,3,0,0')) }
    elseif ($F.Prioridade -gt 0) { [void]$hd.Children.Add((New-TB ("   comece por aqui ({0})" -f $F.Prioridade) 11.5 $Pal.Ok -Bold -Margin '0,3,0,0')) }
    elseif ($F.Recomendada) { [void]$hd.Children.Add((New-TB '   recomendada' 11.5 $Pal.Ok -Margin '0,3,0,0')) }
    [void]$body.Children.Add($hd)
    [void]$body.Children.Add((New-TB ([string]$F.Problema) 13 $Pal.Text -Margin '0,6,0,0'))
    if ($F.PorQue) { [void]$body.Children.Add((New-TB ([string]$F.PorQue) 12 $Pal.TextDim -Margin '0,3,0,0')) }
    $fix = New-TB '' 12.5 $Pal.Text -Margin '0,6,0,0'
    $r1 = New-Object System.Windows.Documents.Run('Correção: '); $r1.FontWeight = [System.Windows.FontWeights]::SemiBold; $r1.Foreground = Get-Brush $Pal.Accent
    [void]$fix.Inlines.Add($r1); [void]$fix.Inlines.Add((New-Object System.Windows.Documents.Run([string]$F.Correcao)))
    [void]$body.Children.Add($fix)

    if ($F.Ganho) { [void]$body.Children.Add((New-TB ("Ganho estimado: {0}" -f $F.Ganho) 12 $Pal.Ok -Margin '0,4,0,0')) }
    $meta = New-Object System.Windows.Controls.WrapPanel
    $meta.Margin = '0,6,0,0'
    if ($F.Automatica) {
        $rl = $SmartRiskLevel[[string]$F.Risco]; if (-not $rl) { $rl = 'neutral' }
        $pill = New-Pill ("Risco: {0}" -f $(if ($F.Risco -eq 'Janela de manutencao') { 'Janela de manutenção' } else { $F.Risco })) $rl; $pill.Margin = '0,0,10,0'
        [void]$meta.Children.Add($pill)
        [void]$meta.Children.Add((New-TB ("Vale: {0}" -f $F.Quando) 11.5 $Pal.TextDim -Margin '0,2,14,0'))
        [void]$meta.Children.Add((New-TB ("Usuários: {0}" -f $F.Usuarios) 11.5 $Pal.TextDim -Margin '0,2,14,0'))
        if ($F.Digitar) { [void]$meta.Children.Add((New-TB ("pede confirmação digitada ({0})" -f $F.Digitar) 11.5 $Pal.Warn -Margin '0,2,14,0')) }
    } else {
        $pill = New-Pill 'Manual' 'neutral'; $pill.Margin = '0,0,10,0'
        [void]$meta.Children.Add($pill)
        if ($F.Pagina -and $NavItems.Contains([string]$F.Pagina)) {
            $go = New-PlainButton ("Abrir: {0}" -f $NavItems[[string]$F.Pagina][1]) { param($sd, $e) Show-Page ([string]$sd.Tag) }
            $go.Tag = [string]$F.Pagina; $go.MinHeight = 26; $go.Margin = '0,0,8,0'; $go.FontSize = 11.5
            [void]$meta.Children.Add($go)
        }
    }
    $ig = New-PlainButton $(if ($F.Ignorada) { 'Voltar a considerar' } else { 'Ignorar' }) { param($sd, $e) $script:SmartIgnoreReq = $sd.Tag; Invoke-ActionKey 'smart_ignore' }
    $ig.Tag = @{ Id = [string]$F.Id; On = (-not [bool]$F.Ignorada); Titulo = [string]$F.Titulo }; $ig.MinHeight = 26; $ig.Margin = '0,0,8,0'; $ig.FontSize = 11.5
    $ig.ToolTip = 'Use quando a sugestão não se aplica a este servidor (ex.: bloqueio proposital). Ela sai da pontuação e não volta a vir marcada.'
    [void]$meta.Children.Add($ig)
    $det = @($F.Detalhes | Where-Object { $_ })
    if ($det.Count -gt 0) {
        $dt = New-TB (($det | Select-Object -First 40) -join "`n") 11.5 $Pal.TextDim -Margin '0,6,0,2'
        $dt.FontFamily = 'Consolas'; $dt.Visibility = 'Collapsed'
        $tg = New-PlainButton ("Ver detalhes ({0})" -f $det.Count) { param($sd, $e) $x = $sd.Tag; $x.Visibility = $(if ($x.Visibility -eq 'Visible') { 'Collapsed' } else { 'Visible' }) }
        $tg.Tag = $dt; $tg.MinHeight = 26; $tg.Margin = '0,0,8,0'; $tg.FontSize = 11.5
        [void]$meta.Children.Add($tg)
        [void]$body.Children.Add($meta)
        [void]$body.Children.Add($dt)
    } else { [void]$body.Children.Add($meta) }
    [void]$dock.Children.Add($body)
    return $card
}

function Update-SmartView {
    param($Result, [string]$Origin = '')
    if (-not $Result) { return }
    $script:SmartData = $Result
    Update-DashSmart
    if (-not $script:SmartList) { return }
    $script:SmartChecks.Clear()
    $script:SmartList.Children.Clear()
    $sug = @($Result.Sugestoes | Where-Object { $_ })
    $col = switch ([string]$Result.Faixa) { 'Excelente' { $Pal.Ok } 'Bom' { $Pal.Ok } 'Atencao' { $Pal.Warn } default { $Pal.Crit } }
    $script:SmartScore.Text = "$($Result.Pontuacao)"; $script:SmartScore.Foreground = Get-Brush $col
    $when = try { ([datetime]$Result.Data).ToString('dd/MM/yyyy HH:mm') } catch { "$($Result.Data)" }
    $nIgn = @($sug | Where-Object { $_.Ignorada }).Count
    $sug = @($sug | Where-Object { -not $_.Ignorada }) + @($sug | Where-Object { $_.Ignorada })
    $cnt = @{}; foreach ($k in 'Critico', 'Alto', 'Medio', 'Baixo') { $cnt[$k] = @($sug | Where-Object { $_.Severidade -eq $k -and -not $_.Ignorada }).Count }
    $auto = @($sug | Where-Object { $_.Automatica -and -not $_.Ignorada }).Count
    $open = $sug.Count - $nIgn
    $line3 = if ($Result.Tendencia) { "`nEventos de 7 dias: $(if ($Result.SinaisEventos) { $Result.SinaisEventos } else { 'nada relevante' }). Tendencia: $($Result.Tendencia)." } else { '' }
    $script:SmartSummary.Text = ("{0}  |  análise de {1}{2}`n{3} sugestão(ões): {4} crítica(s), {5} alta(s), {6} média(s), {7} baixa(s). {8} com correção automática, {9} manual(is){10}.`n{11}, {12} sessão(ões), {13} GB de RAM. Nota de saúde: {14}.{15}" -f `
        $(switch ([string]$Result.Faixa) { 'Atencao' { 'Atenção' } 'Critico' { 'Crítico' } default { "$($Result.Faixa)" } }), $when, $(if ($Origin) { " ($Origin)" } else { '' }), $open, $cnt.Critico, $cnt.Alto, $cnt.Medio, $cnt.Baixo, $auto, ($open - $auto), $(if ($nIgn) { ", $nIgn ignorada(s)" } else { '' }), $Result.Plataforma, $Result.Sessoes, $Result.RamGB, $Result.NotaSaude, $line3)
    if ($sug.Count -eq 0) {
        [void]$script:SmartList.Children.Add((New-TB 'Nenhum problema encontrado. O servidor já está otimizado.' 14 $Pal.Ok -Margin '0,4,0,8'))
    } else {
        foreach ($f in $sug) { [void]$script:SmartList.Children.Add((New-SmartCard $f)) }
    }
    Update-SmartSelInfo
}

function Load-SmartLast {
    if (-not (Test-Path -LiteralPath $SmartLastFile)) { return }
    try { Update-SmartView (Get-Content -LiteralPath $SmartLastFile -Raw -Encoding UTF8 | ConvertFrom-Json) 'última salva' } catch { }
}

function Get-SmartApplyRequest {
    $sel = @($script:SmartChecks | Where-Object { $_.IsChecked } | ForEach-Object { $_.Tag })
    if ($sel.Count -eq 0) { Show-Msg 'Marque ao menos uma sugestão com correção automática.' 'Warning'; return $null }
    $lines = @($sel | ForEach-Object { " - {0}  [{1}; vale: {2}]" -f $_.Titulo, $_.Risco, $_.Quando })
    $risky = @($sel | Where-Object { $_.Risco -ne 'Seguro' })
    $txt = "Aplicar $($sel.Count) correção(ões)?`n`n" + (($lines | Select-Object -First 20) -join "`n")
    if ($lines.Count -gt 20) { $txt += "`n ... e mais $($lines.Count - 20)" }
    if ($risky.Count) { $txt += "`n`nAtenção, $($risky.Count) item(ns) não são 100% sem efeito:`n" + (($risky | ForEach-Object { " - $($_.Titulo): $($_.Usuarios)" }) -join "`n") }
    $txt += "`n`nTudo com backup (Rollback em Ferramentas). Nada reinicia servidor, rede, TermService ou Spooler."
    if (-not (Ask-YesNo $txt)) { return $null }
    $typed = @()
    foreach ($w in @($sel | Where-Object { $_.Digitar } | ForEach-Object { [string]$_.Digitar } | Sort-Object -Unique)) {
        $who = ($sel | Where-Object { $_.Digitar -eq $w } | ForEach-Object Titulo) -join ', '
        if (Ask-Typed $w "$who pode afetar usuários conectados.") { $typed += $w } else { Add-LogLine "  '$who' não será aplicado (confirmação digitada não feita)." 'Yellow' }
    }
    return @{ Vars = @{ GuiSmartIds = [string[]]@($sel | ForEach-Object { [string]$_.Id }) }; Answers = (@($true) * 60); Typed = $typed }
}

function Get-DiagVars {
    if (-not $script:DiagWU) { return @{ Aud_WindowsUpdate = $true; Run_DiskSpd = $false } }
    return @{ Aud_WindowsUpdate = [bool]$script:DiagWU.IsChecked; Run_DiskSpd = [bool]$script:DiagDS.IsChecked }
}

$Actions = @{
    smart_run       = @{ T = 'Analise inteligente'; Raw = $true; B = 'Run-SmartAnalysis -WindowsUpdate:$GuiSmartWU'; Pre = { @{ Vars = @{ GuiSmartWU = [bool]($script:SmartWU -and $script:SmartWU.IsChecked) } } }; After = { Update-SmartView $sync.Extra; Update-ScoreView } }
    smart_ignore    = @{ T = 'Ignorar ou reconsiderar sugestao'; Raw = $true; B = 'Set-SmartIgnored -Id $GuiSmartIgnId -On $GuiSmartIgnOn'; Pre = {
                          $q = $script:SmartIgnoreReq
                          if (-not $q) { return $null }
                          if ($q.On -and -not (Ask-YesNo "Ignorar '$($q.Titulo)' neste servidor?`nEla sai da pontuação e não volta a vir marcada. Dá para voltar atrás no mesmo cartão.")) { return $null }
                          @{ Vars = @{ GuiSmartIgnId = [string]$q.Id; GuiSmartIgnOn = [bool]$q.On } } }; After = { if ($sync.Extra) { Update-SmartView $sync.Extra 'última salva' } } }
    smart_apply     = @{ T = 'Aplicar sugestoes da analise'; Raw = $true; B = 'Run-SmartApply -Ids $GuiSmartIds'; Pre = { Get-SmartApplyRequest }; After = { Update-SmartView $sync.Extra 'reanálise após aplicar'; if ($script:BkList) { Load-Backups } } }
    diag_full       = @{ T = 'Diagnostico completo'; Raw = $true; B = 'Run-Diagnostics'; Pre = { @{ Vars = (Get-DiagVars) } }; After = { Update-ScoreView } }
    client_report   = @{ T = 'Relatorio para o cliente'; Raw = $true; B = 'Run-ClientReport'; Pre = { @{ Vars = (Get-DiagVars) } }; After = { Update-ScoreView; if ($sync.LastHtml -and (Test-Path -LiteralPath $sync.LastHtml)) { Start-Process $sync.LastHtml } } }
    diag_oracle     = @{ T = 'Oracle e WinThor'; B = '$script:DryRun = $true; Invoke-Module ''Oracle e WinThor'' $true { Diag-OracleWinThor }' }
    av_list         = @{ T = 'Antivirus e exclusoes'; B = 'Invoke-Module ''Antivirus'' $true { $null = Diag-Antivirus }'; After = {
                          $list = @($sync.Extra)
                          $script:AvGrid.ItemsSource = $list
                          $script:AvInfo.Text = ("{0} sugestão(ões), {1} já aplicada(s) no Defender. Selecione as linhas e clique em Aplicar." -f $list.Count, @($list | Where-Object { $_.JaExiste }).Count)
                      } }
    av_apply        = @{ T = 'Aplicar exclusoes no Defender'; B = 'Apply-DefenderExclusions -Items $GuiAvItems'; Pre = {
                          $sel = @($script:AvGrid.SelectedItems | Where-Object { -not $_.JaExiste })
                          if ($sel.Count -eq 0) { Show-Msg 'Selecione na tabela as sugestões que ainda não existem no Defender.' 'Warning'; return $null }
                          $txt = ($sel | Select-Object -First 15 | ForEach-Object { "$($_.Tipo): $($_.Valor)" }) -join "`n"
                          if (-not (Ask-YesNo "Adicionar $($sel.Count) exclusão(ões) no Microsoft Defender?`nEsses itens deixam de ser escaneados em tempo real. Com backup (Rollback).`n`n$txt")) { return $null }
                          @{ Vars = @{ GuiAvItems = $sel }; Answers = @($true) } }; After = { $script:AvGrid.ItemsSource = $null; $script:AvInfo.Text = 'Aplicado. Liste de novo para conferir.' } }
    cfg_save        = @{ T = 'Salvar configuracao'; B = 'Save-SuiteConfig (ConvertTo-PlainHashtable ($GuiCfgJson | ConvertFrom-Json))'; Pre = {
                          try { $cfg = Get-ConfigFromUi } catch { Show-Msg $_.Exception.Message 'Warning'; return $null }
                          $json = ConvertTo-Json -InputObject $cfg -Depth 8
                          $script:CfgCache = $json | ConvertFrom-Json
                          @{ Vars = @{ GuiCfgJson = $json } } }; After = { Start-DashRefresh } }
    cfg_smtp        = @{ T = 'Salvar credencial SMTP'; B = 'Save-SmtpCredential (Get-Credential)'; Pre = {
                          $c = Get-Credential -Message 'Usuário e senha do servidor SMTP'
                          if (-not $c) { return $null }
                          @{ Vars = @{ Credential = $c } } } }
    alert_test      = @{ T = 'Alerta de teste'; B = 'Run-Alerts -Test' }
    alert_task      = @{ T = 'Tarefa de alertas'; B = 'Install-AlertSchedule'; Confirm = 'Criar (ou atualizar) a tarefa de alertas como SYSTEM? Ela só lê métricas, grava o histórico e envia avisos. A suíte é copiada para C:\ProgramData\WTS_Suite.'; After = { Start-DashRefresh } }
    alert_remove    = @{ T = 'Remover tarefa de alertas'; B = 'Remove-AlertSchedule'; Confirm = 'Remover a tarefa de alertas? O histórico para de ser coletado a cada X minutos.'; After = { Start-DashRefresh } }
    upd_check       = @{ T = 'Verificar atualizacao'; B = '$i = Get-SuiteUpdateInfo; Add-Audit ''Atualizacao'' ''Verificacao'' $(if ($i.Disponivel) { ''ALERTA'' } else { ''INFO'' }) ("Instalada {0}. {1}" -f $script:SuiteVersion, $i.Motivo)' }
    upd_apply       = @{ T = 'Atualizar a suíte'; B = 'Update-SuiteFromSource'; Pre = {
                          if (-not (Ask-YesNo "Atualizar a WTS Suite a partir da pasta configurada?`n- Confere sintaxe (e assinatura, se exigida) antes de copiar.`n- Os arquivos atuais vão para o backup (Rollback).`n- Nada é reiniciado; vale na próxima abertura.")) { return $null }
                          @{ Answers = @($true) } }; After = { Show-Msg 'Se a atualização foi aplicada (veja o log), feche e abra a WTS Suite de novo.'; if ($script:UpdBanner) { $script:UpdBanner.Visibility = 'Collapsed' } } }
    opt_sim_padrao  = @{ T = 'Simular otimizacao (Padrao)'; Raw = $true; B = 'Run-Optimization -Simulate $true'; Pre = { $h = Get-ProfileValues 'Padrao'; $h.Remove('Desc'); @{ Vars = $h } } }
    opt_sim         = @{ T = 'Simular otimizacao'; Raw = $true; B = 'Run-Optimization -Simulate $true'; Pre = { @{ Vars = (Get-OptVars) } } }
    opt_apply       = @{ T = 'Aplicar otimizacao'; Raw = $true; B = 'Run-Optimization -Simulate $false'; Pre = {
                          $v = Get-OptVars
                          $n = @($v.Keys | Where-Object { $_ -like 'Cfg_*' -and $v[$_] }).Count
                          $instSel = @($v.InstallerChoice.Keys | Where-Object { $v.InstallerChoice[$_] })
                          $instTxt = if ($instSel.Count -gt 0) { "`n- Também instala: $($instSel -join ', ')" + $(if ($instSel -match '(?i)^virtio') { ' (VirtIO: só instala se NÃO houver usuários conectados; a rede reinicia por segundos; reboot recomendado depois)' } else { '' }) } else { '' }
                          if (-not (Ask-YesNo "Aplicar $n grupo(s) de ajustes?`n`n- Nada derruba sessões RDP nem reinicia o servidor.`n- Tudo vai para backup (Ferramentas > Rollback).`n- Alguns ajustes só valem após reboot/logon (listados no log).$instTxt`n`nDica: rode Simular antes.")) { return $null }
                          @{ Vars = $v; Answers = @($true) } } }
    heap_sim        = @{ T = 'Simular heap/sessao'; Raw = $true; B = 'Run-Heap -Simulate $true'; Pre = { @{ Vars = (Get-HeapVars) } } }
    heap_apply      = @{ T = 'Aplicar heap/sessao'; Raw = $true; B = 'Run-Heap -Simulate $false'; Pre = {
                          if (-not (Ask-YesNo "Gravar SharedSection/SessionViewSize?`nSó vale após o REBOOT. Com backup.")) { return $null }
                          @{ Vars = (Get-HeapVars); Answers = @($true) } } }
    rep_quick       = @{ T = 'Saude rapida'; B = '$script:Sessions = Get-SessionSummary; Repair-QuickHealth' }
    rep_dismcheck   = @{ T = 'DISM CheckHealth + ScanHealth'; B = 'Repair-DismCheck' }
    rep_chkro       = @{ T = 'CHKDSK somente leitura'; B = 'Repair-ChkdskReadOnly' }
    rep_sfcverify   = @{ T = 'SFC /verifyonly'; B = 'Repair-SfcVerifyOnly' }
    rep_dismrestore = @{ T = 'DISM RestoreHealth'; B = 'Repair-DismRestore'; Confirm = 'DISM RestoreHealth: CPU/disco altos por 15 a 60 min (roda em prioridade baixa). Não derruba sessões. Continuar?' }
    rep_sfc         = @{ T = 'SFC /scannow'; B = 'Repair-Sfc'; Confirm = 'SFC /scannow: CPU/disco moderados por 10 a 30 min. Não derruba sessões. Continuar?' }
    rep_seq         = @{ T = 'DISM RestoreHealth + SFC'; B = 'Repair-DismRestore; Repair-Sfc'; Confirm = 'DISM RestoreHealth e depois SFC: 30 a 90 min de CPU/disco altos (prioridade baixa). Não derruba sessões. Continuar?' }
    rep_winsxs      = @{ T = 'Limpeza do WinSxS'; B = 'Repair-ComponentCleanup'; Confirm = 'Limpeza do WinSxS (sem /ResetBase): 10 a 40 min de CPU/disco altos. Continuar?' }
    rep_wmi         = @{ T = 'WMI: diagnostico e reparo'; B = 'Repair-WmiFull'; Confirm = "Diagnostica o WMI. Se o repositório estiver inconsistente, roda salvagerepository; se os contadores estiverem quebrados, reconstrói.`nReset do repositório e reinício do serviço NÃO são feitos aqui. Continuar?" }
    rep_wu          = @{ T = 'Reparar Windows Update'; B = 'Repair-WindowsUpdate'; Pre = {
                          $c = [bool]$script:RepCatroot.IsChecked
                          if (-not (Ask-YesNo ("Para wuauserv/BITS/UsoSvc por ~1 min e renomeia SoftwareDistribution." + $(if ($c) { "`nTambém para o CryptSvc por segundos e renomeia catroot2." } else { '' }) + "`nNão afeta logon, impressão nem rede. Continuar?"))) { return $null }
                          @{ Answers = @($c) } } }
    stor_diag       = @{ T = 'StorSvc: diagnostico'; B = '$null = Diag-StorSvc' }
    stor_fix        = @{ T = 'StorSvc: reparo'; B = 'Repair-StorSvc'; Pre = {
                          $u = if ($script:Dash) { [int]$script:Dash.SessAct + [int]$script:Dash.SessDisc } else { '?' }
                          if (-not (Ask-Typed 'ISOLAR' "Reparar o StorSvc com $u sessão(ões)?`n- Configura type= own e start= demand (com backup; desfaz pelo Rollback).`n- Encerra o processo svchost do StorSvc. Se for compartilhado (ex.: UmRdpService), esses serviços param por segundos e são religados: unidades/impressoras redirecionadas podem sumir até o usuário reconectar.`n- Serviços críticos no mesmo processo cancelam o reparo.`n- Nunca desabilita o StorSvc.")) { return $null }
                          @{ Typed = @('ISOLAR'); Answers = @($true) } } }
    stor_watch      = @{ T = 'StorSvc: instalar vigia'; B = 'Install-StorSvcWatch -LimitMB $GuiLimit'; Pre = {
                          $l = 2048; if (-not [int]::TryParse($script:StorLimit.Box.Text, [ref]$l) -or $l -lt 256) { Show-Msg 'Limite inválido (mínimo 256 MB).' 'Warning'; return $null }
                          if (-not (Ask-YesNo "Instalar o vigia do StorSvc?`nA cada 5 min, como SYSTEM: se o StorSvc passar de $l MB e estiver em processo próprio, encerra e religa (com log).")) { return $null }
                          @{ Vars = @{ GuiLimit = $l } } } }
    stor_unwatch    = @{ T = 'StorSvc: remover vigia'; B = 'Remove-StorSvcWatch'; Confirm = 'Remover o vigia do StorSvc?' }
    rep_printq      = @{ T = 'Fila de impressao'; B = 'Repair-PrintQueue'; Confirm = 'Remove SOMENTE trabalhos em ERRO há mais de 4 h (lista no log). O Spooler não é reiniciado. Continuar?' }
    rep_spooler     = @{ T = 'Reiniciar Spooler'; B = '$script:GuiAnswers.Clear(); $script:Sessions = Get-SessionSummary; if ($script:Sessions.Total -eq 0) { $script:GuiAnswers.Enqueue($true) }; $script:GuiAnswers.Enqueue([bool]$GuiSpoolClean); Repair-SpoolerRestart'; Pre = {
                          $u = if ($script:Dash) { [int]$script:Dash.SessAct + [int]$script:Dash.SessDisc } else { '?' }
                          if (-not (Ask-Typed 'REINICIAR' "Reiniciar o Spooler com $u sessão(ões)?`n- Impressões em andamento de TODOS são interrompidas.`n- Impressoras redirecionadas somem das sessões até cada usuário reconectar.")) { return $null }
                          @{ Typed = @('REINICIAR'); Vars = @{ GuiSpoolClean = [bool]$script:RepSpoolClean.IsChecked } } } }
    rep_chkboot     = @{ T = 'Agendar CHKDSK no boot'; B = 'Repair-ChkdskSchedule'; Pre = {
                          if (-not (Ask-Typed 'AGENDAR' "Agendar CHKDSK de $env:SystemDrive para o PRÓXIMO REBOOT?`nO boot pode demorar de minutos a horas (servidor fora do ar).")) { return $null }
                          @{ Answers = @($true) } } }
    dom_diag        = @{ T = 'Diagnostico de dominio'; B = '$null = Diag-Domain' }
    dom_sc          = @{ T = 'Reparar canal seguro'; B = 'Repair-SecureChannel $null'; Pre = {
                          $c = Get-Credential -Message 'Conta do domínio com permissão para resetar a conta de computador'
                          if (-not $c) { return $null }
                          @{ Vars = @{ Credential = $c } } } }
    dom_pwd         = @{ T = 'Resetar senha da conta de computador'; B = 'Repair-MachinePassword'; Pre = {
                          $c = Get-Credential -Message 'Conta do domínio com permissão na conta de computador'
                          if (-not $c) { return $null }
                          @{ Vars = @{ Credential = $c } } } }
    dom_time        = @{ T = 'Ressincronizar hora'; B = 'Repair-TimeSync' }
    dom_flush       = @{ T = 'Limpar cache DNS'; B = '& ipconfig.exe /flushdns | Out-Null; Add-Audit ''Reparos'' ''Cache DNS'' ''OK'' ''Limpo''' }
    dom_dns         = @{ T = 'Alterar DNS'; B = 'Apply-DnsServers -InterfaceAlias $GuiIf -Servers $GuiIps'; Pre = {
                          $it = $script:DnsIf.SelectedItem
                          if (-not $it) { Show-Msg 'Escolha a placa de rede.' 'Warning'; return $null }
                          $ips = @($script:DnsIps.Box.Text -split '[,; ]+' | Where-Object { $_ -match '^\d{1,3}(\.\d{1,3}){3}$' })
                          if ($ips.Count -eq 0) { Show-Msg 'Informe ao menos um IP valido.' 'Warning'; return $null }
                          if (-not (Ask-YesNo "Trocar o DNS de '$($it.Tag)' para: $($ips -join ', ')?`nNão reinicia a placa. Com backup.")) { return $null }
                          @{ Vars = @{ GuiIf = [string]$it.Tag; GuiIps = $ips } } }; After = { Load-DnsInterfaces } }
    diag_logon      = @{ T = 'Diagnostico de logon lento'; B = 'Invoke-Module ''Diagnostico de logon'' $true { Diag-SlowLogon }' }
    diag_crash      = @{ T = 'Telas azuis e travamentos'; B = 'Diag-Crash' }
    boot_risk       = @{ T = 'E seguro reiniciar?'; B = 'Diag-BootRisk' }
    rdp_diag        = @{ T = 'Diagnostico RDP'; B = '$null = Diag-RdpRedirection' }
    rdp_fix         = @{ T = 'Liberar redirecionamentos RDP'; B = 'Repair-RdpRedirection'; Pre = {
                          $i = [bool]$script:RdpIdle.IsChecked
                          if (-not (Ask-YesNo ("Liberar clipboard/unidades/impressoras/portas bloqueados?" + $(if ($i) { "`nTambém remove os limites de ociosidade/desconexão (sessões desconectadas ficam abertas)." } else { '' }) + "`nVale na próxima conexão. Ninguém cai. Com backup."))) { return $null }
                          @{ Answers = @($i) } } }
    prof_list       = @{ T = 'Listar perfis antigos'; B = '$script:GuiExtra = @(Get-StaleProfiles -Days $GuiDays -WithSize:$GuiSize); Write-Host ("  {0} perfil(is) candidato(s)" -f $script:GuiExtra.Count) -ForegroundColor Cyan'; Raw = $true; Pre = {
                          $d = 90; [void][int]::TryParse($script:ProfDays.Box.Text, [ref]$d)
                          @{ Vars = @{ GuiDays = [Math]::Max(1, $d); GuiSize = [bool]$script:ProfSize.IsChecked } } }; After = {
                          $list = @($sync.Extra)
                          $script:ProfGrid.ItemsSource = $list
                          $mb = ($list | Measure-Object TamanhoMB -Sum).Sum
                          $script:ProfInfo.Text = ("{0} perfil(is) candidato(s){1}. Selecione e clique em Excluir." -f $list.Count, $(if ($mb) { ", $([Math]::Round($mb / 1024, 1)) GB no total" } else { '' }))
                      } }
    prof_delete     = @{ T = 'Excluir perfis'; B = 'Remove-StaleProfiles -Sids $GuiSids'; Pre = {
                          $sel = @($script:ProfGrid.SelectedItems)
                          if ($sel.Count -eq 0) { Show-Msg 'Selecione os perfis na tabela.' 'Warning'; return $null }
                          $names = ($sel | Select-Object -First 15 | ForEach-Object { "$($_.Usuario)  ($($_.Motivo))" }) -join "`n"
                          if (-not (Ask-Typed 'EXCLUIR' "Excluir PERMANENTEMENTE $($sel.Count) perfil(is)? Pasta e registro serão apagados; não há rollback.`n`n$names")) { return $null }
                          @{ Vars = @{ GuiSids = @($sel | ForEach-Object { $_.SID }) } } }; After = { $script:ProfGrid.ItemsSource = $null; $script:ProfInfo.Text = 'Exclusão concluida. Liste de novo para conferir.' } }
    sch_create      = @{ T = 'Criar agendamento'; B = 'Install-SuiteSchedule -Time $GuiTime -Frequency $GuiFreq -WithWindowsUpdate $GuiWU'; Pre = {
                          $t = $script:SchTime.Box.Text
                          if ($t -notmatch '^([01]\d|2[0-3]):[0-5]\d$') { Show-Msg 'Horário inválido. Use HH:mm, ex.: 03:00' 'Warning'; return $null }
                          @{ Vars = @{ GuiTime = $t; GuiFreq = $(if ($script:SchFreq.SelectedIndex -eq 1) { 'Semanal' } else { 'Diario' }); GuiWU = [bool]$script:SchWU.IsChecked } } }; After = { $script:SchStatus.Text = Get-ScheduleStatusText } }
    sch_remove      = @{ T = 'Remover agendamento'; B = 'Remove-SuiteSchedule'; Confirm = 'Remover o agendamento da WTS Suite?'; After = { $script:SchStatus.Text = Get-ScheduleStatusText } }
    support         = @{ T = 'Pacote para suporte'; B = 'Invoke-Module ''Pacote para suporte'' $true { New-SupportPackage -Days $GuiSupDays }'; Pre = {
                          $d = 7; if ($script:SupDays) { [void][int]::TryParse($script:SupDays.Box.Text, [ref]$d) }
                          @{ Vars = @{ GuiSupDays = [Math]::Max(1, $d) } } }; After = { if ($sync.LastZip) { Start-Process explorer.exe "/select,`"$($sync.LastZip)`"" } } }
    rollback        = @{ T = 'Rollback'; B = 'Invoke-Rollback $GuiBackup'; Pre = {
                          $it = $script:BkList.SelectedItem
                          if (-not $it) { Show-Msg 'Selecione um backup na lista.' 'Warning'; return $null }
                          if (-not (Ask-YesNo "Desfazer as alterações de:`n$($it.Content)?`nAjustes de NTFS/heap/Fair Share voltam a valer após reboot.")) { return $null }
                          @{ Vars = @{ GuiBackup = [string]$it.Tag }; Answers = @($true) } }; After = { Load-Backups } }
}

function Invoke-ActionKey {
    param([string]$Key)
    try {
        $a = $Actions[$Key]
        if (-not $a) { return }
        if ($script:Task) { Show-Msg 'Já existe uma tarefa em execução. Aguarde ou cancele.' 'Warning'; return }
        $vars = @{}; $answers = @(); $typed = @()
        if ($a.Confirm -and -not (Ask-YesNo $a.Confirm)) { return }
        if ($a.Pre) {
            $r = & $a.Pre
            if ($null -eq $r) { return }
            if ($r.Vars) { $vars = $r.Vars }
            if ($r.Answers) { $answers = @($r.Answers) }
            if ($r.Typed) { $typed = @($r.Typed) }
        }
        if ($a.Raw -and $Key -notmatch '^(diag_full|opt_|heap_|client_report|smart_)') {
            $body = "`$script:RunTitle = '$($a.T)'; Show-Banner `$script:RunTitle; $($a.B); Show-FinalSummary"
            Start-SuiteTask -Title $a.T -Body $body -Answers $answers -Typed $typed -Vars $vars -After $a.After -Raw
        } elseif ($a.Raw) {
            Start-SuiteTask -Title $a.T -Body $a.B -Answers $answers -Typed $typed -Vars $vars -After $a.After -Raw
        } else {
            Start-SuiteTask -Title $a.T -Body $a.B -Answers $answers -Typed $typed -Vars $vars -After $a.After
        }
    } catch {
        Show-Msg "Erro: $($_.Exception.Message)" 'Error'
    }
}

# ------------------------------------------------------------------------------
# Navegacao
# ------------------------------------------------------------------------------
# Grupo, titulo, icone ($IconPaths), descricao (dica do menu e do caminho no topo) e construtor da pagina
$NavItems = [ordered]@{
    dash     = @('Visão geral', 'Painel', 'house', 'Situação do servidor em tempo real e ações rápidas.', { Build-PageDashboard })
    smart    = @('Visão geral', 'Análise inteligente', 'spark', 'Encontra o que está errado, explica e aplica as correções que você aceitar.', { Build-PageSmart })
    health   = @('Visão geral', 'Saúde e histórico', 'pulse', 'Nota de saúde, tendência dos indicadores e relatório para o cliente.', { Build-PageHealth })
    sess     = @('Visão geral', 'Sessões e processos', 'users', 'Consumo por usuário, mensagens e ações sobre sessões RDP.', { Build-PageSessions })
    opt      = @('Otimização', 'Otimização', 'zap', 'Perfis Leve / Padrão / Máximo com simulação, backup e rollback.', { Build-PageOptimize })
    heap     = @('Otimização', 'Heap / TSplus', 'layers', 'Desktop heap e SessionViewSize para ERPs com muitas janelas.', { Build-PageHeap })
    repair   = @('Manutenção', 'Reparos do Windows', 'wrench', 'DISM, SFC, WMI, Windows Update, StorSvc e Spooler.', { Build-PageRepair })
    domain   = @('Manutenção', 'Domínio e DNS', 'globe', 'Canal seguro, conta de computador, hora e DNS das placas.', { Build-PageDomain })
    diag     = @('Manutenção', 'Diagnósticos', 'search', 'Diagnóstico completo e investigação de problemas específicos.', { Build-PageDiag })
    av       = @('Segurança', 'Antivírus', 'shield', 'Exclusões recomendadas para FSLogix, WinThor, TSplus e impressão.', { Build-PageAv })
    profiles = @('Segurança', 'Perfis de usuário', 'usercog', 'Perfis antigos, temporários e de contas excluídas.', { Build-PageProfiles })
    tools    = @('Sistema', 'Ferramentas', 'tools', 'Agendamento, pacote para suporte, rollback e modo console.', { Build-PageTools })
    cfg      = @('Sistema', 'Configurações', 'gear', 'Empresa e logo, alertas, atualização e limites do Oracle.', { Build-PageConfig })
}
$script:NavButtons = @{}
$script:CurrentPage = ''

function Show-Page {
    param([string]$Key)
    $it = $NavItems[$Key]
    if (-not $Pages.Contains($Key)) {
        $Pages[$Key] = & $it[4]
        if ($Key -eq 'opt') { Apply-ProfileToUi 'Padrao' }
        if ($Key -eq 'domain') { Load-DnsInterfaces }
        if ($Key -eq 'tools') { Load-Backups }
        if ($Key -eq 'health') { if (-not $script:CfgCache) { [void](Load-ConfigGui) }; Update-ScoreView; Refresh-Trends }
        if ($Key -eq 'dash') { Update-Dashboard; Update-DashSmart; Update-DashChart }
        if ($Key -eq 'smart') { Load-SmartLast }
    }
    $UI.PageHost.Content = $Pages[$Key]
    $UI.PageHost.ScrollToTop()
    $UI.TxtCrumb.Text = $it[0]
    $UI.TxtPageTitle.Text = $it[1]
    $UI.CrumbBox.ToolTip = $it[3]
    foreach ($k in $script:NavButtons.Keys) { $script:NavButtons[$k].Tag = $(if ($k -eq $Key) { 'sel' } else { '' }) }
    $script:CurrentPage = $Key
    if ($Key -eq 'sess') { Refresh-Sessions }
    if ($script:Task) { foreach ($b in $script:ActionButtons) { $b.IsEnabled = $false } }
}

$script:NavTexts = New-Object System.Collections.ArrayList
$script:NavBadges = @{}
function Set-NavBadge {
    param([string]$Key, [int]$Count)
    $q = $script:NavBadges[$Key]; if (-not $q) { return }
    $q.Text.Text = "$Count"
    $q.Box.Visibility = $(if ($Count -gt 0 -and -not $script:SideMini) { 'Visible' } else { 'Collapsed' })
    $q.Count = $Count
}

function Set-SideMini {
    # Menu recolhido: so os icones
    param([bool]$Mini)
    $script:SideMini = $Mini
    $vis = $(if ($Mini) { 'Collapsed' } else { 'Visible' })
    $UI.ColSide.Width = New-Object System.Windows.GridLength($(if ($Mini) { 66 } else { 232 }))
    foreach ($x in $script:NavTexts) { $x.Visibility = $vis }
    $UI.BrandBox.Visibility = $vis; $UI.HostTexts.Visibility = $vis
    $UI.HostIcon.Margin = $(if ($Mini) { '0' } else { '0,0,11,0' }); $UI.HostCard.Padding = $(if ($Mini) { '10,9' } else { '13,9' })
    $UI.BtnCollapse.Content = New-Icon $(if ($Mini) { 'right' } else { 'left' }) 14 '#FFFFFF'
    foreach ($k in @($script:NavBadges.Keys)) { Set-NavBadge $k $script:NavBadges[$k].Count }
}

$lastGroup = ''
foreach ($k in $NavItems.Keys) {
    $it = $NavItems[$k]
    if ($it[0] -ne $lastGroup) {
        $gh = New-TB $it[0].ToUpper() 11 '#B4C5EA' -Margin $(if ($lastGroup) { '12,12,0,5' } else { '12,8,0,5' })
        [void]$UI.NavPanel.Children.Add($gh)
        [void]$script:NavTexts.Add($gh)
        $lastGroup = $it[0]
    }
    $b = New-Object System.Windows.Controls.Button
    $sp = New-Object System.Windows.Controls.StackPanel
    $sp.Orientation = 'Horizontal'
    $ic = New-Icon $it[2] 16
    $ic.Margin = '0,0,12,0'
    [void]$sp.Children.Add($ic)
    $tx = New-Object System.Windows.Controls.TextBlock
    $tx.Text = $it[1]; $tx.VerticalAlignment = 'Center'; $tx.FontSize = 13
    [void]$sp.Children.Add($tx)
    [void]$script:NavTexts.Add($tx)
    if ($k -eq 'smart' -or $k -eq 'sess') {
        $bx = New-Object System.Windows.Controls.Border
        $bx.CornerRadius = '9'; $bx.Background = Get-Brush '#5A8FB4F5'; $bx.MinWidth = 20; $bx.Height = 18; $bx.Padding = '6,0'; $bx.Margin = '9,0,0,0'; $bx.VerticalAlignment = 'Center'; $bx.Visibility = 'Collapsed'
        $bt = New-Object System.Windows.Controls.TextBlock
        $bt.FontSize = 11; $bt.FontWeight = [System.Windows.FontWeights]::SemiBold; $bt.HorizontalAlignment = 'Center'; $bt.VerticalAlignment = 'Center'
        $bx.Child = $bt
        [void]$sp.Children.Add($bx)
        $script:NavBadges[$k] = @{ Box = $bx; Text = $bt; Count = 0 }
    }
    $b.Content = $sp; $b.Style = $Window.FindResource('Nav'); $b.CommandParameter = $k; $b.ToolTip = $it[3]
    $b.Add_Click({ param($s, $e) Show-Page ([string]$s.CommandParameter) })
    [void]$UI.NavPanel.Children.Add($b)
    $script:NavButtons[$k] = $b
}
$UI.HostIcon.Content = New-Icon 'server' 18 '#FFFFFF'
$UI.LogIcon.Content = New-Icon 'term' 15 '#7FA8F5'
$UI.BtnReport.Content = New-IconText 'file' 'Abrir relatório'
$UI.BtnTheme.Content = New-Icon $(if ($DarkMode) { 'sun' } else { 'moon' }) 15
$UI.BtnBell.Content = New-Icon 'bell' 15
Set-SideMini $false

function Add-LiveRow {
    $d = $script:Dash
    if (-not $d -or $d.Error) { return }
    [void]$script:LiveRows.Add(@{ When = (Get-Date); RamPct = $d.RamPct; CPU = $d.CPU; Commit = $d.Commit; DiskPct = $d.DiskPct; DiskLat = $d.DiskLat; SessTotal = [int]$d.SessAct + [int]$d.SessDisc })
    while ($script:LiveRows.Count -gt 480) { $script:LiveRows.RemoveAt(0) }
}

# ------------------------------------------------------------------------------
# Rodape e timers
# ------------------------------------------------------------------------------
$UI.BtnReport.Add_Click({ if ($script:LastHtml -and (Test-Path -LiteralPath $script:LastHtml)) { Start-Process $script:LastHtml } })
$UI.BtnLogs.Add_Click({ Start-Process explorer.exe $LogRoot })
$UI.BtnClear.Add_Click({ $UI.LogBox.Document.Blocks.Clear() })
$UI.BtnCollapse.Add_Click({ Set-SideMini (-not $script:SideMini) })
$UI.BtnLogToggle.Add_Click({ Set-LogOpen (-not $script:LogOpen) })
$UI.BtnBell.Add_Click({ Update-Notices; $UI.PopBell.IsOpen = $true })
$UI.BtnTheme.Add_Click({
    # As cores entram na montagem da janela: grava a escolha e reabre a interface ja com privilegio
    if ($script:Task) { Show-Msg 'Aguarde a tarefa em execução terminar para trocar o tema.' 'Warning'; return }
    try {
        $dir = Split-Path -Parent $PrefFile
        if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
        Set-Content -LiteralPath $PrefFile -Value $(if ($DarkMode) { 'claro' } else { 'escuro' }) -Encoding ASCII
        Start-Process powershell.exe -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-STA', '-WindowStyle', 'Hidden', '-File', "`"$PSCommandPath`"")
        $Window.Close()
    } catch { Show-Msg "Não foi possível trocar o tema: $($_.Exception.Message)" 'Error' }
})
$UI.BtnCancel.Add_Click({
    if (-not $script:Task) { return }
    if (-not (Ask-YesNo "Cancelar '$($script:Task.Title)'?`nAtenção: ferramentas externas já iniciadas (DISM, SFC, CHKDSK) continuam rodando até terminar.")) { return }
    try { [void]$script:Task.PS.BeginStop($null, $null) } catch { }
    Add-LogLine '  Cancelamento solicitado.' 'Yellow'
})

$script:LastSessRefresh = Get-Date
$script:LastDashStart = Get-Date
$Timer = New-Object System.Windows.Threading.DispatcherTimer
$Timer.Interval = [TimeSpan]::FromMilliseconds(250)
$Timer.Add_Tick({
    try {
        $item = $null; $n = 0; $got = $false
        while ($n -lt 400 -and $sync.Queue.TryDequeue([ref]$item)) {
            $n++; $got = $true
            Add-LogLine ([string]$item[0]) ([string]$item[1])
            if ($item[0] -match 'progresso:\s*(\d{1,3})') {
                $UI.Progress.IsIndeterminate = $false
                $UI.Progress.Value = [Math]::Min(100, [int]$Matches[1])
            }
        }
        if ($got) { $UI.LogBox.ScrollToEnd() }
        if ($script:Task -and $script:Task.Handle.IsCompleted -and $sync.Queue.IsEmpty) { Complete-Task }

        if ($script:DashTask -and $script:DashTask.Handle.IsCompleted) {
            try { $res = $script:DashTask.PS.EndInvoke($script:DashTask.Handle); if ($res -and $res.Count -gt 0) { $script:Dash = $res[0]; Add-LiveRow } } catch { }
            $script:DashTask.PS.Dispose(); $script:DashTask = $null
            Update-Dashboard
            if ($script:ChartRange -eq 'live' -and $script:CurrentPage -eq 'dash') { Update-DashChart }
        }
        if ($script:HistTask -and $script:HistTask.Handle.IsCompleted) {
            try { $res = $script:HistTask.PS.EndInvoke($script:HistTask.Handle); if ($res -and $res.Count -gt 0) { $script:Hist = $res[0] } } catch { }
            $script:HistTask.PS.Dispose(); $script:HistTask = $null
            # Com historico de hoje, o grafico abre em 24 h (se o usuario ainda nao escolheu)
            if (-not $script:ChartPicked -and $DashUi.Ready -and $script:Hist -and $script:Hist.Series.d1 -and @($script:Hist.Series.d1.RAM.Y).Count -ge 2) { $script:ChartRange = 'd1'; $DashUi.ChartSeg.Map['d1'].IsChecked = $true; $script:ChartPicked = $true }
            Update-Dashboard; Update-DashChart
        }
        if (((Get-Date) - $script:LastHistStart).TotalMinutes -ge 5) { Start-HistRefresh }
        if ($script:UpdTask -and $script:UpdTask.Handle.IsCompleted) {
            try {
                $r = $script:UpdTask.PS.EndInvoke($script:UpdTask.Handle)
                if ($r -and $r.Count -gt 0 -and $r[0].Remote -and ([version]$r[0].Remote -gt [version]$LocalVersion)) {
                    $script:UpdText.Text = "Nova versão da WTS Suite disponível: $($r[0].Remote) (instalada: $LocalVersion)."
                    $script:UpdBanner.Visibility = 'Visible'; Update-Notices
                    Add-LogLine "Atualização disponível: $($r[0].Remote). Use o botão Atualizar no Painel ou em Configurações." 'Cyan'
                }
            } catch { }
            $script:UpdTask.PS.Dispose(); $script:UpdTask = $null
        }
        if (((Get-Date) - $script:LastDashStart).TotalSeconds -ge 15) { $script:LastDashStart = Get-Date; Start-DashRefresh }

        if ($script:CurrentPage -eq 'sess' -and $script:SessAuto.IsChecked -and ((Get-Date) - $script:LastSessRefresh).TotalSeconds -ge 5) {
            $script:LastSessRefresh = Get-Date
            $sel = $script:SessGrid.SelectedIndex
            Refresh-Sessions
            if ($sel -ge 0 -and $sel -lt $script:SessGrid.Items.Count) { $script:SessGrid.SelectedIndex = $sel }
        }
    } catch { }
})

$Window.Add_Closing({
    param($s, $e)
    if ($script:Task) {
        if (-not (Ask-YesNo 'Há uma tarefa em execução. Fechar mesmo assim? (DISM/SFC já iniciados continuam rodando)')) { $e.Cancel = $true; return }
        try { [void]$script:Task.PS.BeginStop($null, $null) } catch { }
    }
    $Timer.Stop()
})

Set-LogOpen $false
Update-Notices
Show-Page 'dash'
Add-LogLine "WTS Suite $LocalVersion pronta. Diagnóstico e Simular não alteram nada; ações que afetam usuários pedem confirmação." 'Cyan'
Add-LogLine "Motor: $LibPath | Logs: $LogRoot" 'DarkGray'
Start-DashRefresh
Start-HistRefresh
Start-UpdateCheck
$Timer.Start()
[void]$Window.ShowDialog()
