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
     logo.png / logo_maisdados.png da pasta da suite; sem nenhum, desenha a
     marca "mais dados" em vetor.
   - Sem sombras, transparencias nem animacoes: leve para rodar dentro de RDP.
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
    [System.Windows.MessageBox]::Show("WTS_Suite.ps1 nao encontrado em $PSScriptRoot. Mantenha os dois arquivos na mesma pasta.", 'WTS Suite', 'OK', 'Error') | Out-Null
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
$Theme = [ordered]@{
    Bg          = '#1A2438'   # fundo da area de conteudo
    Sidebar     = '#141D2F'   # menu lateral
    Surface     = '#222D44'   # cartoes e secoes
    Surface2    = '#28344D'   # cabecalho de tabela, hover
    Raised      = '#2D3A56'   # botoes secundarios
    RaisedHover = '#354462'
    Border      = '#3B4966'
    BorderSoft  = '#303C57'
    Text        = '#E2E8F1'
    TextStrong  = '#FFFFFF'
    TextDim     = '#A6B3C9'
    TextFaint   = '#7D8BA4'
    Accent      = '#2F8CFF'   # azul da marca
    AccentHover = '#4C9DFF'
    AccentDeep  = '#1D63D6'
    AccentSoft  = '#1F3B66'
    Accent2     = '#16B8A6'   # verde-agua (segunda cor da marca)
    Ok          = '#34C77B'
    Warn        = '#F0B429'
    Crit        = '#F2555A'
    Info        = '#38BDF8'
    DangerBg    = '#3A1E2A'
    DangerLine  = '#E5484D'
    DangerText  = '#FFB4B0'
    LogBg       = '#131B2B'
}
$Pal = $Theme
$BrandName = 'Mais Dados'

# Icones (fonte Segoe MDL2 Assets, nativa do Windows 10 / Server 2016+). No Server 2012 / 2012 R2 nao ha a fonte: os icones sao omitidos.
$HasIconFont = $false
try { $HasIconFont = [bool]([System.Windows.Media.Fonts]::SystemFontFamilies | Where-Object { $_.Source -eq 'Segoe MDL2 Assets' } | Select-Object -First 1) } catch { }
$IconFont = if ($HasIconFont) { 'Segoe MDL2 Assets' } else { 'Segoe UI' }

# ------------------------------------------------------------------------------
# XAML da janela principal (cores entram pelos marcadores @@Nome@@)
# ------------------------------------------------------------------------------
$xaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="WTS Suite" Width="1360" Height="880" MinWidth="1120" MinHeight="700"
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
                    BorderThickness="1" CornerRadius="6" Padding="{TemplateBinding Padding}" MinHeight="{TemplateBinding MinHeight}">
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
      <Setter Property="Background" Value="@@Accent@@"/>
      <Setter Property="BorderBrush" Value="@@Accent@@"/>
      <Setter Property="Foreground" Value="#FFFFFF"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="b" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}"
                    BorderThickness="1" CornerRadius="6" Padding="{TemplateBinding Padding}" MinHeight="{TemplateBinding MinHeight}">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="b" Property="Background" Value="@@AccentHover@@"/></Trigger>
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
                    BorderThickness="1" CornerRadius="6" Padding="{TemplateBinding Padding}" MinHeight="{TemplateBinding MinHeight}">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="b" Property="Background" Value="#47222F"/></Trigger>
              <Trigger Property="IsPressed" Value="True"><Setter TargetName="b" Property="Background" Value="#562937"/></Trigger>
              <Trigger Property="IsEnabled" Value="False"><Setter TargetName="b" Property="Opacity" Value="0.38"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <!-- Item do menu lateral: icone + texto, barra azul quando selecionado (Tag = "sel") -->
    <Style x:Key="Nav" TargetType="Button">
      <Setter Property="Foreground" Value="@@TextDim@@"/>
      <Setter Property="Background" Value="Transparent"/>
      <Setter Property="HorizontalContentAlignment" Value="Left"/>
      <Setter Property="Padding" Value="12,0"/>
      <Setter Property="Height" Value="36"/>
      <Setter Property="Margin" Value="0,1"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="FocusVisualStyle" Value="{x:Null}"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Grid>
              <Border x:Name="b" Background="{TemplateBinding Background}" CornerRadius="6" Padding="{TemplateBinding Padding}">
                <ContentPresenter HorizontalAlignment="Left" VerticalAlignment="Center"/>
              </Border>
              <Border x:Name="bar" Width="3" HorizontalAlignment="Left" Margin="0,8" CornerRadius="2" Background="@@Accent@@" Visibility="Collapsed"/>
            </Grid>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True">
                <Setter TargetName="b" Property="Background" Value="@@Surface@@"/>
                <Setter Property="Foreground" Value="@@TextStrong@@"/>
              </Trigger>
              <Trigger Property="Tag" Value="sel">
                <Setter TargetName="b" Property="Background" Value="@@AccentSoft@@"/>
                <Setter TargetName="bar" Property="Visibility" Value="Visible"/>
                <Setter Property="Foreground" Value="@@TextStrong@@"/>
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
              <Border x:Name="box" Width="18" Height="18" CornerRadius="4" BorderThickness="1.5" BorderBrush="@@TextFaint@@" Background="@@Bg@@" VerticalAlignment="Top" Margin="0,1,0,0">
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
            <Border x:Name="b" CornerRadius="6" BorderThickness="1" BorderBrush="@@Border@@" Background="@@Bg@@" Padding="18,8">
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
            <Border x:Name="b" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="1" CornerRadius="6">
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
    <!-- ComboBox escuro (o padrao do Windows fica branco no tema escuro) -->
    <Style x:Key="ComboToggle" TargetType="ToggleButton">
      <Setter Property="FocusVisualStyle" Value="{x:Null}"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="ToggleButton">
            <Border x:Name="b" Background="@@Bg@@" BorderBrush="@@Border@@" BorderThickness="1" CornerRadius="6">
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
      <Setter Property="AlternatingRowBackground" Value="#1E283E"/>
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
    <Grid.RowDefinitions>
      <RowDefinition Height="*"/>
      <RowDefinition Height="26"/>
    </Grid.RowDefinitions>
    <Grid.ColumnDefinitions>
      <ColumnDefinition Width="248"/>
      <ColumnDefinition Width="*"/>
    </Grid.ColumnDefinitions>

    <!-- MENU LATERAL -->
    <Border Grid.Column="0" Background="@@Sidebar@@" BorderBrush="@@BorderSoft@@" BorderThickness="0,0,1,0">
      <DockPanel>
        <Border DockPanel.Dock="Top" Padding="20,20,18,18" BorderBrush="@@BorderSoft@@" BorderThickness="0,0,0,1">
          <StackPanel>
            <ContentControl x:Name="BrandHost" Height="40" HorizontalAlignment="Left"/>
            <StackPanel Orientation="Horizontal" Margin="0,12,0,0">
              <Border Background="@@AccentSoft@@" CornerRadius="4" Padding="7,2" VerticalAlignment="Center">
                <TextBlock Text="WTS SUITE" Foreground="@@Accent@@" FontSize="10.5" FontWeight="Bold"/>
              </Border>
              <TextBlock x:Name="TxtVersion" Text="" Foreground="@@TextFaint@@" FontSize="11" Margin="8,0,0,0" VerticalAlignment="Center"/>
            </StackPanel>
          </StackPanel>
        </Border>
        <Border DockPanel.Dock="Bottom" Padding="20,12,18,14" BorderBrush="@@BorderSoft@@" BorderThickness="0,1,0,0">
          <StackPanel>
            <StackPanel Orientation="Horizontal">
              <Ellipse Width="7" Height="7" Fill="@@Ok@@" VerticalAlignment="Center" Margin="0,0,7,0"/>
              <TextBlock Text="Modo seguro para producao" Foreground="@@Text@@" FontSize="11.5" FontWeight="SemiBold"/>
            </StackPanel>
            <TextBlock Margin="14,3,0,0" Foreground="@@TextFaint@@" FontSize="11" TextWrapping="Wrap"
                       Text="Nada derruba sessoes RDP sem a sua confirmacao."/>
          </StackPanel>
        </Border>
        <ScrollViewer VerticalScrollBarVisibility="Auto">
          <StackPanel x:Name="NavPanel" Margin="12,10,12,10"/>
        </ScrollViewer>
      </DockPanel>
    </Border>

    <!-- CONTEUDO -->
    <Grid Grid.Column="1">
      <Grid.RowDefinitions>
        <RowDefinition Height="Auto"/>
        <RowDefinition Height="*"/>
        <RowDefinition Height="6"/>
        <RowDefinition Height="220" MinHeight="90"/>
      </Grid.RowDefinitions>

      <Border Grid.Row="0" Padding="28,18,28,16" Background="@@Bg@@" BorderBrush="@@BorderSoft@@" BorderThickness="0,0,0,1">
        <DockPanel>
          <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Center">
            <Border Background="@@Surface@@" BorderBrush="@@Border@@" BorderThickness="1" CornerRadius="14" Padding="12,5" Margin="0,0,10,0">
              <StackPanel Orientation="Horizontal">
                <TextBlock x:Name="TxtHostIcon" Text="" FontFamily="Segoe MDL2 Assets" Foreground="@@TextDim@@" FontSize="12" VerticalAlignment="Center" Margin="0,0,7,0"/>
                <TextBlock x:Name="TxtHostChip" Text="" Foreground="@@Text@@" FontSize="12" FontWeight="SemiBold" VerticalAlignment="Center"/>
              </StackPanel>
            </Border>
            <Border x:Name="StatusPill" Background="#0F2A1E" BorderBrush="#1E5A3C" BorderThickness="1" CornerRadius="14" Padding="12,5">
              <StackPanel Orientation="Horizontal">
                <Ellipse x:Name="BusyDot" Width="8" Height="8" Fill="@@Ok@@" Margin="0,0,8,0" VerticalAlignment="Center"/>
                <TextBlock x:Name="TxtTask" Text="Pronto" Foreground="@@Text@@" FontSize="12" FontWeight="SemiBold" VerticalAlignment="Center" MaxWidth="420" TextTrimming="CharacterEllipsis"/>
              </StackPanel>
            </Border>
          </StackPanel>
          <StackPanel VerticalAlignment="Center">
            <TextBlock x:Name="TxtCrumb" Text="" Foreground="@@TextFaint@@" FontSize="11" FontWeight="SemiBold"/>
            <TextBlock x:Name="TxtPageTitle" Text="Painel" FontSize="22" FontWeight="SemiBold" Foreground="@@TextStrong@@" Margin="0,1,0,0"/>
            <TextBlock x:Name="TxtServer" Text="" Foreground="@@TextDim@@" FontSize="12" Margin="0,3,0,0" TextTrimming="CharacterEllipsis"/>
          </StackPanel>
        </DockPanel>
      </Border>

      <ScrollViewer Grid.Row="1" x:Name="PageHost" VerticalScrollBarVisibility="Auto" Padding="28,20,28,8"/>

      <GridSplitter Grid.Row="2" Height="6" HorizontalAlignment="Stretch" Background="@@Bg@@" BorderBrush="@@BorderSoft@@" BorderThickness="0,1,0,0" ShowsPreview="False"/>

      <Border Grid.Row="3" Background="@@LogBg@@">
        <DockPanel>
          <Border DockPanel.Dock="Top" Padding="16,8,14,8" BorderBrush="@@BorderSoft@@" BorderThickness="0,0,0,1">
            <DockPanel>
              <StackPanel DockPanel.Dock="Right" Orientation="Horizontal">
                <Button x:Name="BtnReport" Content="Abrir relatorio" Style="{StaticResource Primary}" Margin="0,0,6,0" Padding="12,0" MinHeight="28" IsEnabled="False"/>
                <Button x:Name="BtnLogs" Content="Pasta de logs" Style="{StaticResource Act}" Margin="0,0,6,0" Padding="12,0" MinHeight="28"/>
                <Button x:Name="BtnClear" Content="Limpar" Style="{StaticResource Act}" Margin="0,0,6,0" Padding="12,0" MinHeight="28"/>
                <Button x:Name="BtnCancel" Content="Cancelar tarefa" Style="{StaticResource Danger}" Margin="0" Padding="12,0" MinHeight="28" IsEnabled="False"/>
              </StackPanel>
              <TextBlock x:Name="TxtLogIcon" Text="" FontFamily="Segoe MDL2 Assets" Foreground="@@Accent@@" FontSize="13" VerticalAlignment="Center" Margin="0,0,8,0"/>
              <TextBlock Text="CONSOLE DE ATIVIDADES" Foreground="@@TextDim@@" FontWeight="Bold" FontSize="11" VerticalAlignment="Center" Margin="0,0,16,0"/>
              <ProgressBar x:Name="Progress" Height="4" Margin="0,0,16,0" VerticalAlignment="Center" Background="@@Surface@@" Foreground="@@Accent@@" BorderThickness="0" Maximum="100"/>
            </DockPanel>
          </Border>
          <RichTextBox x:Name="LogBox" IsReadOnly="True" Background="@@LogBg@@" Foreground="@@Text@@" BorderThickness="0"
                       FontFamily="Cascadia Mono, Consolas" FontSize="12" VerticalScrollBarVisibility="Auto" Padding="12,6"/>
        </DockPanel>
      </Border>
    </Grid>

    <!-- BARRA DE STATUS -->
    <Border Grid.Row="1" Grid.ColumnSpan="2" Background="@@Sidebar@@" BorderBrush="@@BorderSoft@@" BorderThickness="0,1,0,0" Padding="14,0">
      <DockPanel>
        <TextBlock x:Name="TxtStatusRight" DockPanel.Dock="Right" Foreground="@@TextFaint@@" FontSize="11" VerticalAlignment="Center"/>
        <TextBlock x:Name="TxtStatusLeft" Foreground="@@TextFaint@@" FontSize="11" VerticalAlignment="Center"/>
      </DockPanel>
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
foreach ($n in 'NavPanel', 'BrandHost', 'TxtVersion', 'TxtCrumb', 'TxtHostIcon', 'TxtHostChip', 'StatusPill', 'BusyDot', 'TxtTask', 'TxtPageTitle', 'TxtServer', 'PageHost',
               'BtnReport', 'BtnLogs', 'BtnClear', 'BtnCancel', 'Progress', 'LogBox', 'TxtLogIcon', 'TxtStatusLeft', 'TxtStatusRight') { $UI[$n] = $Window.FindName($n) }
$UI.LogBox.Document.Blocks.Clear()
$UI.LogBox.Document.PageWidth = 4000
$Window.Title = "$BrandName  |  WTS Suite $LocalVersion  -  $env:COMPUTERNAME"
$UI.TxtVersion.Text = "versao $LocalVersion"
$UI.TxtHostChip.Text = $env:COMPUTERNAME
if ($HasIconFont) { $UI.TxtHostIcon.Text = [string][char]0xE7F4; $UI.TxtLogIcon.Text = [string][char]0xE756 } else { $UI.TxtHostIcon.Visibility = 'Collapsed'; $UI.TxtLogIcon.Visibility = 'Collapsed' }
$UI.TxtStatusLeft.Text = "$BrandName  -  WTS Suite $LocalVersion  |  operador: $env:USERDOMAIN\$env:USERNAME"
$UI.TxtStatusRight.Text = "Logs e backups: $LogRoot"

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
    Green = $Pal.Ok; Yellow = $Pal.Warn; Red = $Pal.Crit; Cyan = $Pal.Info; Magenta = '#C4A1FF'
    DarkGray = $Pal.TextFaint; Gray = $Pal.Text; White = '#FFFFFF'; DarkYellow = '#C99A2E'; DarkCyan = $Pal.Accent2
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
    [void]$lg.GradientStops.Add((New-Object System.Windows.Media.GradientStop(([System.Windows.Media.ColorConverter]::ConvertFromString($Pal.Accent)), 0)))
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
            $img.Source = $bmp; $img.Height = 40; $img.MaxWidth = 200; $img.Stretch = 'Uniform'; $img.HorizontalAlignment = 'Left'
            [System.Windows.Media.RenderOptions]::SetBitmapScalingMode($img, 'HighQuality')
            $UI.BrandHost.Content = $img
            return
        } catch { }
    }
    $sp = New-Object System.Windows.Controls.StackPanel
    $sp.Orientation = 'Horizontal'
    [void]$sp.Children.Add((New-BrandMark 38))
    $tx = New-Object System.Windows.Controls.TextBlock
    $tx.VerticalAlignment = 'Center'; $tx.Margin = '11,0,0,0'; $tx.FontSize = 21
    $r1 = New-Object System.Windows.Documents.Run('mais'); $r1.FontWeight = [System.Windows.FontWeights]::Bold; $r1.Foreground = Get-Brush $Pal.TextStrong
    $r2 = New-Object System.Windows.Documents.Run('dados'); $r2.FontWeight = [System.Windows.FontWeights]::Light; $r2.Foreground = Get-Brush $Pal.Accent
    [void]$tx.Inlines.Add($r1); [void]$tx.Inlines.Add($r2)
    [void]$sp.Children.Add($tx)
    $UI.BrandHost.Content = $sp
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

function New-Section {
    # Cartao de secao: titulo com marcador azul, descricao e area de conteudo
    param([string]$Title, [string]$Desc = '')
    $b = New-Object System.Windows.Controls.Border
    $b.Background = Get-Brush $Pal.Surface; $b.BorderBrush = Get-Brush $Pal.BorderSoft; $b.BorderThickness = '1'
    $b.CornerRadius = '10'; $b.Padding = '22,18,22,12'; $b.Margin = '0,0,0,16'
    $sp = New-Object System.Windows.Controls.StackPanel
    $b.Child = $sp
    $hd = New-Object System.Windows.Controls.StackPanel
    $hd.Orientation = 'Horizontal'
    $mk = New-Object System.Windows.Controls.Border
    $mk.Width = 3; $mk.Height = 16; $mk.CornerRadius = '2'; $mk.Background = Get-Brush $Pal.Accent; $mk.Margin = '0,1,10,0'; $mk.VerticalAlignment = 'Center'
    [void]$hd.Children.Add($mk)
    [void]$hd.Children.Add((New-TB $Title 15.5 $Pal.TextStrong -Bold))
    [void]$sp.Children.Add($hd)
    if ($Desc) { [void]$sp.Children.Add((New-TB $Desc 12.5 $Pal.TextDim -Margin '13,6,0,14')) } else { [void]$sp.Children.Add((New-TB '' 6)) }
    return @{ Border = $b; Panel = $sp }
}

function New-Hint {
    # Nota de rodape de secao com icone de informacao
    param([string]$Text, [string]$Margin = '0,2,0,6')
    $sp = New-Object System.Windows.Controls.DockPanel
    $sp.Margin = $Margin
    if ($HasIconFont) {
        $ic = New-TB ([string][char]0xE946) 12 $Pal.TextFaint -Margin '0,1,8,0'
        $ic.FontFamily = $IconFont; $ic.TextWrapping = 'NoWrap'
        [void]$sp.Children.Add($ic)
    }
    [void]$sp.Children.Add((New-TB $Text 11.5 $Pal.TextDim))
    return $sp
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
    $r = [Microsoft.VisualBasic.Interaction]::InputBox("$Text`n`nPara confirmar, digite exatamente: $Word", 'WTS Suite - confirmacao forte', '')
    return ($r -ceq $Word)
}

function Add-LogLine {
    param([string]$Text, [string]$Color = 'Gray')
    $hex = $ColorMap[$Color]; if (-not $hex) { $hex = $Pal.Text }
    $p = New-Object System.Windows.Documents.Paragraph
    $p.Margin = '0'
    $r = New-Object System.Windows.Documents.Run($Text)
    $r.Foreground = Get-Brush $hex
    $p.Inlines.Add($r)
    $UI.LogBox.Document.Blocks.Add($p)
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

function Set-Busy {
    param([bool]$Busy, [string]$Title = '')
    foreach ($b in $script:ActionButtons) { $b.IsEnabled = -not $Busy }
    $UI.BtnCancel.IsEnabled = $Busy
    if ($Busy) {
        $UI.BusyDot.Fill = Get-Brush $Pal.Warn
        $UI.StatusPill.Background = Get-Brush '#2A2210'; $UI.StatusPill.BorderBrush = Get-Brush '#6B5412'
        $UI.TxtTask.Text = "Executando: $Title"
        $UI.Progress.IsIndeterminate = $true
    } else {
        $UI.BusyDot.Fill = Get-Brush $Pal.Ok
        $UI.StatusPill.Background = Get-Brush '#0F2A1E'; $UI.StatusPill.BorderBrush = Get-Brush '#1E5A3C'
        $UI.Progress.IsIndeterminate = $false
    }
}

function Start-SuiteTask {
    param([string]$Title, [string]$Body, [object[]]$Answers = @(), [string[]]$Typed = @(), [hashtable]$Vars = @{}, [scriptblock]$After = $null, [switch]$Raw)
    if ($script:Task) { Show-Msg 'Ja existe uma tarefa em execucao. Aguarde ou cancele.' 'Warning'; return }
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
    $UI.TxtTask.Text = ("Concluido: {0} ({1} s)" -f $t.Title, $dur)
    $UI.Progress.Value = 100
    if ($sync.LastHtml -and (Test-Path -LiteralPath $sync.LastHtml)) { $UI.BtnReport.IsEnabled = $true; $script:LastHtml = $sync.LastHtml }
    if ($t.After) { try { & $t.After } catch { Add-LogLine "Falha ao atualizar a tela: $($_.Exception.Message)" 'Yellow' } }
    $UI.LogBox.ScrollToEnd()
    Start-DashRefresh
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
    $act = 0; $disc = 0
    foreach ($l in (& qwinsta.exe 2>$null)) {
        if ($l -match '^\s*>?(\S+\s+)?(\S+)\s+(\d+)\s+(Active|Ativo|Ativa|Disc|Desc\w*)\b' -and [int]$Matches[3] -gt 0) {
            if ($Matches[4] -match '^(Disc|Desc)') { $disc++ } else { $act++ }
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
    if (Test-Path $nf) { try { $n = Get-Content $nf -Raw | ConvertFrom-Json; $o.Nota = $n.Nota; $o.Faixa = $n.Faixa; $o.NotaData = $n.Data } catch { } }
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
    if (Test-Path $cf) { try { $o.AlertOn = [bool]((Get-Content $cf -Raw | ConvertFrom-Json).Alertas.Ativo) } catch { } }
} catch { $o.Error = $_.Exception.Message }
$o
'@

$script:Dash = $null
$script:DashTask = $null
function Start-DashRefresh {
    if ($script:DashTask) { return }
    $ps = [powershell]::Create()
    [void]$ps.AddScript($DashScript)
    $script:DashTask = @{ PS = $ps; Handle = $ps.BeginInvoke() }
}

# ------------------------------------------------------------------------------
# Paginas
# ------------------------------------------------------------------------------
$Pages = [ordered]@{}
$Cards = @{}

function New-Card {
    # Cartao de indicador: faixa de status a esquerda, icone, titulo, valor e detalhe
    param([string]$Key, [string]$Title, [int]$Glyph = 0)
    $b = New-Object System.Windows.Controls.Border
    $b.Background = Get-Brush $Pal.Surface; $b.BorderBrush = Get-Brush $Pal.BorderSoft; $b.BorderThickness = '1'
    $b.CornerRadius = '10'; $b.Margin = '0,0,14,14'; $b.MinHeight = 112
    $g = New-Object System.Windows.Controls.Grid
    $c0 = New-Object System.Windows.Controls.ColumnDefinition; $c0.Width = '4'
    $c1 = New-Object System.Windows.Controls.ColumnDefinition
    [void]$g.ColumnDefinitions.Add($c0); [void]$g.ColumnDefinitions.Add($c1)
    $bar = New-Object System.Windows.Controls.Border
    $bar.CornerRadius = '10,0,0,10'; $bar.Background = Get-Brush $Pal.Border
    [void]$g.Children.Add($bar)
    $sp = New-Object System.Windows.Controls.StackPanel
    $sp.Margin = '16,14,14,12'
    [System.Windows.Controls.Grid]::SetColumn($sp, 1)
    $hd = New-Object System.Windows.Controls.DockPanel
    if ($HasIconFont -and $Glyph) {
        $ic = New-TB ([string][char]$Glyph) 15 $Pal.TextFaint
        $ic.FontFamily = $IconFont; $ic.TextWrapping = 'NoWrap'
        [System.Windows.Controls.DockPanel]::SetDock($ic, 'Right')
        [void]$hd.Children.Add($ic)
    }
    $t = New-TB $Title.ToUpper() 10.5 $Pal.TextDim -Bold
    [void]$hd.Children.Add($t)
    $v = New-TB '...' 27 $Pal.TextStrong -Bold -Margin '0,6,0,0'
    $s = New-TB '' 11.5 $Pal.TextDim -Margin '0,2,0,0'
    [void]$sp.Children.Add($hd); [void]$sp.Children.Add($v); [void]$sp.Children.Add($s)
    [void]$g.Children.Add($sp)
    $b.Child = $g
    $Cards[$Key] = @{ Value = $v; Sub = $s; Border = $b; Bar = $bar }
    return $b
}

function Set-Card {
    param([string]$Key, [string]$Value, [string]$Sub, [string]$Level = 'ok')
    $c = $Cards[$Key]; if (-not $c) { return }
    $c.Value.Text = $Value; $c.Sub.Text = $Sub
    $c.Value.FontSize = $(if ($Value.Length -gt 10) { 19 } else { 27 })
    $col = switch ($Level) { 'ok' { $Pal.Ok } 'warn' { $Pal.Warn } 'crit' { $Pal.Crit } default { $Pal.TextStrong } }
    $c.Value.Foreground = Get-Brush $col
    $c.Bar.Background = Get-Brush $(switch ($Level) { 'ok' { $Pal.Ok } 'warn' { $Pal.Warn } 'crit' { $Pal.Crit } default { $Pal.Accent } })
}

# ---------- PAINEL ----------
function Build-PageDashboard {
    $root = New-Object System.Windows.Controls.StackPanel
    $grid = New-Object System.Windows.Controls.Primitives.UniformGrid
    $grid.Columns = 5
    $script:UpdBanner = New-Object System.Windows.Controls.Border
    $script:UpdBanner.Background = Get-Brush $Pal.AccentSoft; $script:UpdBanner.BorderBrush = Get-Brush $Pal.AccentDeep; $script:UpdBanner.BorderThickness = '1'
    $script:UpdBanner.CornerRadius = '8'; $script:UpdBanner.Padding = '14,8'; $script:UpdBanner.Margin = '0,0,0,12'; $script:UpdBanner.Visibility = 'Collapsed'
    $ub = New-Object System.Windows.Controls.DockPanel
    $ubBtn = New-ActionButton 'Atualizar' 'upd_apply' 'Primary'
    $ubBtn.Margin = '0'
    [System.Windows.Controls.DockPanel]::SetDock($ubBtn, 'Right')
    [void]$ub.Children.Add($ubBtn)
    $script:UpdText = New-TB '' 13 $Pal.TextStrong -Margin '0,6,0,0'
    [void]$ub.Children.Add($script:UpdText)
    $script:UpdBanner.Child = $ub
    [void]$root.Children.Add($script:UpdBanner)
    foreach ($c in @(@('cpu', 'Processador', 0xE9D9), @('ram', 'Memoria', 0xE964), @('commit', 'Memoria virtual', 0xE8B7), @('disk', 'Disco do sistema', 0xEDA2), @('nota', 'Nota de saude', 0xE9F9),
                     @('sess', 'Sessoes RDP', 0xE716), @('reboot', 'Reboot pendente', 0xE777), @('uptime', 'Ligado ha', 0xE823), @('plat', 'Plataforma', 0xE7F4), @('alert', 'Alertas', 0xEA8F))) {
        [void]$grid.Children.Add((New-Card $c[0] $c[1] $c[2]))
    }
    [void]$root.Children.Add($grid)

    $s = New-Section 'Acoes rapidas' 'O diagnostico e a simulacao nao alteram nada. O relatorio HTML abre pelo botao "Abrir relatorio" no rodape.'
    $row = New-Row
    [void]$row.Children.Add((New-PlainButton 'Analise inteligente' { Show-Page 'smart'; Invoke-ActionKey 'smart_run' } 'Primary'))
    [void]$row.Children.Add((New-ActionButton 'Diagnostico completo' 'diag_full'))
    [void]$row.Children.Add((New-ActionButton 'Simular otimizacao (perfil Padrao)' 'opt_sim_padrao'))
    [void]$row.Children.Add((New-ActionButton 'E seguro reiniciar?' 'boot_risk'))
    [void]$row.Children.Add((New-ActionButton 'Gerar pacote para suporte' 'support'))
    [void]$s.Panel.Children.Add($row)
    [void]$root.Children.Add($s.Border)

    $s2 = New-Section 'Situacao' ''
    $script:DashInfo = New-TB 'Coletando...' 13 $Pal.Text
    [void]$s2.Panel.Children.Add($script:DashInfo)
    [void]$root.Children.Add($s2.Border)
    return $root
}

function Update-Dashboard {
    $d = $script:Dash
    if (-not $d) { return }
    if ($d.Error) { $script:DashInfo.Text = "Falha na coleta: $($d.Error)"; return }
    $UI.TxtStatusLeft.Text = "$BrandName  -  WTS Suite $LocalVersion   |   $($d.Host)  -  $($d.OS)  -  $($d.Domain)  -  $($d.Cores) vCPU, $($d.RamTotal) GB RAM   |   operador: $env:USERDOMAIN\$env:USERNAME"
    $UI.TxtHostChip.Text = "$($d.Host)"
    $UI.TxtHostChip.ToolTip = "$($d.OS)`n$($d.Domain)`n$($d.Cores) vCPU, $($d.RamTotal) GB RAM"
    Set-Card 'cpu' "$($d.CPU)%" "$($d.Cores) vCPU" $(if ($d.CPU -gt 85) { 'crit' } elseif ($d.CPU -gt 65) { 'warn' } else { 'ok' })
    Set-Card 'ram' "$($d.RamPct)%" "$($d.RamFree) GB livres de $($d.RamTotal) GB" $(if ($d.RamPct -gt 90) { 'crit' } elseif ($d.RamPct -gt 80) { 'warn' } else { 'ok' })
    Set-Card 'commit' $(if ($null -ne $d.Commit) { "$($d.Commit)%" } else { 'n/d' }) 'acima de 90% os programas comecam a falhar' $(if ($null -eq $d.Commit) { 'neutral' } elseif ($d.Commit -gt 90) { 'crit' } elseif ($d.Commit -gt 80) { 'warn' } else { 'ok' })
    Set-Card 'disk' "$($d.DiskFree) GB" ("{0}% livre de {1} GB  |  latencia {2}" -f $d.DiskPct, $d.DiskSize, $(if ($null -ne $d.DiskLat) { "$($d.DiskLat) ms" } else { 'n/d' })) $(if ($d.DiskPct -lt 10) { 'crit' } elseif ($d.DiskPct -lt 15 -or $d.DiskLat -gt 20) { 'warn' } else { 'ok' })
    Set-Card 'sess' "$($d.SessAct)" "ativas  |  $($d.SessDisc) desconectadas" $(if ($d.SessDisc -gt 10) { 'warn' } else { 'neutral' })
    Set-Card 'reboot' $(if ($d.Pending) { 'SIM' } else { 'Nao' }) $(if ($d.Pending) { $d.Pending } else { 'nenhuma pendencia' }) $(if ($d.Pending) { 'warn' } else { 'ok' })
    Set-Card 'uptime' "$($d.UptimeDays) d" 'desde o ultimo boot' $(if ($d.UptimeDays -gt 35) { 'warn' } else { 'neutral' })
    if ($null -ne $d.Nota) { Set-Card 'nota' "$($d.Nota)" "$($d.Faixa) em $($d.NotaData)" $(if ($d.Nota -ge 75) { 'ok' } elseif ($d.Nota -ge 55) { 'warn' } else { 'crit' }) }
    else { Set-Card 'nota' '--' 'rode o diagnostico completo' 'neutral' }
    Set-Card 'alert' $(if ($d.AlertOn) { 'Ligados' } else { 'Desligados' }) $(if ($d.AlertTask) { "tarefa: $($d.AlertTask)" } else { 'sem tarefa (Configuracoes)' }) $(if ($d.AlertOn -and $d.AlertTask) { 'ok' } else { 'neutral' })
    Set-Card 'plat' $d.Platform $(if ($d.WinThor -gt 0) { "WinThor: $($d.WinThor) processo(s)" } else { '' }) 'neutral'
    $lines = @("Ultima otimizacao aplicada: $($d.LastOpt)", "Agendamento: $(if ($d.Schedule) { $d.Schedule } else { 'nenhum' })")
    if ($d.Pending) { $lines += "Ha reboot pendente ($($d.Pending)). Programe fora do expediente." }
    if ($d.SessDisc -gt 0) { $lines += "$($d.SessDisc) sessao(oes) desconectada(s) ocupando memoria. Veja a pagina Sessoes." }
    if ($d.UptimeDays -gt 35) { $lines += "Servidor ligado ha $($d.UptimeDays) dias." }
    $script:DashInfo.Text = $lines -join "`n"
    $script:DashFetched = Get-Date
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
            if ($script:PrevCpu.ContainsKey($p.Id)) { $res[$p.Id] = [Math]::Max(0, ($t - $script:PrevCpu[$p.Id]) / $el / $cores * 100) }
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
            $u = if ($map.ContainsKey([int]$p.SessionId)) { $map[[int]$p.SessionId].User } elseif ($p.SessionId -eq 0) { '(servicos)' } else { "(sessao $($p.SessionId))" }
            [void]$rows.Add([pscustomobject]@{
                Processo = $p.ProcessName; PID = $p.Id; Sessao = $p.SessionId; Usuario = $u
                'CPUpct' = $(if ($cpu.ContainsKey($p.Id)) { [Math]::Round($cpu[$p.Id], 1) } else { 0 })
                'PrivadaMB' = [Math]::Round($p.PrivateMemorySize64 / 1MB); 'RamMB' = [Math]::Round($p.WorkingSet64 / 1MB)
                Handles = $p.HandleCount; Threads = $p.Threads.Count
                Alerta = $(if ($p.PrivateMemorySize64 -gt 1500MB -or $p.HandleCount -gt 50000 -or $p.Threads.Count -gt 500) { 'possivel vazamento' } else { '' })
            })
        }
        $sorted = @($rows)
    } else {
        foreach ($p in ($procs | Where-Object { $_.ProcessName -eq 'rdpclip' } | Sort-Object HandleCount -Descending)) {
            $u = if ($map.ContainsKey([int]$p.SessionId)) { $map[[int]$p.SessionId].User } else { "(sessao $($p.SessionId))" }
            [void]$rows.Add([pscustomobject]@{
                Usuario = $u; Sessao = $p.SessionId; PID = $p.Id; Handles = $p.HandleCount; 'RamMB' = [Math]::Round($p.WorkingSet64 / 1MB, 1)
                Situacao = $(if ($p.HandleCount -gt 5000) { 'CRITICO: clipboard deve estar travado' } elseif ($p.HandleCount -gt 2000) { 'alto' } else { 'normal' })
            })
        }
        $sorted = @($rows)
    }
    $script:SessGrid.ItemsSource = $sorted
    $script:SessStatus.Text = ("{0} sessao(oes) | atualizado {1}" -f $map.Count, (Get-Date -Format 'HH:mm:ss'))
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
    if ($sid -lt 1) { Show-Msg "Sessao $sid e de servicos do Windows. $Verb bloqueado." 'Warning'; return $false }
    if ($sid -eq $script:MySessionId) { Show-Msg "A sessao $sid e a SUA. $Verb derrubaria a sua propria conexao. Bloqueado." 'Warning'; return $false }
    $now = Get-SessionMapGui
    if (-not $now.ContainsKey($sid) -or $now[$sid].User -ne $Row.Usuario) { Show-Msg "A sessao $sid mudou (usuario saiu ou o ID foi reaproveitado). Atualize a lista." 'Warning'; Refresh-Sessions; return $false }
    return $true
}

function Build-PageSessions {
    $root = New-Object System.Windows.Controls.StackPanel
    $s = New-Section 'Sessoes e processos' 'Consumo por usuario em tempo real. Mensagem, desconexao, logoff e encerrar processo sempre pedem confirmacao.'
    $row = New-Row
    $script:SessView = New-Object System.Windows.Controls.ComboBox
    $script:SessView.Width = 260; $script:SessView.Margin = '0,0,12,8'
    foreach ($v in 'Usuarios conectados (por sessao)', 'Processos (memoria privada, top 60)', 'rdpclip por usuario (clipboard)') { [void]$script:SessView.Items.Add($v) }
    $script:SessView.SelectedIndex = 0
    $script:SessView.Add_SelectionChanged({ Refresh-Sessions })
    [void]$row.Children.Add($script:SessView)
    $script:SessAuto = New-Check 'Atualizar a cada 5 s' $true
    $script:SessAuto.Margin = '0,6,16,8'
    [void]$row.Children.Add($script:SessAuto)
    [void]$row.Children.Add((New-PlainButton 'Atualizar agora' { Refresh-Sessions }))
    $bMgr = New-PlainButton 'Gerenciador de sessoes...' {
        $p = Join-Path $PSScriptRoot 'WTS_Sessoes.ps1'
        if (-not (Test-Path -LiteralPath $p)) { Show-Msg "WTS_Sessoes.ps1 nao encontrado em $PSScriptRoot." 'Warning'; return }
        Start-Process powershell.exe -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-STA', '-WindowStyle', 'Hidden', '-File', "`"$p`"")
        Write-GuiAction 'Gerenciador de sessoes aberto'
    }
    $bMgr.Margin = '12,0,0,8'
    $bMgr.ToolTip = 'Janela separada: varias sessoes de uma vez, logoff de desconectadas ha mais de N min, reset, processos por sessao. Sua sessao e as de sistema ficam protegidas.'
    [void]$row.Children.Add($bMgr)
    [void]$s.Panel.Children.Add($row)
    $script:SessGrid = New-Grid 420
    [void]$s.Panel.Children.Add($script:SessGrid)
    $script:SessStatus = New-TB '' 11 $Pal.TextDim -Margin '0,0,0,8'
    [void]$s.Panel.Children.Add($script:SessStatus)

    $act = New-Row
    [void]$act.Children.Add((New-PlainButton 'Enviar mensagem' {
        $r = Get-SelectedRow; if (-not $r) { return }
        $txt = [Microsoft.VisualBasic.Interaction]::InputBox("Mensagem para $($r.Usuario) (sessao $($r.Sessao)):", 'Enviar mensagem', 'Por favor, salve seu trabalho.')
        if (-not $txt) { return }
        & msg.exe $r.Sessao /TIME:300 $txt 2>&1 | Out-Null
        Write-GuiAction "Mensagem enviada para $($r.Usuario) (sessao $($r.Sessao)): $txt"
    }))
    [void]$act.Children.Add((New-PlainButton 'Mensagem para todos' {
        $txt = [Microsoft.VisualBasic.Interaction]::InputBox('Mensagem para TODOS os usuarios conectados:', 'Mensagem para todos', 'Aviso: manutencao programada hoje as 22h. Salve seu trabalho.')
        if (-not $txt) { return }
        if (-not (Ask-YesNo "Enviar para todos os usuarios?`n`n$txt")) { return }
        & msg.exe * /TIME:300 $txt 2>&1 | Out-Null
        Write-GuiAction "Mensagem enviada para todos: $txt"
    }))
    [void]$act.Children.Add((New-PlainButton 'Desconectar' {
        $r = Get-SelectedRow; if (-not $r) { return }
        if (-not $r.Usuario -or -not (Test-SessionTarget $r 'Desconectar')) { return }
        if (-not (Ask-YesNo "Desconectar $($r.Usuario) (sessao $($r.Sessao))?`n`nA sessao continua aberta no servidor (programas seguem rodando). O usuario reconecta normalmente.")) { return }
        & tsdiscon.exe $r.Sessao 2>&1 | Out-Null
        Write-GuiAction "Sessao $($r.Sessao) de $($r.Usuario) desconectada" 'Yellow'
        Refresh-Sessions
    }))
    [void]$act.Children.Add((New-PlainButton 'Fazer logoff' {
        $r = Get-SelectedRow; if (-not $r) { return }
        if (-not (Test-SessionTarget $r 'Logoff')) { return }
        if (-not (Ask-Typed 'LOGOFF' "Fazer LOGOFF de $($r.Usuario) (sessao $($r.Sessao))?`nTudo que nao foi salvo nos programas dele sera PERDIDO.")) { Write-GuiAction 'Logoff cancelado' 'DarkGray'; return }
        if (-not (Test-SessionTarget $r 'Logoff')) { return }
        & logoff.exe $r.Sessao 2>&1 | Out-Null
        Write-GuiAction "LOGOFF da sessao $($r.Sessao) de $($r.Usuario)" 'Yellow'
        Refresh-Sessions
    } 'Danger'))
    [void]$act.Children.Add((New-PlainButton 'Encerrar processo' {
        $r = Get-SelectedRow; if (-not $r) { return }
        if (-not $r.PID) { Show-Msg 'Escolha a visao "Processos" ou "rdpclip" e selecione um processo.' 'Warning'; return }
        $p = Get-Process -Id $r.PID -ErrorAction SilentlyContinue
        if (-not $p) { Show-Msg 'O processo ja nao existe.'; return }
        $critical = @('csrss', 'winlogon', 'lsass', 'services', 'smss', 'wininit', 'svchost', 'explorer', 'spoolsv', 'dwm', 'LogonUI', 'System', 'Idle', 'rdpinit', 'rdpshell',
                      'fontdrvhost', 'sihost', 'ctfmon', 'taskhostw', 'RuntimeBroker', 'Registry', 'MemCompression')
        if ($critical -contains $p.ProcessName -or $p.ProcessName -like 'TSplus*' -or ($p.SessionId -eq $script:MySessionId -and $p.Id -eq $PID)) { Show-Msg "$($p.ProcessName) e processo do sistema ou da sessao. Encerrar derruba a sessao ou o servidor. Bloqueado." 'Error'; return }
        $eff = if ($p.ProcessName -eq 'rdpclip') { 'O clipboard deste usuario para ate ele reconectar. A sessao NAO cai.' } else { 'O usuario perde o que nao salvou neste programa.' }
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
    @('Cfg_DisableHibernation', 'Desligar hibernacao (libera hiberfil.sys)', 'imediato'),
    @('Cfg_Services', 'Parar e desativar telemetria, Mapas, Xbox, SysMain', 'imediato'),
    @('Cfg_UserServiceTemplates', 'Servicos por usuario (OneSync, PimIndex, Messaging)', 'proximo logon'),
    @('Cfg_ScheduledTasks', 'Tarefas de telemetria e Compatibility Appraiser', 'imediato'),
    @('Cfg_MachinePolicies', 'Politicas: telemetria, busca sem web, sem sugestoes', 'imediato / logon'),
    @('Cfg_BrowserPolicies', 'Edge/Chrome sem Startup Boost e sem 2o plano', 'proxima abertura'),
    @('Cfg_RdpTcpOnly', 'RDP so por TCP (SelectTransport=1): evita tela preta por UDP', 'novas conexoes; ninguem cai'),
    @('Cfg_CpuScheduling', 'Prioridade de CPU para programas (0x26)', 'imediato'),
    @('Cfg_FairShare', 'Garantir Fair Share do RDS', 'reboot'),
    @('Cfg_NtfsLastAccess', 'NTFS: desligar "ultimo acesso"', 'reboot'),
    @('Cfg_NtfsMemoryUsage', 'NTFS: MemoryUsage=2 (so RAM >= 16 GB)', 'reboot'),
    @('Cfg_Ntfs8dot3', 'NTFS: desligar nomes 8.3 (cuidado: apps legados)', 'novos arquivos'),
    @('Cfg_DefaultUserProfile', 'Perfil Default: efeitos visuais leves', 'novos perfis'),
    @('Cfg_DefaultUserNoBgApps', 'Perfil Default: apps UWP sem 2o plano (pode afetar novo Teams)', 'novos perfis'),
    @('Cfg_TempCleanup', 'Limpar TEMP antigo (so perfis deslogados)', 'imediato'),
    @('Cfg_RepairV7', 'Desfazer ajustes ruins do V7 (autotuning, SearchApp, Defender)', 'imediato'),
    @('Cfg_RepairV7Rss', 'Reativar RSS (fazer com o servidor vazio)', 'reboot'),
    @('Cfg_RepairV7NetBIOS', 'Restaurar NetBIOS/LLMNR', 'imediato'),
    @('Cfg_PrintIsolationPolicy', 'Politica: permitir isolamento de drivers de impressao', 'reinicio do Spooler'),
    @('Cfg_PrintIsolateType3', 'Drivers de impressora ANTIGOS (Tipo 3) em modo Isolado', 'reinicio do Spooler ou reboot'),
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
        'Leve'   { "LEVE: so ajustes imediatos e reversiveis. TEMP > 14 dias. Ideal para testar em producao." }
        'Padrao' { "PADRAO (recomendado): Leve + servicos por usuario, prioridade de CPU, NTFS, perfil Default, TEMP > 7 dias." }
        'Maximo' { "MAXIMO: Padrao + pagefile fixo de $($h.PagefileSizeGB) GB, drivers de impressora Tipo 3 isolados, UWP sem 2o plano, TEMP > 3 dias." + $(if ($h.Cfg_RepairV7Rss) { ' Reativa RSS (servidor vazio).' } else { ' RSS fica de fora porque ha usuarios conectados.' }) }
    }
    $h.Desc += "  (Calculado para $ram GB de RAM e $users sessao(oes).)"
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
    $s = New-Section 'Perfil de otimizacao' 'Escolha um perfil: os ajustes sao marcados abaixo com valores calculados pela RAM e pelo numero de usuarios. Voce pode desmarcar o que quiser. Sempre rode Simular primeiro.'
    $row = New-Row
    foreach ($p in 'Leve', 'Padrao', 'Maximo') {
        $rb = New-Object System.Windows.Controls.RadioButton
        $rb.Content = $(if ($p -eq 'Padrao') { 'Padrao (recomendado)' } elseif ($p -eq 'Maximo') { 'Maximo' } else { 'Leve' })
        $rb.GroupName = 'perfil'; $rb.Tag = $p; $rb.FontSize = 14
        if ($p -eq 'Padrao') { $rb.IsChecked = $true }
        $rb.Add_Checked({ param($sd, $e) Apply-ProfileToUi ([string]$sd.Tag) })
        [void]$row.Children.Add($rb)
    }
    [void]$s.Panel.Children.Add($row)
    $script:OptDesc = New-TB '' 12 $Pal.Accent -Margin '0,10,0,6'
    [void]$s.Panel.Children.Add($script:OptDesc)
    [void]$root.Children.Add($s.Border)

    $s2 = New-Section 'Ajustes' 'Entre parenteses: quando o ajuste passa a valer. Nada aqui reinicia servidor, rede, TermService ou Spooler.'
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
    [void]$s2.Panel.Children.Add((New-TB 'Instaladores encontrados na pasta da suite' 13 $Pal.TextStrong -Bold -Margin '0,10,0,2'))
    if ($inst.Count -eq 0) {
        [void]$s2.Panel.Children.Add((New-Hint "Nenhum. Para oferecer a instalacao, deixe virt-viewer*.msi e/ou virtio-win-guest-tools*.exe em $PSScriptRoot." '0,0,0,8'))
    } else {
        foreach ($f in $inst) {
            $txt = if ($f.Extension -eq '.msi') { "Instalar $($f.Name)  (imediato; nao derruba sessoes)" } else { "Instalar $($f.Name)  (drivers VirtIO: a placa de rede reinicia e o RDP CAI por segundos; so instala SEM usuarios conectados; reboot recomendado depois)" }
            $c = New-Check $txt $false 'A suite confere antes se ja esta instalado (e, no VirtIO, se e VM KVM e se nao ha sessoes). Se nao puder, so avisa no relatorio.'
            $script:InstChecks[$f.Name] = $c
            [void]$s2.Panel.Children.Add($c)
        }
        [void]$s2.Panel.Children.Add((New-Hint 'Os marcados sao instalados ao final do Aplicar. No Simular, aparecem como "Oferecer".' '0,0,0,8'))
    }
    $row2 = New-Row
    [void]$row2.Children.Add((New-ActionButton 'Simular (nao altera nada)' 'opt_sim' 'Act'))
    [void]$row2.Children.Add((New-ActionButton 'Aplicar otimizacao' 'opt_apply' 'Primary'))
    [void]$s2.Panel.Children.Add($row2)
    [void]$s2.Panel.Children.Add((New-Hint 'Isolamento dos drivers Tipo 3: o mesmo que Gerenciamento de Impressao > Drivers > Definir isolamento > Isolado. A suite nao reinicia o Spooler; para valer na hora, use Reparos > Reiniciar o Spooler (confirmacao digitada).' '0,0,0,4'))
    [void]$s2.Panel.Children.Add((New-Hint 'Ao aplicar: backup de tudo em C:\Logs\WTS_Backup (desfaz em Ferramentas > Rollback) e medicao antes x depois no relatorio.' '0,0,0,6'))
    [void]$root.Children.Add($s2.Border)
    return $root
}

# ---------- HEAP / TSPLUS ----------
function Build-PageHeap {
    $root = New-Object System.Windows.Controls.StackPanel
    $s = New-Section 'Desktop heap e SessionViewSize' 'Para janelas que nao abrem, menus em branco ou "memoria insuficiente" com RAM sobrando (comum em ERPs com muitas janelas). Vale apos o REBOOT. Detecta TSplus automaticamente; sem TSplus aplica so o heap.'
    $row = New-Row
    $script:HeapI = New-Field 'Heap interativo (KB, 0 = auto):' '0' 80
    $script:HeapN = New-Field 'Heap nao interativo (KB, 0 = manter):' '0' 80
    $script:HeapV = New-Field 'SessionViewSize (MB, 0 = auto):' '0' 70
    $script:HeapU = New-Field 'Usuarios esperados (0 = atuais):' '0' 60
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
        $script:HeapRec.Text = "Recomendado para $ram GB e $u sessao(oes): interativo $($script:HeapI.Box.Text) KB, SessionViewSize $($script:HeapV.Box.Text) MB. O nao interativo fica como esta."
    }))
    [void]$row2.Children.Add((New-ActionButton 'Simular' 'heap_sim'))
    [void]$row2.Children.Add((New-ActionButton 'Aplicar (vale apos reboot)' 'heap_apply' 'Primary'))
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
    $s = New-Section 'Verificacoes (somente leitura)' 'Rodam em prioridade baixa e nao alteram nada.'
    $r = New-Row
    [void]$r.Children.Add((New-ActionButton 'Saude rapida' 'rep_quick'))
    [void]$r.Children.Add((New-ActionButton 'DISM CheckHealth + ScanHealth' 'rep_dismcheck'))
    [void]$r.Children.Add((New-ActionButton 'CHKDSK somente leitura' 'rep_chkro'))
    [void]$r.Children.Add((New-ActionButton 'SFC /verifyonly' 'rep_sfcverify'))
    [void]$s.Panel.Children.Add($r); [void]$root.Children.Add($s.Border)

    $s2 = New-Section 'Reparos do sistema' 'Pesados em CPU/disco, mas nao derrubam sessoes. Melhor fora do horario de pico.'
    $r2 = New-Row
    [void]$r2.Children.Add((New-ActionButton 'DISM RestoreHealth' 'rep_dismrestore'))
    [void]$r2.Children.Add((New-ActionButton 'SFC /scannow' 'rep_sfc'))
    [void]$r2.Children.Add((New-ActionButton 'DISM + SFC (sequencia recomendada)' 'rep_seq' 'Primary'))
    [void]$r2.Children.Add((New-ActionButton 'Limpeza do WinSxS' 'rep_winsxs'))
    [void]$s2.Panel.Children.Add($r2); [void]$root.Children.Add($s2.Border)

    $s3 = New-Section 'Servicos e componentes' 'WMI: diagnostico, salvage se o repositorio estiver inconsistente e reconstrucao de contadores. Reset do repositorio e reinicio do WMI ficam so no modo console.'
    $r3 = New-Row
    [void]$r3.Children.Add((New-ActionButton 'WMI: diagnosticar e reparar' 'rep_wmi'))
    [void]$r3.Children.Add((New-ActionButton 'Reparar Windows Update' 'rep_wu'))
    $script:RepCatroot = New-Check 'tambem limpar catroot2 (para o CryptSvc por segundos)' $false
    $script:RepCatroot.Margin = '0,8,16,8'
    [void]$r3.Children.Add($script:RepCatroot)
    [void]$s3.Panel.Children.Add($r3)
    $r4 = New-Row
    [void]$r4.Children.Add((New-ActionButton 'Remover trabalhos de impressao travados' 'rep_printq'))
    [void]$s3.Panel.Children.Add($r4); [void]$root.Children.Add($s3.Border)

    $sS = New-Section 'StorSvc (Servico de Armazenamento) com RAM/CPU alta' 'Sintoma: "Host de Servico: Sistema Local (Restrito a Rede) > Servico de Armazenamento" com GBs de RAM e varios nucleos; Restart-Service trava em STOP_PENDING. O reparo isola o StorSvc em processo proprio, volta o inicio para Manual (nunca desabilita) e encerra o processo travado; o Windows religa sozinho. Se o processo for compartilhado (ex.: UmRdpService, redirecionamento RDP), esses servicos param por segundos e sao religados.'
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
    [void]$sS.Panel.Children.Add((New-Hint 'O vigia roda como SYSTEM a partir de C:\ProgramData\WTS_Suite (pasta protegida) e so encerra o StorSvc se ele estiver em processo proprio. Log: C:\Logs\Vigia-StorSvc.log.' '0,0,0,6'))
    [void]$root.Children.Add($sS.Border)

    $s4 = New-Section 'Acoes de alto impacto' 'Pedem confirmacao digitada.'
    $r5 = New-Row
    [void]$r5.Children.Add((New-ActionButton 'Reiniciar o Spooler' 'rep_spooler' 'Danger'))
    $script:RepSpoolClean = New-Check 'apagar arquivos da fila com mais de 4 h' $false
    $script:RepSpoolClean.Margin = '0,8,16,8'
    [void]$r5.Children.Add($script:RepSpoolClean)
    [void]$r5.Children.Add((New-ActionButton 'Agendar CHKDSK no proximo boot' 'rep_chkboot' 'Danger'))
    [void]$s4.Panel.Children.Add($r5); [void]$root.Children.Add($s4.Border)
    return $root
}

# ---------- DOMINIO ----------
function Build-PageDomain {
    $root = New-Object System.Windows.Controls.StackPanel
    $s = New-Section 'Dominio, canal seguro e hora' 'Diagnostico completo: DC, canal seguro, portas 53/88/389/445, diferenca de hora, DNS de cada placa e MTU.'
    $r = New-Row
    [void]$r.Children.Add((New-ActionButton 'Diagnosticar dominio' 'dom_diag' 'Primary'))
    [void]$r.Children.Add((New-ActionButton 'Reparar canal seguro' 'dom_sc'))
    [void]$r.Children.Add((New-ActionButton 'Resetar senha da conta de computador' 'dom_pwd'))
    [void]$r.Children.Add((New-ActionButton 'Ressincronizar hora' 'dom_time'))
    [void]$r.Children.Add((New-ActionButton 'Limpar cache DNS' 'dom_flush'))
    [void]$s.Panel.Children.Add($r); [void]$root.Children.Add($s.Border)

    $s2 = New-Section 'DNS da placa de rede' 'Troca apenas os servidores DNS da placa escolhida. Nao reinicia a placa nem o servico. Com backup (desfaz pelo Rollback).'
    $r2 = New-Row
    $script:DnsIf = New-Object System.Windows.Controls.ComboBox
    $script:DnsIf.Width = 380; $script:DnsIf.Margin = '0,0,12,8'
    [void]$r2.Children.Add($script:DnsIf)
    [void]$r2.Children.Add((New-PlainButton 'Recarregar placas' { Load-DnsInterfaces }))
    [void]$s2.Panel.Children.Add($r2)
    $script:DnsIps = New-Field 'Novos DNS (IPs dos DCs, separados por virgula):' '' 260
    [void]$s2.Panel.Children.Add($script:DnsIps.Panel)
    $r3 = New-Row
    [void]$r3.Children.Add((New-ActionButton 'Aplicar DNS' 'dom_dns' 'Primary'))
    [void]$s2.Panel.Children.Add($r3)
    [void]$root.Children.Add($s2.Border)
    [void]$root.Children.Add((New-Hint 'Re-ingressar no dominio exige reboot e nao esta aqui de proposito. Se canal seguro + senha nao resolverem, faca em janela de manutencao.' '0,0,0,6'))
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
    $s = New-Section 'Diagnostico completo do servidor' 'Hardware, sessoes, RDS/TSplus, reboot pendente, configuracao, eventos, AD, impressao, Oracle e Windows Update. Compara com a ultima otimizacao.'
    $r = New-Row
    $script:DiagWU = New-Check 'incluir Windows Update (pode levar minutos)' $true
    $script:DiagWU.Margin = '0,8,16,8'
    $script:DiagDS = New-Check 'incluir DiskSpd (pesado; so sem usuarios)' $false
    $script:DiagDS.Margin = '0,8,16,8'
    [void]$r.Children.Add((New-ActionButton 'Rodar diagnostico completo' 'diag_full' 'Primary'))
    [void]$r.Children.Add($script:DiagWU); [void]$r.Children.Add($script:DiagDS)
    [void]$s.Panel.Children.Add($r); [void]$root.Children.Add($s.Border)

    $s2 = New-Section 'Problemas especificos' ''
    $r2 = New-Row
    [void]$r2.Children.Add((New-ActionButton 'Logon lento ou travando' 'diag_logon' 'Act' 'Tempo de GPO por usuario, perfis temporarios, NTUSER grandes, AppReadiness, DC/DNS + zip para analise'))
    [void]$r2.Children.Add((New-ActionButton 'Telas azuis e travamentos' 'diag_crash' 'Act' 'BugChecks, desligamentos inesperados, WHEA, dumps, drivers e dispositivos com erro'))
    [void]$r2.Children.Add((New-ActionButton 'Oracle e WinThor' 'diag_oracle' 'Act' 'Oracle Client 32/64 bits x WinThor, tnsnames, sqlnet, DNS, porta e latencia ate o banco, modulos travados'))
    [void]$r2.Children.Add((New-ActionButton 'E seguro reiniciar?' 'boot_risk'))
    [void]$s2.Panel.Children.Add($r2); [void]$root.Children.Add($s2.Border)

    $s3 = New-Section 'RDP: clipboard e redirecionamentos' 'Mostra o que esta bloqueado (clipboard, unidades, impressoras, portas) e quem esta sem rdpclip. Liberar vale na proxima conexao; ninguem cai.'
    $r3 = New-Row
    [void]$r3.Children.Add((New-ActionButton 'Diagnosticar' 'rdp_diag'))
    [void]$r3.Children.Add((New-ActionButton 'Liberar redirecionamentos bloqueados' 'rdp_fix' 'Primary'))
    $script:RdpIdle = New-Check 'remover tambem limites de ociosidade/desconexao da politica local' $false
    $script:RdpIdle.Margin = '0,8,16,8'
    [void]$r3.Children.Add($script:RdpIdle)
    [void]$s3.Panel.Children.Add($r3); [void]$root.Children.Add($s3.Border)
    return $root
}

# ---------- PERFIS DE USUARIO ----------
function Build-PageProfiles {
    $root = New-Object System.Windows.Controls.StackPanel
    $s = New-Section 'Perfis de usuario antigos e temporarios' 'Lista perfis sem uso ha X dias, temporarios, de contas excluidas ou com a pasta faltando. Perfis carregados, de usuarios conectados, do Administrador (-500) e o seu nunca aparecem, e tudo e conferido de novo antes de excluir. A exclusao e permanente (pasta + registro).'
    $r = New-Row
    $script:ProfDays = New-Field 'Sem uso ha mais de (dias):' '90' 60
    [void]$r.Children.Add($script:ProfDays.Panel)
    $script:ProfSize = New-Check 'calcular tamanho (mais lento)' $true
    $script:ProfSize.Margin = '0,6,16,8'
    [void]$r.Children.Add($script:ProfSize)
    [void]$r.Children.Add((New-ActionButton 'Listar candidatos' 'prof_list' 'Primary'))
    [void]$s.Panel.Children.Add($r)
    $script:ProfGrid = New-Grid 360 -Multi
    [void]$s.Panel.Children.Add($script:ProfGrid)
    $script:ProfInfo = New-TB 'Selecione as linhas (Ctrl/Shift para varias) e clique em Excluir.' 11 $Pal.TextDim -Margin '0,0,0,8'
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
    $res = if ($i.LastTaskResult -eq 0) { 'ok' } elseif ($i.LastTaskResult -eq 267011) { 'ainda nao rodou' } else { "codigo $($i.LastTaskResult)" }
    return ("{0}; ultima: {1} ({2}); proxima: {3}" -f $t.State, $i.LastRunTime, $res, $i.NextRunTime)
}

function Load-Backups {
    $script:BkList.Items.Clear()
    foreach ($f in (Get-ChildItem -LiteralPath (Join-Path $LogRoot 'WTS_Backup') -Filter 'Backup_*.json' -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 40)) {
        $n = 0
        try { $n = @(ConvertFrom-Json (Get-Content -LiteralPath $f.FullName -Raw)).Count } catch { }
        $item = New-Object System.Windows.Controls.ListBoxItem
        $item.Content = ("{0}    {1} alteracao(oes)    {2}" -f $f.LastWriteTime.ToString('dd/MM/yyyy HH:mm'), $n, $f.Name)
        $item.Tag = $f.FullName
        $item.Foreground = Get-Brush $Pal.Text
        [void]$script:BkList.Items.Add($item)
    }
}

function Build-PageTools {
    $root = New-Object System.Windows.Controls.StackPanel
    $s = New-Section 'Agendamento (madrugada)' 'Cria uma tarefa como SYSTEM que limpa TEMP antigo e roda o diagnostico com relatorio em C:\Logs. Nao reinicia nada. A suite e copiada para C:\ProgramData\WTS_Suite. Apaga logs da suite com mais de 60 dias (backups ficam).'
    $r = New-Row
    $script:SchTime = New-Field 'Horario (HH:mm):' '03:00' 60
    [void]$r.Children.Add($script:SchTime.Panel)
    $script:SchFreq = New-Object System.Windows.Controls.ComboBox
    $script:SchFreq.Width = 170; $script:SchFreq.Margin = '0,0,16,8'
    [void]$script:SchFreq.Items.Add('Diario'); [void]$script:SchFreq.Items.Add('Semanal (domingo)'); $script:SchFreq.SelectedIndex = 0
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

    $s2 = New-Section 'Pacote para suporte' 'Gera um zip com logs, relatorios, backups (JSON), antes x depois, systeminfo, servicos, programas, hotfixes, rede e eventos. Revise antes de enviar: contem nomes do servidor e de usuarios. Nao inclui hives nem senhas.'
    $r3 = New-Row
    $script:SupDays = New-Field 'Arquivos dos ultimos (dias):' '7' 50
    [void]$r3.Children.Add($script:SupDays.Panel)
    [void]$r3.Children.Add((New-ActionButton 'Gerar pacote' 'support' 'Primary'))
    [void]$r3.Children.Add((New-PlainButton 'Mostrar o zip na pasta' {
        if ($sync.LastZip -and (Test-Path -LiteralPath $sync.LastZip)) { Start-Process explorer.exe "/select,`"$($sync.LastZip)`"" } else { Start-Process explorer.exe $LogRoot }
    }))
    [void]$s2.Panel.Children.Add($r3)
    [void]$root.Children.Add($s2.Border)

    $s3 = New-Section 'Rollback' 'Cada otimizacao, troca de DNS ou liberacao de RDP gera um backup. Desfazer volta exatamente aos valores anteriores (NTFS, heap e Fair Share voltam a valer apos reboot).'
    $script:BkList = New-Object System.Windows.Controls.ListBox
    $script:BkList.MaxHeight = 200; $script:BkList.Background = Get-Brush $Pal.Bg; $script:BkList.BorderBrush = Get-Brush $Pal.Border; $script:BkList.Margin = '0,0,0,10'
    [void]$s3.Panel.Children.Add($script:BkList)
    $r4 = New-Row
    [void]$r4.Children.Add((New-PlainButton 'Atualizar lista' { Load-Backups }))
    [void]$r4.Children.Add((New-ActionButton 'Desfazer o backup selecionado' 'rollback' 'Danger'))
    [void]$s3.Panel.Children.Add($r4)
    [void]$root.Children.Add($s3.Border)

    $s4 = New-Section 'Modo console' 'O menu classico continua disponivel (inclui reset do repositorio WMI e reinicio do servico WMI, que exigem confirmacao digitada no console).'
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
    $pts = @($Rows | Where-Object { $null -ne $_[$Field] })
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
    $W = 330; $H = 130; $L = 34; $T = 6; $B = 18
    $cv = New-Object System.Windows.Controls.Canvas
    $cv.Width = $W; $cv.Height = $H; $cv.Background = [System.Windows.Media.Brushes]::Transparent; $cv.ClipToBounds = $true
    [void]$sp.Children.Add($cv)
    if ($pts.Count -lt 2) { $hover.Text = 'Sem dados suficientes ainda. Rode o diagnostico ou crie a tarefa de alertas.'; return $b }
    # Reduz para no maximo 300 pontos
    if ($pts.Count -gt 300) { $k = [Math]::Ceiling($pts.Count / 300); $pts = @(for ($i = 0; $i -lt $pts.Count; $i++) { if ($i % $k -eq 0 -or $i -eq $pts.Count - 1) { $pts[$i] } }) }
    $vals = @($pts | ForEach-Object { [double]$_[$Field] })
    $max = if ($FixedMax -gt 0) { $FixedMax } else { [Math]::Max(1, [Math]::Ceiling(($vals | Measure-Object -Maximum).Maximum * 1.15)) }
    if ($null -ne $Threshold -and $FixedMax -le 0) { $max = [Math]::Max($max, [Math]::Ceiling([double]$Threshold * 1.15)) }
    $pw = $W - $L - 4; $ph = $H - $T - $B
    $t0 = $pts[0].Data.Ticks; $span = [Math]::Max(1, $pts[-1].Data.Ticks - $t0)
    foreach ($f in 0, 0.5, 1) {
        $y = $T + $ph - $f * $ph
        $ln = New-Object System.Windows.Shapes.Line
        $ln.X1 = $L; $ln.X2 = $W - 4; $ln.Y1 = $y; $ln.Y2 = $y; $ln.Stroke = Get-Brush $Pal.Raised; $ln.StrokeThickness = 1
        [void]$cv.Children.Add($ln)
        $lb = New-TB ([string][Math]::Round($max * $f)) 10 $Pal.TextDim
        [System.Windows.Controls.Canvas]::SetLeft($lb, 0); [System.Windows.Controls.Canvas]::SetTop($lb, $y - 7)
        [void]$cv.Children.Add($lb)
    }
    if ($null -ne $Threshold) {
        $y = $T + $ph - [Math]::Min(1, [double]$Threshold / $max) * $ph
        $ln = New-Object System.Windows.Shapes.Line
        $ln.X1 = $L; $ln.X2 = $W - 4; $ln.Y1 = $y; $ln.Y2 = $y; $ln.Stroke = Get-Brush $Pal.Warn; $ln.StrokeThickness = 1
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
        $y = $T + $ph - [Math]::Min(1, $vals[$i] / $max) * $ph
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
    $rows = Read-HistoryGui $days
    $c = $script:CfgCache
    $a = if ($c) { $c.Alertas } else { $null }
    $thr = { param($n, $d) if ($a -and $null -ne $a.$n) { [double]$a.$n } else { $d } }
    $script:TrendGrid.Children.Clear()
    $cpuT = & $thr 'CpuMaxPct' 90; $ramT = & $thr 'RamMaxPct' 92; $comT = & $thr 'CommitMaxPct' 90; $dkT = & $thr 'DiscoLivreMinPct' 15; $latT = & $thr 'LatenciaDiscoMaxMs' 25
    [void]$script:TrendGrid.Children.Add((New-TrendChart $rows 'CPU' 'CPU' '%' $cpuT "limite $cpuT%" 100))
    [void]$script:TrendGrid.Children.Add((New-TrendChart $rows 'RAM' 'Memoria em uso' '%' $ramT "limite $ramT%" 100))
    [void]$script:TrendGrid.Children.Add((New-TrendChart $rows 'Commit' 'Commit (memoria virtual)' '%' $comT "limite $comT%" 100))
    [void]$script:TrendGrid.Children.Add((New-TrendChart $rows 'DiscoLivrePct' "Disco $env:SystemDrive livre" '%' $dkT "minimo $dkT%" 100))
    [void]$script:TrendGrid.Children.Add((New-TrendChart $rows 'LatenciaMs' 'Latencia de disco' ' ms' $latT "limite $latT ms"))
    $sMax = if ($a -and $a.SessoesMax -gt 0) { [double]$a.SessoesMax } else { $null }
    [void]$script:TrendGrid.Children.Add((New-TrendChart $rows 'Sessoes' 'Sessoes RDP' '' $sMax 'limite'))
    $script:TrendInfo.Text = "{0} coleta(s) nos ultimos {1} dia(s). Coletas vem do diagnostico, da execucao agendada e da tarefa de alertas (a cada X min)." -f $rows.Count, $days
}

function Update-ScoreView {
    if (-not $script:ScoreBig) { return }
    if (Test-Path -LiteralPath $ScoreFile) {
        try {
            $n = Get-Content -LiteralPath $ScoreFile -Raw | ConvertFrom-Json
            $col = switch ($n.Faixa) { 'Excelente' { $Pal.Ok } 'Bom' { $Pal.Ok } 'Atencao' { $Pal.Warn } default { $Pal.Crit } }
            $script:ScoreBig.Text = "$($n.Nota)"; $script:ScoreBig.Foreground = Get-Brush $col
            $script:ScoreTxt.Text = "$($n.Faixa)  |  calculada em $($n.Data)  |  $($n.Criticos) critico(s), $($n.Alertas) alerta(s)"
        } catch { }
    } else { $script:ScoreBig.Text = '--'; $script:ScoreTxt.Text = 'Ainda sem nota. Rode o diagnostico completo ou gere o relatorio para o cliente.' }
}

function Build-PageHealth {
    $root = New-Object System.Windows.Controls.StackPanel
    $s = New-Section 'Nota de saude (0 a 100)' 'Parte de 100 e desconta pontos por itens criticos e de atencao do diagnostico e por uso alto de recursos. O detalhe do calculo sai no relatorio.'
    $row = New-Row
    $script:ScoreBig = New-TB '--' 44 $Pal.TextStrong -Bold -Margin '0,0,22,0'
    [void]$row.Children.Add($script:ScoreBig)
    $script:ScoreTxt = New-TB '' 13 $Pal.Text -Margin '0,22,0,0'
    [void]$row.Children.Add($script:ScoreTxt)
    [void]$s.Panel.Children.Add($row)
    $r2 = New-Row
    [void]$r2.Children.Add((New-ActionButton 'Gerar relatorio para o cliente' 'client_report' 'Primary' 'Roda o diagnostico, calcula a nota e gera um HTML claro, com logo, pronto para imprimir em PDF'))
    [void]$r2.Children.Add((New-ActionButton 'Recalcular (diagnostico completo)' 'diag_full'))
    [void]$s.Panel.Children.Add($r2)
    [void]$s.Panel.Children.Add((New-Hint 'Logo, nome da empresa e do cliente: pagina Configuracoes. No relatorio, use o botao "Imprimir / salvar em PDF".' '0,0,0,6'))
    [void]$root.Children.Add($s.Border)

    $s2 = New-Section 'Tendencia' 'Uma linha por indicador. Linha tracejada = limite dos alertas. Passe o mouse sobre o grafico para ver cada coleta.'
    $r3 = New-Row
    $script:TrendDays = New-Object System.Windows.Controls.ComboBox
    $script:TrendDays.Width = 150; $script:TrendDays.Margin = '0,0,12,8'
    foreach ($d in 'Ultimas 24 horas', 'Ultimos 7 dias', 'Ultimos 30 dias', 'Ultimos 90 dias') { [void]$script:TrendDays.Items.Add($d) }
    $script:TrendDays.SelectedIndex = 2
    $script:TrendDays.Add_SelectionChanged({ Refresh-Trends })
    [void]$r3.Children.Add($script:TrendDays)
    [void]$r3.Children.Add((New-PlainButton 'Atualizar' { Refresh-Trends; Update-ScoreView }))
    [void]$r3.Children.Add((New-PlainButton 'Abrir CSV' { if (Test-Path -LiteralPath $HistoryFile) { Start-Process explorer.exe "/select,`"$HistoryFile`"" } else { Show-Msg 'Ainda nao ha historico.' } }))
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
    $s = New-Section 'Exclusoes sugeridas para o antivirus' 'Detecta o antivirus e sugere exclusoes para FSLogix (lista oficial da Microsoft), WinThor, TSplus e fila de impressao, conforme o que existe neste servidor. Nada e aplicado sozinho: no Microsoft Defender, so as linhas que voce selecionar e confirmar; outros antivirus so aparecem no relatorio para configurar no console deles.'
    $r = New-Row
    [void]$r.Children.Add((New-ActionButton 'Detectar antivirus e listar sugestoes' 'av_list' 'Primary'))
    [void]$s.Panel.Children.Add($r)
    $script:AvGrid = New-Grid 360 -Multi
    [void]$s.Panel.Children.Add($script:AvGrid)
    $script:AvInfo = New-TB 'Selecione as linhas (Ctrl/Shift) e clique em Aplicar. Linhas com JaExiste = True ja estao no Defender.' 11 $Pal.TextDim -Margin '0,0,0,8'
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
    if (-not $c) { [void]$root.Children.Add((New-TB 'Nao foi possivel ler a configuracao. Veja o log.' 13 $Pal.Crit)); return $root }
    [void]$root.Children.Add((New-Hint "Arquivo: $env:ProgramData\WTS_Suite\WTS_Suite.config.json (acesso so Administradores e SYSTEM). Nenhuma senha fica no arquivo nem no script." '0,0,0,10'))

    $s = New-Section 'Empresa e relatorio para o cliente' 'Aparecem no cabecalho e no rodape do relatorio. Logo: PNG, JPG ou SVG ate 2 MB (fica embutido no HTML).'
    $r = New-Row
    Add-CfgField $r 'Empresa.Nome' 'Sua empresa:' $c.Empresa.Nome 220
    Add-CfgField $r 'Empresa.Cliente' 'Cliente:' $c.Empresa.Cliente 220
    Add-CfgField $r 'Empresa.Contato' 'Contato (rodape):' $c.Empresa.Contato 240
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
    $s2 = New-Section 'Alertas' 'A tarefa de alertas roda como SYSTEM a cada X minutos: grava o historico e, com "Enviar alertas" ligado, avisa no Teams e/ou e-mail quando um limite e passado (repete so depois do intervalo de repeticao) e quando volta ao normal. Somente leitura: nao altera nada no servidor.'
    $r3 = New-Row
    Add-CfgCheck $r3 'Alertas.Ativo' 'Enviar alertas' $a.Ativo
    Add-CfgField $r3 'Alertas.IntervaloMin' 'Coletar a cada (min):' $a.IntervaloMin 50
    Add-CfgField $r3 'Alertas.RepetirAposHoras' 'Repetir o mesmo alerta apos (h):' $a.RepetirAposHoras 50
    [void]$s2.Panel.Children.Add($r3)
    $r4 = New-Row
    Add-CfgField $r4 'Alertas.CpuMaxPct' 'CPU max %:' $a.CpuMaxPct 50
    Add-CfgField $r4 'Alertas.RamMaxPct' 'RAM max %:' $a.RamMaxPct 50
    Add-CfgField $r4 'Alertas.CommitMaxPct' 'Commit max %:' $a.CommitMaxPct 50
    Add-CfgField $r4 'Alertas.DiscoLivreMinPct' 'Disco livre min %:' $a.DiscoLivreMinPct 50
    Add-CfgField $r4 'Alertas.DiscoLivreMinGB' 'Disco livre min GB:' $a.DiscoLivreMinGB 50
    Add-CfgField $r4 'Alertas.LatenciaDiscoMaxMs' 'Latencia max ms:' $a.LatenciaDiscoMaxMs 50
    Add-CfgField $r4 'Alertas.SessoesMax' 'Sessoes max (0 = sem):' $a.SessoesMax 50
    Add-CfgField $r4 'Alertas.ServicosCriticos' 'Servicos que nao podem parar:' (@($a.ServicosCriticos) -join ', ') 220
    [void]$s2.Panel.Children.Add($r4)
    $r5 = New-Row
    Add-CfgField $r5 'Alertas.Teams.WebhookUrl' 'Teams (URL do webhook do Workflows):' $a.Teams.WebhookUrl 520
    [void]$s2.Panel.Children.Add($r5)
    $r6 = New-Row
    Add-CfgField $r6 'Alertas.Email.Servidor' 'SMTP:' $a.Email.Servidor 180
    Add-CfgField $r6 'Alertas.Email.Porta' 'Porta:' $a.Email.Porta 50
    Add-CfgCheck $r6 'Alertas.Email.Ssl' 'SSL/TLS' $a.Email.Ssl
    Add-CfgCheck $r6 'Alertas.Email.UsarCredencial' 'Exige login' $a.Email.UsarCredencial
    [void]$s2.Panel.Children.Add($r6)
    $r7 = New-Row
    Add-CfgField $r7 'Alertas.Email.De' 'Remetente:' $a.Email.De 220
    Add-CfgField $r7 'Alertas.Email.Para' 'Destinatarios (virgula):' (@($a.Email.Para) -join ', ') 320
    [void]$s2.Panel.Children.Add($r7)
    $r8 = New-Row
    [void]$r8.Children.Add((New-ActionButton 'Salvar credencial SMTP' 'cfg_smtp' 'Act' 'Pede usuario e senha e guarda criptografado (DPAPI desta maquina). A senha nunca vai para o arquivo de configuracao.'))
    [void]$r8.Children.Add((New-ActionButton 'Enviar alerta de teste' 'alert_test'))
    [void]$r8.Children.Add((New-ActionButton 'Criar/atualizar tarefa de alertas' 'alert_task' 'Primary'))
    [void]$r8.Children.Add((New-ActionButton 'Remover tarefa de alertas' 'alert_remove'))
    [void]$s2.Panel.Children.Add($r8)
    [void]$s2.Panel.Children.Add((New-Hint 'Salve a configuracao antes de testar ou criar a tarefa. Teams: crie no canal um fluxo do Workflows "Enviar alertas de webhook para um canal" e cole a URL.' '0,0,0,6'))
    [void]$root.Children.Add($s2.Border)

    $u = $c.Atualizacao
    $s3 = New-Section 'Atualizacao da suite' "Versao instalada: $LocalVersion. A suite so busca na pasta configurada (ex.: \\servidor\TI\WTS_Suite) e sempre pede confirmacao antes de atualizar. Antes de copiar, confere a sintaxe e, se marcado, a assinatura digital. Os arquivos antigos vao para o backup (Rollback)."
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
    $s4 = New-Section 'Oracle e WinThor' 'Limites usados na checagem de latencia ate o banco. Aliases: deixe vazio para testar todos do tnsnames.ora (ate 15).'
    $r11 = New-Row
    Add-CfgField $r11 'Oracle.Aliases' 'Aliases (virgula):' (@($o.Aliases) -join ', ') 240
    Add-CfgField $r11 'Oracle.LatenciaAlertaMs' 'Alerta a partir de (ms):' $o.LatenciaAlertaMs 50
    Add-CfgField $r11 'Oracle.LatenciaCriticaMs' 'Critico a partir de (ms):' $o.LatenciaCriticaMs 50
    [void]$s4.Panel.Children.Add($r11)
    [void]$root.Children.Add($s4.Border)

    $r12 = New-Row
    [void]$r12.Children.Add((New-ActionButton 'Salvar configuracao' 'cfg_save' 'Primary'))
    [void]$r12.Children.Add((New-PlainButton 'Recarregar' { $Pages.Remove('cfg'); Show-Page 'cfg' }))
    [void]$root.Children.Add($r12)
    return $root
}

function Get-ConfigFromUi {
    $f = $script:CfgFields
    $num = {
        param($k, [double]$min, [double]$max)
        $v = 0.0
        if (-not [double]::TryParse(($f[$k].Text -replace ',', '.'), [Globalization.NumberStyles]::Float, $Inv, [ref]$v) -or $v -lt $min -or $v -gt $max) { throw "Valor invalido em '$k' (use de $min a $max)." }
        return $v
    }
    $list = { param($k) @($f[$k].Text -split '[,;]+' | ForEach-Object { $_.Trim() } | Where-Object { $_ }) }
    $to = & $list 'Alertas.Email.Para'
    foreach ($m in $to) { if ($m -notmatch '^[^@\s]+@[^@\s]+\.[^@\s]+$') { throw "E-mail invalido: $m" } }
    if ($f['Alertas.Email.De'].Text -and $f['Alertas.Email.De'].Text -notmatch '^[^@\s]+@[^@\s]+\.[^@\s]+$') { throw 'Remetente invalido.' }
    $url = $f['Alertas.Teams.WebhookUrl'].Text.Trim()
    if ($url -and $url -notmatch '^https://') { throw 'A URL do Teams precisa comecar com https://' }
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
$SmartSevColor = @{ Critico = $Pal.Crit; Alto = $Pal.Warn; Medio = $Pal.Info; Baixo = $Pal.TextFaint }
$SmartRiskColor = @{ 'Seguro' = $Pal.Ok; 'Moderado' = $Pal.Warn; 'Janela de manutencao' = $Pal.Crit }

function Build-PageSmart {
    $root = New-Object System.Windows.Controls.StackPanel
    $s = New-Section 'Analise inteligente' 'Examina o servidor com tudo o que a suite sabe verificar, simula cada otimizacao e mostra o que esta errado, por que importa e como corrigir. A analise nao altera nada: so o que voce marcar e aplicado, com backup para desfazer.'
    $row = New-Row
    [void]$row.Children.Add((New-ActionButton 'Analisar o servidor' 'smart_run' 'Primary' 'Somente leitura. Leva de 1 a 3 minutos.'))
    $script:SmartWU = New-Check 'Incluir Windows Update (mais lento)' $false 'Consulta atualizacoes pendentes; pode levar varios minutos'
    $script:SmartWU.Margin = '8,8,0,0'
    [void]$row.Children.Add($script:SmartWU)
    [void]$s.Panel.Children.Add($row)
    $sum = New-Object System.Windows.Controls.StackPanel
    $sum.Orientation = 'Horizontal'; $sum.Margin = '0,8,0,4'
    $script:SmartScore = New-TB '--' 40 $Pal.TextStrong -Bold -Margin '0,0,18,0'
    [void]$sum.Children.Add($script:SmartScore)
    $script:SmartSummary = New-TB 'Ainda sem analise. Clique em "Analisar o servidor".' 13 $Pal.Text -Margin '0,8,0,0'
    $script:SmartSummary.MaxWidth = 900
    [void]$sum.Children.Add($script:SmartSummary)
    [void]$s.Panel.Children.Add($sum)
    [void]$s.Panel.Children.Add((New-Hint 'Pontuacao de 0 a 100: parte de 100 e desconta por sugestao em aberto (critico 15, alto 8, medio 4, baixo 1). Ajustes de reboot ou logon contam como resolvidos assim que gravados.'))
    [void]$root.Children.Add($s.Border)

    $s2 = New-Section 'Sugestoes' 'As recomendadas ja vem marcadas: sao seguras com usuarios conectados. Itens Moderado ou Janela de manutencao ficam desmarcados para voce decidir. Itens manuais mostram onde resolver.'
    $bar = New-Row
    [void]$bar.Children.Add((New-PlainButton 'Marcar recomendadas' { Set-SmartChecks 'rec' }))
    [void]$bar.Children.Add((New-PlainButton 'Marcar todas' { Set-SmartChecks 'all' }))
    [void]$bar.Children.Add((New-PlainButton 'Desmarcar todas' { Set-SmartChecks 'none' }))
    [void]$bar.Children.Add((New-ActionButton 'Aplicar selecionadas' 'smart_apply' 'Primary' 'Aplica com backup (Rollback na pagina Ferramentas). Nada reinicia servidor, rede, TermService ou Spooler.'))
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
    $script:SmartSelInfo.Text = ("{0} de {1} correcao(oes) automatica(s) marcada(s){2}" -f $sel.Count, $script:SmartChecks.Count, $(if ($risky.Count) { ", $($risky.Count) com risco moderado ou que pede janela de manutencao" } else { '' }))
}

function New-SmartPill {
    param([string]$Text, [string]$Color)
    $b = New-Object System.Windows.Controls.Border
    $b.CornerRadius = '9'; $b.Padding = '8,1,8,2'; $b.Margin = '0,0,8,0'; $b.VerticalAlignment = 'Center'
    $b.BorderBrush = Get-Brush $Color; $b.BorderThickness = '1'
    $b.Child = New-TB $Text 11 $Color -Bold
    return $b
}

function New-SmartCard {
    param($F)
    $sevCol = $SmartSevColor[[string]$F.Severidade]; if (-not $sevCol) { $sevCol = $Pal.TextDim }
    $card = New-Object System.Windows.Controls.Border
    $card.Background = Get-Brush $Pal.Bg; $card.BorderBrush = Get-Brush $Pal.BorderSoft; $card.BorderThickness = '4,1,1,1'
    $card.BorderBrush = Get-Brush $sevCol
    $card.CornerRadius = '8'; $card.Padding = '14,10,14,8'; $card.Margin = '0,0,0,10'
    $dock = New-Object System.Windows.Controls.DockPanel
    $card.Child = $dock

    $left = New-Object System.Windows.Controls.StackPanel
    $left.Width = 34; $left.Margin = '0,2,6,0'
    [System.Windows.Controls.DockPanel]::SetDock($left, 'Left')
    if ($F.Ignorada) { $card.Opacity = 0.55 }
    if ($F.Automatica -and -not $F.Ignorada) {
        $cb = New-Object System.Windows.Controls.CheckBox
        $cb.IsChecked = [bool]$F.Recomendada; $cb.Tag = $F
        $cb.ToolTip = 'Marque para aplicar esta correcao'
        $cb.Add_Click({ Update-SmartSelInfo })
        [void]$script:SmartChecks.Add($cb)
        [void]$left.Children.Add($cb)
    } else {
        [void]$left.Children.Add((New-TB 'M' 13 $Pal.TextFaint -Bold -Margin '4,1,0,0'))
    }
    [void]$dock.Children.Add($left)

    $body = New-Object System.Windows.Controls.StackPanel
    $hd = New-Object System.Windows.Controls.WrapPanel
    $sevTxt = ([string]$F.Severidade).ToUpper()
    [void]$hd.Children.Add((New-SmartPill $sevTxt $sevCol))
    [void]$hd.Children.Add((New-TB ([string]$F.Titulo) 14 $Pal.TextStrong -Bold -Margin '0,0,10,0'))
    [void]$hd.Children.Add((New-TB ([string]$F.Categoria) 11.5 $Pal.TextFaint -Margin '0,3,0,0'))
    if ($F.Ignorada) { [void]$hd.Children.Add((New-TB '   ignorada (nao conta na pontuacao)' 11.5 $Pal.TextFaint -Margin '0,3,0,0')) }
    elseif ($F.Prioridade -gt 0) { [void]$hd.Children.Add((New-TB ("   comece por aqui ({0})" -f $F.Prioridade) 11.5 $Pal.Ok -Bold -Margin '0,3,0,0')) }
    elseif ($F.Recomendada) { [void]$hd.Children.Add((New-TB '   recomendada' 11.5 $Pal.Ok -Margin '0,3,0,0')) }
    [void]$body.Children.Add($hd)
    [void]$body.Children.Add((New-TB ([string]$F.Problema) 13 $Pal.Text -Margin '0,6,0,0'))
    if ($F.PorQue) { [void]$body.Children.Add((New-TB ([string]$F.PorQue) 12 $Pal.TextDim -Margin '0,3,0,0')) }
    $fix = New-TB '' 12.5 $Pal.Text -Margin '0,6,0,0'
    $r1 = New-Object System.Windows.Documents.Run('Correcao: '); $r1.FontWeight = [System.Windows.FontWeights]::SemiBold; $r1.Foreground = Get-Brush $Pal.Accent
    [void]$fix.Inlines.Add($r1); [void]$fix.Inlines.Add((New-Object System.Windows.Documents.Run([string]$F.Correcao)))
    [void]$body.Children.Add($fix)

    if ($F.Ganho) { [void]$body.Children.Add((New-TB ("Ganho estimado: {0}" -f $F.Ganho) 12 $Pal.Ok -Margin '0,4,0,0')) }
    $meta = New-Object System.Windows.Controls.WrapPanel
    $meta.Margin = '0,6,0,0'
    if ($F.Automatica) {
        $rc = $SmartRiskColor[[string]$F.Risco]; if (-not $rc) { $rc = $Pal.TextDim }
        [void]$meta.Children.Add((New-SmartPill ("Risco: {0}" -f $F.Risco) $rc))
        [void]$meta.Children.Add((New-TB ("Vale: {0}" -f $F.Quando) 11.5 $Pal.TextDim -Margin '0,2,14,0'))
        [void]$meta.Children.Add((New-TB ("Usuarios: {0}" -f $F.Usuarios) 11.5 $Pal.TextDim -Margin '0,2,0,0'))
        if ($F.Digitar) { [void]$meta.Children.Add((New-TB ("   pede confirmacao digitada ({0})" -f $F.Digitar) 11.5 $Pal.Warn -Margin '0,2,0,0')) }
    } else {
        [void]$meta.Children.Add((New-SmartPill 'Manual' $Pal.TextDim))
        if ($F.Pagina -and $NavItems.Contains([string]$F.Pagina)) {
            $go = New-PlainButton ("Abrir: {0}" -f $NavItems[[string]$F.Pagina][1]) { param($sd, $e) Show-Page ([string]$sd.Tag) }
            $go.Tag = [string]$F.Pagina; $go.MinHeight = 26; $go.Margin = '0,0,8,0'; $go.FontSize = 11.5
            [void]$meta.Children.Add($go)
        }
    }
    $ig = New-PlainButton $(if ($F.Ignorada) { 'Voltar a considerar' } else { 'Ignorar' }) { param($sd, $e) $script:SmartIgnoreReq = $sd.Tag; Invoke-ActionKey 'smart_ignore' }
    $ig.Tag = @{ Id = [string]$F.Id; On = (-not [bool]$F.Ignorada); Titulo = [string]$F.Titulo }; $ig.MinHeight = 26; $ig.Margin = '0,0,8,0'; $ig.FontSize = 11.5
    $ig.ToolTip = 'Use quando a sugestao nao se aplica a este servidor (ex.: bloqueio proposital). Ela sai da pontuacao e nao volta a vir marcada.'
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
    if (-not $script:SmartList) { return }
    if (-not $Result) { return }
    $script:SmartData = $Result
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
    $script:SmartSummary.Text = ("{0}  |  analise de {1}{2}`n{3} sugestao(oes): {4} critica(s), {5} alta(s), {6} media(s), {7} baixa(s). {8} com correcao automatica, {9} manual(is){10}.`n{11}, {12} sessao(oes), {13} GB de RAM. Nota de saude: {14}.{15}" -f `
        $Result.Faixa, $when, $(if ($Origin) { " ($Origin)" } else { '' }), $open, $cnt.Critico, $cnt.Alto, $cnt.Medio, $cnt.Baixo, $auto, ($open - $auto), $(if ($nIgn) { ", $nIgn ignorada(s)" } else { '' }), $Result.Plataforma, $Result.Sessoes, $Result.RamGB, $Result.NotaSaude, $line3)
    if ($sug.Count -eq 0) {
        [void]$script:SmartList.Children.Add((New-TB 'Nenhum problema encontrado. O servidor ja esta otimizado.' 14 $Pal.Ok -Margin '0,4,0,8'))
    } else {
        foreach ($f in $sug) { [void]$script:SmartList.Children.Add((New-SmartCard $f)) }
    }
    Update-SmartSelInfo
}

function Load-SmartLast {
    if (-not (Test-Path -LiteralPath $SmartLastFile)) { return }
    try { Update-SmartView (Get-Content -LiteralPath $SmartLastFile -Raw -Encoding UTF8 | ConvertFrom-Json) 'ultima salva' } catch { }
}

function Get-SmartApplyRequest {
    $sel = @($script:SmartChecks | Where-Object { $_.IsChecked } | ForEach-Object { $_.Tag })
    if ($sel.Count -eq 0) { Show-Msg 'Marque ao menos uma sugestao com correcao automatica.' 'Warning'; return $null }
    $lines = @($sel | ForEach-Object { " - {0}  [{1}; vale: {2}]" -f $_.Titulo, $_.Risco, $_.Quando })
    $risky = @($sel | Where-Object { $_.Risco -ne 'Seguro' })
    $txt = "Aplicar $($sel.Count) correcao(oes)?`n`n" + (($lines | Select-Object -First 20) -join "`n")
    if ($lines.Count -gt 20) { $txt += "`n ... e mais $($lines.Count - 20)" }
    if ($risky.Count) { $txt += "`n`nAtencao, $($risky.Count) item(ns) nao sao 100% sem efeito:`n" + (($risky | ForEach-Object { " - $($_.Titulo): $($_.Usuarios)" }) -join "`n") }
    $txt += "`n`nTudo com backup (Rollback em Ferramentas). Nada reinicia servidor, rede, TermService ou Spooler."
    if (-not (Ask-YesNo $txt)) { return $null }
    $typed = @()
    foreach ($w in @($sel | Where-Object { $_.Digitar } | ForEach-Object { [string]$_.Digitar } | Sort-Object -Unique)) {
        $who = ($sel | Where-Object { $_.Digitar -eq $w } | ForEach-Object Titulo) -join ', '
        if (Ask-Typed $w "$who pode afetar usuarios conectados.") { $typed += $w } else { Add-LogLine "  '$who' nao sera aplicado (confirmacao digitada nao feita)." 'Yellow' }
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
                          if ($q.On -and -not (Ask-YesNo "Ignorar '$($q.Titulo)' neste servidor?`nEla sai da pontuacao e nao volta a vir marcada. Da para voltar atras no mesmo cartao.")) { return $null }
                          @{ Vars = @{ GuiSmartIgnId = [string]$q.Id; GuiSmartIgnOn = [bool]$q.On } } }; After = { if ($sync.Extra) { Update-SmartView $sync.Extra 'ultima salva' } } }
    smart_apply     = @{ T = 'Aplicar sugestoes da analise'; Raw = $true; B = 'Run-SmartApply -Ids $GuiSmartIds'; Pre = { Get-SmartApplyRequest }; After = { Update-SmartView $sync.Extra 'reanalise apos aplicar'; if ($script:BkList) { Load-Backups } } }
    diag_full       = @{ T = 'Diagnostico completo'; Raw = $true; B = 'Run-Diagnostics'; Pre = { @{ Vars = (Get-DiagVars) } }; After = { Update-ScoreView } }
    client_report   = @{ T = 'Relatorio para o cliente'; Raw = $true; B = 'Run-ClientReport'; Pre = { @{ Vars = (Get-DiagVars) } }; After = { Update-ScoreView; if ($sync.LastHtml -and (Test-Path -LiteralPath $sync.LastHtml)) { Start-Process $sync.LastHtml } } }
    diag_oracle     = @{ T = 'Oracle e WinThor'; B = '$script:DryRun = $true; Invoke-Module ''Oracle e WinThor'' $true { Diag-OracleWinThor }' }
    av_list         = @{ T = 'Antivirus e exclusoes'; B = 'Invoke-Module ''Antivirus'' $true { $null = Diag-Antivirus }'; After = {
                          $list = @($sync.Extra)
                          $script:AvGrid.ItemsSource = $list
                          $script:AvInfo.Text = ("{0} sugestao(oes), {1} ja aplicada(s) no Defender. Selecione as linhas e clique em Aplicar." -f $list.Count, @($list | Where-Object { $_.JaExiste }).Count)
                      } }
    av_apply        = @{ T = 'Aplicar exclusoes no Defender'; B = 'Apply-DefenderExclusions -Items $GuiAvItems'; Pre = {
                          $sel = @($script:AvGrid.SelectedItems | Where-Object { -not $_.JaExiste })
                          if ($sel.Count -eq 0) { Show-Msg 'Selecione na tabela as sugestoes que ainda nao existem no Defender.' 'Warning'; return $null }
                          $txt = ($sel | Select-Object -First 15 | ForEach-Object { "$($_.Tipo): $($_.Valor)" }) -join "`n"
                          if (-not (Ask-YesNo "Adicionar $($sel.Count) exclusao(oes) no Microsoft Defender?`nEsses itens deixam de ser escaneados em tempo real. Com backup (Rollback).`n`n$txt")) { return $null }
                          @{ Vars = @{ GuiAvItems = $sel }; Answers = @($true) } }; After = { $script:AvGrid.ItemsSource = $null; $script:AvInfo.Text = 'Aplicado. Liste de novo para conferir.' } }
    cfg_save        = @{ T = 'Salvar configuracao'; B = 'Save-SuiteConfig (ConvertTo-PlainHashtable ($GuiCfgJson | ConvertFrom-Json))'; Pre = {
                          try { $cfg = Get-ConfigFromUi } catch { Show-Msg $_.Exception.Message 'Warning'; return $null }
                          $json = ConvertTo-Json -InputObject $cfg -Depth 8
                          $script:CfgCache = $json | ConvertFrom-Json
                          @{ Vars = @{ GuiCfgJson = $json } } }; After = { Start-DashRefresh } }
    cfg_smtp        = @{ T = 'Salvar credencial SMTP'; B = 'Save-SmtpCredential (Get-Credential)'; Pre = {
                          $c = Get-Credential -Message 'Usuario e senha do servidor SMTP'
                          if (-not $c) { return $null }
                          @{ Vars = @{ Credential = $c } } } }
    alert_test      = @{ T = 'Alerta de teste'; B = 'Run-Alerts -Test' }
    alert_task      = @{ T = 'Tarefa de alertas'; B = 'Install-AlertSchedule'; Confirm = 'Criar (ou atualizar) a tarefa de alertas como SYSTEM? Ela so le metricas, grava o historico e envia avisos. A suite e copiada para C:\ProgramData\WTS_Suite.'; After = { Start-DashRefresh } }
    alert_remove    = @{ T = 'Remover tarefa de alertas'; B = 'Remove-AlertSchedule'; Confirm = 'Remover a tarefa de alertas? O historico para de ser coletado a cada X minutos.'; After = { Start-DashRefresh } }
    upd_check       = @{ T = 'Verificar atualizacao'; B = '$i = Get-SuiteUpdateInfo; Add-Audit ''Atualizacao'' ''Verificacao'' $(if ($i.Disponivel) { ''ALERTA'' } else { ''INFO'' }) ("Instalada {0}. {1}" -f $script:SuiteVersion, $i.Motivo)' }
    upd_apply       = @{ T = 'Atualizar a suite'; B = 'Update-SuiteFromSource'; Pre = {
                          if (-not (Ask-YesNo "Atualizar a WTS Suite a partir da pasta configurada?`n- Confere sintaxe (e assinatura, se exigida) antes de copiar.`n- Os arquivos atuais vao para o backup (Rollback).`n- Nada e reiniciado; vale na proxima abertura.")) { return $null }
                          @{ Answers = @($true) } }; After = { Show-Msg 'Se a atualizacao foi aplicada (veja o log), feche e abra a WTS Suite de novo.'; if ($script:UpdBanner) { $script:UpdBanner.Visibility = 'Collapsed' } } }
    opt_sim_padrao  = @{ T = 'Simular otimizacao (Padrao)'; Raw = $true; B = 'Run-Optimization -Simulate $true'; Pre = { $h = Get-ProfileValues 'Padrao'; $h.Remove('Desc'); @{ Vars = $h } } }
    opt_sim         = @{ T = 'Simular otimizacao'; Raw = $true; B = 'Run-Optimization -Simulate $true'; Pre = { @{ Vars = (Get-OptVars) } } }
    opt_apply       = @{ T = 'Aplicar otimizacao'; Raw = $true; B = 'Run-Optimization -Simulate $false'; Pre = {
                          $v = Get-OptVars
                          $n = @($v.Keys | Where-Object { $_ -like 'Cfg_*' -and $v[$_] }).Count
                          $instSel = @($v.InstallerChoice.Keys | Where-Object { $v.InstallerChoice[$_] })
                          $instTxt = if ($instSel.Count -gt 0) { "`n- Tambem instala: $($instSel -join ', ')" + $(if ($instSel -match '(?i)^virtio') { ' (VirtIO: so instala se NAO houver usuarios conectados; a rede reinicia por segundos; reboot recomendado depois)' } else { '' }) } else { '' }
                          if (-not (Ask-YesNo "Aplicar $n grupo(s) de ajustes?`n`n- Nada derruba sessoes RDP nem reinicia o servidor.`n- Tudo vai para backup (Ferramentas > Rollback).`n- Alguns ajustes so valem apos reboot/logon (listados no log).$instTxt`n`nDica: rode Simular antes.")) { return $null }
                          @{ Vars = $v; Answers = @($true) } } }
    heap_sim        = @{ T = 'Simular heap/sessao'; Raw = $true; B = 'Run-Heap -Simulate $true'; Pre = { @{ Vars = (Get-HeapVars) } } }
    heap_apply      = @{ T = 'Aplicar heap/sessao'; Raw = $true; B = 'Run-Heap -Simulate $false'; Pre = {
                          if (-not (Ask-YesNo "Gravar SharedSection/SessionViewSize?`nSo vale apos o REBOOT. Com backup.")) { return $null }
                          @{ Vars = (Get-HeapVars); Answers = @($true) } } }
    rep_quick       = @{ T = 'Saude rapida'; B = '$script:Sessions = Get-SessionSummary; Repair-QuickHealth' }
    rep_dismcheck   = @{ T = 'DISM CheckHealth + ScanHealth'; B = 'Repair-DismCheck' }
    rep_chkro       = @{ T = 'CHKDSK somente leitura'; B = 'Repair-ChkdskReadOnly' }
    rep_sfcverify   = @{ T = 'SFC /verifyonly'; B = 'Repair-SfcVerifyOnly' }
    rep_dismrestore = @{ T = 'DISM RestoreHealth'; B = 'Repair-DismRestore'; Confirm = 'DISM RestoreHealth: CPU/disco altos por 15 a 60 min (roda em prioridade baixa). Nao derruba sessoes. Continuar?' }
    rep_sfc         = @{ T = 'SFC /scannow'; B = 'Repair-Sfc'; Confirm = 'SFC /scannow: CPU/disco moderados por 10 a 30 min. Nao derruba sessoes. Continuar?' }
    rep_seq         = @{ T = 'DISM RestoreHealth + SFC'; B = 'Repair-DismRestore; Repair-Sfc'; Confirm = 'DISM RestoreHealth e depois SFC: 30 a 90 min de CPU/disco altos (prioridade baixa). Nao derruba sessoes. Continuar?' }
    rep_winsxs      = @{ T = 'Limpeza do WinSxS'; B = 'Repair-ComponentCleanup'; Confirm = 'Limpeza do WinSxS (sem /ResetBase): 10 a 40 min de CPU/disco altos. Continuar?' }
    rep_wmi         = @{ T = 'WMI: diagnostico e reparo'; B = 'Repair-WmiFull'; Confirm = "Diagnostica o WMI. Se o repositorio estiver inconsistente, roda salvagerepository; se os contadores estiverem quebrados, reconstroi.`nReset do repositorio e reinicio do servico NAO sao feitos aqui. Continuar?" }
    rep_wu          = @{ T = 'Reparar Windows Update'; B = 'Repair-WindowsUpdate'; Pre = {
                          $c = [bool]$script:RepCatroot.IsChecked
                          if (-not (Ask-YesNo ("Para wuauserv/BITS/UsoSvc por ~1 min e renomeia SoftwareDistribution." + $(if ($c) { "`nTambem para o CryptSvc por segundos e renomeia catroot2." } else { '' }) + "`nNao afeta logon, impressao nem rede. Continuar?"))) { return $null }
                          @{ Answers = @($c) } } }
    stor_diag       = @{ T = 'StorSvc: diagnostico'; B = '$null = Diag-StorSvc' }
    stor_fix        = @{ T = 'StorSvc: reparo'; B = 'Repair-StorSvc'; Pre = {
                          $u = if ($script:Dash) { [int]$script:Dash.SessAct + [int]$script:Dash.SessDisc } else { '?' }
                          if (-not (Ask-Typed 'ISOLAR' "Reparar o StorSvc com $u sessao(oes)?`n- Configura type= own e start= demand (com backup; desfaz pelo Rollback).`n- Encerra o processo svchost do StorSvc. Se for compartilhado (ex.: UmRdpService), esses servicos param por segundos e sao religados: unidades/impressoras redirecionadas podem sumir ate o usuario reconectar.`n- Servicos criticos no mesmo processo cancelam o reparo.`n- Nunca desabilita o StorSvc.")) { return $null }
                          @{ Typed = @('ISOLAR'); Answers = @($true) } } }
    stor_watch      = @{ T = 'StorSvc: instalar vigia'; B = 'Install-StorSvcWatch -LimitMB $GuiLimit'; Pre = {
                          $l = 2048; if (-not [int]::TryParse($script:StorLimit.Box.Text, [ref]$l) -or $l -lt 256) { Show-Msg 'Limite invalido (minimo 256 MB).' 'Warning'; return $null }
                          if (-not (Ask-YesNo "Instalar o vigia do StorSvc?`nA cada 5 min, como SYSTEM: se o StorSvc passar de $l MB e estiver em processo proprio, encerra e religa (com log).")) { return $null }
                          @{ Vars = @{ GuiLimit = $l } } } }
    stor_unwatch    = @{ T = 'StorSvc: remover vigia'; B = 'Remove-StorSvcWatch'; Confirm = 'Remover o vigia do StorSvc?' }
    rep_printq      = @{ T = 'Fila de impressao'; B = 'Repair-PrintQueue'; Confirm = 'Remove SOMENTE trabalhos em ERRO ha mais de 4 h (lista no log). O Spooler nao e reiniciado. Continuar?' }
    rep_spooler     = @{ T = 'Reiniciar Spooler'; B = '$script:GuiAnswers.Clear(); $script:Sessions = Get-SessionSummary; if ($script:Sessions.Total -eq 0) { $script:GuiAnswers.Enqueue($true) }; $script:GuiAnswers.Enqueue([bool]$GuiSpoolClean); Repair-SpoolerRestart'; Pre = {
                          $u = if ($script:Dash) { [int]$script:Dash.SessAct + [int]$script:Dash.SessDisc } else { '?' }
                          if (-not (Ask-Typed 'REINICIAR' "Reiniciar o Spooler com $u sessao(oes)?`n- Impressoes em andamento de TODOS sao interrompidas.`n- Impressoras redirecionadas somem das sessoes ate cada usuario reconectar.")) { return $null }
                          @{ Typed = @('REINICIAR'); Vars = @{ GuiSpoolClean = [bool]$script:RepSpoolClean.IsChecked } } } }
    rep_chkboot     = @{ T = 'Agendar CHKDSK no boot'; B = 'Repair-ChkdskSchedule'; Pre = {
                          if (-not (Ask-Typed 'AGENDAR' "Agendar CHKDSK de $env:SystemDrive para o PROXIMO REBOOT?`nO boot pode demorar de minutos a horas (servidor fora do ar).")) { return $null }
                          @{ Answers = @($true) } } }
    dom_diag        = @{ T = 'Diagnostico de dominio'; B = '$null = Diag-Domain' }
    dom_sc          = @{ T = 'Reparar canal seguro'; B = 'Repair-SecureChannel $null'; Pre = {
                          $c = Get-Credential -Message 'Conta do dominio com permissao para resetar a conta de computador'
                          if (-not $c) { return $null }
                          @{ Vars = @{ Credential = $c } } } }
    dom_pwd         = @{ T = 'Resetar senha da conta de computador'; B = 'Repair-MachinePassword'; Pre = {
                          $c = Get-Credential -Message 'Conta do dominio com permissao na conta de computador'
                          if (-not $c) { return $null }
                          @{ Vars = @{ Credential = $c } } } }
    dom_time        = @{ T = 'Ressincronizar hora'; B = 'Repair-TimeSync' }
    dom_flush       = @{ T = 'Limpar cache DNS'; B = '& ipconfig.exe /flushdns | Out-Null; Add-Audit ''Reparos'' ''Cache DNS'' ''OK'' ''Limpo''' }
    dom_dns         = @{ T = 'Alterar DNS'; B = 'Apply-DnsServers -InterfaceAlias $GuiIf -Servers $GuiIps'; Pre = {
                          $it = $script:DnsIf.SelectedItem
                          if (-not $it) { Show-Msg 'Escolha a placa de rede.' 'Warning'; return $null }
                          $ips = @($script:DnsIps.Box.Text -split '[,; ]+' | Where-Object { $_ -match '^\d{1,3}(\.\d{1,3}){3}$' })
                          if ($ips.Count -eq 0) { Show-Msg 'Informe ao menos um IP valido.' 'Warning'; return $null }
                          if (-not (Ask-YesNo "Trocar o DNS de '$($it.Tag)' para: $($ips -join ', ')?`nNao reinicia a placa. Com backup.")) { return $null }
                          @{ Vars = @{ GuiIf = [string]$it.Tag; GuiIps = $ips } } }; After = { Load-DnsInterfaces } }
    diag_logon      = @{ T = 'Diagnostico de logon lento'; B = 'Invoke-Module ''Diagnostico de logon'' $true { Diag-SlowLogon }' }
    diag_crash      = @{ T = 'Telas azuis e travamentos'; B = 'Diag-Crash' }
    boot_risk       = @{ T = 'E seguro reiniciar?'; B = 'Diag-BootRisk' }
    rdp_diag        = @{ T = 'Diagnostico RDP'; B = '$null = Diag-RdpRedirection' }
    rdp_fix         = @{ T = 'Liberar redirecionamentos RDP'; B = 'Repair-RdpRedirection'; Pre = {
                          $i = [bool]$script:RdpIdle.IsChecked
                          if (-not (Ask-YesNo ("Liberar clipboard/unidades/impressoras/portas bloqueados?" + $(if ($i) { "`nTambem remove os limites de ociosidade/desconexao (sessoes desconectadas ficam abertas)." } else { '' }) + "`nVale na proxima conexao. Ninguem cai. Com backup."))) { return $null }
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
                          if (-not (Ask-Typed 'EXCLUIR' "Excluir PERMANENTEMENTE $($sel.Count) perfil(is)? Pasta e registro serao apagados; nao ha rollback.`n`n$names")) { return $null }
                          @{ Vars = @{ GuiSids = @($sel | ForEach-Object { $_.SID }) } } }; After = { $script:ProfGrid.ItemsSource = $null; $script:ProfInfo.Text = 'Exclusao concluida. Liste de novo para conferir.' } }
    sch_create      = @{ T = 'Criar agendamento'; B = 'Install-SuiteSchedule -Time $GuiTime -Frequency $GuiFreq -WithWindowsUpdate $GuiWU'; Pre = {
                          $t = $script:SchTime.Box.Text
                          if ($t -notmatch '^([01]\d|2[0-3]):[0-5]\d$') { Show-Msg 'Horario invalido. Use HH:mm, ex.: 03:00' 'Warning'; return $null }
                          @{ Vars = @{ GuiTime = $t; GuiFreq = $(if ($script:SchFreq.SelectedIndex -eq 1) { 'Semanal' } else { 'Diario' }); GuiWU = [bool]$script:SchWU.IsChecked } } }; After = { $script:SchStatus.Text = Get-ScheduleStatusText } }
    sch_remove      = @{ T = 'Remover agendamento'; B = 'Remove-SuiteSchedule'; Confirm = 'Remover o agendamento da WTS Suite?'; After = { $script:SchStatus.Text = Get-ScheduleStatusText } }
    support         = @{ T = 'Pacote para suporte'; B = 'Invoke-Module ''Pacote para suporte'' $true { New-SupportPackage -Days $GuiSupDays }'; Pre = {
                          $d = 7; if ($script:SupDays) { [void][int]::TryParse($script:SupDays.Box.Text, [ref]$d) }
                          @{ Vars = @{ GuiSupDays = [Math]::Max(1, $d) } } }; After = { if ($sync.LastZip) { Start-Process explorer.exe "/select,`"$($sync.LastZip)`"" } } }
    rollback        = @{ T = 'Rollback'; B = 'Invoke-Rollback $GuiBackup'; Pre = {
                          $it = $script:BkList.SelectedItem
                          if (-not $it) { Show-Msg 'Selecione um backup na lista.' 'Warning'; return $null }
                          if (-not (Ask-YesNo "Desfazer as alteracoes de:`n$($it.Content)?`nAjustes de NTFS/heap/Fair Share voltam a valer apos reboot.")) { return $null }
                          @{ Vars = @{ GuiBackup = [string]$it.Tag }; Answers = @($true) } }; After = { Load-Backups } }
}

function Invoke-ActionKey {
    param([string]$Key)
    try {
        $a = $Actions[$Key]
        if (-not $a) { return }
        if ($script:Task) { Show-Msg 'Ja existe uma tarefa em execucao. Aguarde ou cancele.' 'Warning'; return }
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
# Grupo, titulo, icone (Segoe MDL2), descricao exibida no cabecalho e construtor da pagina
$NavItems = [ordered]@{
    dash     = @('VISAO GERAL', 'Painel', 0xE80F, 'Situacao do servidor em tempo real e acoes rapidas.', { Build-PageDashboard })
    smart    = @('VISAO GERAL', 'Analise inteligente', 0xE82F, 'Encontra o que esta errado, explica e aplica as correcoes que voce aceitar.', { Build-PageSmart })
    health   = @('VISAO GERAL', 'Saude e historico', 0xE9D2, 'Nota de saude, tendencia dos indicadores e relatorio para o cliente.', { Build-PageHealth })
    sess     = @('VISAO GERAL', 'Sessoes e processos', 0xE716, 'Consumo por usuario, mensagens e acoes sobre sessoes RDP.', { Build-PageSessions })
    opt      = @('OTIMIZACAO', 'Otimizacao', 0xE945, 'Perfis Leve / Padrao / Maximo com simulacao, backup e rollback.', { Build-PageOptimize })
    heap     = @('OTIMIZACAO', 'Heap / TSplus', 0xE950, 'Desktop heap e SessionViewSize para ERPs com muitas janelas.', { Build-PageHeap })
    repair   = @('MANUTENCAO', 'Reparos do Windows', 0xE90F, 'DISM, SFC, WMI, Windows Update, StorSvc e Spooler.', { Build-PageRepair })
    domain   = @('MANUTENCAO', 'Dominio e DNS', 0xE774, 'Canal seguro, conta de computador, hora e DNS das placas.', { Build-PageDomain })
    diag     = @('MANUTENCAO', 'Diagnosticos', 0xE721, 'Diagnostico completo e investigacao de problemas especificos.', { Build-PageDiag })
    av       = @('SEGURANCA', 'Antivirus', 0xEA18, 'Exclusoes recomendadas para FSLogix, WinThor, TSplus e impressao.', { Build-PageAv })
    profiles = @('SEGURANCA', 'Perfis de usuario', 0xE77B, 'Perfis antigos, temporarios e de contas excluidas.', { Build-PageProfiles })
    tools    = @('SISTEMA', 'Ferramentas', 0xE71D, 'Agendamento, pacote para suporte, rollback e modo console.', { Build-PageTools })
    cfg      = @('SISTEMA', 'Configuracoes', 0xE713, 'Empresa e logo, alertas, atualizacao e limites do Oracle.', { Build-PageConfig })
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
        if ($Key -eq 'dash') { Update-Dashboard }
        if ($Key -eq 'smart') { Load-SmartLast }
    }
    $UI.PageHost.Content = $Pages[$Key]
    $UI.PageHost.ScrollToTop()
    $UI.TxtCrumb.Text = $it[0]
    $UI.TxtPageTitle.Text = $it[1]
    $UI.TxtServer.Text = $it[3]
    foreach ($k in $script:NavButtons.Keys) { $script:NavButtons[$k].Tag = $(if ($k -eq $Key) { 'sel' } else { '' }) }
    $script:CurrentPage = $Key
    if ($Key -eq 'sess') { Refresh-Sessions }
    if ($script:Task) { foreach ($b in $script:ActionButtons) { $b.IsEnabled = $false } }
}

$lastGroup = ''
foreach ($k in $NavItems.Keys) {
    $it = $NavItems[$k]
    if ($it[0] -ne $lastGroup) {
        $gh = New-TB $it[0] 10.5 $Pal.TextFaint -Bold -Margin $(if ($lastGroup) { '12,16,0,6' } else { '12,6,0,6' })
        [void]$UI.NavPanel.Children.Add($gh)
        $lastGroup = $it[0]
    }
    $b = New-Object System.Windows.Controls.Button
    $sp = New-Object System.Windows.Controls.StackPanel
    $sp.Orientation = 'Horizontal'
    if ($HasIconFont) {
        $ic = New-Object System.Windows.Controls.TextBlock
        $ic.Text = [string][char]$it[2]; $ic.FontFamily = $IconFont; $ic.FontSize = 15; $ic.Width = 22; $ic.Margin = '0,0,10,0'; $ic.VerticalAlignment = 'Center'
        [void]$sp.Children.Add($ic)
    }
    $tx = New-Object System.Windows.Controls.TextBlock
    $tx.Text = $it[1]; $tx.VerticalAlignment = 'Center'; $tx.FontSize = 13
    [void]$sp.Children.Add($tx)
    $b.Content = $sp; $b.Style = $Window.FindResource('Nav'); $b.CommandParameter = $k; $b.ToolTip = $it[3]
    $b.Add_Click({ param($s, $e) Show-Page ([string]$s.CommandParameter) })
    [void]$UI.NavPanel.Children.Add($b)
    $script:NavButtons[$k] = $b
}

# ------------------------------------------------------------------------------
# Rodape e timers
# ------------------------------------------------------------------------------
$UI.BtnReport.Add_Click({ if ($script:LastHtml -and (Test-Path -LiteralPath $script:LastHtml)) { Start-Process $script:LastHtml } })
$UI.BtnLogs.Add_Click({ Start-Process explorer.exe $LogRoot })
$UI.BtnClear.Add_Click({ $UI.LogBox.Document.Blocks.Clear() })
$UI.BtnCancel.Add_Click({
    if (-not $script:Task) { return }
    if (-not (Ask-YesNo "Cancelar '$($script:Task.Title)'?`nAtencao: ferramentas externas ja iniciadas (DISM, SFC, CHKDSK) continuam rodando ate terminar.")) { return }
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
            try { $res = $script:DashTask.PS.EndInvoke($script:DashTask.Handle); if ($res -and $res.Count -gt 0) { $script:Dash = $res[0] } } catch { }
            $script:DashTask.PS.Dispose(); $script:DashTask = $null
            Update-Dashboard
        }
        if ($script:UpdTask -and $script:UpdTask.Handle.IsCompleted) {
            try {
                $r = $script:UpdTask.PS.EndInvoke($script:UpdTask.Handle)
                if ($r -and $r.Count -gt 0 -and $r[0].Remote -and ([version]$r[0].Remote -gt [version]$LocalVersion)) {
                    $script:UpdText.Text = "Nova versao da WTS Suite disponivel: $($r[0].Remote) (instalada: $LocalVersion)."
                    $script:UpdBanner.Visibility = 'Visible'
                    Add-LogLine "Atualizacao disponivel: $($r[0].Remote). Use o botao Atualizar no Painel ou em Configuracoes." 'Cyan'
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
        if (-not (Ask-YesNo 'Ha uma tarefa em execucao. Fechar mesmo assim? (DISM/SFC ja iniciados continuam rodando)')) { $e.Cancel = $true; return }
        try { [void]$script:Task.PS.BeginStop($null, $null) } catch { }
    }
    $Timer.Stop()
})

Show-Page 'dash'
Add-LogLine "WTS Suite $LocalVersion pronta. Diagnostico e Simular nao alteram nada; acoes que afetam usuarios pedem confirmacao." 'Cyan'
Add-LogLine "Motor: $LibPath | Logs: $LogRoot" 'DarkGray'
Start-DashRefresh
Start-UpdateCheck
$Timer.Start()
[void]$Window.ShowDialog()
