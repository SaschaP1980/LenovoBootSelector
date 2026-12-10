#requires -version 5.1
# LBS-310: production native focus raster, independent of firmware and power owners.
$ErrorActionPreference='Stop'
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[Windows.Forms.Application]::EnableVisualStyles()
$root=Split-Path -Parent $PSScriptRoot
$template=[IO.File]::ReadAllText((Join-Path $root 'src\App\LenovoBootSelector.template.ps1'))
$prefix='Add-Type -TypeDefinition @"'
$begin=$template.IndexOf($prefix,[StringComparison]::Ordinal)
if($begin -lt 0){throw 'Missing canonical WinForms C# source'}
$begin+=$prefix.Length
$end=$template.IndexOf('"@ -ReferencedAssemblies System.Windows.Forms,System.Drawing',$begin,[StringComparison]::Ordinal)
if($end -le $begin){throw 'Missing canonical WinForms C# source end'}
Add-Type -TypeDefinition ($template.Substring($begin,$end-$begin)) -ReferencedAssemblies System.Windows.Forms,System.Drawing,Accessibility
. (Join-Path $root 'src\Core\Localization.ps1')
if([Windows.Forms.SystemInformation]::HighContrast){throw 'Normal-theme raster requires a normal-contrast Windows session'}
$script:checks=0
$failures=[Collections.Generic.List[string]]::new()
function Assert-Focus([string]$Name,[bool]$Value){
    $script:checks++
    if($Value){Write-Host "PASS LBS310 $Name"}else{$failures.Add($Name);Write-Host "FAIL LBS310 $Name"}
}
function Get-FocusRaster($Control,[bool]$Focused){
    $form=$Control.FindForm()
    [Windows.Forms.Application]::DoEvents()
    if(-not $form.Visible -or -not $form.ContainsFocus -or -not $Control.Visible -or $Control.Focused -ne $Focused -or $Control.Width -lt 20 -or $Control.Height -lt 20){
        throw "LBS310 invalid native focus acquisition: $($Control.Name) expected=$Focused actual=$($Control.Focused)"
    }
    $size=$Control.ClientSize
    $handle=$Control.Handle
    $bmp=[Drawing.Bitmap]::new($size.Width,$size.Height)
    try{
        $Control.Refresh()
        $Control.DrawToBitmap($bmp,[Drawing.Rectangle]::new(0,0,$size.Width,$size.Height))
        if($Control.Handle -ne $handle -or $Control.ClientSize -ne $size -or $Control.Focused -ne $Focused -or -not $form.ContainsFocus){
            throw 'LBS310 invalid focus/bounds after DrawToBitmap'
        }
        # A visible, rendered interior is required before judging a perimeter.
        # The fixtures contain actual text or a glyph, not a reference drawing.
        $min=255;$max=0
        for($y=[int]($size.Height/4);$y -lt [int](3*$size.Height/4);$y++){
            for($x=[int]($size.Width*0.05);$x -lt [int]($size.Width*0.95);$x++){
                $p=$bmp.GetPixel($x,$y);$min=[Math]::Min($min,[int]$p.G);$max=[Math]::Max($max,[int]$p.G)
            }
        }
        if($max-$min -lt 35){throw "LBS310 invalid raster interior: $($Control.Name) green span=$($max-$min)"}
        return $bmp
    }catch{$bmp.Dispose();throw}
}
Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class Lbs310UiState {
    [DllImport("user32.dll")] public static extern IntPtr SendMessage(IntPtr hwnd,int msg,IntPtr wp,IntPtr lp);
    [DllImport("user32.dll")] public static extern bool PostMessage(IntPtr hwnd,int msg,IntPtr wp,IntPtr lp);
}
'@
function Set-FocusCueState($Form,[bool]$Visible){
    $action=if($Visible){2}else{1}
    [void][Lbs310UiState]::SendMessage($Form.Handle,0x127,[IntPtr]::new(0x10000+$action),[IntPtr]::Zero)
    foreach($child in $Form.Controls){
        [void][Lbs310UiState]::SendMessage($child.Handle,0x128,[IntPtr]::new(0x10000+$action),[IntPtr]::Zero)
    }
    [Windows.Forms.Application]::DoEvents()
    foreach($child in $Form.Controls){
        $hidden=([Lbs310UiState]::SendMessage($child.Handle,0x129,[IntPtr]::Zero,[IntPtr]::Zero).ToInt64() -band 1) -ne 0
        if($hidden -eq $Visible){throw "LBS310 invalid native UI state acquisition: $($child.Name) visible=$Visible hidden=$hidden"}
    }
}

# Test the approved geometry on actual controls against independent spatial
# expectations. A valid capture must acquire the real native focus and show
# visible content; focus-only differences are not guessed from a screenshot.
. (Join-Path $root 'src\UI\BootEntryRows.ps1')
Initialize-NormalBootKeyboardRow
function Get-AdaptiveMask($Idle,$Focused){
    $points=[Collections.Generic.List[Drawing.Point]]::new()
    for($y=2;$y -lt $Focused.Height-2;$y++){
        for($x=2;$x -lt $Focused.Width-2;$x++){
            $p=$Focused.GetPixel($x,$y);$q=$Idle.GetPixel($x,$y)
            if($p.G -ge 125 -and $p.B -ge 120 -and ($p.G-$q.G) -ge 35 -and ($p.B-$q.B) -ge 35){
                $points.Add([Drawing.Point]::new($x,$y))
            }
        }
    }
    return ,$points
}
function Count-Zone($Mask,[double]$X0,[double]$X1,[double]$Y0,[double]$Y1,$Control){
    $count=0
    foreach($p in $Mask){
        $x=$p.X/[double]$Control.Width;$y=$p.Y/[double]$Control.Height
        if($x -ge $X0 -and $x -le $X1 -and $y -ge $Y0 -and $y -le $Y1){$count++}
    }
    return $count
}
$script:modalityChecks=0
$savedCursor=[Windows.Forms.Cursor]::Position
try{
    $silver=[Drawing.Color]::FromArgb(228,230,233)
    foreach($role in @([LenovoFocusRole]::Neutral,[LenovoFocusRole]::Selected,[LenovoFocusRole]::Primary)){
        Assert-Focus "Adaptive Satin single ink $role" ([LenovoFocusInk]::Ink($role).ToArgb() -eq $silver.ToArgb())
    }
    foreach($scale in @(1.0,2.5)){
        $form=[Windows.Forms.Form]::new()
        $form.StartPosition='Manual';$form.Location=[Drawing.Point]::new(12,12)
        $form.ClientSize=[Drawing.Size]::new([int](270*$scale),[int](112*$scale))
        $form.BackColor=[Drawing.Color]::FromArgb(31,31,31)
        $form.TopMost=$true;$form.ShowInTaskbar=$false
        $font=[Drawing.Font]::new('Segoe UI',[single]10)
        $sink=[Windows.Forms.Button]::new();$sink.Name='AdaptiveSink';$sink.Text='Sink';$sink.Bounds=[Drawing.Rectangle]::new(4,4,80,24)
        $form.Controls.Add($sink)
        try{
            foreach($kind in @('Icon','Toggle','Tab','Tile','Row','Inline','Button','Selector')){
                $c=switch($kind){
                    'Icon'{[LenovoHeaderIconButton]::new()}
                    'Toggle'{[LenovoSettingsToggle]::new()}
                    'Tab'{[LenovoSceneNavigationTab]::new()}
                    'Tile'{[LenovoSettingsActionButton]::new()}
                    'Row'{[LenovoNormalBootKeyboardRow]::new()}
                    'Inline'{[LenovoCustomizeButton]::new()}
                    'Button'{[LenovoSceneActionButton]::new()}
                    'Selector'{[LenovoSceneTargetSelector]::new()}
                }
                try{
                    $c.Name="Adaptive-$kind";$c.Font=$font
                    $c.ForeColor=[Drawing.Color]::FromArgb(238,238,238)
                    $c.BackColor=[Drawing.Color]::FromArgb(40,40,40)
                    $w=220;$h=36
                    if($c -is [Windows.Forms.ButtonBase]){$c.FlatStyle='Flat';$c.FlatAppearance.BorderSize=0;$c.UseVisualStyleBackColor=$false}
                    switch($kind){
                        'Icon'{$w=32;$h=32;$c.InfoIcon=$true}
                        'Toggle'{$w=68;$h=36;$c.Checked=$true;$c.AccentColor=[LenovoInteractionPalette]::Active}
                        'Tab'{$h=28;$c.Text='Boot Targets';$c.Selected=$true}
                        'Tile'{$h=48;$c.Text='Export preferences';$c.Subtitle='Save preferences';$c.ActionIcon='autostart';$c.TitleFont=$font;$c.SubtitleFont=$font}
                        'Row'{$h=60;$label=[Windows.Forms.Label]::new();$label.Text='Windows target';$label.ForeColor=$c.ForeColor;$label.Font=$font;$label.Bounds=[Drawing.Rectangle]::new([int](25*$scale),[int](20*$scale),[int](130*$scale),[int](20*$scale));$c.Controls.Add($label)}
                        'Inline'{$w=160;$h=28;$c.Text='Customize'}
                        'Button'{$c.Text='Confirm';$c.Glyph='check';$c.FooterAction=$true;$c.PrimaryAction=$true;$c.BackColor=[LenovoInteractionPalette]::Active}
                        'Selector'{$h=42;$c.EmptyText='Keep unchanged';$c.TitleFont=$font;$c.SubtitleFont=$font;$c.GlyphFont=$font}
                    }
                    $c.Bounds=[Drawing.Rectangle]::new([int](8*$scale),[int](40*$scale),[int]($w*$scale),[int]($h*$scale))
                    $form.Controls.Add($c)
                    $form.Show();$form.Activate();[Windows.Forms.Application]::DoEvents()
                    [Windows.Forms.Cursor]::Position=$form.PointToScreen([Drawing.Point]::new([int](260*$scale),[int](10*$scale)))
                    [void]$sink.Focus();Set-FocusCueState $form $true
                    $idle=Get-FocusRaster $c $false
                    try{
                        [void]$c.Focus();Set-FocusCueState $form $true
                        $focused=Get-FocusRaster $c $true
                        try{
                            $mask=Get-AdaptiveMask $idle $focused
                            $top=Count-Zone $mask .25 .75 0 .30 $c
                            $bottom=Count-Zone $mask .25 .75 .70 1 $c
                            $tl=Count-Zone $mask 0 .20 0 .25 $c
                            $tr=Count-Zone $mask .80 1 0 .25 $c
                            $bl=Count-Zone $mask 0 .20 .75 1 $c
                            $br=Count-Zone $mask .80 1 .75 1 $c
                            $left=Count-Zone $mask 0 .35 .30 .70 $c
                            $right=Count-Zone $mask .65 1 .30 .70 $c
                            # Compare circles to tight host corners, not their curved shoulders.
                            $tight=(Count-Zone $mask 0 .17 0 .17 $c)+(Count-Zone $mask .83 1 0 .17 $c)+(Count-Zone $mask 0 .17 .83 1 $c)+(Count-Zone $mask .83 1 .83 1 $c)
                            # The switch track is painted using actual graphics DPI, even
                            # when the owning host's dimensions are synthetically scaled.
                            $dx=$focused.HorizontalResolution/96.0
                            $tw=[Math]::Min($c.Width-4,[Math]::Round(38*$dx));$th=[Math]::Min($c.Height-4,[Math]::Round(22*$dx))
                            $trackLeft=($c.Width-$tw)/2.0;$trackTop=($c.Height-$th)/2.0
                            $minX=($mask|Measure-Object -Property X -Minimum).Minimum;$maxX=($mask|Measure-Object -Property X -Maximum).Maximum
                            $minY=($mask|Measure-Object -Property Y -Minimum).Minimum;$maxY=($mask|Measure-Object -Property Y -Maximum).Maximum
                            $trackFit=$minX -ge ($trackLeft-6*$dx) -and $maxX -le ($trackLeft+$tw+6*$dx) -and $minY -ge ($trackTop-6*$dx) -and $maxY -le ($trackTop+$th+6*$dx) -and $minX -lt $trackLeft -and $maxX -gt ($trackLeft+$tw-1) -and $minY -lt $trackTop -and $maxY -gt ($trackTop+$th-1)
                            $inlineLeft=Count-Zone $mask 0 .48 .20 .80 $c
                            $inlineRight=Count-Zone $mask .52 1 .20 .80 $c
                            $valid=$mask.Count -gt 3
                            if(-not $valid){throw "LBS310 no detectable existing or proposed cue: $kind scale=$scale"}
                            $pass=switch($kind){
                                'Icon'{($top -gt 0 -and $bottom -gt 0 -and $left -gt 0 -and $right -gt 0 -and $tight -eq 0)}
                                'Toggle'{($trackFit -and $tight -eq 0)}
                                'Tab'{($top -gt 5 -and $bottom -le 2)}
                                'Tile'{($tl -gt 2 -and $tr -gt 2 -and $bl -gt 2 -and $br -gt 2 -and $top -le 2 -and $bottom -le 2)}
                                'Row'{($tl -gt 2 -and $tr -gt 2 -and $bl -gt 2 -and $br -gt 2 -and $top -le 2 -and $bottom -le 2)}
                                'Inline'{($top -le [Math]::Max(20,20*$scale) -and $bottom -le [Math]::Max(20,20*$scale) -and $inlineLeft -gt 2 -and $inlineRight -gt 2 -and $tight -eq 0)}
                                default{($top -gt 5 -and $bottom -gt 5)}
                            }
                            Write-Host "LBS310 ADAPTIVE RASTER valid=true scale=$scale kind=$kind total=$($mask.Count) top=$top bottom=$bottom corners=$tl,$tr,$bl,$br sides=$left,$right tight=$tight trackFit=$trackFit bounds=$minX,$minY,$maxX,$maxY"
                            Assert-Focus "Adaptive $scale $kind geometry" $pass
                            # LBS-355: same actual paint owner, same real focus
                            # and bounds, switch input method without moving it.
                            [LenovoFocusInk]::InstallInputModality()
                            try {
                                [LenovoFocusInk]::NotePointerInput()
                                $pointer=Get-FocusRaster $c $true
                                try {
                                    $pointerMask=Get-AdaptiveMask $pointer $focused
                                    if($pointerMask.Count -lt 4 -or [LenovoFocusInk]::KeyboardCueVisible($true)){throw "LBS355 $kind pointer suppression failed at $scale"}
                                    if(-not [Lbs310UiState]::PostMessage($c.Handle,0x100,[IntPtr]0x7B,[IntPtr]0)){throw 'Cannot post input method test key'}
                                    [Windows.Forms.Application]::DoEvents()
                                    $restored=Get-FocusRaster $c $true
                                    try{
                                        $restoredMask=Get-AdaptiveMask $pointer $restored
                                        if($restoredMask.Count -lt 4 -or -not [LenovoFocusInk]::KeyboardCueVisible($false)){throw "LBS355 $kind first key failed at $scale"}
                                        $script:modalityChecks++
                                        Write-Host "PASS LBS355 $kind actual modality raster at $scale"
                                    }finally{$restored.Dispose()}
                                }finally{$pointer.Dispose()}
                            }finally{[LenovoFocusInk]::RemoveInputModality()}
                        }finally{$focused.Dispose()}
                    }finally{$idle.Dispose()}
                }finally{$form.Hide();$form.Controls.Remove($c);$c.Dispose()}
            }
        }finally{$form.Close();$form.Dispose();$font.Dispose()}
    }
}finally{[Windows.Forms.Cursor]::Position=$savedCursor}
if($script:checks -ne 19){throw "Unexpected Adaptive Satin count $script:checks"}
Write-Host "LBS310 ADAPTIVE TOTAL $($script:checks-$failures.Count)/19"
if($failures.Count){throw "LBS310 Adaptive Satin regression: $($failures -join '; ')"}

Write-Host "LBS355 ADAPTIVE MODALITY TOTAL $script:modalityChecks/16"
if($script:modalityChecks -ne 16){throw 'Unexpected LBS355 Adaptive modality count'}
