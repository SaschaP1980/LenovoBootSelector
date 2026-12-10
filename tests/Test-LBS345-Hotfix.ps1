#requires -version 5.1
# LBS-345 Hotfix: exact native secondary material and scoped composition.
# Isolated controls only: no tray startup, persistence, boot or system actions.
$ErrorActionPreference='Stop'
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[Windows.Forms.Application]::EnableVisualStyles()
$root=Split-Path -Parent $PSScriptRoot
$template=[IO.File]::ReadAllText((Join-Path $root 'src\App\LenovoBootSelector.template.ps1'))
$prefix='Add-Type -TypeDefinition @"'
$begin=$template.IndexOf($prefix,[StringComparison]::Ordinal)+$prefix.Length
$end=$template.IndexOf('"@ -ReferencedAssemblies System.Windows.Forms,System.Drawing',$begin,[StringComparison]::Ordinal)
if($begin -lt $prefix.Length -or $end -le $begin){throw 'Missing canonical WinForms C# source'}
Add-Type -TypeDefinition ($template.Substring($begin,$end-$begin)) -ReferencedAssemblies System.Windows.Forms,System.Drawing,Accessibility
. (Join-Path $root 'src\Core\Localization.ps1')
. (Join-Path $root 'src\UI\BootEntryList.ps1')
. (Join-Path $root 'src\UI\PopupComposition.ps1')
. (Join-Path $root 'src\UI\ScenePresentation.ps1')
function Get-LocalizedString {param([string]$Key,$Values) Get-LocalizedStringCore -Key $Key -Locale $script:Locale -Values $Values}
function Get-AppMainViewPreferences {return @{startupView='BootScenes'}}
function Resolve-InitialMainViewCore {param($Preferences) return $Preferences.startupView}
function Test-MaintenanceBusy {return $false}
$script:ColorPrimary=[Drawing.Color]::FromArgb(252,252,252)
$script:ColorSecondary=[Drawing.Color]::FromArgb(184,184,184)
$script:ColorSurface=[Drawing.Color]::FromArgb(25,25,25)
$script:ColorSelectedRow=[Drawing.Color]::FromArgb(44,25,24)
$script:ColorAccent=[Drawing.Color]::FromArgb(225,37,27)
$script:checks=0
$failures=New-Object 'System.Collections.Generic.List[string]'
function Assert-Hotfix([string]$Name,[bool]$Condition) {
    $script:checks++
    if($Condition){Write-Host "PASS LBS345-HOTFIX $Name"}else{$failures.Add($Name);Write-Host "FAIL LBS345-HOTFIX $Name"}
}
if([Windows.Forms.SystemInformation]::HighContrast){throw 'Normal contrast required for native color fixture'}
$composition=[IO.File]::ReadAllText((Join-Path $root 'src\UI\PopupComposition.ps1'))
$header=$composition.Substring($composition.IndexOf('$headerTitle ='),$composition.IndexOf('$headerTitle.Name')-$composition.IndexOf('$headerTitle ='))
Assert-Hotfix '01 original title color owner' ($header -match '-ForeColor \$script:ColorAccent\b')
Assert-Hotfix '06 language uses common heading builder' ($composition -match "Add-ConfigurationHeading -Form \x24form -Key 'Settings.Language'")
foreach($scale in @(1.0,2.5)){
    $bounds=[Drawing.Rectangle]::new(0,0,[int](120*$scale),[int](60*$scale))
    $bmp=[Drawing.Bitmap]::new($bounds.Width,$bounds.Height)
    $g=[Drawing.Graphics]::FromImage($bmp)
    try{
        [LenovoSatinMaterial]::SecondaryRowPainter.Invoke($g,$bounds,[Drawing.Color]::FromArgb(31,31,31))
        Assert-Hotfix "$scale 04 idle edge and deeper restrained material" ($bmp.GetPixel(10,0).R -eq 51 -and $bmp.GetPixel(10,[int]($bounds.Height*0.35)).R -gt 31 -and $bmp.GetPixel(10,$bounds.Height-2).R -eq 31)
    }finally{$g.Dispose();$bmp.Dispose()}
    $hostForm=[Windows.Forms.Form]::new()
    $hostForm.AutoScaleMode=[Windows.Forms.AutoScaleMode]::None
    $bar=[LenovoVerticalScrollBar]::new()
    $bar.Size=[Drawing.Size]::new([int](8*$scale),[int](160*$scale))
    $bar.TrackColor=[Drawing.Color]::FromArgb(23,23,23)
    $bar.ThumbColor=$script:ColorAccent
    $bar.ThumbHoverColor=[Drawing.Color]::FromArgb(255,110,102)
    $bar.ThumbDragColor=$script:ColorAccent
    $bar.LargeChange=100;$bar.Maximum=100
    $hostForm.Controls.Add($bar)
    $null=$hostForm.Handle;$null=$bar.Handle
    $flags=[Reflection.BindingFlags]'Instance,NonPublic'
    $move=$bar.GetType().GetMethod('OnMouseMove',$flags)
    $down=$bar.GetType().GetMethod('OnMouseDown',$flags)
    $up=$bar.GetType().GetMethod('OnMouseUp',$flags)
    $leave=$bar.GetType().GetMethod('OnMouseLeave',$flags)
    function Get-HotfixThumb($Control) {
        $bitmap=[Drawing.Bitmap]::new($Control.Width,$Control.Height)
        try{$Control.DrawToBitmap($bitmap,$Control.ClientRectangle);return $bitmap.GetPixel([int]($Control.Width/2),10)}
        finally{$bitmap.Dispose()}
    }
    try{
        $x=[int]($bar.Width/2)
        Assert-Hotfix "$scale 03 neutral thumb" ((Get-HotfixThumb $bar).ToArgb() -eq [Drawing.Color]::FromArgb(112,112,112).ToArgb())
        [void]$move.Invoke($bar,@([Windows.Forms.MouseEventArgs]::new([Windows.Forms.MouseButtons]::None,0,$x,10,0)))
        Assert-Hotfix "$scale 03 hover red" ((Get-HotfixThumb $bar).ToArgb() -eq $bar.ThumbHoverColor.ToArgb())
        [void]$down.Invoke($bar,@([Windows.Forms.MouseEventArgs]::new([Windows.Forms.MouseButtons]::Left,1,$x,10,0)))
        Assert-Hotfix "$scale 03 drag Lenovo red" ((Get-HotfixThumb $bar).ToArgb() -eq $script:ColorAccent.ToArgb())
        [void]$up.Invoke($bar,@([Windows.Forms.MouseEventArgs]::new([Windows.Forms.MouseButtons]::Left,1,$x,$bar.Height-1,0)))
        Assert-Hotfix "$scale 03 release outside resets idle" ((Get-HotfixThumb $bar).ToArgb() -eq [Drawing.Color]::FromArgb(112,112,112).ToArgb())
        [void]$leave.Invoke($bar,@([EventArgs]::Empty))
        $bar.Enabled=$false
        Assert-Hotfix "$scale 03 disabled fallback unchanged" ((Get-HotfixThumb $bar).ToArgb() -eq $bar.ThumbColor.ToArgb())
    }finally{$hostForm.Dispose()}
}
foreach($script:Locale in @('de-DE','en-US')){
    $form=[Windows.Forms.Form]::new()
    $body=[Windows.Forms.Panel]::new();$body.Size=[Drawing.Size]::new(390,802);$form.Controls.Add($body)
    $regular=[Drawing.Font]::new('Segoe UI',9)
    $heading=[Drawing.Font]::new('Segoe UI',8.5,[Drawing.FontStyle]::Bold)
    $bold=[Drawing.Font]::new('Segoe UI',10,[Drawing.FontStyle]::Bold)
    $tip=[Windows.Forms.ToolTip]::new()
    $form.Tag=[pscustomobject]@{Body=$body;Heading=$heading;Bold=$bold;Regular=$regular;Tip=$tip}
    try{
        Add-ConfigurationHeading -Form $form -Key 'Settings.Language' -Y 92
        Add-ConfigurationHeading -Form $form -Key 'Settings.Diagnostics' -Y 572
        Add-StartupViewConfiguration -Form $form
        $lang=$body.Controls['ConfigurationLocale-Settings.Language']
        $diag=$body.Controls['ConfigurationLocale-Settings.Diagnostics']
        $ui=$body.Controls['ConfigurationLocale-Scenes.UiHeading']
        $sub=$body.Controls['ConfigurationLocale-Scenes.StartupView']
        $info=$body.Controls['ConfigurationStartupViewInfo']
        $left=$body.Controls['ConfigurationAction-startup-scenes'];$right=$body.Controls['ConfigurationAction-startup-targets']
        Assert-Hotfix "$script:Locale 05 heading capitalization" ($lang.Text -ceq (Get-LocalizedString 'Settings.Language').ToUpperInvariant() -and $ui.Text -ceq (Get-LocalizedString 'Scenes.UiHeading').ToUpperInvariant())
        Assert-Hotfix "$script:Locale 06 common typography and 02 contiguous heading" ($lang.Font -eq $heading -and $ui.Font -eq $heading -and $diag.Height -eq 24 -and $lang.Height -eq $diag.Height -and $ui.Bottom -eq $sub.Top)
        Assert-Hotfix "$script:Locale 07 coherent group" ($sub.BackColor.ToArgb() -eq [Drawing.Color]::FromArgb(37,37,37).ToArgb() -and $sub.Bottom -eq $left.Top -and $sub.Text -ceq (Get-LocalizedString 'Scenes.StartupView') -and -not $sub.TabStop -and $left.Right -eq $right.Left -and $left.ChoiceSelected)
        $hint=Get-LocalizedString 'Tooltip.Configuration.startup-view'
        Assert-Hotfix "$script:Locale 08 localized accessible tooltip" ($null -ne $info -and -not $info.TabStop -and $hint -cne 'Tooltip.Configuration.startup-view' -and $tip.GetToolTip($sub) -ceq $hint -and $tip.GetToolTip($info) -ceq $hint -and $tip.GetToolTip($left) -ceq $hint -and $left.AccessibleDescription -ceq $hint -and $tip.GetToolTip($right) -ceq $hint)
    }finally{$form.Dispose();$tip.Dispose();$heading.Dispose();$bold.Dispose();$regular.Dispose()}
}
Write-Host "LBS345 HOTFIX TOTAL $($script:checks-$failures.Count)/$script:checks"
if($script:checks -ne 22 -or $failures.Count -gt 0){throw ('LBS345 HOTFIX failures: '+($failures -join '; '))}
