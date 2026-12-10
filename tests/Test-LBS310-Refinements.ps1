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
}
'@
function Set-FocusCueState($Form,[bool]$Visible){
    $action=if($Visible){2}else{1}
    $param=[IntPtr]::new(0x10000+$action)
    # Focus and newly created native controls can queue UI-state changes.
    # Settle and verify acquisition before any raster is admitted. Never
    # retry a valid raster mismatch or relax the expected keyboard state.
    $last=''
    for($attempt=1;$attempt -le 5;$attempt++){
        [Windows.Forms.Application]::DoEvents()
        [void][Lbs310UiState]::SendMessage($Form.Handle,0x127,$param,[IntPtr]::Zero)
        [void][Lbs310UiState]::SendMessage($Form.Handle,0x128,$param,[IntPtr]::Zero)
        foreach($child in $Form.Controls){
            [void][Lbs310UiState]::SendMessage($child.Handle,0x128,$param,[IntPtr]::Zero)
        }
        [Windows.Forms.Application]::DoEvents()
        $invalid=@()
        foreach($control in @($Form)+@($Form.Controls)){
            $hidden=([Lbs310UiState]::SendMessage($control.Handle,0x129,[IntPtr]::Zero,[IntPtr]::Zero).ToInt64() -band 1) -ne 0
            if($hidden -eq $Visible){$invalid+=@("$($control.Name) hidden=$hidden")}
        }
        $last=$invalid -join '; '
        $valid=$Form.Visible -and $Form.ContainsFocus -and $invalid.Count -eq 0
        Write-Host "LBS310 UI-state acquisition=$attempt visible=$Visible valid=$valid invalid=$last"
        if($valid){return}
        if($attempt -lt 5){Start-Sleep -Milliseconds 50}
    }
    throw "LBS310 invalid native UI state acquisition: visible=$Visible invalid=$last"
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

. (Join-Path $root 'src\UI\PopupComposition.ps1')
Add-Type -TypeDefinition @'
using System;
using System.Drawing;
using System.Runtime.InteropServices;
public static class Lbs310ViewportNative {
    [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] public static extern IntPtr GetFocus();
    [DllImport("user32.dll")] public static extern IntPtr WindowFromPoint(Point p);
    [DllImport("user32.dll")] public static extern IntPtr GetAncestor(IntPtr h,int flags);
    [DllImport("dwmapi.dll")] public static extern int DwmFlush();
}
'@ -ReferencedAssemblies System.Drawing
$script:ColorBackground=[Drawing.Color]::FromArgb(29,29,29)
$script:ColorAccent=[Drawing.Color]::FromArgb(225,37,27)
function Get-VisibleRowFrame($Row,$List,$Bar,$Sink,[bool]$Focused,[switch]$NoRefresh) {
    $form=$Row.FindForm()
    $target=if($Focused){$Row}else{$Sink}
    $bounds=$Row.RectangleToScreen($Row.ClientRectangle)
    $viewport=$List.RectangleToScreen($List.ClientRectangle)
    $barBounds=$Bar.RectangleToScreen($Bar.ClientRectangle)
    $right=if($Bar.Visible){$barBounds.Left}else{$viewport.Right}
    if($bounds.Top -lt $viewport.Top -or $bounds.Bottom -gt $viewport.Bottom -or $bounds.Left -lt $viewport.Left -or $bounds.Right -gt $viewport.Right){throw 'LBS310 composed row not fully revealed'}
    $area=[Drawing.Rectangle]::FromLTRB($bounds.Left,$bounds.Top,$right,$bounds.Bottom)
    if(-not [Windows.Forms.Screen]::FromControl($form).Bounds.Contains($bounds) -or $area.Width -lt 100){throw 'LBS310 composed capture outside screen'}
    $center=[Drawing.Point]::new($area.Left+[int]($area.Width/2),$area.Top+[int]($area.Height/2))
    $barPoint=[Drawing.Point]::new($barBounds.Left+[int]($barBounds.Width/2),$bounds.Top+[int]($bounds.Height/2))
    # Independent screen admission at every corner, not only the middle.
    # Reference patches inside the row must show the expected unfocused or
    # focus tint. They are outside the measured focus marks and text.
    $cg=$Row.CreateGraphics()
    try{$dpi=[Math]::Max(1.0,$cg.DpiX/96.0)}finally{$cg.Dispose()}
    $pad=[Math]::Max(4,[int][Math]::Round(4*$dpi))
    $patchX=[Math]::Max(18,[int][Math]::Round(18*$dpi))
    $patchY=[Math]::Max(8,[int][Math]::Round(9*$dpi))
    $probe=@([Drawing.Point]::new($pad,$pad),[Drawing.Point]::new($area.Width-1-$pad,$pad),
        [Drawing.Point]::new($pad,$area.Height-1-$pad),[Drawing.Point]::new($area.Width-1-$pad,$area.Height-1-$pad))
    $patch=@([Drawing.Point]::new($patchX,$patchY),[Drawing.Point]::new($area.Width-1-$patchX,$patchY),
        [Drawing.Point]::new($patchX,$area.Height-1-$patchY),[Drawing.Point]::new($area.Width-1-$patchX,$area.Height-1-$patchY))
    $expected=if($Focused){[Drawing.Color]::FromArgb(50,51,52)}else{$Row.BackColor}
    $bm=[Drawing.Bitmap]::new($bounds.Width,$bounds.Height)
    $g=[Drawing.Graphics]::FromImage($bm)
    try{
        $valid=$false
        for($attempt=1;$attempt -le 5;$attempt++){
            if(-not $NoRefresh){$form.Refresh()}
            [Windows.Forms.Application]::DoEvents()
            # Synchronize with the compositor before the first measurement;
            # never retry an admitted raster mismatch.
            [void][Lbs310ViewportNative]::DwmFlush()
            $fg=[Lbs310ViewportNative]::GetForegroundWindow();$focus=[Lbs310ViewportNative]::GetFocus()
            $hit=[Lbs310ViewportNative]::WindowFromPoint($center)
            $barHit=[Lbs310ViewportNative]::WindowFromPoint($barPoint)
            $cornerHits=@($probe | ForEach-Object {[Lbs310ViewportNative]::WindowFromPoint([Drawing.Point]::new($bounds.Left+$_.X,$bounds.Top+$_.Y))})
            $g.CopyFromScreen($bounds.Location,[Drawing.Point]::Empty,$bounds.Size)
            $cornerHitsAfter=@($probe | ForEach-Object {[Lbs310ViewportNative]::WindowFromPoint([Drawing.Point]::new($bounds.Left+$_.X,$bounds.Top+$_.Y))})
            $patchInk=@($patch | ForEach-Object {$bm.GetPixel($_.X,$_.Y)})
            $hitValid=@($cornerHits+$cornerHitsAfter | Where-Object {$_ -ne $Row.Handle}).Count -eq 0
            $surfaceValid=@($patchInk | Where-Object {[Math]::Abs([int]$_.R-$expected.R) -gt 3 -or [Math]::Abs([int]$_.G-$expected.G) -gt 3 -or [Math]::Abs([int]$_.B-$expected.B) -gt 3}).Count -eq 0
            $lo=255;$hi=0
            for($y=[int]($area.Height*.3);$y -lt [int]($area.Height*.7);$y++){
                for($x=16;$x -lt [int]($area.Width*.8);$x++){
                    $v=[int]$bm.GetPixel($x,$y).G;$lo=[Math]::Min($lo,$v);$hi=[Math]::Max($hi,$v)
                }
            }
            $valid=$form.Visible -and $Row.Visible -and $target.Focused -and $Row.Focused -eq $Focused -and
                $fg -eq $form.Handle -and $focus -eq $target.Handle -and
                [Lbs310ViewportNative]::GetForegroundWindow() -eq $fg -and [Lbs310ViewportNative]::GetFocus() -eq $focus -and
                [Lbs310ViewportNative]::GetAncestor($hit,2) -eq $form.Handle -and
                $Row.RectangleToScreen($Row.ClientRectangle) -eq $bounds -and ($hi-$lo) -ge 35 -and
                $hitValid -and $surfaceValid -and
                (-not $Bar.Visible -or $barHit -eq $Bar.Handle)
            Write-Host "LBS310 VIEWPORT capture=$attempt valid=$valid focused=$Focused foreground=$fg focus=$focus barVisible=$($Bar.Visible) barHit=$barHit bounds=$bounds visible=$area cornerHits=$($cornerHits -join ',')/$($cornerHitsAfter -join ',') hitValid=$hitValid patches=$($patchInk -join ';') surfaceValid=$surfaceValid"
            if($valid){break}
            if($attempt -lt 5){Start-Sleep -Milliseconds 50}
        }
        if(-not $valid){throw 'LBS310 invalid composed viewport capture; no visual conclusion'}
        return $bm
    }catch{$bm.Dispose();throw}finally{$g.Dispose()}
}
function Test-CornerLegs($Idle,$Focused,[int]$VisibleWidth,[double]$DpiScale){
    # Independent reference: the real viewport and overlay edge, not the
    # row owner's computed cue rectangle. Inspect the vertical portions
    # away from the top/bottom horizontal marks; a clipped horizontal arm
    # alone cannot pass.
    $inset=[Math]::Max(2,[int][Math]::Round(3*$DpiScale))
    $tol=[Math]::Max(1,[int][Math]::Round($DpiScale))
    $start=[Math]::Max(2,[int][Math]::Round(2.5*$DpiScale))
    $end=[Math]::Max($start+1,[int][Math]::Round(6*$DpiScale))
    $hits=@()
    foreach($bottom in @($false,$true)){
        foreach($right in @($false,$true)){
            $cx=if($right){$VisibleWidth-1-$inset}else{$inset}
            $n=0
            for($i=$start;$i -le $end;$i++){
                $y=if($bottom){$Focused.Height-1-$inset-$i}else{$inset+$i}
                $found=$false
                for($x=[Math]::Max(0,$cx-$tol);$x -le [Math]::Min($VisibleWidth-1,$cx+$tol);$x++){
                    $p=$Focused.GetPixel($x,$y);$q=$Idle.GetPixel($x,$y)
                    if($p.G -ge 125 -and $p.B -ge 120 -and ($p.G-$q.G) -ge 35 -and ($p.B-$q.B) -ge 35){$found=$true}
                }
                if($found){$n++}
            }
            $hits+=@($n)
        }
    }
    Write-Host "LBS310 VIEWPORT legs=$($hits -join ',') visibleWidth=$VisibleWidth dpi=$DpiScale"
    return (($hits|Measure-Object -Minimum).Minimum -ge 2)
}
function Get-ActionEdgeCenter($Idle,$Focused,[bool]$Bottom,[double]$Scale){
    $sum=0.0;$weight=0.0
    $left=[int]($Focused.Width*.2);$right=[int]($Focused.Width*.8)
    for($i=1;$i -le [Math]::Min([int]($Focused.Height/4),[int][Math]::Ceiling(9*$Scale));$i++){
        $y=if($Bottom){$Focused.Height-1-$i}else{$i}
        for($x=$left;$x -lt $right;$x++){
            $p=$Focused.GetPixel($x,$y);$q=$Idle.GetPixel($x,$y)
            # Exclude the separate native default edge (#EEEEEE) and
            # any unrelated material change. Qualify actual Satin Silver.
            if([Math]::Abs([int]$p.R-228) -le 8 -and [Math]::Abs([int]$p.G-230) -le 8 -and
                [Math]::Abs([int]$p.B-233) -le 8 -and ($p.G-$q.G) -ge 35){
                $d=[double]($p.G-$q.G);$sum+=$i*$d;$weight+=$d
            }
        }
    }
    if($weight -le 0){return -1}
    return $sum/$weight
}
$savedCursor=[Windows.Forms.Cursor]::Position
try{
    foreach($scale in @(1.0,2.5)){
        $form=[Windows.Forms.Form]::new()
        $form.StartPosition='Manual';$form.Location=[Drawing.Point]::new(8,8)
        $form.ClientSize=[Drawing.Size]::new([int](340*$scale),[int](188*$scale))
        $form.BackColor=$script:ColorBackground;$form.TopMost=$true;$form.ShowInTaskbar=$false
        $font=[Drawing.Font]::new('Segoe UI',[single](10*$scale))
        $sink=[Windows.Forms.Button]::new();$sink.Name='RefinementSink';$sink.Text='Sink';$sink.Bounds=[Drawing.Rectangle]::new(4,4,80,24)
        $form.Controls.Add($sink)
        try{
            Add-PopupBootEntryListSection -Root $form
            $list=$form.Controls['EntryList'];$content=$list.Controls['EntryContent'];$bar=$list.Controls['EntryScroll']
            $list.Bounds=[Drawing.Rectangle]::new([int](8*$scale),[int](40*$scale),[int](300*$scale),[int](118*$scale))
            $bar.Bounds=[Drawing.Rectangle]::new($list.Width-[int](8*$scale),0,[int](8*$scale),$list.Height)
            $row=[LenovoNormalBootKeyboardRow]::new()
            $row.Name='BootRow';$row.BackColor=[Drawing.Color]::FromArgb(40,40,40)
            $row.Bounds=[Drawing.Rectangle]::new(0,0,$list.Width,[int](60*$scale))
            $label=[Windows.Forms.Label]::new();$label.Text='Windows: Gaming';$label.Font=$font;$label.ForeColor=[Drawing.Color]::White
            $label.Bounds=[Drawing.Rectangle]::new([int](24*$scale),[int](20*$scale),[int](185*$scale),[int](24*$scale))
            $row.Controls.Add($label);$content.Controls.Add($row)
            $form.Show();$form.Activate();[Windows.Forms.Application]::DoEvents()
            [Windows.Forms.Cursor]::Position=$form.PointToScreen([Drawing.Point]::new([int](330*$scale),[int](8*$scale)))
            foreach($mode in @($false,$true)){
                $row.ManageKeyboardMode=$mode
                foreach($overflow in @($false,$true,$false)){
                    $total=if($overflow){$list.Height+$row.Height}else{$row.Height}
                    Update-BootEntryScrollLayout -ListPanel $list -ContentPanel $content -ScrollBar $bar -ContentBottom $total -BaseRowHeight $row.Height -RowGap ([int](4*$scale))
                    [Windows.Forms.Application]::DoEvents()
                    if($bar.Visible -ne $overflow){throw 'LBS310 incorrect production scrollbar visibility'}
                    [void]$sink.Focus();$idle=Get-VisibleRowFrame $row $list $bar $sink $false
                    try{
                        [void]$row.Focus();$row.SetKeyboardCue($true)
                        $focused=Get-VisibleRowFrame $row $list $bar $sink $true
                        try{
                            $cg=$row.CreateGraphics();try{$dpi=[Math]::Max(1.0,$cg.DpiX/96.0)}finally{$cg.Dispose()}
                            $visibleWidth=if($overflow){$bar.RectangleToScreen($bar.ClientRectangle).Left-$row.RectangleToScreen($row.ClientRectangle).Left}else{$row.Width}
                            Assert-Focus "Refinement scale=$scale Manage=$mode scrollbar=$overflow four complete vertical corner legs" (Test-CornerLegs $idle $focused $visibleWidth $dpi)
                        }finally{$focused.Dispose()}
                    }finally{$idle.Dispose()}
                }
            }
            # Keep genuine focus on the row while a resized viewport,
            # revealed overflow and a changed pixel offset take effect.
            # Do not force a paint for the final capture.
            [void]$sink.Focus()
            $list.Width=[int](260*$scale);$bar.Left=$list.Width-$bar.Width;$row.Width=$list.Width
            $row.Top=[int](32*$scale)
            $total=$list.Height+$row.Height
            Update-BootEntryScrollLayout -ListPanel $list -ContentPanel $content -ScrollBar $bar -ContentBottom $total -BaseRowHeight $row.Height -RowGap ([int](4*$scale))
            $bar.Value=$row.Top
            $idle=Get-VisibleRowFrame $row $list $bar $sink $false
            try{
                Update-BootEntryScrollLayout -ListPanel $list -ContentPanel $content -ScrollBar $bar -ContentBottom ($row.Top+$row.Height) -BaseRowHeight $row.Height -RowGap ([int](4*$scale))
                [void]$row.Focus();$row.SetKeyboardCue($true)
                $form.Refresh();[Windows.Forms.Application]::DoEvents()
                if($bar.Visible -or -not $row.Focused){throw 'LBS310 invalid retained-focus transition start'}
                Update-BootEntryScrollLayout -ListPanel $list -ContentPanel $content -ScrollBar $bar -ContentBottom $total -BaseRowHeight $row.Height -RowGap ([int](4*$scale))
                $bar.Value=$row.Top
                [Windows.Forms.Application]::DoEvents()
                Start-Sleep -Milliseconds 80
                $focused=Get-VisibleRowFrame $row $list $bar $sink $true -NoRefresh
                try{
                    $cg=$row.CreateGraphics();try{$dpi=[Math]::Max(1.0,$cg.DpiX/96.0)}finally{$cg.Dispose()}
                    $visibleWidth=$bar.RectangleToScreen($bar.ClientRectangle).Left-$row.RectangleToScreen($row.ClientRectangle).Left
                    Assert-Focus "Refinement $scale retained focus on resized and scrolled viewport" ($row.Focused -and $bar.Visible -and $content.Top -eq -$bar.Value -and (Test-CornerLegs $idle $focused $visibleWidth $dpi))
                }finally{$focused.Dispose()}
            }finally{$idle.Dispose()}
            $list.Hide()
            foreach($kind in @('Inline','SceneNeutral','ScenePrimary','NativeNeutral','NativePrimary')){
                $c=switch($kind){
                    'Inline'{[LenovoCustomizeButton]::new()}
                    {$_ -like 'Scene*'}{[LenovoSceneActionButton]::new()}
                    {$_ -like 'Native*'}{[LenovoActionButton]::new()}
                }
                try{
                    $c.Name="Refinement-$kind";$c.Font=$font;$c.Text=if($kind -eq 'Inline'){'Customize'}else{'Confirm'}
                    $c.ForeColor=[Drawing.Color]::FromArgb(238,238,238)
                    $c.BackColor=if($kind -like '*Primary'){[LenovoInteractionPalette]::Active}else{[Drawing.Color]::FromArgb(40,40,40)}
                    $c.FlatStyle='Flat';$c.FlatAppearance.BorderSize=1;$c.UseVisualStyleBackColor=$false
                    if($c -is [LenovoSceneActionButton]){$c.Glyph='check';$c.FooterAction=$true;$c.PrimaryAction=$kind -like '*Primary'}
                    $height=if($kind -eq 'Inline'){28}else{36}
                    $c.Bounds=[Drawing.Rectangle]::new([int](8*$scale),[int](40*$scale),[int](220*$scale),[int]($height*$scale))
                    $form.Controls.Add($c)
                    [void]$sink.Focus();Set-FocusCueState $form $true
                    $idle=Get-FocusRaster $c $false
                    try{
                        [void]$c.Focus();Set-FocusCueState $form $true
                        $focused=Get-FocusRaster $c $true
                        try{
                            if($kind -eq 'Inline'){
                                $mask=Get-AdaptiveMask $idle $focused
                                if($mask.Count -lt 6){throw 'LBS310 inline cue absent'}
                                $box=($mask|Measure-Object -Property Y -Minimum -Maximum)
                                $span=$box.Maximum-$box.Minimum+1
                                $left=Count-Zone $mask 0 .48 .20 .80 $c;$right=Count-Zone $mask .52 1 .20 .80 $c
                                Write-Host "LBS310 INLINE scale=$scale span=$span fontHeight=$($font.Height) left=$left right=$right"
                                Assert-Focus "Refinement $scale short bilateral brackets" ($span -le [Math]::Ceiling(.85*$font.Height)+1 -and $left -gt 2 -and $right -gt 2)
                            }else{
                                $cg=$c.CreateGraphics();try{$paintScale=if($c -is [LenovoSceneActionButton]){$c.Height/36.0}else{[Math]::Max(1.0,$cg.DpiX/96.0)}}finally{$cg.Dispose()}
                                $top=Get-ActionEdgeCenter $idle $focused $false $paintScale
                                $bottom=Get-ActionEdgeCenter $idle $focused $true $paintScale
                                Write-Host "LBS310 ACTION scale=$scale kind=$kind paintScale=$paintScale top=$top bottom=$bottom"
                                Assert-Focus "Refinement $scale $kind separated contour" ($top -ge 3.5*$paintScale -and $bottom -ge 3.5*$paintScale)
                            }
                        }finally{$focused.Dispose()}
                    }finally{$idle.Dispose()}
                }finally{$form.Controls.Remove($c);$c.Dispose()}
            }
        }finally{$form.Close();$form.Dispose();$font.Dispose()}
    }
}finally{[Windows.Forms.Cursor]::Position=$savedCursor}
if($script:checks -ne 24){throw "Unexpected refinement count $script:checks"}
Write-Host "LBS310 REFINEMENT TOTAL $($script:checks-$failures.Count)/24"
if($failures.Count){throw "LBS310 refinement regression: $($failures -join '; ')"}
