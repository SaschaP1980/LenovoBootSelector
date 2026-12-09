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
function Get-ContinuousFocusCoverage($Idle,$Focused,[double]$Scale){
    # Examine only central horizontal spans, away from rounded corners/text.
    # Require a single coherent row of newly bright ink, not isolated dashes.
    $left=[int]($Focused.Width*0.2);$right=[int]($Focused.Width*0.8)
    $edge=[Math]::Min([int]($Focused.Height/4),[int][Math]::Ceiling(9*$Scale))
    $bestTop=0.0;$bestBottom=0.0
    for($i=1;$i -le $edge;$i++){
        foreach($bottom in @($false,$true)){
            $y=if($bottom){$Focused.Height-1-$i}else{$i}
            $count=0
            for($x=$left;$x -lt $right;$x++){
                $p=$Focused.GetPixel($x,$y);$q=$Idle.GetPixel($x,$y)
                if($p.G -ge 125 -and $p.B -ge 120 -and ($p.G-$q.G) -ge 35 -and ($p.B-$q.B) -ge 35){$count++}
            }
            $ratio=$count/[double]($right-$left)
            if($bottom){$bestBottom=[Math]::Max($bestBottom,$ratio)}else{$bestTop=[Math]::Max($bestTop,$ratio)}
        }
    }
    return [pscustomobject]@{Top=$bestTop;Bottom=$bestBottom}
}
$savedCursor=[Windows.Forms.Cursor]::Position
try{
    foreach($locale in @('de-DE','en-US')){
        foreach($scale in @(1.0,2.5)){
            $form=[Windows.Forms.Form]::new()
            $form.StartPosition=[Windows.Forms.FormStartPosition]::Manual
            $form.Location=[Drawing.Point]::new(20,20)
            $form.ClientSize=[Drawing.Size]::new([int](270*$scale),[int](166*$scale))
            $form.BackColor=[Drawing.Color]::FromArgb(31,31,31)
            $form.TopMost=$true;$form.ShowInTaskbar=$false
            $sink=[Windows.Forms.Button]::new();$sink.Text='Focus sink';$sink.Bounds=[Drawing.Rectangle]::new(4,4,100,24)
            $form.Controls.Add($sink)
            $font=[Drawing.Font]::new('Segoe UI',[single]10)
            try{
                $cases=@()
                foreach($primary in @($false,$true)){
                    $b=[LenovoSceneActionButton]::new()
                    $b.Name=if($primary){'Primary'}else{'Neutral'}
                    $b.FooterAction=$true;$b.PrimaryAction=$primary
                    $b.BackColor=if($primary){[Drawing.Color]::FromArgb(185,30,22)}else{[Drawing.Color]::FromArgb(40,40,40)}
                    $b.ForeColor=[Drawing.Color]::FromArgb(238,238,238)
                    $b.FlatAppearance.BorderColor=[Drawing.Color]::FromArgb(62,62,62)
                    $b.Text=if($locale -eq 'de-DE'){'Fertig'}else{'Done'}
                    $b.Glyph='check';$b.Font=$font
                    $b.Bounds=[Drawing.Rectangle]::new([int](8*$scale),[int]((40+40*[int]$primary)*$scale),[int](220*$scale),[int](36*$scale))
                    $form.Controls.Add($b);$cases+=@($b)
                }
                $selector=[LenovoSceneTargetSelector]::new()
                $selector.Name='Selector';$selector.EmptyText=if($locale -eq 'de-DE'){'Unveraendert'}else{'Keep unchanged'}
                $selector.Font=$font;$selector.TitleFont=$font;$selector.SubtitleFont=$font;$selector.GlyphFont=$font
                $selector.Bounds=[Drawing.Rectangle]::new([int](8*$scale),[int](120*$scale),[int](220*$scale),[int](42*$scale))
                $form.Controls.Add($selector);$cases+=@($selector)
                $form.Show();$form.Activate();[Windows.Forms.Application]::DoEvents()
                [Windows.Forms.Cursor]::Position=$form.PointToScreen([Drawing.Point]::new([int](260*$scale),[int](10*$scale)))
                [Windows.Forms.Application]::DoEvents()
                foreach($control in $cases){
                    [void]$sink.Focus()
                    $idle=Get-FocusRaster $control $false
                    try{
                        [void]$control.Focus()
                        $focused=Get-FocusRaster $control $true
                        try{
                            $coverage=Get-ContinuousFocusCoverage $idle $focused $scale
                            Write-Host "LBS310 RASTER locale=$locale scale=$scale control=$($control.Name) valid=true top=$($coverage.Top) bottom=$($coverage.Bottom)"
                            Assert-Focus "$locale/$scale/$($control.Name) continuous focus perimeter" ($coverage.Top -ge 0.9 -and $coverage.Bottom -ge 0.9)
                        }finally{$focused.Dispose()}
                    }finally{$idle.Dispose()}
                }
            }finally{$form.Close();$form.Dispose();$font.Dispose()}
        }
    }
}finally{[Windows.Forms.Cursor]::Position=$savedCursor}
if($script:checks -ne 12){throw "Unexpected LBS310 check count $script:checks"}
Write-Host "LBS310 FOCUS TOTAL $($script:checks-$failures.Count)/12"
if($failures.Count){throw "LBS310 continuous focus regression: $($failures -join '; ')"}

# Distinguish the new role ink from the retained native default-action edge.
function Get-RelativeLuminance([Drawing.Color]$Color){
    $v=@($Color.R,$Color.G,$Color.B) | ForEach-Object {
        $n=$_/255.0
        if($n -le 0.04045){$n/12.92}else{[Math]::Pow(($n+0.055)/1.055,2.4)}
    }
    return 0.2126*$v[0]+0.7152*$v[1]+0.0722*$v[2]
}
function Test-SatinInk([Drawing.Color]$Pixel,[Drawing.Color]$Ink){
    return ([Math]::Abs([int]$Pixel.R-$Ink.R) -le 8 -and [Math]::Abs([int]$Pixel.G-$Ink.G) -le 8 -and [Math]::Abs([int]$Pixel.B-$Ink.B) -le 8)
}
function Get-RingFocusCoverage($Idle,$Focused,[Drawing.Color]$Ink){
    # Curved 1.25px strokes are partially composited. Count only pixels
    # attributable to silver over the captured idle background, with actual
    # 3:1 contrast, and require a near-exact core in addition to all quadrants.
    $hits=@(0,0,0,0);$min=100.0;$core=0
    $cx=($Focused.Width-1)/2.0;$cy=($Focused.Height-1)/2.0
    for($y=2;$y -lt $Focused.Height-2;$y++){
        for($x=2;$x -lt $Focused.Width-2;$x++){
            $p=$Focused.GetPixel($x,$y);$q=$Idle.GetPixel($x,$y)
            if(($p.G-$q.G) -lt 35 -or ($Ink.G-$q.G) -le 0){continue}
            $alpha=($p.G-$q.G)/[double]($Ink.G-$q.G)
            if($alpha -lt 0.5 -or $alpha -gt 1.05){continue}
            if([Math]::Abs($p.R-($q.R+$alpha*($Ink.R-$q.R))) -gt 8 -or [Math]::Abs($p.B-($q.B+$alpha*($Ink.B-$q.B))) -gt 8){continue}
            $a=Get-RelativeLuminance $p;$b=Get-RelativeLuminance $q
            $contrast=([Math]::Max($a,$b)+0.05)/([Math]::Min($a,$b)+0.05)
            if($contrast -lt 3.0){continue}
            $index=2*[int]($y -gt $cy)+[int]($x -gt $cx)
            $hits[$index]++
            if(Test-SatinInk $p $Ink){$core++}
            $min=[Math]::Min($min,$contrast)
        }
    }
    $minimum=if(($hits|Measure-Object -Minimum).Minimum -gt 0 -and $core -gt 0){1.0}else{0.0}
    $maximum=if(($hits|Measure-Object -Maximum).Maximum -gt 0){1.0}else{0.0}
    return [pscustomobject]@{Minimum=$minimum;Maximum=$maximum;Contrast=if($maximum -gt 0){$min}else{0.0};Edges=($hits -join ',');Core=$core}
}
function Get-RoleFocusCoverage($Idle,$Focused,[Drawing.Color]$Ink,[double]$Scale,$Control){
    if($Control -is [LenovoHeaderIconButton] -or $Control -is [LenovoSettingsToggle]){
        return Get-RingFocusCoverage $Idle $Focused $Ink
    }
    $ratios=@();$contrasts=@()
    foreach($side in @('top','bottom','left','right')){
        $horizontal=$side -in @('top','bottom')
        $length=if($horizontal){$Focused.Width}else{$Focused.Height}
        $depth=if($horizontal){$Focused.Height}else{$Focused.Width}
        $start=[int]($length*0.2);$end=[int]($length*0.8)
        $best=0.0;$bestContrast=0.0
        for($offset=1;$offset -le [Math]::Min([int]($depth/4),[int][Math]::Ceiling(9*$Scale));$offset++){
            $hit=0;$min=100.0
            $fixed=if($side -in @('bottom','right')){$depth-1-$offset}else{$offset}
            for($i=$start;$i -lt $end;$i++){
                $x=if($horizontal){$i}else{$fixed}
                $y=if($horizontal){$fixed}else{$i}
                $p=$Focused.GetPixel($x,$y);$q=$Idle.GetPixel($x,$y)
                if((Test-SatinInk $p $Ink) -and -not (Test-SatinInk $q $Ink) -and ($p.G-$q.G) -ge 35){
                    $hit++
                    $a=Get-RelativeLuminance $p;$b=Get-RelativeLuminance $q
                    $min=[Math]::Min($min,([Math]::Max($a,$b)+0.05)/([Math]::Min($a,$b)+0.05))
                }
            }
            $ratio=$hit/[double]($end-$start)
            if($ratio -gt $best){$best=$ratio;$bestContrast=$min}
        }
        $ratios+=@($best);$contrasts+=@($bestContrast)
    }
    return [pscustomobject]@{Minimum=($ratios|Measure-Object -Minimum).Minimum;Maximum=($ratios|Measure-Object -Maximum).Maximum;Contrast=($contrasts|Measure-Object -Minimum).Minimum;Edges=($ratios -join ',')}
}
# Additional production native control owners and explicit system-color fallback.
$script:checks=0
$failures.Clear()
Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class Lbs310UiState {
    [DllImport("user32.dll")] public static extern IntPtr SendMessage(IntPtr hwnd,int msg,IntPtr wp,IntPtr lp);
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
foreach($scale in @(1.0,2.5)){
    $form=[Windows.Forms.Form]::new()
    $form.StartPosition='Manual';$form.Location=[Drawing.Point]::new(20,20)
    $form.ClientSize=[Drawing.Size]::new([int](250*$scale),[int](252*$scale))
    $form.BackColor=[Drawing.Color]::FromArgb(31,31,31)
    $form.TopMost=$true;$form.ShowInTaskbar=$false
    $font=[Drawing.Font]::new('Segoe UI',[single]10)
    $sink=[Windows.Forms.Button]::new();$sink.Text='Sink';$sink.Bounds=[Drawing.Rectangle]::new(4,4,80,24)
    $form.Controls.Add($sink)
    try{
        $cases=@(
            [LenovoActionButton]::new(),
            [LenovoActionButton]::new(),
            [LenovoSceneFocusRadioButton]::new(),
            [LenovoHeaderIconButton]::new(),
            [LenovoSettingsToggle]::new()
        )
        $cases[0].Name='Native neutral'
        $cases[1].Name='Native primary';$cases[1].BackColor=[LenovoInteractionPalette]::Active
        $cases[2].Name='Native selected radio';$cases[2].Appearance='Button';$cases[2].Checked=$true
        $cases[3].Name='Header information';$cases[3].InfoIcon=$true
        $cases[4].Name='F04 toggle';$cases[4].Checked=$true;$cases[4].AccentColor=[LenovoInteractionPalette]::Active
        for($i=0;$i -lt $cases.Count;$i++){
            $c=$cases[$i];$c.Font=$font;$c.FlatStyle='Flat';$c.ForeColor=[Drawing.Color]::FromArgb(238,238,238)
            if($i -ne 1){$c.BackColor=[Drawing.Color]::FromArgb(40,40,40)}
            if($i -eq 2){
                # Match production power-choice text alignment and inset; the
                # native radio default left-aligned text is not the shipped UI.
                $c.TextAlign=[Drawing.ContentAlignment]::MiddleCenter
                $c.Padding=[Windows.Forms.Padding]::new([int](27*$scale),0,[int](25*$scale),0)
                $c.FlatAppearance.CheckedBackColor=[Drawing.Color]::FromArgb(44,25,24)
                $c.FlatAppearance.MouseOverBackColor=[Drawing.Color]::FromArgb(41,41,41)
            }
            $c.Text=if($i -lt 3){'Test action'}else{''}
            $w=if($i -eq 3){34}elseif($i -eq 4){64}else{220}
            $h=if($i -eq 3){34}elseif($i -eq 4){52}else{32}
            $c.Bounds=[Drawing.Rectangle]::new([int](8*$scale),[int]((32+40*$i)*$scale),[int]($w*$scale),[int]($h*$scale))
            $form.Controls.Add($c)
        }
        $form.Show();$form.Activate();[Windows.Forms.Application]::DoEvents()
        [Windows.Forms.Cursor]::Position=$form.PointToScreen([Drawing.Point]::new([int](245*$scale),[int](10*$scale)))
        foreach($c in $cases){
            $role=if($c -is [LenovoSettingsToggle] -or $c -is [LenovoSceneFocusRadioButton]){[LenovoFocusRole]::Selected}elseif($c.Name -eq 'Native primary'){[LenovoFocusRole]::Primary}else{[LenovoFocusRole]::Neutral}
            $ink=[LenovoFocusInk]::Ink($role)
            [void]$sink.Focus();Set-FocusCueState $form $true
            $idle=Get-FocusRaster $c $false
            try{
                [void]$c.Focus();Set-FocusCueState $form $true
                $focused=Get-FocusRaster $c $true
                try{
                    $coverage=Get-RoleFocusCoverage $idle $focused $ink $scale $c
                    $cueProp=[Windows.Forms.Control].GetProperty('ShowFocusCues',[Reflection.BindingFlags]'Instance,NonPublic')
                    Write-Host "LBS310 OWNER RASTER scale=$scale control=$($c.Name) edges=$($coverage.Edges) contrast=$($coverage.Contrast) cue=$($cueProp.GetValue($c,$null))"
                    Assert-Focus "$scale/$($c.Name) native shape-specific cue with actual contrast" ($coverage.Minimum -ge 0.9 -and $coverage.Contrast -ge 3.0 -and $cueProp.GetValue($c,$null))
                }finally{$focused.Dispose()}
                Set-FocusCueState $form $false
                $hidden=Get-FocusRaster $c $true
                try{
                    $coverage=Get-RoleFocusCoverage $idle $hidden $ink $scale $c
                    $expected=$c -is [LenovoSettingsToggle]
                    $visible=if($expected){$coverage.Minimum -ge 0.9 -and $coverage.Contrast -ge 3.0}else{$coverage.Maximum -eq 0}
                    Write-Host "LBS310 OWNER HIDDEN scale=$scale control=$($c.Name) edges=$($coverage.Edges) cue=$($cueProp.GetValue($c,$null)) stockCue=$($cueProp.GetValue($sink,$null))"
                    Assert-Focus "$scale/$($c.Name) hidden UI cue policy retains native focus" ($visible -and $c.Focused -and -not $cueProp.GetValue($c,$null) -and -not $cueProp.GetValue($sink,$null))
                }finally{$hidden.Dispose()}
            }finally{$idle.Dispose()}
            if($c -isnot [LenovoSettingsToggle]){
                [void]$sink.Focus();Set-FocusCueState $form $true
                [Windows.Forms.Cursor]::Position=$c.PointToScreen([Drawing.Point]::new([int]($c.Width/2),[int]($c.Height/2)))
                for($i=0;$i -lt 4;$i++){[Windows.Forms.Application]::DoEvents();Start-Sleep -Milliseconds 10}
                if(-not $c.ClientRectangle.Contains($c.PointToClient([Windows.Forms.Cursor]::Position)) -or -not $sink.Focused){throw 'LBS310 invalid pointer-hover acquisition'}
                $hover=Get-FocusRaster $c $false
                try{
                    [void]$c.Focus();Set-FocusCueState $form $true
                    $both=Get-FocusRaster $c $true
                    try{
                        $coverage=Get-RoleFocusCoverage $hover $both $ink $scale $c
                        Write-Host "LBS310 OWNER HOVER scale=$scale control=$($c.Name) edges=$($coverage.Edges) contrast=$($coverage.Contrast)"
                        Assert-Focus "$scale/$($c.Name) independent pointer hover and Satin Silver focus" ($coverage.Minimum -ge 0.9 -and $coverage.Contrast -ge 3.0)
                    }finally{$both.Dispose()}
                }finally{$hover.Dispose()}
                [Windows.Forms.Cursor]::Position=$form.PointToScreen([Drawing.Point]::new([int](245*$scale),[int](10*$scale)))
                [Windows.Forms.Application]::DoEvents()
            }
        }
        Assert-Focus "$scale/radio retains checked state" $cases[2].Checked
        Assert-Focus "$scale/toggle retains checked state" $cases[4].Checked
    }finally{$form.Close();$form.Dispose();$font.Dispose();[Windows.Forms.Cursor]::Position=$savedCursor}
}
foreach($scale in @(1.0,2.5)){
    $a=[Drawing.Bitmap]::new(100,50);$b=[Drawing.Bitmap]::new(100,50)
    $ga=[Drawing.Graphics]::FromImage($a);$gb=[Drawing.Graphics]::FromImage($b)
    try{
        $ga.Clear([Drawing.SystemColors]::Control);$gb.Clear([Drawing.SystemColors]::Control)
        $rect=[Drawing.Rectangle]::new(5,5,90,40)
        [LenovoFocusInk]::Draw($ga,$rect,[single]$scale,[LenovoFocusRole]::Selected,$true,[Drawing.SystemColors]::ControlText,[Drawing.SystemColors]::Control)
        [Windows.Forms.ControlPaint]::DrawFocusRectangle($gb,$rect,[Drawing.SystemColors]::ControlText,[Drawing.SystemColors]::Control)
        $same=$true
        for($y=0;$y -lt 50;$y++){for($x=0;$x -lt 100;$x++){if($a.GetPixel($x,$y).ToArgb() -ne $b.GetPixel($x,$y).ToArgb()){$same=$false}}}
        Assert-Focus "$scale explicit High Contrast branch matches native system-color cue" $same
    }finally{$ga.Dispose();$gb.Dispose();$a.Dispose();$b.Dispose()}
}
if($script:checks -ne 34){throw "Unexpected LBS310 owner check count $script:checks"}
Write-Host "LBS310 OWNER TOTAL $($script:checks-$failures.Count)/34"
if($failures.Count){throw "LBS310 owner regression: $($failures -join '; ')"}
