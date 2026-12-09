#requires -version 5.1
# LBS-144: real owner-drawn checkbox design bounds at DPI 96..288.
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
$root = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
$template = [IO.File]::ReadAllText((Join-Path $root 'src\App\LenovoBootSelector.template.ps1'))
$prefix = 'Add-Type -TypeDefinition @"'
$start = $template.IndexOf($prefix,[StringComparison]::Ordinal)
if ($start -lt 0) { throw 'LBS-144 CHECKBOX RED: missing canonical C# source start' }
$start += $prefix.Length
$end = $template.IndexOf('"@ -ReferencedAssemblies System.Windows.Forms,System.Drawing',$start,[StringComparison]::Ordinal)
if ($end -lt 0) { throw 'LBS-144 CHECKBOX RED: missing canonical C# source end' }
if (-not ('LenovoCheckBox' -as [type])) {
    Add-Type -TypeDefinition ($template.Substring($start,$end-$start)) -ReferencedAssemblies System.Windows.Forms,System.Drawing,Accessibility -ErrorAction Stop
}
$script:checks = 0
function Assert-Lbs144Checkbox([string]$Name,[bool]$Good) {
    if (-not $Good) { throw "LBS-144 CHECKBOX RED: $Name" }
    $script:checks++
    Write-Host "PASS LBS144 CHECKBOX $Name"
}
$measure = [LenovoCheckBox].GetMethod('GetGlyphBounds',[Reflection.BindingFlags] 'Public,Static')
Assert-Lbs144Checkbox 'DPI-specific 96px design geometry exposed for real C# renderer' ($null -ne $measure)
$cases = @(
    @{ Percent = 100; Dpi = 96;  W = 26; H = 24; Want = 18 },
    @{ Percent = 125; Dpi = 120; W = 33; H = 30; Want = 23 },
    @{ Percent = 150; Dpi = 144; W = 39; H = 36; Want = 27 },
    @{ Percent = 200; Dpi = 192; W = 52; H = 48; Want = 36 },
    @{ Percent = 250; Dpi = 240; W = 65; H = 60; Want = 45 },
    @{ Percent = 300; Dpi = 288; W = 78; H = 72; Want = 54 }
)
foreach ($c in $cases) {
    $bounds = [LenovoCheckBox]::GetGlyphBounds([Drawing.Size]::new($c.W,$c.H),[single]$c.Dpi)
    Assert-Lbs144Checkbox ("{0}% glyph has expected size" -f $c.Percent) ($bounds.Width -eq $c.Want -and $bounds.Height -eq $c.Want)
    Assert-Lbs144Checkbox ("{0}% glyph is centered and fully inside scaled control" -f $c.Percent) ($bounds.X -ge 0 -and $bounds.Y -ge 0 -and $bounds.Right -le $c.W -and $bounds.Bottom -le $c.H -and [Math]::Abs((2*$bounds.X+$bounds.Width)-$c.W) -le 1 -and [Math]::Abs((2*$bounds.Y+$bounds.Height)-$c.H) -le 1)
}
$small = [LenovoCheckBox]::GetGlyphBounds([Drawing.Size]::new(10,8),[single]240)
Assert-Lbs144Checkbox 'Unexpected small control clips glyph without drawing outside bounds' ($small.X -ge 0 -and $small.Y -ge 0 -and $small.Right -le 10 -and $small.Bottom -le 8)
$cb = New-Object LenovoCheckBox
$cb.Size = [Drawing.Size]::new(26,24)
$cb.BackColor = [Drawing.Color]::FromArgb(30,30,30)
$cb.Checked = $true
$bitmap = New-Object System.Drawing.Bitmap(26,24)
try {
    $cb.DrawToBitmap($bitmap, [Drawing.Rectangle]::new(0,0,26,24))
    $fillPixels=0
    $tickPixels=0
    for($y=0;$y -lt 24;$y++) {
        for($x=0;$x -lt 26;$x++) {
            $p=$bitmap.GetPixel($x,$y)
            if ($p.R -gt 150 -and $p.G -lt 95 -and $p.B -lt 95) { $fillPixels++ }
            if ($p.R -ge 225 -and $p.G -ge 225 -and $p.B -ge 225) { $tickPixels++ }
        }
    }
    Assert-Lbs144Checkbox '96-DPI checkbox visibly paints a substantial accent glyph' ($fillPixels -ge 145)
    Assert-Lbs144Checkbox 'Checked checkbox renders a visible contrast tick' ($tickPixels -ge 5)
} finally { $bitmap.Dispose(); $cb.Dispose() }
$source=[IO.File]::ReadAllText((Join-Path $root 'src\UI\PopupComposition.ps1'))
Assert-Lbs144Checkbox 'Configuration Autostart label and checkbox share existing action routing and accessibility' ($source.Contains('$autostartLabel.Add_Click({ param($sender,$eventArgs) Invoke-ConfigurationPopupAction -Control $sender })') -and $source.Contains('$check.Add_Click({ param($sender,$eventArgs) Invoke-ConfigurationPopupAction -Control $sender })') -and $source.Contains('$check.AccessibleName = $autostartLabel.Text') -and $source.Contains('$check.AutoCheck = $false') -and $source.Contains('$item.PerformClick()'))
# LBS-247 deliberately replaces only the settings checkbox presentation with a
# larger native CheckBox-derived switch. Retain the legacy checkbox raster
# contract above and verify both switch states at the same six DPI densities.
$toggle=New-Object LenovoSettingsToggle
$toggle.BackColor=[Drawing.Color]::FromArgb(37,37,37)
$toggle.AccentColor=[Drawing.Color]::FromArgb(225,37,27)
$toggleOk=$source.Contains('$check = New-Object LenovoSettingsToggle') -and $source.Contains('$check.Size = [Drawing.Size]::new(64,52)') -and -not $toggle.AutoCheck
try {
    foreach ($c in $cases) {
        $factor=$c.Dpi/96.0
        $toggle.Size=[Drawing.Size]::new([int][Math]::Round(64*$factor),[int][Math]::Round(52*$factor))
        $w=[LenovoSettingsInk]::Px([single]$c.Dpi,38)
        $h=[LenovoSettingsInk]::Px([single]$c.Dpi,22)
        $pad=[LenovoSettingsInk]::Px([single]$c.Dpi,3)
        $d=$h-2*$pad
        $x=[int][Math]::Floor(($toggle.Width-$w)/2)
        $y=[int][Math]::Floor(($toggle.Height-$h)/2)
        $left=$x+$pad+[int][Math]::Floor($d/2)
        $right=$x+$w-$pad-$d+[int][Math]::Floor($d/2)
        $mid=$y+$pad+[int][Math]::Floor($d/2)
        foreach ($checked in @($false,$true)) {
            $toggle.Checked=$checked
            $bm=[Drawing.Bitmap]::new($toggle.Width,$toggle.Height)
            $bm.SetResolution([single]$c.Dpi,[single]$c.Dpi)
            $g=[Drawing.Graphics]::FromImage($bm)
            $paint=[Windows.Forms.PaintEventArgs]::new($g,$toggle.ClientRectangle)
            try {
                $method=$toggle.GetType().GetMethod('OnPaint',[Reflection.BindingFlags]'Instance,NonPublic')
                [void]$method.Invoke($toggle,@($paint))
                $knob=if ($checked) { $bm.GetPixel($right,$mid) } else { $bm.GetPixel($left,$mid) }
                $track=if ($checked) { $bm.GetPixel($left,$mid) } else { $bm.GetPixel($right,$mid) }
                $hc=[Windows.Forms.SystemInformation]::HighContrast
                $expectedKnob=if ($hc) { [Drawing.SystemColors]::ControlText } else { [Drawing.Color]::White }
                $expectedTrack=if ($hc) { if ($checked) { [Drawing.SystemColors]::Highlight } else { [Drawing.SystemColors]::ControlDark } } elseif ($checked) { $toggle.AccentColor } else { [Drawing.Color]::FromArgb(85,85,85) }
                # LBS-338: only the normal, enabled off track receives Satin.
                # Independently rasterize the shared material at its intended
                # track bounds, not the toggle's actual painted pixels.
                $materialOk=$true
                if (-not $hc -and -not $checked) {
                    $reference=[Drawing.Bitmap]::new($toggle.Width,$toggle.Height)
                    try {
                        $reference.SetResolution([single]$c.Dpi,[single]$c.Dpi)
                        $rg=[Drawing.Graphics]::FromImage($reference)
                        try {
                            $bounds=[Drawing.Rectangle]::new($x,$y,$w,$h)
                            $brush=[LenovoSatinMaterial]::CreateSurfaceBrush($bounds,$expectedTrack,[LenovoSatinRole]::Action,$false)
                            try { $rg.FillRectangle($brush,$bounds) } finally { $brush.Dispose() }
                        } finally { $rg.Dispose() }
                        $expectedTrack=$reference.GetPixel($right,$mid)
                        $upper=$y+[int][Math]::Floor($h*0.25)
                        $lower=$y+[int][Math]::Floor($h*0.75)
                        $upperPixel=$bm.GetPixel($right,$upper)
                        $lowerPixel=$bm.GetPixel($right,$lower)
                        $materialOk=$upperPixel.ToArgb() -eq $reference.GetPixel($right,$upper).ToArgb() -and $lowerPixel.ToArgb() -eq $reference.GetPixel($right,$lower).ToArgb() -and $upperPixel.R -gt $lowerPixel.R
                    } finally { $reference.Dispose() }
                }
                $ok=$materialOk -and $knob.ToArgb() -eq $expectedKnob.ToArgb() -and $track.ToArgb() -eq $expectedTrack.ToArgb() -and $x -ge 0 -and $y -ge 0 -and $x+$w -le $toggle.Width -and $y+$h -le $toggle.Height
                Write-Host "LBS247 TOGGLE RASTER dpi=$($c.Dpi) checked=$checked result=$ok track=$track expected=$expectedTrack material=$materialOk"
                if (-not $ok) { $toggleOk=$false }
            } finally { $paint.Dispose(); $g.Dispose(); $bm.Dispose() }
        }
    }
} finally { $toggle.Dispose() }
Assert-Lbs144Checkbox 'Configuration 64 by 52 native toggle has correct checked and unchecked raster across 96..288 DPI' $toggleOk
Write-Host ("LBS144 CHECKBOX TOTAL {0}/{0}" -f $script:checks)
if ($script:checks -ne 18) { throw "Expected 18 native checkbox checks, found $script:checks" }
