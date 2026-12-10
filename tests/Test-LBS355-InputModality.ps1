#requires -version 5.1
# LBS-355: production UI-thread message filter, real focused controls and
# actual queued input dispatch; no boot, settings or privileged operations.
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
. (Join-Path $root 'src\UI\BootEntryRows.ps1')
Initialize-NormalBootKeyboardRow
if([Windows.Forms.SystemInformation]::HighContrast){throw 'Normal-theme native raster requires normal contrast'}
Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class Lbs355TestMessages {
    [DllImport("user32.dll",SetLastError=true)]
    public static extern bool PostMessage(IntPtr hwnd,uint msg,IntPtr wp,IntPtr lp);
}
'@
$script:checks=0
function Assert-Modality([bool]$Value,[string]$Name){
    if(-not $Value){throw "FAIL LBS355 $Name"}
    $script:checks++;Write-Host "PASS LBS355 $Name"
}
function Send-TestMessage($Control,[uint32]$Id,[int]$Value=0,[int]$Point=0){
    if(-not [Lbs355TestMessages]::PostMessage($Control.Handle,$Id,[IntPtr]$Value,[IntPtr]$Point)){throw 'Test message post failed'}
    [Windows.Forms.Application]::DoEvents()
}
function Get-SilverCount($Control){
    [Windows.Forms.Application]::DoEvents()
    if(-not $Control.Focused -or -not $Control.Visible -or -not $Control.FindForm().ContainsFocus){throw 'Invalid native focus capture'}
    $size=$Control.ClientSize
    $bmp=[Drawing.Bitmap]::new($size.Width,$size.Height)
    try{
        $Control.Refresh()
        $Control.DrawToBitmap($bmp,[Drawing.Rectangle]::new(0,0,$size.Width,$size.Height))
        if(-not $Control.Focused -or $Control.ClientSize -ne $size){throw 'Focus/bounds changed during capture'}
        $count=0
        for($y=0;$y -lt $size.Height;$y++){
            for($x=0;$x -lt $size.Width;$x++){
                $p=$bmp.GetPixel($x,$y)
                if($p.R -ge 210 -and $p.G -ge 212 -and $p.B -ge 215 -and $p.B -gt $p.R){$count++}
            }
        }
        return $count
    }finally{$bmp.Dispose()}
}
Assert-Modality (-not [LenovoFocusInk]::KeyboardCueVisible($false)) 'Uninstalled isolated legacy policy retained'
[LenovoFocusInk]::InstallInputModality()
try{
    Assert-Modality ([LenovoFocusInk]::KeyboardCueVisible($false)) 'Initial keyboard policy does not need an extra Tab'
    foreach($scale in @(1.0,2.5)){
        $form=[Windows.Forms.Form]::new()
        $form.StartPosition=[Windows.Forms.FormStartPosition]::Manual
        $form.Location=[Drawing.Point]::new(20,20)
        $form.ClientSize=[Drawing.Size]::new([int](250*$scale),[int](220*$scale))
        $form.TopMost=$true;$form.ShowInTaskbar=$false;$form.BackColor=[Drawing.Color]::FromArgb(30,30,30)
        try{
            $row=[LenovoNormalBootKeyboardRow]::new()
            $row.Name='Lbs355Row';$row.BackColor=$form.BackColor
            $row.Bounds=[Drawing.Rectangle]::new(4,4,[int](230*$scale),[int](48*$scale))
            $row.Add_MouseDown({param($sender,$eventArgs)if($eventArgs.Button -eq [Windows.Forms.MouseButtons]::Left){Set-LenovoPointerFocus -Control $sender}})
            $button=[LenovoSceneActionButton]::new()
            $button.Name='Lbs355Button';$button.Text='Execute';$button.Glyph='play';$button.BackColor=$form.BackColor
            $button.ForeColor=[Drawing.Color]::White;$button.Bounds=[Drawing.Rectangle]::new(4,[int](60*$scale),[int](200*$scale),[int](32*$scale))
            $toggle=[LenovoSettingsToggle]::new()
            $toggle.Name='Lbs355Toggle';$toggle.BackColor=$form.BackColor
            $toggle.Bounds=[Drawing.Rectangle]::new(4,[int](104*$scale),[int](60*$scale),[int](32*$scale))
            $radio=[LenovoSceneFocusRadioButton]::new()
            $radio.Name='Lbs355Radio';$radio.Text='X';$radio.FlatStyle=[Windows.Forms.FlatStyle]::Flat;$radio.Appearance=[Windows.Forms.Appearance]::Button
            $radio.AlwaysShowFocusedCue=$true;$radio.FocusGeometry=[LenovoFocusGeometry]::Circle
            $radio.BackColor=$form.BackColor;$radio.ForeColor=[Drawing.Color]::White
            $radio.Bounds=[Drawing.Rectangle]::new(4,[int](148*$scale),[int](42*$scale),[int](32*$scale))
            $form.Controls.AddRange([Windows.Forms.Control[]]@($row,$button,$toggle,$radio))
            $form.Show();$form.Activate();[Windows.Forms.Application]::DoEvents()
            foreach($control in @($row,$button,$toggle,$radio)){
                [void]$control.Focus()
                [Windows.Forms.Application]::DoEvents()
                if(-not $control.Focused){throw "Cannot focus $($control.Name)"}
                # F12 is not an activation key on these isolated controls.
                Send-TestMessage $control 0x100 0x7B
                $keyboard=Get-SilverCount $control
                Assert-Modality ([LenovoFocusInk]::KeyboardCueVisible($false)) "$($control.Name) keyboard state $scale"
                # A wheel message is pointer interaction but must not take focus.
                Send-TestMessage $control 0x20A 0
                $pointer=Get-SilverCount $control
                Assert-Modality ($control.Focused -and -not [LenovoFocusInk]::KeyboardCueVisible($true) -and $keyboard -gt $pointer) "$($control.Name) pointer-only suppression and retained focus $scale"
                Send-TestMessage $control 0x200 0 65537
                Assert-Modality ($control.Focused -and -not [LenovoFocusInk]::KeyboardCueVisible($true)) "$($control.Name) hover does not alter modality or focus $scale"
                Send-TestMessage $control 0x100 0x7B
                $restored=Get-SilverCount $control
                Assert-Modality ($control.Focused -and [LenovoFocusInk]::KeyboardCueVisible($false) -and $restored -gt $pointer) "$($control.Name) first key restores cue on same target $scale"
            }
            [void]$button.Focus()
            Send-TestMessage $row 0x201 1 65537
            Send-TestMessage $row 0x202 0 65537
            Assert-Modality ($row.Focused -and -not $row.KeyboardCueVisible) "Real row pointer press transfers logical focus and hides cue $scale"
            Send-TestMessage $row 0x100 0x7B
            Assert-Modality ($row.Focused -and $row.KeyboardCueVisible) "Keyboard resumes on clicked row $scale"
        }finally{$form.Close();$form.Dispose()}
    }
}finally{[LenovoFocusInk]::RemoveInputModality()}
Assert-Modality (-not [LenovoFocusInk]::KeyboardCueVisible($false)) 'Filter removal restores isolated policy'
Write-Host "LBS355 INPUT MODALITY TOTAL $script:checks/39"
if($script:checks -ne 39){exit 1}
