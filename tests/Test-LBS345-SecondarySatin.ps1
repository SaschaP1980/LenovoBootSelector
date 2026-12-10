#requires -version 5.1
param([switch]$BenchmarkOnly,[string]$SourceRoot)
$ErrorActionPreference='Stop'
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[Windows.Forms.Application]::EnableVisualStyles()
$root=if($SourceRoot){$SourceRoot}else{Split-Path -Parent $PSScriptRoot}
$template=[IO.File]::ReadAllText((Join-Path $root 'src\App\LenovoBootSelector.template.ps1'))
$prefix='Add-Type -TypeDefinition @"'
$begin=$template.IndexOf($prefix,[StringComparison]::Ordinal)+$prefix.Length
$end=$template.IndexOf('"@ -ReferencedAssemblies System.Windows.Forms,System.Drawing',$begin,[StringComparison]::Ordinal)
if($begin -lt $prefix.Length -or $end -le $begin){throw 'Missing canonical WinForms C# source'}
Add-Type -TypeDefinition ($template.Substring($begin,$end-$begin)) -ReferencedAssemblies System.Windows.Forms,System.Drawing,Accessibility
. (Join-Path $root 'src\Core\Localization.ps1')
. (Join-Path $root 'src\UI\BootEntryList.ps1')
. (Join-Path $root 'src\UI\BootEntryRows.ps1')
. (Join-Path $root 'src\UI\DefaultTargetMenu.ps1')
. (Join-Path $root 'src\UI\PopupComposition.ps1')
function Get-LocalizedString {param([string]$Key,$Values) Get-LocalizedStringCore -Key $Key -Locale $script:Locale -Values $Values}
function Get-EntryDisplayTitle {param($Entry) [string]$Entry.Title}
$script:ColorRow=[Drawing.Color]::FromArgb(31,31,31)
$script:ColorPrimary=[Drawing.Color]::White
$script:ColorSecondary=[Drawing.Color]::FromArgb(174,174,174)
$script:ColorSelectedRow=[Drawing.Color]::FromArgb(75,32,31)
$script:ColorAccent=[Drawing.Color]::FromArgb(255,87,79)
$script:ColorHover=[Drawing.Color]::FromArgb(45,45,45)
$script:DefaultGuid='selected'
$script:DefaultTargetReadUncertain=$false
Initialize-NormalBootKeyboardRow
if([Windows.Forms.SystemInformation]::HighContrast){throw 'Normal-theme fixture requires normal contrast'}
$script:checks=0
function Assert-Material([string]$Name,[bool]$Value){
    $script:checks++
    if(-not $Value){throw "FAIL LBS345 $Name"}
    Write-Host "PASS LBS345 $Name"
}
function Get-PaintSample($Control,[double]$Scale,[switch]$Full){
    $bmp=[Drawing.Bitmap]::new($Control.Width,$Control.Height)
    $bmp.SetResolution([single](96*$Scale),[single](96*$Scale))
    $g=[Drawing.Graphics]::FromImage($bmp)
    $e=[Windows.Forms.PaintEventArgs]::new($g,$Control.ClientRectangle)
    try{
        $g.Clear([Drawing.Color]::Magenta)
        $flags=[Reflection.BindingFlags]'Instance,NonPublic'
        $method=$Control.GetType().GetMethod('OnPaintBackground',$flags)
        [void]$method.Invoke($Control,@($e))
        if($Full){[void]$Control.GetType().GetMethod('OnPaint',$flags).Invoke($Control,@($e))}
        return $bmp
    }catch{$bmp.Dispose();throw}
    finally{$e.Dispose();$g.Dispose()}
}
function New-Fixture([double]$Scale){
    $form=[Windows.Forms.Form]::new()
    $form.AutoScaleMode=[Windows.Forms.AutoScaleMode]::None
    $form.ClientSize=[Drawing.Size]::new([int](390*$Scale),[int](300*$Scale))
    $form.BackColor=[Drawing.Color]::FromArgb(20,20,20)
    $body=[Windows.Forms.Panel]::new()
    $body.Dock='Fill';$body.BackColor=$form.BackColor
    $form.Controls.Add($body)
    $regular=[Drawing.Font]::new('Segoe UI',9)
    $bold=[Drawing.Font]::new('Segoe UI',10,[Drawing.FontStyle]::Bold)
    $symbol=[Drawing.Font]::new('Segoe UI Symbol',12)
    $tip=[Windows.Forms.ToolTip]::new()
    $form.Tag=[pscustomobject]@{Body=$body;Regular=$regular;Bold=$bold;Symbol=$symbol;Heading=$bold;Tip=$tip}
    foreach($entry in @(
        [pscustomobject]@{Guid='selected';Title='Windows Boot Manager';Subtitle='NVMe';Symbol='W';Accent=$script:ColorAccent},
        [pscustomobject]@{Guid='idle';Title='Linux';Subtitle='UEFI';Symbol='L';Accent=$script:ColorSecondary}
    )){
        Add-DefaultPickerRow -Form $form -Entry $entry -Y ($body.Controls.Count*60)
    }
    Add-ConfigurationHeading -Form $form -Key 'Preferences.Export' -Y 125
    Add-ConfigurationActionButton -Form $form -Action 'preferences-export' -Key 'Preferences.Export' -Y 149 -Separator
    Add-ConfigurationActionButton -Form $form -Action 'preferences-import' -Key 'Preferences.Import' -Y 201
    foreach($c in $body.Controls){
        $c.Bounds=[Drawing.Rectangle]::new([int]($c.Left*$Scale),[int]($c.Top*$Scale),[int]($c.Width*$Scale),[int]($c.Height*$Scale))
    }
    return $form
}
function Remove-Fixture($Form){
    $tag=$Form.Tag
    $Form.Dispose()
    $tag.Tip.Dispose()
    $tag.Regular.Dispose();$tag.Bold.Dispose();$tag.Symbol.Dispose()
}
if($BenchmarkOnly){
    Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class Lbs345GuiResources {
 [DllImport("user32.dll")] public static extern uint GetGuiResources(IntPtr process,uint flags);
}
'@
    $process=[Diagnostics.Process]::GetCurrentProcess()
    $samples=@()
    foreach($script:Locale in @('de-DE','en-US')){
        foreach($scale in @(1.0,2.5)){
            for($i=0;$i -le 3;$i++){
                $before=[Lbs345GuiResources]::GetGuiResources($process.Handle,0)
                $sw=[Diagnostics.Stopwatch]::StartNew()
                $form=New-Fixture $scale
                $construct=$sw.Elapsed.TotalMilliseconds
                try{
                    $sw.Restart();$form.Show();[Windows.Forms.Application]::DoEvents();$show=$sw.Elapsed.TotalMilliseconds
                    $bitmap=[Drawing.Bitmap]::new($form.ClientSize.Width,$form.ClientSize.Height)
                    try{$sw.Restart();$form.DrawToBitmap($bitmap,$form.ClientRectangle);$paint=$sw.Elapsed.TotalMilliseconds}finally{$bitmap.Dispose()}
                    $live=[Lbs345GuiResources]::GetGuiResources($process.Handle,0)
                    $sw.Restart();$form.Hide();$form.Show();[Windows.Forms.Application]::DoEvents();$reopen=$sw.Elapsed.TotalMilliseconds
                }finally{Remove-Fixture $form}
                $after=[Lbs345GuiResources]::GetGuiResources($process.Handle,0)
                if($i -gt 0){$samples+= [pscustomobject]@{locale=$script:Locale;scale=$scale;iteration=$i;constructMs=$construct;showMs=$show;paintMs=$paint;reopenMs=$reopen;gdiBefore=$before;gdiLive=$live;gdiAfter=$after}}
            }
        }
    }
    $version=(Get-Content (Join-Path $root 'bin/version.json') -Raw|ConvertFrom-Json).version
    Write-Host ('LBS345_SECONDARY_BENCHMARK '+(@{version=$version;templateSha256=(Get-FileHash (Join-Path $root 'src\App\LenovoBootSelector.template.ps1')).Hash;samples=$samples}|ConvertTo-Json -Depth 5 -Compress))
    return
}
foreach($scale in @(1.0,2.5)){
    $bounds=[Drawing.Rectangle]::new(0,0,[int](120*$scale),[int](60*$scale))
    foreach($role in @([LenovoSatinRole]::SecondaryRow,[LenovoSatinRole]::GroupHeading)){
        foreach($hc in @($false,$true)){
            $bmp=[Drawing.Bitmap]::new($bounds.Width,$bounds.Height)
            $g=[Drawing.Graphics]::FromImage($bmp)
            $brush=[LenovoSatinMaterial]::CreateSurfaceBrush($bounds,$script:ColorRow,$role,$hc)
            try{
                $g.FillRectangle($brush,$bounds)
                $top=$bmp.GetPixel(10,1).R;$bottom=$bmp.GetPixel(10,$bounds.Height-2).R
                Assert-Material "$scale $role explicit HC=$hc" ($bottom -eq 31 -and $(if($hc){$top -eq 31}else{$top -gt 31}))
            }finally{$brush.Dispose();$g.Dispose();$bmp.Dispose()}
        }
    }
    foreach($manage in @($false,$true)){
        $row=[LenovoNormalBootKeyboardRow]::new()
        $row.Size=$bounds.Size;$row.ManageKeyboardMode=$manage;$row.SatinIdleColor=$script:ColorRow
        # Native Panel fallback uses its window/device context. Give the fixture
        # an actual parent and handle, and capture through WinForms WM_PRINT.
        $hostForm=[Windows.Forms.Form]::new()
        $hostForm.AutoScaleMode=[Windows.Forms.AutoScaleMode]::None
        $hostForm.ClientSize=$bounds.Size
        $hostForm.Controls.Add($row)
        $null=$hostForm.Handle;$null=$row.Handle
        try{
            foreach($state in @('idle','selected','pending','hidden','hover','drag','disabled')){
                $row.Enabled=$state -ne 'disabled'
                $row.BackColor=switch($state){
                    'selected' {$script:ColorSelectedRow}
                    'pending' {[Drawing.Color]::FromArgb(70,50,20)}
                    'hidden' {[Drawing.Color]::FromArgb(27,27,27)}
                    'hover' {$script:ColorHover}
                    'drag' {[Drawing.Color]::FromArgb(60,40,40)}
                    default {$script:ColorRow}
                }
                $bmp=[Drawing.Bitmap]::new($row.Width,$row.Height)
                $bmp.SetResolution([single](96*$scale),[single](96*$scale))
                try{
                    $row.DrawToBitmap($bmp,$row.ClientRectangle)
                    $top=$bmp.GetPixel(20,0);$body=$bmp.GetPixel(20,$row.Height-2)
                    $ok=$body.ToArgb() -eq $row.BackColor.ToArgb()
                    if($state -eq 'idle'){$ok=$ok -and $top.R -eq 51}else{$ok=$ok -and $top.ToArgb() -eq $row.BackColor.ToArgb()}
                    Write-Host "LBS345 raster state=$state expected=$($row.BackColor) top=$top body=$body enabled=$($row.Enabled)"
                    Assert-Material "$scale manage=$manage $state" $ok
                }finally{$bmp.Dispose()}
            }
        }finally{$hostForm.Dispose()}
    }
    foreach($script:Locale in @('de-DE','en-US')){
        $form=New-Fixture $scale
        try{
            $body=$form.Tag.Body
            $rows=@($body.Controls|Where-Object Name -eq 'DefaultPickerRow')
            $heading=$body.Controls['ConfigurationLocale-Preferences.Export']
            $first=$body.Controls['ConfigurationAction-preferences-export']
            $last=$body.Controls['ConfigurationAction-preferences-import']
            Assert-Material "$scale $script:Locale picker semantics" ($rows.Count -eq 2 -and $rows[0].Tag.Selected -and -not $rows[1].Tag.Selected -and $rows[1].SatinIdleColor.ToArgb() -eq $script:ColorRow.ToArgb())
            Assert-Material "$scale $script:Locale heading identity" ($heading -is [LenovoSatinGroupHeading] -and -not $heading.TabStop -and $heading.Text -eq (Get-LocalizedString -Key 'Preferences.Export').ToUpperInvariant() -and $heading.ForeColor.ToArgb() -eq [LenovoSatinGroupHeading]::DisplayInk.ToArgb())
            $bmp=Get-PaintSample $heading $scale
            try{Assert-Material "$scale $script:Locale group head material" ($bmp.GetPixel([int]($heading.Width/2),1).R -gt $bmp.GetPixel([int]($heading.Width/2),$heading.Height-2).R)}finally{$bmp.Dispose()}
            Assert-Material "$scale $script:Locale group end ownership" (-not $first.SecondaryGroupEnd -and $last.SecondaryGroupEnd -and $last.Height -eq [int](52*$scale))
        }finally{Remove-Fixture $form}
    }
}
if($script:checks -ne 52){throw "LBS345 count mismatch $script:checks"}
Write-Host "LBS345 SECONDARY SATIN TOTAL $script:checks/52"
