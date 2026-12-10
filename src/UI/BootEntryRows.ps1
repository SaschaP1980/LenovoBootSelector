# Lenovo Boot Selector - boot-entry row presentation helpers.
# LBS-29 separates row rendering and interaction responsibilities from list refresh orchestration.


# LBS-163: shared candidate resolver for preview and committed drop.
function Get-ManageDropDecision {
    param($Control,[Drawing.Point]$ScreenPoint,[string]$MovedGuid)
    if (-not $script:IsManageEntriesMode -or -not $MovedGuid) { return $null }
    $moved = $MovedGuid.ToLowerInvariant()
    # Drag geometry and indices belong to the displayed inventory, not the
    # raw saved order (which can be empty, partial or contain unavailable IDs).
    $order = if ($script:ManageDragLayout) {
        @($script:ManageDragLayout | ForEach-Object { ([string]$_.Guid).ToLowerInvariant() })
    } else {
        @(Get-OrderedEntriesForUi -IncludeHidden -UseManageDraft | ForEach-Object { ([string]$_.Guid).ToLowerInvariant() })
    }
    $order = @($order)
    $originalIndex = [array]::IndexOf($order,$moved)
    if ($originalIndex -lt 0) { return $null }

    $target = ''
    $after = $false
    # During live reflow the physical rows move. Resolve pointer coordinates
    # against immutable drag-start slots, never against their animated bounds.
    if ($script:ManageDragLayout -and $script:ManageDragContent -and -not $script:ManageDragContent.IsDisposed) {
        $point = $script:ManageDragContent.PointToClient($ScreenPoint)
        $slots = @($script:ManageDragLayout)
        if ($slots.Count -eq 0 -or $point.X -lt 0 -or $point.X -ge $script:ManageDragContent.ClientSize.Width) { return $null }
        if ($point.Y -lt $slots[0].Top -or $point.Y -ge ($slots[$slots.Count-1].Top + $slots[$slots.Count-1].Height)) { return $null }
        foreach ($slot in $slots) {
            $edge = $slot.Top + $slot.Height + [Math]::Floor($script:ManageDragRowGap / 2.0)
            if ($point.Y -lt $edge) {
                $target = $slot.Guid
                $after = ($point.Y -gt ($slot.Top + $slot.Height / 2.0))
                break
            }
        }
        if (-not $target) {
            $target = $slots[$slots.Count-1].Guid
            $after = $true
        }
    }
    else {
        $row = Get-BootRowFromControl $Control
        if (-not $row -or $row.IsDisposed -or -not $row.Parent -or $row.Parent.Name -ne 'EntryContent') { return $null }
        $point = $row.PointToClient($ScreenPoint)
        if ($point.X -lt 0 -or $point.X -ge $row.Width -or $point.Y -lt 0 -or $point.Y -ge $row.Height) { return $null }
        $target = ([string]$row.Tag).ToLowerInvariant()
        $after = ($point.Y -gt ($row.Height / 2.0))
    }
    $remaining = @($order | Where-Object { $_ -ne $moved })
    $targetIndex = [array]::IndexOf($remaining,$target)
    if (-not $target -or $target -eq $moved -or $targetIndex -lt 0) { return $null }
    $index = $targetIndex + $(if ($after) { 1 } else { 0 })
    if ($index -eq $originalIndex) { return $null }
    return [pscustomobject]@{ MovedGuid=$moved; TargetGuid=$target; After=[bool]$after; InsertIndex=[int]$index }
}
# LBS-163 iteration 2: animate existing WinForms rows; no rows are rebuilt in a drag.
# Slots are captured once, so the pointer decision never depends on animation frames.
# Paint each drag row into one frozen surface before the OLE drag begins.
# Avoid repeatedly painting nested eye, pencil, grip and text HWNDs in flight.
function New-ManageDragRowRaster {
    param($Row)
    if (-not $Row -or $Row.IsDisposed -or $Row.Width -le 0 -or $Row.Height -le 0) {
        throw [System.InvalidOperationException]::new('Drag row has no drawable surface.')
    }
    $Row.Refresh()
    $bitmap = [Drawing.Bitmap]::new([int]$Row.Width,[int]$Row.Height)
    try {
        $Row.DrawToBitmap($bitmap,[Drawing.Rectangle]::new(0,0,$Row.Width,$Row.Height))
        return $bitmap
    }
    catch {
        $bitmap.Dispose()
        throw
    }
}

# LBS-172: one actual HWND paints the dragged source, every cached neighbor,
# its destination gap and short shadow in ONE optimized buffered WM_PAINT.
# Snapshot PictureBoxes/Panels are detached state holders, not child HWNDs.
function Initialize-ManageDragBufferedCanvas {
    if ('LenovoDragBufferedCanvas' -as [type]) { return }
    $canvasSource = @'
using System;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Windows.Forms;

public sealed class LenovoDragBufferedCanvas : Control
{
    private readonly List<PictureBox> neighbors = new List<PictureBox>();
    public PictureBox Ghost { get; set; }
    public Panel Shadow { get; set; }
    public Panel Placeholder { get; set; }

    public LenovoDragBufferedCanvas()
    {
        SetStyle(ControlStyles.UserPaint | ControlStyles.AllPaintingInWmPaint |
                 ControlStyles.OptimizedDoubleBuffer | ControlStyles.ResizeRedraw, true);
        SetStyle(ControlStyles.Selectable, false);
        DoubleBuffered = true;
        UpdateStyles();
        TabStop = false;
        Enabled = false;
    }

    public bool HasOptimizedPaintStyles
    {
        get {
            return GetStyle(ControlStyles.UserPaint) &&
                   GetStyle(ControlStyles.AllPaintingInWmPaint) &&
                   GetStyle(ControlStyles.OptimizedDoubleBuffer);
        }
    }

    public void AddNeighbor(PictureBox visual)
    {
        if (visual == null || visual.Parent != null || visual.IsHandleCreated)
            throw new InvalidOperationException("Raster state cannot own child HWNDs.");
        neighbors.Add(visual);
    }

    protected override void OnPaintBackground(PaintEventArgs e) { }

    protected override void OnPaint(PaintEventArgs e)
    {
        Graphics g = e.Graphics;
        g.Clear(BackColor); // Clear inside the same back-buffer transaction.

        if (Placeholder != null && Placeholder.Visible)
        {
            Rectangle r = Placeholder.Bounds;
            using (Brush b = new SolidBrush(Placeholder.BackColor))
                g.FillRectangle(b, r);
            using (Pen p = new Pen(Color.FromArgb(83, 88, 98), 1.0f))
            {
                p.DashStyle = DashStyle.Dash;
                g.DrawRectangle(p, r.Left + 1, r.Top + 1,
                    Math.Max(1, r.Width - 3), Math.Max(1, r.Height - 3));
            }
        }

        foreach (PictureBox row in neighbors)
        {
            if (row != null && row.Visible && row.Image != null)
                g.DrawImageUnscaled(row.Image, row.Left, row.Top);
        }

        if (Shadow != null && Shadow.Visible)
        {
            using (Brush b = new SolidBrush(Shadow.BackColor))
                g.FillRectangle(b, Shadow.Bounds);
        }

        if (Ghost != null && Ghost.Visible && Ghost.Image != null)
            g.DrawImageUnscaled(Ghost.Image, Ghost.Left, Ghost.Top);
    }
}
'@
    Add-Type -ReferencedAssemblies @('System.Windows.Forms','System.Drawing') -TypeDefinition $canvasSource -ErrorAction Stop
}

function Start-ManageDragReflow {
    param($SourceRow)
    if (-not $SourceRow -or -not $SourceRow.Parent -or -not $script:IsManageEntriesMode) { return }
    Stop-ManageDragReflow
    $content = $SourceRow.Parent
    $rows = @($content.Controls | Where-Object { $_.Name -eq 'BootRow' } | Sort-Object Top)
    $slots = @()
    foreach ($row in $rows) {
        $slots += [pscustomobject]@{
            Guid=([string]$row.Tag).ToLowerInvariant()
            Row=$row
            Top=[int]$row.Top
            Height=[int]$row.Height
        }
    }
    if ($slots.Count -lt 2) { return }
    $script:ManageDragContent = $content
    $script:ManageDragLayout = $slots
    $script:ManageDragRowGap = [Math]::Max(0,$slots[1].Top - ($slots[0].Top+$slots[0].Height))
    $script:ManageDragRow = $SourceRow
    $script:ManageDragOriginalColor = $SourceRow.BackColor
    $script:ManageDragGhost = $null
    $script:ManageDragGhostImage = $null
    $script:ManageDragCanvas = $null
    $script:ManageDragVisualActive = $false
    $script:ManageDragCaptureCount = 0
    $script:ManageDragCaptureErrorClass = ''
    $script:ManageDragNeighborVisuals = @{}
    $script:ManageDragNeighborImages = @()
    $script:ManageDragNeighborCaptureCount = 0
    $script:ManageDragRetargetPending = $false
    $script:ManageDragQueuedDecision = $null
    $script:ManageDragRetargetCount = 0
    $script:ManageDragSupersededCount = 0
    $script:ManageDragNeighborMoves = 0

    $grab = $SourceRow.PointToClient([System.Windows.Forms.Control]::MousePosition)
    $script:ManageDragGrabY = [Math]::Max(0,[Math]::Min($SourceRow.Height-1,$grab.Y))

    # LBS-172: DrawToBitmap captures the complete row once, including the
    # independently painted pencil, eye, grip and text labels. Only a single
    # image HWND follows the mouse; the real source row/handlers stay parked.
    # Keep the source visible until OLE DoDragDrop has started.
    $bitmap = $null
    $ghost = $null
    try {
        $bitmap = New-ManageDragRowRaster -Row $SourceRow
        $ghost = New-Object System.Windows.Forms.PictureBox
        $ghost.Name = 'ManageDragGhost'
        $ghost.Location = $SourceRow.Location
        $ghost.Size = $SourceRow.Size
        $ghost.Image = $bitmap
        $ghost.SizeMode = [System.Windows.Forms.PictureBoxSizeMode]::Normal
        $ghost.BackColor = $SourceRow.BackColor
        $ghost.Enabled = $false # Let OLE hit testing reach the drop-enabled content.
        $ghost.Visible = $false
        # Detached state: the real painter is the shared buffered canvas.
        $script:ManageDragGhost = $ghost
        $script:ManageDragGhostImage = $bitmap
        $script:ManageDragCaptureCount = 1

        # One bitmap presentation per neighbor. Actual child HWNDs are only
        # parked during the active drag; the underlying rows stay intact.
        foreach ($slot in $slots) {
            if ($slot.Guid -eq $script:ManageActiveDragGuid) { continue }
            $neighborBitmap = New-ManageDragRowRaster -Row $slot.Row
            $script:ManageDragNeighborImages += $neighborBitmap
            $picture = New-Object System.Windows.Forms.PictureBox
            $script:ManageDragNeighborVisuals[$slot.Guid] = $picture
            $picture.Name = 'ManageDragNeighbor'
            $picture.Tag = $slot.Guid
            $picture.Location = $slot.Row.Location
            $picture.Size = $slot.Row.Size
            $picture.Image = $neighborBitmap
            $picture.SizeMode = [System.Windows.Forms.PictureBoxSizeMode]::Normal
            $picture.BackColor = $slot.Row.BackColor
            $picture.Enabled = $false
            $picture.Visible = $false
            $script:ManageDragNeighborCaptureCount++
        }

        Initialize-ManageDragBufferedCanvas
        $canvas = New-Object LenovoDragBufferedCanvas
        $canvas.Name = 'ManageDragCanvas'
        $canvas.BackColor = $content.BackColor
        $canvas.Location = [Drawing.Point]::Empty
        $canvas.Size = $content.ClientSize
        $canvas.Dock = [System.Windows.Forms.DockStyle]::Fill
        $canvas.Ghost = $ghost
        foreach ($picture in @($script:ManageDragNeighborVisuals.Values)) {
            $canvas.AddNeighbor($picture)
        }
        $canvas.Visible = $false
        $content.Controls.Add($canvas)
        $script:ManageDragCanvas = $canvas
    }
    catch {
        # A failing optional WinForms snapshot must never abort a reorder.
        # Fall back to the existing live-row movement and retain diagnostic
        # evidence; do not suppress the source drag or invent a success.
        $script:ManageDragCaptureErrorClass = $_.Exception.GetType().FullName
        # All-or-nothing setup. A failed visual capture leaves the original
        # safe live-row drag behavior available, never a partial raster layer.
        if ($script:ManageDragCanvas) {
            if ($script:ManageDragCanvas.Parent) {
                $script:ManageDragCanvas.Parent.Controls.Remove($script:ManageDragCanvas)
            }
            $script:ManageDragCanvas.Dispose()
            $script:ManageDragCanvas = $null
        }
        elseif ($canvas) {
            if ($canvas.Parent) { $canvas.Parent.Controls.Remove($canvas) }
            $canvas.Dispose()
        }
        if ($script:ManageDragNeighborVisuals -is [System.Collections.IDictionary]) {
            foreach ($picture in @($script:ManageDragNeighborVisuals.Values)) {
                if ($picture -and -not $picture.IsDisposed) {
                    if ($picture.Parent) { $picture.Parent.Controls.Remove($picture) }
                    $picture.Image = $null
                    $picture.Dispose()
                }
            }
        }
        foreach ($neighborBitmap in @($script:ManageDragNeighborImages)) {
            if ($neighborBitmap) { $neighborBitmap.Dispose() }
        }
        $script:ManageDragNeighborVisuals = $null
        $script:ManageDragNeighborImages = $null
        $script:ManageDragNeighborCaptureCount = 0
        if ($ghost) {
            if ($ghost.Parent) { $ghost.Parent.Controls.Remove($ghost) }
            $ghost.Image = $null
            $ghost.Dispose()
        }
        if ($bitmap) { $bitmap.Dispose() }
        $script:ManageDragGhost = $null
        $script:ManageDragGhostImage = $null
    }

    $shadow = New-Object System.Windows.Forms.Panel
    $shadow.Name = 'ManageDragShadow'
    # A thin trailing edge avoids the old full-height opaque dark rectangle.
    $shadow.Size = [Drawing.Size]::new([Math]::Max(1,$SourceRow.Width-8),[Math]::Max(3,[int][Math]::Round($SourceRow.Height*0.08)))
    $shadow.BackColor = [Drawing.Color]::FromArgb(12,12,16)
    $shadow.Enabled = $false
    $shadow.Visible = $false
    if (-not $script:ManageDragCanvas) { $content.Controls.Add($shadow) }
    $script:ManageDragShadow = $shadow
    if ($script:ManageDragCanvas) { $script:ManageDragCanvas.Shadow = $shadow }
    $placeholder = New-Object System.Windows.Forms.Panel
    $placeholder.Name = 'ManageDragPlaceholder'
    $placeholder.Size = $SourceRow.Size
    $placeholder.BackColor = [Drawing.Color]::FromArgb(34,36,41)
    $placeholder.Enabled = $false
    $placeholder.Visible = $false
    if (-not $script:ManageDragCanvas) { $placeholder.Add_Paint({
        param($sender,$eventArgs)
        $pen = New-Object Drawing.Pen([Drawing.Color]::FromArgb(83,88,98),1.0)
        $pen.DashStyle = [Drawing.Drawing2D.DashStyle]::Dash
        try { $eventArgs.Graphics.DrawRectangle($pen,1,1,[Math]::Max(1,$sender.Width-3),[Math]::Max(1,$sender.Height-3)) }
        finally { $pen.Dispose() }
    }) }
    if (-not $script:ManageDragCanvas) {
        $content.Controls.Add($placeholder)
        $placeholder.SendToBack()
        $shadow.BringToFront()
    }
    $script:ManageDragPlaceholder = $placeholder
    if ($script:ManageDragCanvas) {
        $script:ManageDragCanvas.Placeholder = $placeholder
    }
    elseif ($script:ManageDragGhost) {
        $script:ManageDragGhost.BringToFront()
    }
    else {
        $SourceRow.BringToFront()
        $SourceRow.BackColor = [Drawing.Color]::FromArgb(48,48,54)
        $SourceRow.Invalidate($true)
        $shadow.Visible = $true
    }

    $script:ManageDragTargets = @{}
    $script:ManageDragStarts = @{}
    $timer = New-Object System.Windows.Forms.Timer
    $timer.Interval = 16
    $timer.Add_Tick({ Advance-ManageDragReflow })
    $script:ManageDragTimer = $timer
    Set-ManageDragReflowTargets -Decision $null
    # Initial mapping is not a pointer-target change.
    $script:ManageDragRetargetCount = 0
    Set-ManageDragFloatLocation -ScreenPoint ([System.Windows.Forms.Control]::MousePosition)
}

function Set-ManageDragFloatLocation {
    param([Drawing.Point]$ScreenPoint,[switch]$ActivateVisual)
    if (-not $script:ManageDragRow -or $script:ManageDragRow.IsDisposed -or
        -not $script:ManageDragContent -or $script:ManageDragContent.IsDisposed) { return }
    $point = $script:ManageDragContent.PointToClient($ScreenPoint)
    $y = [int]($point.Y - $script:ManageDragGrabY)
    if ($script:ManageDragGhost -and -not $script:ManageDragGhost.IsDisposed) {
        if ($ActivateVisual -and -not $script:ManageDragVisualActive) {
            # The OLE drag is now active: park the real nested HWND hierarchy
            # and reveal only the cached single-surface visual. A visible
            # dashed placeholder occupies the original slot even on no-op
            # and invalid destinations, avoiding a transient black hole.
            $script:ManageDragVisualActive = $true
            $script:ManageDragRow.Visible = $false
            if ($script:ManageDragNeighborVisuals -is [System.Collections.IDictionary]) {
                foreach ($slot in @($script:ManageDragLayout)) {
                    if ($slot.Guid -eq $script:ManageActiveDragGuid -or $slot.Row.IsDisposed) { continue }
                    $picture = $script:ManageDragNeighborVisuals[$slot.Guid]
                    if ($picture -and -not $picture.IsDisposed) {
                        $slot.Row.Visible = $false
                        $picture.Visible = $true
                    }
                }
            }
            if ($script:ManageDragPlaceholder -and -not $script:ManageDragPlaceholder.IsDisposed) {
                $script:ManageDragPlaceholder.Visible = $true
            }
            if ($script:ManageDragShadow -and -not $script:ManageDragShadow.IsDisposed) {
                $script:ManageDragShadow.Visible = $true
            }
            $script:ManageDragGhost.Visible = $true
            if ($script:ManageDragCanvas) {
                $script:ManageDragCanvas.Visible = $true
                $script:ManageDragCanvas.BringToFront()
            }
            else { $script:ManageDragGhost.BringToFront() }
        }
        if ($script:ManageDragGhost.Top -ne $y) { $script:ManageDragGhost.Top = $y }
    }
    elseif ($script:ManageDragRow.Top -ne $y) {
        # Read-only bitmap capture failed: retain the original drag behavior.
        $script:ManageDragRow.Top = $y
    }
    if ($script:ManageDragShadow -and -not $script:ManageDragShadow.IsDisposed) {
        $left = $script:ManageDragRow.Left + 4
        $shadowY = $y + $script:ManageDragRow.Height - [int][Math]::Floor($script:ManageDragShadow.Height/2.0)
        if ($script:ManageDragShadow.Left -ne $left -or $script:ManageDragShadow.Top -ne $shadowY) {
            $script:ManageDragShadow.Location = [Drawing.Point]::new($left,$shadowY)
        }
    }
    # The WinForms paint queue coalesces this into one buffered raster frame.
    if ($script:ManageDragCanvas -and $script:ManageDragVisualActive) {
        $script:ManageDragCanvas.Invalidate()
    }
}

function Set-ManageDragReflowTargets {
    param($Decision)
    if (-not $script:ManageDragLayout) { return }
    $slots = @($script:ManageDragLayout)
    $moved = ([string]$script:ManageActiveDragGuid).ToLowerInvariant()
    $sequence = New-Object System.Collections.ArrayList
    $byGuid = @{}
    foreach ($slot in $slots) {
        $byGuid[$slot.Guid] = $slot
        if ($slot.Guid -ne $moved) { [void]$sequence.Add($slot.Guid) }
    }
    if ($Decision) {
        $index = [Math]::Max(0,[Math]::Min($sequence.Count,[int]$Decision.InsertIndex))
        $sequence.Insert($index,$moved)
    }
    else {
        $original = [array]::IndexOf(@($slots | ForEach-Object { $_.Guid }),$moved)
        $sequence.Insert([Math]::Max(0,$original),$moved)
    }
    $targets = @{}
    $y = [int]$slots[0].Top
    foreach ($guid in $sequence) {
        $slot = $byGuid[$guid]
        $targets[$guid] = $y
        $y += $slot.Height + $script:ManageDragRowGap
    }
    $script:ManageDragStarts = @{}
    $needsMotion = $false
    foreach ($slot in $slots) {
        if ($slot.Guid -ne $moved -and -not $slot.Row.IsDisposed) {
            # The raster, not the parked native row, owns the visible position.
            # On a mid-flight reversal, start from the actual picture position
            # instead of snapping to the original hidden HWND's static slot.
            $surface = $slot.Row
            if ($script:ManageDragNeighborVisuals -is [System.Collections.IDictionary]) {
                $picture = $script:ManageDragNeighborVisuals[$slot.Guid]
                if ($picture -and -not $picture.IsDisposed) { $surface = $picture }
            }
            $script:ManageDragStarts[$slot.Guid] = [int]$surface.Top
            if ([int]$surface.Top -ne [int]$targets[$slot.Guid]) { $needsMotion = $true }
        }
    }
    $script:ManageDragTargets = $targets
    $script:ManageDragRetargetCount++
    if ($script:ManageDragPlaceholder -and -not $script:ManageDragPlaceholder.IsDisposed) {
        $script:ManageDragPlaceholder.Top = [int]$targets[$moved]
        # Once the source is parked, keep its destination represented even
        # if the pointer temporarily produces a no-op or invalid candidate.
        $script:ManageDragPlaceholder.Visible = ([bool]$script:ManageDragVisualActive -or $null -ne $Decision)
    }
    if ($script:ManageDragCanvas -and $script:ManageDragVisualActive) { $script:ManageDragCanvas.Invalidate() }
    $script:ManageDragAnimationStartUtc = [datetime]::UtcNow
    if ($script:ManageDragTimer) {
        if ($needsMotion) { $script:ManageDragTimer.Start() }
        else { $script:ManageDragTimer.Stop() }
    }
}

function Advance-ManageDragReflow {
    param([double]$Progress = -1)
    if (-not $script:ManageDragLayout -or -not $script:ManageDragContent -or $script:ManageDragContent.IsDisposed) { return }
    if ($script:ManageDragRetargetPending) {
        # Apply the *last* decision once per 16ms UI timer frame, not every
        # DragOver message. This bounds raster moves on rapid reversals.
        $decision = $script:ManageDragQueuedDecision
        $script:ManageDragRetargetPending = $false
        $script:ManageDragQueuedDecision = $null
        Set-ManageDragReflowTargets -Decision $decision
    }
    # LBS-172 V7 A/B: keep the 16ms timer only as a DragOver target
    # coalescing boundary. With cached row pictures, place neighbors at
    # their exact new slots in one callback instead of creating 150ms of
    # intermediate native PictureBox window moves. The moving source ghost
    # and immutable drop-hit slots are unchanged. If capture failed, use
    # the previous eased live-row fallback rather than altering semantics.
    $instantRasterReflow = ($script:ManageDragNeighborVisuals -is [System.Collections.IDictionary] -and
                            $script:ManageDragGhost -and -not $script:ManageDragGhost.IsDisposed)
    $t = if ($instantRasterReflow) { 1.0 }
         elseif ($Progress -ge 0) { [Math]::Min(1.0,[Math]::Max(0.0,$Progress)) }
         else { [Math]::Min(1.0,([datetime]::UtcNow-$script:ManageDragAnimationStartUtc).TotalMilliseconds/150.0) }
    $ease = 1.0 - [Math]::Pow(1.0-$t,3.0)
    $script:ManageDragContent.SuspendLayout()
    try {
        foreach ($slot in @($script:ManageDragLayout)) {
            if ($slot.Guid -eq $script:ManageActiveDragGuid -or $slot.Row.IsDisposed) { continue }
            $start = [int]$script:ManageDragStarts[$slot.Guid]
            $target = [int]$script:ManageDragTargets[$slot.Guid]
            $top = [int][Math]::Round($start + (($target-$start)*$ease))
            # Move exactly one presentation surface per frame. With a cached
            # raster, the real multi-child row must remain at its immutable
            # slot and never generate native HWND move/invalidation traffic.
            # If capture failed, retain the original live-row fallback.
            $surface = $slot.Row
            if ($script:ManageDragNeighborVisuals -is [System.Collections.IDictionary]) {
                $picture = $script:ManageDragNeighborVisuals[$slot.Guid]
                if ($picture -and -not $picture.IsDisposed) { $surface = $picture }
            }
            if ($surface.Top -ne $top) {
                $surface.Top = $top
                $script:ManageDragNeighborMoves++
            }
        }
    }
    finally { $script:ManageDragContent.ResumeLayout($false) }
    if ($script:ManageDragCanvas -and $script:ManageDragVisualActive) { $script:ManageDragCanvas.Invalidate() }
    if ($t -ge 1.0 -and $script:ManageDragTimer) { $script:ManageDragTimer.Stop() }
}

function Stop-ManageDragReflow {
    param([switch]$KeepPositions)
    $content = $script:ManageDragContent
    $hadSession = [bool]$script:ManageDragLayout
    if ($script:ManageDragTimer) {
        $script:ManageDragTimer.Stop()
        $script:ManageDragTimer.Dispose()
        $script:ManageDragTimer = $null
    }
    if ($content -and -not $content.IsDisposed) { $content.SuspendLayout() }
    try {
        if ($script:ManageDragLayout) {
            $moved = ([string]$script:ManageActiveDragGuid).ToLowerInvariant()
            foreach ($slot in @($script:ManageDragLayout)) {
                if ($slot.Row.IsDisposed) { continue }
                $destination = [int]$slot.Top
                if ($KeepPositions -and $script:ManageDragTargets -and
                    $script:ManageDragTargets.ContainsKey($slot.Guid)) {
                    $destination = [int]$script:ManageDragTargets[$slot.Guid]
                }
                if ($slot.Guid -eq $moved) {
                    # Restore the source once, behind the cached ghost, before
                    # its original nested child HWNDs become visible again.
                    $slot.Row.Top = $destination
                }
                elseif ($script:ManageDragNeighborVisuals -is [System.Collections.IDictionary] -and
                        $script:ManageDragNeighborVisuals.ContainsKey($slot.Guid)) {
                    # Cached neighbors remained fixed through every timer
                    # frame. Make one final hidden HWND handoff at the exact
                    # committed/invalid destination before restoring visibility.
                    $slot.Row.Top = $destination
                }
                elseif (-not $KeepPositions) {
                    # Existing live-row fallback: restore after cancel only.
                    $slot.Row.Top = $destination
                }
            }
        }
        if ($script:ManageDragRow -and -not $script:ManageDragRow.IsDisposed) {
            $script:ManageDragRow.BackColor = $script:ManageDragOriginalColor
            if ($script:ManageDragGhost -and -not $script:ManageDragGhost.IsDisposed) {
                $script:ManageDragRow.Visible = $true
                # One synchronous final paint under the picture, not
                # separate pencil/eye/reorder repaints on each drag frame.
                $script:ManageDragRow.Refresh()
            }
            else { $script:ManageDragRow.Invalidate($true) }
        }
        # Restore native rows at the final slot and synchronously paint them
        # under the cached pictures, then dispose every transient surface.
        if ($script:ManageDragVisualActive -and $script:ManageDragNeighborVisuals) {
            foreach ($slot in @($script:ManageDragLayout)) {
                if ($slot.Guid -eq $script:ManageActiveDragGuid -or $slot.Row.IsDisposed) { continue }
                $slot.Row.Visible = $true
                $slot.Row.Refresh()
            }
        }
        # Remove the single buffered native HWND before releasing any cached
        # bitmap; detached PictureBoxes and panels never owned child HWNDs.
        if ($script:ManageDragCanvas) {
            if ($script:ManageDragCanvas.Parent) {
                $script:ManageDragCanvas.Parent.Controls.Remove($script:ManageDragCanvas)
            }
            $script:ManageDragCanvas.Dispose()
            $script:ManageDragCanvas = $null
        }
        if ($script:ManageDragNeighborVisuals -is [System.Collections.IDictionary]) {
            foreach ($picture in @($script:ManageDragNeighborVisuals.Values)) {
                if ($picture -and -not $picture.IsDisposed) {
                    if ($picture.Parent) { $picture.Parent.Controls.Remove($picture) }
                    $picture.Image = $null
                    $picture.Dispose()
                }
            }
        }
        foreach ($neighborBitmap in @($script:ManageDragNeighborImages)) {
            if ($neighborBitmap) { $neighborBitmap.Dispose() }
        }
        foreach ($visual in @($script:ManageDragGhost,$script:ManageDragShadow,$script:ManageDragPlaceholder)) {
            if ($visual -and -not $visual.IsDisposed) {
                if ($visual.Parent) { $visual.Parent.Controls.Remove($visual) }
                if ($visual -is [System.Windows.Forms.PictureBox]) { $visual.Image = $null }
                $visual.Dispose()
            }
        }
        if ($script:ManageDragGhostImage) { $script:ManageDragGhostImage.Dispose() }
    }
    finally {
        if ($content -and -not $content.IsDisposed) { $content.ResumeLayout($false) }
    }

    # One bounded, privacy-preserving diagnostic per completed drag, rather
    # than per mouse movement; no GUID, alias text or target is recorded.
    if ($hadSession -and $script:RuntimeDiagnosticsAvailable) {
        Write-RuntimeDiagnosticEvent -Event 'MANAGE_DRAG_VISUAL' -Stage 'ui' -Success $true -Data (New-RuntimeDiagnosticData @{
            snapshotCaptures = [int]$script:ManageDragCaptureCount
            neighborRasterCaptures = [int]$script:ManageDragNeighborCaptureCount
            fallbackClass = [string]$script:ManageDragCaptureErrorClass
            retargetsApplied = [int]$script:ManageDragRetargetCount
            retargetsSuperseded = [int]$script:ManageDragSupersededCount
            neighborPanelMoves = [int]$script:ManageDragNeighborMoves
            keptPreviewPositions = [bool]$KeepPositions
        })
    }
    $script:ManageDragPlaceholder = $null
    $script:ManageDragShadow = $null
    $script:ManageDragGhost = $null
    $script:ManageDragGhostImage = $null
    $script:ManageDragCanvas = $null
    $script:ManageDragNeighborVisuals = $null
    $script:ManageDragNeighborImages = $null
    $script:ManageDragNeighborCaptureCount = 0
    $script:ManageDragVisualActive = $false
    $script:ManageDragLayout = $null
    $script:ManageDragContent = $null
    $script:ManageDragRow = $null
    $script:ManageDragTargets = $null
    $script:ManageDragStarts = $null
    $script:ManageDragOriginalColor = $null
    $script:ManageDragRowGap = 0
    $script:ManageDragGrabY = 0
    $script:ManageDragRetargetPending = $false
    $script:ManageDragQueuedDecision = $null
    $script:ManageDragCaptureCount = 0
    $script:ManageDragCaptureErrorClass = ''
    $script:ManageDragRetargetCount = 0
    $script:ManageDragSupersededCount = 0
    $script:ManageDragNeighborMoves = 0
}

function Set-ManageDropPreview {
    param($Decision)
    $prior = $script:ManageDropPreview
    if ($prior -and $Decision -and $prior.TargetGuid -eq $Decision.TargetGuid -and $prior.After -eq $Decision.After) { return }
    if (-not $prior -and -not $Decision) { return }
    $script:ManageDropPreview = $Decision
    if ($script:ManageDragLayout) {
        if ($script:ManageDragRetargetPending) { $script:ManageDragSupersededCount++ }
        $script:ManageDragQueuedDecision = $Decision
        $script:ManageDragRetargetPending = $true
        if ($script:ManageDragTimer) { $script:ManageDragTimer.Start() }
        return
    }
    if (-not $script:Popup -or $script:Popup.IsDisposed) { return }
    foreach ($row in @($script:Popup.Controls.Find('BootRow',$true))) {
        if (($prior -and [string]$row.Tag -eq $prior.TargetGuid) -or
            ($Decision -and [string]$row.Tag -eq $Decision.TargetGuid)) { $row.Invalidate() }
    }
}
function Reset-ManageDragPreview {
    param([switch]$KeepPositions)
    Stop-ManageDragReflow -KeepPositions:$KeepPositions
    Set-ManageDropPreview -Decision $null
    $script:ManageActiveDragGuid = $null
    $script:ManageDragGuid = $null
    if ($script:Popup -and -not $script:Popup.IsDisposed) {
        foreach ($row in @($script:Popup.Controls.Find('BootRow',$true))) { $row.Invalidate() }
    }
    # Apply a real firmware/label change once DoDragDrop has released its rows.
    if ($script:PopupRowsRefreshPending -or $script:PopupRowsViewportPending) {
        Update-PopupRows -Reason 'drag-ended'
    }
}
# Lightweight row-painted cue: no extra WinForms controls intercept pointer events.
function Paint-ManageDropCue {
    param($Row,$Graphics)
    if (-not $script:IsManageEntriesMode) { return }
    $guid = ([string]$Row.Tag).ToLowerInvariant()
    if ($script:ManageActiveDragGuid -and $guid -eq $script:ManageActiveDragGuid) {
        $pen = New-Object Drawing.Pen([Drawing.Color]::FromArgb(155,155,155),1.0)
        try { $Graphics.DrawRectangle($pen,1,1,[Math]::Max(1,$Row.Width-3),[Math]::Max(1,$Row.Height-3)) }
        finally { $pen.Dispose() }
    }
    if ($script:ManageDragLayout) { return } # Full-height gap replaces the old red line.
    $cue = $script:ManageDropPreview
    if (-not $cue -or $cue.TargetGuid -ne $guid) { return }
    $thickness = [Math]::Max(3,[int][Math]::Round($Row.Height/20.0))
    $y = if ($cue.After) { $Row.Height-$thickness } else { 0 }
    $brush = New-Object Drawing.SolidBrush($script:ColorAccent)
    try {
        $Graphics.FillRectangle($brush,0,$y,$Row.Width,$thickness)
        $Graphics.FillRectangle($brush,0,[Math]::Max(0,$y-$thickness),[Math]::Max(6,$thickness*2),[Math]::Min($Row.Height,$thickness*3))
    }
    finally { $brush.Dispose() }
}

# Wheel messages can arrive at a row, list, or the form when another control
# owns keyboard focus. Mark native handled events to avoid parent double-scroll.
function Invoke-BootEntryWheelScroll {
    param($ListPanel,[Windows.Forms.MouseEventArgs]$EventArgs)
    if (-not $ListPanel -or $ListPanel.IsDisposed -or -not $EventArgs -or $EventArgs.Delta -eq 0) { return }
    if ($EventArgs -is [Windows.Forms.HandledMouseEventArgs] -and $EventArgs.Handled) { return }
    $bar = $ListPanel.Controls['EntryScroll']
    if (-not $bar -or -not $bar.Visible) { return }
    $direction = if ($EventArgs.Delta -gt 0) { -1 } else { 1 }
    $bar.Value = $bar.Value + ($direction * $bar.SmallChange)
    if ($EventArgs -is [Windows.Forms.HandledMouseEventArgs]) { $EventArgs.Handled = $true }
}

function New-BootEntryInteractionHandlers {
    $clickHandler = {
        param($sender, $eventArgs)
        if ($script:IsManageEntriesMode) {
            $capabilities = Get-CurrentSystemFunctionsCapabilities
            if (-not $capabilities.CanManageEntries) { return }
        }
        # BootNext controller owns both Ready and cold-start Checking admission.
        # Do not silently discard the first click before pending feedback.
        $guid = [string]$sender.Tag
        if (-not $guid) {
            $row = Get-BootRowFromControl $sender
            if ($row) { $guid = [string]$row.Tag }
        }
        if (-not $guid) { return }

        if ($script:IsManageEntriesMode) {
            if (([datetime]::UtcNow - $script:ManageLastDragUtc).TotalMilliseconds -lt 350) { return }
            $hadAlias = [bool]$script:ManageAliasEditGuid
            Invoke-ManageRowVisibility -Guid $guid
            if ($hadAlias -and -not $script:ManageAliasEditGuid) { Restore-ManageRowFocus -Guid $guid -KeyboardCue:$false }
            return
        }

        Invoke-NormalBootTargetSelection -Guid $guid
    }

    $enterHandler = { param($sender,$eventArgs) Set-RowHoverState $sender $true }
    $leaveHandler = { param($sender,$eventArgs) Set-RowHoverState $sender $false }
    $wheelHandler = {
        param($sender, $eventArgs)
        $panel = if ($script:Popup -and -not $script:Popup.IsDisposed) {
            $script:Popup.Controls.Find('EntryList',$true) | Select-Object -First 1
        } else { $null }
        Invoke-BootEntryWheelScroll -ListPanel $panel -EventArgs $eventArgs
    }
    $mouseDownHandler = {
        param($sender, $eventArgs)
        if ($eventArgs.Button -ne [System.Windows.Forms.MouseButtons]::Left) { return }
        if ($script:IsManageEntriesMode -and (-not (Get-CurrentSystemFunctionsCapabilities).CanManageEntries -or $script:ManageActiveDragGuid)) { return }
        # Focus transfer is presentation only; the existing Click owner still dispatches exactly once.
        $row = Get-BootRowFromControl $sender
        if ($row -and -not $script:ManageAliasEditGuid) { Set-LenovoPointerFocus -Control $row }
        if (-not $script:IsManageEntriesMode) { return }
        $guid = [string]$sender.Tag
        if (-not $guid) {
            $row = Get-BootRowFromControl $sender
            if ($row) { $guid = [string]$row.Tag }
        }
        $script:ManageDragGuid = $guid
        $script:ManageDragStartX = $eventArgs.X
        $script:ManageDragStartY = $eventArgs.Y
    }
    $mouseMoveHandler = {
        param($sender, $eventArgs)
        if (-not $script:IsManageEntriesMode -or -not $script:ManageDragGuid) { return }
        if ($eventArgs.Button -ne [System.Windows.Forms.MouseButtons]::Left) { return }
        $dx = [Math]::Abs($eventArgs.X - $script:ManageDragStartX)
        $dy = [Math]::Abs($eventArgs.Y - $script:ManageDragStartY)
        if ($dx -lt 5 -and $dy -lt 5) { return }
        $guid = $script:ManageDragGuid
        $script:ManageDragGuid = $null
        $script:ManageLastDragUtc = [datetime]::UtcNow
        $script:ManageActiveDragGuid = ([string]$guid).ToLowerInvariant()
        if ($null -ne $script:ManageUndoHistory) { Update-ManageUndoButtonState }
        # LBS-221: close action help before capturing the row or entering OLE drag.
        try { Hide-DarkActionTooltip } catch { }
        $sourceRow = Get-BootRowFromControl $sender
        if ($sourceRow -and $sourceRow.PSObject.Properties['ManageSpaceArmed']) { $sourceRow.ManageSpaceArmed = $false }
        if ($sourceRow -and $sourceRow.PSObject.Methods['SetManageEditCue']) { $sourceRow.SetManageEditCue($false,$false,$false) }
        if ($sourceRow) { Start-ManageDragReflow -SourceRow $sourceRow }
        try { [void]$sender.DoDragDrop($guid, [System.Windows.Forms.DragDropEffects]::Move) }
        catch { }
        finally {
            Reset-ManageDragPreview
            if ($null -ne $script:ManageUndoHistory) { Update-ManageUndoButtonState }
        }
    }
    $dragOverHandler = {
        param($sender,$eventArgs)
        $eventArgs.Effect = [System.Windows.Forms.DragDropEffects]::None
        if (-not $script:IsManageEntriesMode -or -not $script:ManageActiveDragGuid -or
            -not $eventArgs.Data.GetDataPresent([string])) { Set-ManageDropPreview -Decision $null; return }
        $guid = ([string]$eventArgs.Data.GetData([string])).ToLowerInvariant()
        if ($guid -ne $script:ManageActiveDragGuid) { Set-ManageDropPreview -Decision $null; return }
        $decision = Get-ManageDropDecision -Control $sender -ScreenPoint ([Drawing.Point]::new($eventArgs.X,$eventArgs.Y)) -MovedGuid $guid
        Set-ManageDropPreview -Decision $decision
        if ($script:ManageDragLayout) { Set-ManageDragFloatLocation -ScreenPoint ([Drawing.Point]::new($eventArgs.X,$eventArgs.Y)) -ActivateVisual }
        if ($decision) { $eventArgs.Effect = [System.Windows.Forms.DragDropEffects]::Move }
    }
    $dragEnterHandler = $dragOverHandler
    $dragLeaveHandler = {
        param($sender,$eventArgs)
        if (-not $script:Popup -or $script:Popup.IsDisposed) { Reset-ManageDragPreview; return }
        $matches = @($script:Popup.Controls.Find('EntryList',$true))
        if ($matches.Count -eq 0) { Set-ManageDropPreview -Decision $null; return }
        $point = $matches[0].PointToClient([System.Windows.Forms.Control]::MousePosition)
        if (-not $matches[0].ClientRectangle.Contains($point)) { Set-ManageDropPreview -Decision $null }
    }
    $dragDropHandler = {
        param($sender,$eventArgs)
        if (-not $script:IsManageEntriesMode -or -not $script:ManageActiveDragGuid -or
            -not $eventArgs.Data.GetDataPresent([string])) { Reset-ManageDragPreview; return }
        $guid = ([string]$eventArgs.Data.GetData([string])).ToLowerInvariant()
        if ($guid -ne $script:ManageActiveDragGuid) { Reset-ManageDragPreview; return }
        $decision = Get-ManageDropDecision -Control $sender -ScreenPoint ([Drawing.Point]::new($eventArgs.X,$eventArgs.Y)) -MovedGuid $guid
        if (-not $decision) { Reset-ManageDragPreview; return }
        $movedGuid = $decision.MovedGuid
        $targetRow = $null
        if ($script:ManageDragLayout) {
            $targetSlot = $script:ManageDragLayout | Where-Object { $_.Guid -eq $decision.TargetGuid } | Select-Object -First 1
            if ($targetSlot) { $targetRow = $targetSlot.Row }
        }
        else {
            $targetRow = Get-BootRowFromControl $sender
        }
        if (-not $targetRow -or $targetRow.IsDisposed -or ([string]$targetRow.Tag).ToLowerInvariant() -ne $decision.TargetGuid) {
            Reset-ManageDragPreview
            return
        }
        # A drop can arrive before the next 16ms timer tick. Flush the
        # exact committed decision and place every existing row at the final
        # preview slot before removing the ghost; no obsolete-order flash.
        Set-ManageDropPreview -Decision $decision
        if ($script:ManageDragLayout) { Advance-ManageDragReflow -Progress 1.0 }
        $after = $decision.After
        Move-ManageEntry -MovedGuid $movedGuid -TargetGuid ([string]$targetRow.Tag) -After:$after
        # The rows already occupy their preview positions; do not briefly snap
        # them back to the obsolete order before the committed render.
        Reset-ManageDragPreview -KeepPositions
        $script:ManageLastDragUtc = [datetime]::UtcNow
        $script:LastStatusText = Get-LocalizedString -Key 'Manage.OrderChanged'
        Update-PopupRows
        # A committed pointer drop transfers the keyboard anchor to the
        # moved logical row, not to the destination or an old focused row.
        if ($script:Popup -and $script:Popup.ContainsFocus -and -not $script:ManageAliasEditGuid) {
            Restore-ManageRowFocus -Guid $movedGuid -KeyboardCue:$false
        }
    }

    return [pscustomobject]@{
        Click = $clickHandler
        Enter = $enterHandler
        Leave = $leaveHandler
        Wheel = $wheelHandler
        MouseDown = $mouseDownHandler
        MouseMove = $mouseMoveHandler
        DragEnter = $dragEnterHandler
        DragOver = $dragOverHandler
        DragLeave = $dragLeaveHandler
        DragDrop = $dragDropHandler
    }
}

# LBS-224: a separate, nonselectable cue preserves the native EDIT's Text,
# caret and keyboard routing. The native cue banner was too dim on the dark
# field in the hosted WinForms feasibility probe; this sibling is hit-transparent.
function New-ManageAliasCue {
    param([System.Windows.Forms.TextBox]$Editor, [string]$CueText)
    $cue = $null
    try {
        if (-not ('LenovoAliasCueLabel' -as [type])) {
            Add-Type -ReferencedAssemblies @('System.Windows.Forms','System.Drawing') -TypeDefinition @'
using System;
using System.Windows.Forms;
public sealed class LenovoAliasCueLabel : Label {
    private TextBox editor;
    private System.Drawing.Font ownedCueFont;
    public LenovoAliasCueLabel() {
        SetStyle(ControlStyles.Selectable, false);
        TabStop = false;
        AccessibleRole = AccessibleRole.None;
        UseMnemonic = false;
        AutoSize = false;
    }
    public void SetCueFont(System.Drawing.Font source) {
        ownedCueFont = new System.Drawing.Font(source, System.Drawing.FontStyle.Italic);
        Font = ownedCueFont;
    }
    public void Bind(TextBox target) {
        Detach();
        editor = target;
        editor.TextChanged += SyncVisibility;
        editor.VisibleChanged += SyncVisibility;
        editor.Disposed += EditorDisposed;
        SyncVisibility(editor, EventArgs.Empty);
    }
    private void SyncVisibility(object sender, EventArgs e) {
        Visible = editor != null && !editor.IsDisposed && editor.Visible && editor.TextLength == 0;
    }
    private void EditorDisposed(object sender, EventArgs e) {
        Detach();
        if (!IsDisposed) Visible = false;
    }
    private void Detach() {
        if (editor == null) return;
        editor.TextChanged -= SyncVisibility;
        editor.VisibleChanged -= SyncVisibility;
        editor.Disposed -= EditorDisposed;
        editor = null;
    }
    protected override void Dispose(bool disposing) {
        if (disposing) Detach();
        try {
            base.Dispose(disposing);
        } finally {
            // Release only the font created by this cue, never the editor's
            // font or a replacement owned by the existing DPI layout path.
            if (disposing && ownedCueFont != null) {
                ownedCueFont.Dispose();
                ownedCueFont = null;
            }
        }
    }
    protected override void WndProc(ref Message m) {
        if (m.Msg == 0x0084) { m.Result = new IntPtr(-1); return; }
        base.WndProc(ref m);
    }
}
'@ -ErrorAction Stop
        }
        $cue = New-Object LenovoAliasCueLabel
        $cue.Name = 'AliasCueLabel'
        $cue.Text = $CueText
        $cue.SetCueFont($Editor.Font)
        $cue.BackColor = $Editor.BackColor
        $cue.ForeColor = [Drawing.Color]::FromArgb(143,166,191)
        # Reserve the native caret's left edge; retain design-scaled bounds.
        $cue.Location = [Drawing.Point]::new($Editor.Left + 4,$Editor.Top)
        $cue.Size = [Drawing.Size]::new([Math]::Max(1,$Editor.Width - 4),$Editor.Height)
        $cue.Bind($Editor)
        return $cue
    }
    catch {
        if ($cue) { $cue.Dispose() }
        Write-Verbose ('Alias cue unavailable; retaining the original-name hint: ' + $_.Exception.Message)
        return $null
    }
}

function Hide-ManageAliasFieldTooltip {
    param([System.Windows.Forms.Control]$Owner)
    if ($script:DarkActionTooltipOwner -eq $Owner) {
        try { Hide-DarkActionTooltip } catch { }
    }
}

function Show-ManageAliasLimitFeedback {
    param([System.Windows.Forms.TextBox]$Editor)
    $script:LastStatusText = Get-LocalizedString -Key 'Manage.AliasLimitExceeded' -Values @{ Limit = (Get-EntryAliasMaxLengthCore) }
    [void]$Editor.Focus()
    try { Show-DarkActionTooltip -Owner $Editor -Text $script:LastStatusText } catch { }
}

# Track only the initiating modality of the existing native editor buttons;
# never replace their native keyboard/click activation or TextBox focus.
function Connect-ManageAliasButtonModality {
    param([Windows.Forms.Button]$Button)
    $Button | Add-Member -NotePropertyName LenovoPointerPress -NotePropertyValue $false
    $Button.Add_MouseDown({ param($sender,$eventArgs) $sender.LenovoPointerPress = ($eventArgs.Button -eq [Windows.Forms.MouseButtons]::Left) })
    $Button.Add_MouseUp({ param($sender,$eventArgs) if (-not $sender.ClientRectangle.Contains($eventArgs.Location)) { $sender.LenovoPointerPress = $false } })
    $Button.Add_KeyDown({ $this.LenovoPointerPress = $false })
    $Button.Add_LostFocus({ $this.LenovoPointerPress = $false })
}

function Add-BootEntryAliasEditor {
    param(
        [Parameter(Mandatory=$true)]$Row,
        [Parameter(Mandatory=$true)]$Entry,
        [AllowNull()][string]$Alias
    )

    # v0.2.30: keep the expanded alias editor, but render it as a
    # flat edit line rather than a full focus rectangle. Only the
    # bottom rule turns Satin Silver while the TextBox has focus.
    $editorFrame = New-Object System.Windows.Forms.Panel
    $editorFrame.Name = 'AliasEditorFrame'
    $editorFrame.Location = New-Object Drawing.Point(58, 32)
    $editorFrame.Size = New-Object Drawing.Size(318, 27)
    $editorFrame.BackColor = [Drawing.Color]::FromArgb(24,24,24)

    $aliasEditor = New-Object System.Windows.Forms.TextBox
    $aliasEditor.Name = 'AliasEditor'
    $aliasEditor.Tag = $entry.Guid
    # Native typing/paste is limited; programmatic initialization preserves
    # an existing overlength alias until the user explicitly edits it.
    $aliasEditor.MaxLength = Get-EntryAliasMaxLengthCore
    $aliasEditor.Text = if ($alias) { [string]$alias } else { '' }
    $aliasEditor.Font = New-Object Drawing.Font('Segoe UI', 9.0, [Drawing.FontStyle]::Regular)
    $aliasEditor.ForeColor = $script:ColorPrimary
    $aliasEditor.BackColor = [Drawing.Color]::FromArgb(24,24,24)
    $aliasEditor.BorderStyle = [System.Windows.Forms.BorderStyle]::None
    $aliasEditor.Location = New-Object Drawing.Point(0, 2)
    $aliasEditor.Size = New-Object Drawing.Size(288, 21)
    $aliasEditor.AccessibleName = Get-LocalizedString -Key 'Manage.EditAliasAccessible'
    $aliasEditor.AccessibleDescription = Get-LocalizedString -Key 'Manage.AliasFieldHint'
    $aliasCue = New-ManageAliasCue -Editor $aliasEditor -CueText (Get-LocalizedString -Key 'Manage.AliasCue')

    $aliasUnderline = New-Object System.Windows.Forms.Panel
    $aliasUnderline.Name = 'AliasEditorUnderline'
    $aliasUnderline.Location = New-Object Drawing.Point(0, 25)
    $aliasUnderline.Size = New-Object Drawing.Size(318, 1)
    $aliasUnderline.BackColor = if ([Windows.Forms.SystemInformation]::HighContrast) { [Drawing.SystemColors]::ControlDark } else { [Drawing.Color]::FromArgb(72,72,72) }
    $editorFrame.Controls.Add($aliasUnderline)
    $aliasUnderline.Add_Paint({
        param($sender,$eventArgs)
        $edit=$sender.Parent.Controls['AliasEditor']
        if ($edit -and $edit.Focused -and -not [Windows.Forms.SystemInformation]::HighContrast -and -not [LenovoFocusInk]::KeyboardCueVisible($true)) {
            $brush=[Drawing.SolidBrush]::new([Drawing.Color]::FromArgb(72,72,72))
            try { $eventArgs.Graphics.FillRectangle($brush,$sender.ClientRectangle) } finally { $brush.Dispose() }
        }
    })
    # Keep the existing child geometry. The parent supplies the extra optical
    # thickness above its one-design-pixel rule while the native edit has focus.
    $editorFrame.Add_Paint({
        param($sender,$eventArgs)
        $edit=$sender.Controls['AliasEditor'];$line=$sender.Controls['AliasEditorUnderline']
        if($edit -and $line -and $edit.Focused -and $edit.Enabled -and [LenovoFocusInk]::KeyboardCueVisible($true) -and -not [Windows.Forms.SystemInformation]::HighContrast){
            $scale=[Math]::Max(1.0,$sender.Height/27.0)
            $extra=[Math]::Max(0,[int][Math]::Round(1.5*$scale)-$line.Height)
            if($extra -gt 0){
                $brush=[Drawing.SolidBrush]::new([LenovoFocusInk]::Ink([LenovoFocusRole]::Neutral))
                try{$eventArgs.Graphics.FillRectangle($brush,$line.Left,$line.Top-$extra,$line.Width,$extra)}finally{$brush.Dispose()}
            }
        }
    })


    $clearAlias = New-Object LenovoHoverGlyphButton
    $clearAlias.Name = 'AliasClearButton'
    $clearAlias.Text = '×'
    $clearAlias.Font = New-Object Drawing.Font('Segoe UI', 13.0, [Drawing.FontStyle]::Regular)
    $clearAlias.ForeColor = [Drawing.Color]::FromArgb(180,180,180)
    $clearAlias.BackColor = $aliasEditor.BackColor
    $clearAlias.AccessibleName = Get-LocalizedString -Key 'Manage.ClearAliasHint'
    $clearAlias.AccessibleDescription = $clearAlias.AccessibleName
    $clearAlias.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $clearAlias.FlatAppearance.BorderSize = 0
    $clearAlias.FlatAppearance.MouseOverBackColor = $aliasEditor.BackColor
    $clearAlias.FlatAppearance.MouseDownBackColor = $aliasEditor.BackColor
    $clearAlias.Location = New-Object Drawing.Point(292, 0)
    $clearAlias.Size = New-Object Drawing.Size(26, 23)
    $clearAlias.Cursor = [System.Windows.Forms.Cursors]::Hand
    $clearAlias.Visible = -not [string]::IsNullOrEmpty([string]$aliasEditor.Text)
    $clearAlias.Add_MouseEnter({
        param($sender,$eventArgs)
        if (-not $sender.Visible -or $script:ManageActiveDragGuid) { return }
        if ($sender.Enabled -and -not [Windows.Forms.SystemInformation]::HighContrast) { $sender.ForeColor = [LenovoInteractionPalette]::Hover }
        try { Show-DarkActionTooltip -Owner $sender -Text ([string]$sender.AccessibleName) } catch { }
    })
    $clearAlias.Add_MouseLeave({
        param($sender,$eventArgs)
        $sender.ForeColor = [Drawing.Color]::FromArgb(180,180,180)
        if ($script:DarkActionTooltipOwner -eq $sender) {
            try { Hide-DarkActionTooltip } catch { }
        }
    })
    # The button vanishes when the text is cleared or the editor closes.
    # Only dismiss its own hint; another control may already own the tooltip.
    $clearAlias.Add_VisibleChanged({
        param($sender,$eventArgs)
        if (-not $sender.Visible) {
            $sender.ForeColor = [Drawing.Color]::FromArgb(180,180,180)
            if ($script:DarkActionTooltipOwner -eq $sender) {
                try { Hide-DarkActionTooltip } catch { }
            }
        }
    })
    $clearAlias.Add_Disposed({
        param($sender,$eventArgs)
        if ($script:DarkActionTooltipOwner -eq $sender) {
            try { Hide-DarkActionTooltip } catch { }
        }
    })
    $clearAlias.Add_Click({
        if ($script:DarkActionTooltipOwner -eq $this) {
            try { Hide-DarkActionTooltip } catch { }
        }
        $editor = $this.Parent.Controls.Find('AliasEditor', $false) | Select-Object -First 1
        if ($editor) {
            $editor.Text = ''
            $editor.Focus()
        }
    })
    $editorFrame.Controls.Add($clearAlias)

    $aliasEditor.Add_MouseEnter({
        param($sender,$eventArgs)
        if (-not $sender.Visible -or $script:ManageActiveDragGuid) { return }
        try { Show-DarkActionTooltip -Owner $sender -Text ([string]$sender.AccessibleDescription) } catch { }
    })
    $aliasEditor.Add_MouseLeave({ param($sender,$eventArgs) Hide-ManageAliasFieldTooltip -Owner $sender })
    $aliasEditor.Add_MouseDown({ param($sender,$eventArgs) Hide-ManageAliasFieldTooltip -Owner $sender })
    $aliasEditor.Add_VisibleChanged({
        param($sender,$eventArgs)
        if (-not $sender.Visible) { Hide-ManageAliasFieldTooltip -Owner $sender }
    })
    $aliasEditor.Add_HandleDestroyed({ param($sender,$eventArgs) Hide-ManageAliasFieldTooltip -Owner $sender })
    $aliasEditor.Add_Disposed({ param($sender,$eventArgs) Hide-ManageAliasFieldTooltip -Owner $sender })
    $aliasEditor.Add_Enter({
        param($sender,$eventArgs)
        try {
            $line = $sender.Parent.Controls.Find('AliasEditorUnderline', $false) | Select-Object -First 1
            if ($line) { $line.BackColor = if ([Windows.Forms.SystemInformation]::HighContrast) { [Drawing.SystemColors]::Highlight } else { [LenovoFocusInk]::Ink([LenovoFocusRole]::Neutral) }; $sender.Parent.Invalidate() }
        } catch { }
    })
    $aliasEditor.Add_Leave({
        param($sender,$eventArgs)
        Hide-ManageAliasFieldTooltip -Owner $sender
        try {
            $line = $sender.Parent.Controls.Find('AliasEditorUnderline', $false) | Select-Object -First 1
            if ($line) { $line.BackColor = if ([Windows.Forms.SystemInformation]::HighContrast) { [Drawing.SystemColors]::ControlDark } else { [Drawing.Color]::FromArgb(72,72,72) }; $sender.Parent.Invalidate() }
        } catch { }
    })
    $aliasEditor.Add_TextChanged({
        param($sender,$eventArgs)
        Hide-ManageAliasFieldTooltip -Owner $sender
        try {
            $clear = $sender.Parent.Controls.Find('AliasClearButton', $false) | Select-Object -First 1
            if ($clear) { $clear.Visible = -not [string]::IsNullOrEmpty([string]$sender.Text) }
            Update-ManageSaveButtonState
        } catch { }
    })
    $aliasEditor.Add_KeyDown({
        param($sender,$eventArgs)
        Hide-ManageAliasFieldTooltip -Owner $sender
        if ($eventArgs.KeyCode -eq [System.Windows.Forms.Keys]::Enter) {
            $eventArgs.SuppressKeyPress = $true
            Stop-ManageRowAliasEdit -Guid ([string]$sender.Tag) -Editor $sender -Apply
        }
        elseif ($eventArgs.KeyCode -eq [System.Windows.Forms.Keys]::Escape) {
            $eventArgs.SuppressKeyPress = $true
            Stop-ManageRowAliasEdit -Guid ([string]$sender.Tag)
        }
    })
    $editorFrame.Controls.Add($aliasEditor)
    if ($aliasCue) {
        $editorFrame.Controls.Add($aliasCue)
        $aliasCue.BringToFront()
    }
    $row.Controls.Add($editorFrame)

    $applyAlias = New-Object LenovoActionButton
    $applyAlias.Name = 'AliasApplyButton'
    $applyAlias.InlineAction = $true
    $applyAlias.Text = Get-LocalizedString -Key 'Common.Apply'
    $applyAlias.Tag = $entry.Guid
    $applyAlias.Font = New-Object Drawing.Font('Segoe UI', 9.0, [Drawing.FontStyle]::Bold)
    $applyAlias.ForeColor = $script:ColorPrimary
    $applyAlias.BackColor = $script:ColorRow
    $applyAlias.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $applyAlias.FlatAppearance.BorderSize = 0
    $applyAlias.FlatAppearance.MouseOverBackColor = [Drawing.Color]::FromArgb(42,42,42)
    $applyAlias.FlatAppearance.MouseDownBackColor = $script:ColorSelectedRow
    $applyAlias.Location = New-Object Drawing.Point(58, 62)
    $applyAlias.Size = New-Object Drawing.Size(92, 24)
    $applyAlias.Cursor = [System.Windows.Forms.Cursors]::Hand
    Connect-ManageAliasButtonModality -Button $applyAlias
    $applyAlias.Add_Click({
        param($sender,$eventArgs)
        $keyboardCue = -not $sender.LenovoPointerPress
        $sender.LenovoPointerPress = $false
        $editor = $script:Popup.Controls.Find('AliasEditor', $true) | Select-Object -First 1
        if ($editor) {
            Stop-ManageRowAliasEdit -Guid ([string]$editor.Tag) -Editor $editor -Apply -KeyboardCue:$keyboardCue
        }
    })
    $row.Controls.Add($applyAlias)

    $cancelAlias = New-Object LenovoActionButton
    $cancelAlias.Name = 'AliasCancelButton'
    $cancelAlias.InlineAction = $true
    $cancelAlias.Tag = $entry.Guid
    $cancelAlias.Text = Get-LocalizedString -Key 'Common.Cancel'
    $cancelAlias.Font = New-Object Drawing.Font('Segoe UI', 9.0, [Drawing.FontStyle]::Regular)
    $cancelAlias.ForeColor = $script:ColorSecondary
    $cancelAlias.BackColor = $script:ColorRow
    $cancelAlias.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $cancelAlias.FlatAppearance.BorderSize = 0
    $cancelAlias.FlatAppearance.MouseOverBackColor = [Drawing.Color]::FromArgb(42,42,42)
    $cancelAlias.FlatAppearance.MouseDownBackColor = [Drawing.Color]::FromArgb(34,34,34)
    $cancelAlias.Location = New-Object Drawing.Point(154, 62)
    $cancelAlias.Size = New-Object Drawing.Size(80, 24)
    $cancelAlias.Cursor = [System.Windows.Forms.Cursors]::Hand
    Connect-ManageAliasButtonModality -Button $cancelAlias
    $cancelAlias.Add_Click({
        param($sender,$eventArgs)
        $keyboardCue = -not $sender.LenovoPointerPress
        $sender.LenovoPointerPress = $false
        Stop-ManageRowAliasEdit -Guid ([string]$sender.Tag) -KeyboardCue:$keyboardCue
    })
    $row.Controls.Add($cancelAlias)

    # Fail back to the original instruction rather than lose discoverability.
    if (-not $aliasCue) {
        $originalHint = New-Label -Text (Get-LocalizedString -Key 'Manage.OriginalNameHint') -Font (New-Object Drawing.Font('Segoe UI', 8.5, [Drawing.FontStyle]::Regular)) `
            -ForeColor ([Drawing.Color]::FromArgb(155,155,155)) -X 238 -Y 60 -Width 138 -Height 30
        $originalHint.Name = 'AliasOriginalNameHint'
        $originalHint.TextAlign = [Drawing.ContentAlignment]::MiddleRight
        $originalHint.AccessibleDescription = $originalHint.Text
        if ($script:BootTypeToolTip) { $script:BootTypeToolTip.SetToolTip($originalHint,$originalHint.Text) }
        $row.Controls.Add($originalHint)
    }
}

# LBS-144: calculate visibility-eye paint geometry from the graphics surface
# DPI, not from fixed pixels. The popup already scales the 32x34 design
# hit target; keep that unchanged and derive a single-scale glyph.
function Get-LenovoManageEyeGlyphGeometry {
    param(
        [Parameter(Mandatory=$true)][Drawing.Size]$ClientSize,
        [Parameter(Mandatory=$true)][double]$Dpi
    )
    if ($ClientSize.Width -lt 1 -or $ClientSize.Height -lt 1) {
        throw 'Visibility glyph requires positive client dimensions.'
    }
    $scale = if ($Dpi -gt 0) { [Math]::Min(5.0,[Math]::Max(1.0,$Dpi / 96.0)) } else { 1.0 }
    $margin = [Math]::Max(1,[int][Math]::Round(2.0 * $scale,[MidpointRounding]::AwayFromZero))
    $eyeWidth = [Math]::Min(
        [Math]::Max(1,$ClientSize.Width - 2 * $margin),
        [Math]::Max(1,[int][Math]::Round(20.0 * $scale,[MidpointRounding]::AwayFromZero)))
    $eyeHeight = [Math]::Min(
        [Math]::Max(1,$ClientSize.Height - 2 * $margin),
        [Math]::Max(1,[int][Math]::Round(12.0 * $scale,[MidpointRounding]::AwayFromZero)))
    $left = [int][Math]::Floor(($ClientSize.Width - $eyeWidth) / 2.0)
    $top = [int][Math]::Floor(($ClientSize.Height - $eyeHeight) / 2.0)
    $eye = [Drawing.Rectangle]::new($left,$top,$eyeWidth,$eyeHeight)
    $pupilSide = [Math]::Min(
        [Math]::Max(1,$eyeHeight - 2),
        [Math]::Max(1,[int][Math]::Round(5.0 * $scale,[MidpointRounding]::AwayFromZero)))
    $pupilSide = [Math]::Min($pupilSide,$eyeWidth)
    $pupil = [Drawing.Rectangle]::new(
        $left + [int][Math]::Floor(($eyeWidth - $pupilSide) / 2.0),
        $top + [int][Math]::Floor(($eyeHeight - $pupilSide) / 2.0),
        $pupilSide,$pupilSide)
    $extension = [Math]::Max(1,[int][Math]::Round(1.0 * $scale,[MidpointRounding]::AwayFromZero))
    return [pscustomobject]@{
        Eye = $eye
        Pupil = $pupil
        SlashStart = [Drawing.Point]::new(
            [Math]::Max(0,$eye.Left - $extension),
            [Math]::Min($ClientSize.Height-1,$eye.Bottom + $extension))
        SlashEnd = [Drawing.Point]::new(
            [Math]::Min($ClientSize.Width-1,$eye.Right + $extension),
            [Math]::Max(0,$eye.Top - $extension))
        Stroke = [single](1.6 * $scale)
        SlashStroke = [single](1.8 * $scale)
    }
}

# LBS-166: draw the reorder affordance at paint-surface DPI, not font size.
# Preserve its existing 26x34 design-unit hit area.
function Get-LenovoManageGripGlyphGeometry {
    param(
        [Parameter(Mandatory=$true)][Drawing.Size]$ClientSize,
        [Parameter(Mandatory=$true)][double]$Dpi
    )
    if ($ClientSize.Width -lt 1 -or $ClientSize.Height -lt 1) {
        throw 'Reorder grip requires positive client dimensions.'
    }
    $scale = if ($Dpi -gt 0) { [Math]::Min(5.0,[Math]::Max(1.0,$Dpi / 96.0)) } else { 1.0 }
    $margin = [Math]::Max(1,[int][Math]::Round(2.0 * $scale,[MidpointRounding]::AwayFromZero))
    $width = [Math]::Min(
        [Math]::Max(1,$ClientSize.Width - 2 * $margin),
        [Math]::Max(1,[int][Math]::Round(18.0 * $scale,[MidpointRounding]::AwayFromZero)))
    $stroke = [single][Math]::Min(2.4 * $scale,[double]$width)
    $span = [Math]::Min(
        [Math]::Max(0,$ClientSize.Height - 2 * $margin - [int][Math]::Ceiling($stroke)),
        [Math]::Max(0,[int][Math]::Round(12.0 * $scale,[MidpointRounding]::AwayFromZero)))
    $centerX = ($ClientSize.Width - 1) / 2.0
    $centerY = ($ClientSize.Height - 1) / 2.0
    $halfLine = ($width - $stroke) / 2.0
    return [pscustomobject]@{
        Width = [int]$width
        Span = [int]$span
        Stroke = [single]$stroke
        StartX = [single]($centerX - $halfLine)
        EndX = [single]($centerX + $halfLine)
        TopY = [single]($centerY - $span / 2.0)
        MiddleY = [single]$centerY
        BottomY = [single]($centerY + $span / 2.0)
    }
}

function Paint-LenovoManageGripGlyph {
    param(
        [Parameter(Mandatory=$true)][Drawing.Graphics]$Graphics,
        [Parameter(Mandatory=$true)][Drawing.Size]$ClientSize,
        [Parameter(Mandatory=$true)][Drawing.Color]$Color
    )
    $geometry = Get-LenovoManageGripGlyphGeometry -ClientSize $ClientSize -Dpi $Graphics.DpiX
    $smoothing = $Graphics.SmoothingMode
    $pen = New-Object Drawing.Pen($Color,$geometry.Stroke)
    try {
        $pen.StartCap = [Drawing.Drawing2D.LineCap]::Round
        $pen.EndCap = [Drawing.Drawing2D.LineCap]::Round
        $Graphics.SmoothingMode = [Drawing.Drawing2D.SmoothingMode]::AntiAlias
        foreach ($y in @($geometry.TopY,$geometry.MiddleY,$geometry.BottomY)) {
            $Graphics.DrawLine($pen,$geometry.StartX,[single]$y,$geometry.EndX,[single]$y)
        }
    }
    finally {
        $Graphics.SmoothingMode = $smoothing
        $pen.Dispose()
    }
}

# Shared action owners for mouse and focused-row keyboard interaction.
function Invoke-ManageRowVisibility {
    param([string]$Guid)
    if (-not $script:IsManageEntriesMode -or -not $Guid) { return }
    $visualCommit = Start-PopupVisualCommit -Reason 'manage-visibility'
    try {
        if ($script:ManageAliasEditGuid -and -not (Commit-ActiveManageAliasEditor)) { return }
        Toggle-ManageEntryVisibility -Guid $Guid
        $script:LastStatusText = if (Test-ManageEntryHidden -Guid $Guid) { Get-LocalizedString -Key 'Manage.EntryHiddenStatus' } else { Get-LocalizedString -Key 'Manage.EntryVisibleStatus' }
        Update-PopupRows -Reason 'manage-visibility'
    }
    finally { Stop-PopupVisualCommit -Commit $visualCommit }
}

function Start-ManageRowAliasEdit {
    param([string]$Guid)
    if (-not $script:IsManageEntriesMode -or -not $Guid -or $script:ManageActiveDragGuid) { return }
    $guid = $Guid.ToLowerInvariant()
    $visualCommit = Start-PopupVisualCommit -Reason 'manage-alias-enter'
    try {
        if ($script:ManageAliasEditGuid -and $script:ManageAliasEditGuid -ne $guid) {
            if (-not (Commit-ActiveManageAliasEditor)) { return }
        }
        $script:ManageAliasEditGuid = $guid
        $script:LastStatusText = Get-LocalizedString -Key 'Manage.EditAliasStatus'
        Update-PopupRows -Reason 'manage-alias-enter'
        $editor = $script:Popup.Controls.Find('AliasEditor', $true) | Select-Object -First 1
        if ($editor) {
            [void]$editor.Focus()
            $editor.SelectAll()
            Set-NormalBootRowVisible -Row (Get-BootRowFromControl $editor)
        }
    }
    finally { Stop-PopupVisualCommit -Commit $visualCommit }
}

# One close owner for Enter, Escape, Apply and Cancel. Keep validation,
# draft ownership and pointer/keyboard focus semantics of the original routes.
function Stop-ManageRowAliasEdit {
    param([string]$Guid,$Editor,[switch]$Apply,[Nullable[bool]]$KeyboardCue)
    if (-not $script:IsManageEntriesMode -or -not $Guid -or
        $script:ManageAliasEditGuid -ne $Guid) { return }
    if ($Apply -and (-not $Editor -or $Editor.IsDisposed -or [string]$Editor.Tag -ne $Guid)) { return }
    $visualCommit = Start-PopupVisualCommit -Reason 'manage-alias-exit'
    try {
        if ($Apply) {
            if (-not (Set-ManageEntryAliasDraft -Guid $Guid -Alias ([string]$Editor.Text))) {
                Show-ManageAliasLimitFeedback -Editor $Editor
                return
            }
            $status = if ([string]::IsNullOrWhiteSpace([string]$Editor.Text)) { 'Manage.AliasRemoved' } else { 'Manage.AliasChanged' }
        }
        else { $status = 'Manage.AliasDiscarded' }
        $script:ManageAliasEditGuid = $null
        $script:LastStatusText = Get-LocalizedString -Key $status
        Update-PopupRows -Reason 'manage-alias-exit'
        Restore-ManageRowFocus -Guid $Guid -KeyboardCue:$KeyboardCue
    }
    finally { Stop-PopupVisualCommit -Commit $visualCommit }
}

function Restore-ManageRowFocus {
    param([string]$Guid,[int]$FallbackIndex = -1,[Nullable[bool]]$KeyboardCue,[switch]$EditCue)
    if (-not $script:IsManageEntriesMode -or -not $script:Popup -or $script:Popup.IsDisposed) { return }
    $rows = @($script:Popup.Controls.Find('BootRow',$true) | Where-Object {
        -not $_.IsDisposed -and $_.CanFocus -and $_.PSObject.Properties['ManageKeyboardMode'] -and $_.ManageKeyboardMode
    } | Sort-Object Top)
    $target = $rows | Where-Object { [string]$_.Tag -eq $Guid } | Select-Object -First 1
    if (-not $target -and $FallbackIndex -ge 0 -and $rows.Count -gt 0) {
        $target = $rows[[Math]::Min($FallbackIndex,$rows.Count-1)]
    }
    if ($target) {
        if ($null -ne $KeyboardCue) { $target.SetKeyboardCue([bool]$KeyboardCue) }
        [void]$target.Focus()
        Set-NormalBootRowVisible -Row $target
        if ($EditCue -and [string]$target.Tag -eq $Guid) { Update-ManageKeyboardEditCue -Row $target -Active:$true }
    }
}

# Keyboard emphasis and actual pointer hover are independent. Reuse the
# existing hover ink; never synthesize hover, change a background, or show help.
function Update-ManageEditGlyphInk {
    param($Control)
    $row = $Control.Parent
    $keyboard = $row -and $row.PSObject.Properties['ManageEditCueActive'] -and $row.ManageEditCueActive
    $hover = $Control.Enabled -and -not $script:ManageActiveDragGuid -and $Control.ManagePointerHovered -and -not [Windows.Forms.SystemInformation]::HighContrast
    $cue = -not $script:ManageActiveDragGuid -and $keyboard
    $color = if ($Control.Name -eq 'ManageReorderGrip') {
        if ($hover) { [LenovoInteractionPalette]::Hover } elseif ($cue) { [Drawing.Color]::FromArgb(220,220,220) } else { [Drawing.Color]::FromArgb(145,145,145) }
    } else {
        if ($hover) { [LenovoInteractionPalette]::Hover } elseif ($cue) { $script:ColorAccent } else { [Drawing.Color]::FromArgb(190,190,190) }
    }
    if ($Control.ForeColor -ne $color) { $Control.ForeColor = $color; $Control.Invalidate() }
}

function Add-ManageBootEntryControls {
    param(
        [Parameter(Mandatory=$true)]$Row,
        [Parameter(Mandatory=$true)]$Entry,
        [Parameter(Mandatory=$true)][bool]$IsHidden,
        [Parameter(Mandatory=$true)]$Marker,
        [Parameter(Mandatory=$true)]$Icon,
        [Parameter(Mandatory=$true)]$Title,
        $Subtitle
    )
$state = New-Object System.Windows.Forms.Panel
$state.Name = 'VisibilityGlyph'
$state.Tag = $entry.Guid
$state.AccessibleName = if ($isHidden) { 'hidden' } else { 'visible' }
$state.AccessibleDescription = if ($isHidden) { Get-LocalizedString -Key 'Manage.HiddenAccessible' } else { Get-LocalizedString -Key 'Manage.VisibleAccessible' }
$state.Location = New-Object Drawing.Point(286, 12)
$state.Size = New-Object Drawing.Size(32, 34)
$state.BackColor = [Drawing.Color]::Transparent
$state.ForeColor = if ($isHidden) { [Drawing.Color]::FromArgb(115,115,115) } else { $script:ColorAccent }
$state.Cursor = [System.Windows.Forms.Cursors]::Hand
$state.AllowDrop = $true
$state.Add_Paint({
    param($sender,$eventArgs)
    $hidden = ([string]$sender.AccessibleName -eq 'hidden')
    $hover = $sender.Enabled -and -not $script:ManageActiveDragGuid -and $sender.ForeColor -eq [LenovoInteractionPalette]::Hover -and -not [Windows.Forms.SystemInformation]::HighContrast
    $color = if ($hidden) {
        if ($hover) { [LenovoInteractionPalette]::Hover } else { [Drawing.Color]::FromArgb(115,115,115) }
    } else {
        if ($hover) { [LenovoInteractionPalette]::Hover } else { $script:ColorAccent }
    }
    if ($hover -and ([Windows.Forms.Control]::MouseButtons -band [Windows.Forms.MouseButtons]::Left) -eq 0) {
        [LenovoInteractionPalette]::DrawIconHalo($eventArgs.Graphics,$sender.ClientRectangle)
    }
    $geometry = Get-LenovoManageEyeGlyphGeometry -ClientSize $sender.ClientSize -Dpi $eventArgs.Graphics.DpiX
    $eventArgs.Graphics.SmoothingMode = [Drawing.Drawing2D.SmoothingMode]::AntiAlias
    $pen = New-Object Drawing.Pen($color, $geometry.Stroke)
    $pupil = New-Object Drawing.SolidBrush($color)
    try {
        $eventArgs.Graphics.DrawEllipse($pen, $geometry.Eye)
        $eventArgs.Graphics.FillEllipse($pupil, $geometry.Pupil)
        if ($hidden) {
            $slash = New-Object Drawing.Pen($color, $geometry.SlashStroke)
            try {
                $eventArgs.Graphics.DrawLine($slash, $geometry.SlashStart, $geometry.SlashEnd)
            } finally { $slash.Dispose() }
        }
    }
    finally {
        $pen.Dispose()
        $pupil.Dispose()
    }
})
$state.Add_MouseEnter({
    param($sender,$eventArgs)
    if ($script:ManageActiveDragGuid) { return }
    if ($sender.Enabled -and -not [Windows.Forms.SystemInformation]::HighContrast) { $sender.ForeColor = [LenovoInteractionPalette]::Hover }
    $sender.Invalidate()
    try { Show-DarkActionTooltip -Owner $sender -Text ([string]$sender.AccessibleDescription) } catch { }
})
$state.Add_MouseLeave({
    param($sender,$eventArgs)
    $sender.ForeColor = if ($sender.AccessibleName -eq 'hidden') { [Drawing.Color]::FromArgb(115,115,115) } else { $script:ColorAccent }
    $sender.Invalidate()
    try { Hide-DarkActionTooltip } catch { }
})
$row.Controls.Add($state)

$editAlias = New-Object LenovoHoverGlyphLabel
$editAlias.Text = '✎'
$editAlias.Font = New-Object Drawing.Font('Segoe UI Symbol',14.0,[Drawing.FontStyle]::Regular)
$editAlias.ForeColor = [Drawing.Color]::FromArgb(190,190,190)
$editAlias.BackColor = [Drawing.Color]::Transparent
$editAlias.Bounds = [Drawing.Rectangle]::new(321,12,25,34)
$editAlias.Name = 'AliasEditButton'
$editAlias.Tag = $entry.Guid
$editAlias.AccessibleDescription = Get-LocalizedString -Key 'Manage.EditAliasAccessible'
$editAlias.TextAlign = [Drawing.ContentAlignment]::MiddleCenter
$editAlias.Cursor = [System.Windows.Forms.Cursors]::Hand
$editAlias | Add-Member -NotePropertyName ManagePointerHovered -NotePropertyValue $false
$editAlias.Add_MouseEnter({
    param($sender,$eventArgs)
    if ($script:ManageActiveDragGuid) { return }
    $sender.ManagePointerHovered = $true
    Update-ManageEditGlyphInk -Control $sender
    Set-RowHoverState $sender $true
    try { Show-DarkActionTooltip -Owner $sender -Text ([string]$sender.AccessibleDescription) } catch { }
})
$editAlias.Add_MouseLeave({
    param($sender,$eventArgs)
    $sender.ManagePointerHovered = $false
    Update-ManageEditGlyphInk -Control $sender
    Set-RowHoverState $sender $false
    try { Hide-DarkActionTooltip } catch { }
})
$editAlias.Add_MouseDown({
    param($sender,$eventArgs)
    if ($eventArgs.Button -eq [Windows.Forms.MouseButtons]::Left -and -not $script:ManageActiveDragGuid) {
        Set-LenovoPointerFocus -Control (Get-BootRowFromControl $sender)
    }
})
$editAlias.Add_Click({
    param($sender,$eventArgs)
    try { Hide-DarkActionTooltip } catch { }
    Start-ManageRowAliasEdit -Guid ([string]$sender.Tag)
})
$row.Controls.Add($editAlias)

$grip = New-Object System.Windows.Forms.Panel
$grip.Name = 'ManageReorderGrip'
$grip.Tag = $entry.Guid
$grip.Location = New-Object Drawing.Point(350, 12)
$grip.Size = New-Object Drawing.Size(26, 34)
$grip.BackColor = [Drawing.Color]::Transparent
$grip.ForeColor = [Drawing.Color]::FromArgb(145,145,145)
$grip.Cursor = [System.Windows.Forms.Cursors]::SizeAll
$grip.AllowDrop = $true
$grip | Add-Member -NotePropertyName ManagePointerHovered -NotePropertyValue $false
$grip.Add_Paint({
    param($sender,$eventArgs)
    $color = if ($script:ManageActiveDragGuid) { [Drawing.Color]::FromArgb(145,145,145) } else { $sender.ForeColor }
    if (-not $script:ManageActiveDragGuid -and $sender.Enabled -and $sender.ManagePointerHovered -and $color -eq [LenovoInteractionPalette]::Hover -and ([Windows.Forms.Control]::MouseButtons -band [Windows.Forms.MouseButtons]::Left) -eq 0) {
        [LenovoInteractionPalette]::DrawIconHalo($eventArgs.Graphics,$sender.ClientRectangle)
    }
    Paint-LenovoManageGripGlyph -Graphics $eventArgs.Graphics -ClientSize $sender.ClientSize -Color $color
})
$grip.Add_MouseEnter({
    param($sender,$eventArgs)
    if ($script:ManageActiveDragGuid) { return }
    $sender.ManagePointerHovered = $true
    Update-ManageEditGlyphInk -Control $sender
    try { Show-DarkActionTooltip -Owner $sender -Text (Get-LocalizedString -Key 'Manage.ReorderHint') } catch { }
})
$grip.Add_MouseLeave({
    param($sender,$eventArgs)
    $sender.ManagePointerHovered = $false
    Update-ManageEditGlyphInk -Control $sender
    try { Hide-DarkActionTooltip } catch { }
})
$grip.Add_MouseDown({
    param($sender,$eventArgs)
    if ($eventArgs.Button -eq [Windows.Forms.MouseButtons]::Left) {
        try { Hide-DarkActionTooltip } catch { }
    }
})
$row.Controls.Add($grip)

return @($row, $marker, $icon, $title, $subtitle, $state, $grip)
}

function Add-NormalBootEntryControls {
    param(
        [Parameter(Mandatory=$true)]$Row,
        [Parameter(Mandatory=$true)]$Entry,
        [Parameter(Mandatory=$true)][bool]$IsSelected,
        [Parameter(Mandatory=$true)]$Marker,
        [Parameter(Mandatory=$true)]$Icon,
        [Parameter(Mandatory=$true)]$Title,
        $Subtitle
    )

    $pending = [bool]($script:BootNextPendingGuid -and ([string]$entry.Guid -eq [string]$script:BootNextPendingGuid))
    $checkText = if (-not $pending -and $isSelected) { '✓' } else { '' }
    $statusHint = if ($pending) { Get-LocalizedString -Key 'BootNext.RowPendingHint' }
        elseif ($isSelected) { Get-LocalizedString -Key 'BootNext.RowSelectedHint' }
        else { '' }
    if ($pending) {
        $check = [LenovoStatusIcon]::new([LenovoStatusKind]::Busy,16,24)
        $check.Bounds = [Drawing.Rectangle]::new(354,12,24,34)
    } else {
        $check = New-Label -Text $checkText -Font (New-Object Drawing.Font('Segoe UI Symbol',12,[Drawing.FontStyle]::Bold)) -ForeColor $script:ColorAccent -X 354 -Y 12 -Width 24 -Height 34
    }
    $check.Name = 'BootSelectionStatusGlyph'
    if ($statusHint) {
        $check.AccessibleRole = [Windows.Forms.AccessibleRole]::StaticText
        $check.AccessibleName = [string]$statusHint
        $check.AccessibleDescription = [string]$statusHint
        if ($script:BootTypeToolTip) { $script:BootTypeToolTip.SetToolTip($check,[string]$statusHint) }
    }
    $check.Tag = $entry.Guid
    $check.TextAlign = [Drawing.ContentAlignment]::MiddleCenter
    $check.Cursor = [System.Windows.Forms.Cursors]::Hand
    $row.Controls.Add($check)
    return @($row, $marker, $icon, $title, $subtitle, $check)
}

function Connect-BootEntryRowInteractions {
    param(
        [Parameter(Mandatory=$true)][object[]]$RowControls,
        [Parameter(Mandatory=$true)]$Handlers
    )

    $clickHandler = $Handlers.Click
    $enterHandler = $Handlers.Enter
    $leaveHandler = $Handlers.Leave
    $wheelHandler = $Handlers.Wheel
    $mouseDownHandler = $Handlers.MouseDown
    $mouseMoveHandler = $Handlers.MouseMove
    $dragEnterHandler = $Handlers.DragEnter
    $dragOverHandler = $Handlers.DragOver
    $dragLeaveHandler = $Handlers.DragLeave
    $dragDropHandler = $Handlers.DragDrop

foreach ($control in $RowControls) {
    if ($control.Name -ne 'ManageReorderGrip') { $control.Add_Click($clickHandler) }
    $control.Add_MouseEnter($enterHandler)
    $control.Add_MouseLeave($leaveHandler)
    $control.Add_MouseWheel($wheelHandler)
    $control.Add_MouseDown($mouseDownHandler)
    if ($script:IsManageEntriesMode) {
        $control.Add_MouseMove($mouseMoveHandler)
        $control.Add_DragEnter($dragEnterHandler)
        $control.Add_DragOver($dragOverHandler)
        $control.Add_DragLeave($dragLeaveHandler)
        $control.Add_DragDrop($dragDropHandler)
    }
}
}

# Initial construction and metadata-only refresh share one text/locale rule.
function Get-BootEntryRowText {
    param([Parameter(Mandatory=$true)]$Entry)
    $manage = [bool]$script:IsManageEntriesMode
    $guid = ([string]$Entry.Guid).ToLowerInvariant()
    $alias = Get-EntryAlias -Guid $guid -UseManageDraft:$manage
    $displayTitle = Get-EntryDisplayTitle -Entry $Entry -UseManageDraft:$manage
    $editing = $manage -and $script:ManageAliasEditGuid -and $guid -eq $script:ManageAliasEditGuid
    $pending = -not $manage -and (Resolve-BootNextRowDisplayCore -EntryGuid $guid -ConfirmedGuid $script:SelectedGuid -PendingGuid $script:BootNextPendingGuid) -eq 'pending'
    $titleText = if ($editing) { [string]$Entry.Title } else { [string]$displayTitle }
    $subtitleText = if ($editing) { '' }
        elseif ($manage -and $alias) { Get-LocalizedString -Key 'Manage.OriginalName' -Values @{ Name=[string]$Entry.Title } }
        elseif ($manage -and ([string]$Entry.RawDescription -eq 'Boot Menu')) { Get-LocalizedString -Key 'Boot.MenuManageSubtitle' }
        elseif ($pending) { Get-LocalizedString -Key 'BootNext.SelectionPending' }
        else { [string]$Entry.Subtitle }
    return [pscustomobject]@{ Title = [string]$titleText; Subtitle = [string]$subtitleText }
}

# Normal mode action help is presentation only. Never probe firmware or
# invoke a selection from a tooltip. Unknown readiness uses conditional wording.
function Update-NormalBootEntryTooltips {
    param($Row,$Entry)
    if ($script:IsManageEntriesMode -or -not $script:BootTypeToolTip -or -not $Row -or $Row.IsDisposed) { return }
    $text = Get-BootEntryRowText -Entry $Entry
    $action = if ($script:RestartVerification) {
        Get-LocalizedString -Key 'Restart.VerifyingStatus'
    } elseif ($script:BootNextPendingGuid -or $script:DefaultTargetChangePending) {
        Get-LocalizedString -Key 'Tooltip.NextBootPending'
    } elseif ($script:NextBootFirmwareReadVerified -and $script:SelectedGuid -eq $Entry.Guid) {
        Get-LocalizedString -Key 'Tooltip.NextBootSelected'
    } elseif ([string]$Entry.RawDescription -eq 'Boot Menu') {
        Get-LocalizedString -Key 'Tooltip.NextBootMenu'
    } else {
        Get-LocalizedString -Key 'Tooltip.NextBoot' -Values @{ Target=$text.Title }
    }
    $full = $action + [Environment]::NewLine + $text.Title
    if ($text.Subtitle) { $full += [Environment]::NewLine + $text.Subtitle }
    foreach ($control in @($Row) + @($Row.Controls)) {
        $hint = $full
        if ($control.Name -eq 'BootTypeGlyph' -and $Entry.TypeTooltip) {
            $hint = [string]$Entry.TypeTooltip + [Environment]::NewLine + $full
        } elseif ($control.Name -eq 'BootSelectionStatusGlyph' -and $control.AccessibleDescription) {
            $hint = [string]$control.AccessibleDescription + [Environment]::NewLine + $full
        }
        if ($script:BootTypeToolTip.GetToolTip($control) -cne $hint) { $script:BootTypeToolTip.SetToolTip($control,$hint) }
    }
}

# The caller must first prove GUID/order/mode/DPI and structural-signature parity.
# Keep live WinForms controls, handlers and scroll context intact.
function Update-BootEntryRowText {
    param([Parameter(Mandatory=$true)]$Row,[Parameter(Mandatory=$true)]$Entry)
    $title = $Row.Controls['BootTitleLabel']
    $subtitle = $Row.Controls['BootSubtitleLabel']
    if (-not $title -or -not $subtitle -or $title.IsDisposed -or $subtitle.IsDisposed) {
        throw 'Metadata-only row update requires existing title and subtitle controls.'
    }
    $text = Get-BootEntryRowText -Entry $Entry
    $changed = $false
    if ([string]$title.Text -cne [string]$text.Title) {
        $title.Text = [string]$text.Title
        $title.AccessibleDescription = [string]$text.Title
        if (-not $script:IsManageEntriesMode -or ($Row.PSObject.Properties['ManageKeyboardMode'] -and $Row.ManageKeyboardMode)) { $Row.AccessibleName = [string]$text.Title }
        if ($script:IsManageEntriesMode -and $script:BootTypeToolTip) { $script:BootTypeToolTip.SetToolTip($title,[string]$text.Title) }
        $changed = $true
    }
    if ([string]$subtitle.Text -cne [string]$text.Subtitle) {
        $subtitle.Text = [string]$text.Subtitle
        $subtitle.AccessibleDescription = [string]$text.Subtitle
        if (-not $script:IsManageEntriesMode) { $Row.AccessibleDescription = [string]$text.Subtitle }
        if ($script:IsManageEntriesMode -and $script:BootTypeToolTip) { $script:BootTypeToolTip.SetToolTip($subtitle,[string]$text.Subtitle) }
        $changed = $true
    }
    Update-NormalBootEntryTooltips -Row $Row -Entry $Entry
    return [bool]$changed
}


# UX01-V8: a real focusable native Panel preserves all existing mouse/paint
# behavior, but exposes Up/Down/Home/End and Enter/Space as input keys. The
# selected BootNext target is never changed by focus alone.
function Initialize-NormalBootKeyboardRow {
    if ('LenovoNormalBootKeyboardRow' -as [type]) { return }
    $keyboardSource = @'
using System;
using System.Drawing;
using System.Windows.Forms;

public sealed class LenovoNormalBootKeyboardRow : Panel
{
    // This owner also compiles in isolated row-only native tests. Production
    // initialization binds the shared application focus ink below.
    public static Color FocusInk = Color.FromArgb(228,230,233);
    public static Func<Control,Rectangle> VisibleFocusBoundsProvider;
    public static Func<bool,bool> KeyboardVisibilityProvider;
    // Shared material is optional for isolated row-only/recovery fixtures.
    public static Action<Graphics,Rectangle,Color> IdleSurfacePainter;
    public Color SatinIdleColor { get; set; }
    public bool ManageKeyboardMode { get; set; }
    public bool ManageSpaceArmed { get; set; }
    private bool keyboardCue = true;
    private bool editCue, moveUp, moveDown;
    public bool ManageEditCueActive { get { return editCue && ManageKeyboardMode && Focused && Enabled; } }
    public bool ManageMoveUp { get { return ManageEditCueActive && moveUp; } }
    public bool ManageMoveDown { get { return ManageEditCueActive && moveDown; } }
    public event EventHandler ManageEditCueChanged;

    public void SetManageEditCue(bool active, bool up, bool down)
    {
        active = active && ManageKeyboardMode && Focused && Enabled && Visible;
        up = active && up; down = active && down;
        if (editCue == active && moveUp == up && moveDown == down) return;
        editCue = active; moveUp = up; moveDown = down;
        EventHandler changed = ManageEditCueChanged;
        if (changed != null) changed(this, EventArgs.Empty);
        Invalidate();
    }
    public bool KeyboardCueVisible { get { return Focused && (KeyboardVisibilityProvider==null?keyboardCue:KeyboardVisibilityProvider(keyboardCue)); } }
    public bool KeyboardCueEnabled { get { return keyboardCue; } }

    public void SetKeyboardCue(bool visible)
    {
        if (keyboardCue == visible) return;
        keyboardCue = visible;
        Invalidate();
    }

    public void SetManageTabAnchor()
    {
        if (!ManageKeyboardMode || Parent == null) return;
        foreach (Control sibling in Parent.Controls) {
            LenovoNormalBootKeyboardRow row = sibling as LenovoNormalBootKeyboardRow;
            if (row != null && row.ManageKeyboardMode) row.TabStop = Object.ReferenceEquals(row, this);
        }
    }

    public bool FocusForPointer()
    {
        if (!CanFocus || !Enabled || !Visible) return false;
        SetManageEditCue(false, false, false);
        SetKeyboardCue(false);
        return Focus();
    }

    protected override void OnKeyDown(KeyEventArgs e)
    {
        SetKeyboardCue(true);
        base.OnKeyDown(e);
    }

    protected override bool ProcessDialogKey(Keys keyData)
    {
        if ((keyData & Keys.KeyCode) == Keys.Tab) {
            SetKeyboardCue(true);
            if (ManageKeyboardMode && (keyData & Keys.Modifiers) == Keys.None) {
                Form form = FindForm();
                if (form != null) {
                    foreach (string name in new string[] { "ManageUndoButton", "ManageCancelButton", "ManageSaveButton", "ManageResetButton" }) {
                        Control[] targets = form.Controls.Find(name, true);
                        if (targets.Length > 0 && targets[0].CanSelect && targets[0].CanFocus && targets[0].Focus()) return true;
                    }
                }
            }
        }
        return base.ProcessDialogKey(keyData);
    }

    public LenovoNormalBootKeyboardRow()
    {
        SetStyle(ControlStyles.Selectable, true);
        SetStyle(ControlStyles.AllPaintingInWmPaint | ControlStyles.OptimizedDoubleBuffer | ControlStyles.ResizeRedraw, true);
        TabStop = true;
    }

    protected override bool IsInputKey(Keys keyData)
    {
        Keys key = keyData & Keys.KeyCode;
        if (ManageKeyboardMode && (key == Keys.ControlKey || key == Keys.LControlKey || key == Keys.RControlKey || key == Keys.PageUp || key == Keys.PageDown ||
            (key == Keys.E && (keyData & Keys.Modifiers) == Keys.Control))) return true;
        if (key == Keys.Up || key == Keys.Down || key == Keys.Home ||
            key == Keys.End || key == Keys.Return || key == Keys.Space)
            return true;
        return base.IsInputKey(keyData);
    }

    protected override void OnGotFocus(EventArgs e)
    {
        SetManageTabAnchor();
        base.OnGotFocus(e);
        Invalidate();
    }

    protected override void OnLostFocus(EventArgs e)
    {
        ManageSpaceArmed = false;
        SetManageEditCue(false, false, false);
        base.OnLostFocus(e);
        // A new independent focus acquisition defaults to keyboard visibility.
        keyboardCue = true;
        Invalidate();
    }

    protected override void OnEnabledChanged(EventArgs e)
    {
        if (!Enabled) SetManageEditCue(false, false, false);
        base.OnEnabledChanged(e);
        if (!SatinIdleColor.IsEmpty) Invalidate(true);
    }

    protected override void OnSystemColorsChanged(EventArgs e)
    {
        base.OnSystemColorsChanged(e);
        if (!SatinIdleColor.IsEmpty) Invalidate(true);
    }

    protected override void OnPaintBackground(PaintEventArgs e)
    {
        // Only the opt-in normal idle base is decorative. All existing state
        // colors (selected/pending/hidden/hover/drag) and native fallbacks win.
        if (IdleSurfacePainter==null || SatinIdleColor.IsEmpty || !Enabled ||
            SystemInformation.HighContrast || BackColor.A!=255 || BackgroundImage!=null ||
            BackColor.ToArgb()!=SatinIdleColor.ToArgb()) {
            base.OnPaintBackground(e);
            return;
        }
        IdleSurfacePainter(e.Graphics,ClientRectangle,BackColor);
    }

    protected override void OnVisibleChanged(EventArgs e)
    {
        if (!Visible) SetManageEditCue(false, false, false);
        base.OnVisibleChanged(e);
    }

    protected override void OnPaint(PaintEventArgs e)
    {
        base.OnPaint(e);
        if (!KeyboardCueVisible || !Enabled) return;
        Rectangle r = ClientRectangle;
        r.Inflate(-3, -3);
        if (r.Width <= 0 || r.Height <= 0) return;
        bool hc=SystemInformation.HighContrast;
        if(!hc) using (Brush tint = new SolidBrush(Color.FromArgb(18,180,196,214))) e.Graphics.FillRectangle(tint,r);
        float scale=Math.Max(1f,e.Graphics.DpiX/96f);
        // Keep contextual reorder arrows anchored to their existing row
        // geometry; only the four focus corners follow the visible surface.
        Rectangle arrowBounds=ClientRectangle;
        int inset=Math.Max(2,(int)Math.Round(3f*scale));
        arrowBounds.Inflate(-inset,-inset);
        Rectangle visible=hc || VisibleFocusBoundsProvider==null?ClientRectangle:VisibleFocusBoundsProvider(this);
        Rectangle cue=visible;
        cue.Inflate(-inset,-inset);
        // A clipped corner surface must not suppress the independent
        // contextual arrows. Native parent clipping still owns visibility.
        bool hasCornerCue=cue.Width>=4 && cue.Height>=4;
        if(arrowBounds.Width<4 || arrowBounds.Height<4) return;
        float x=cue.Left,y=cue.Top,right=cue.Right-1,bottom=cue.Bottom-1;
        float a=Math.Min((cue.Width-1)/5f,12f*scale),b=Math.Min((cue.Height-1)/4f,7f*scale);
        var saved=e.Graphics.Save();
        try {
            if(hc && hasCornerCue) ControlPaint.DrawFocusRectangle(e.Graphics,cue,SystemColors.WindowText,BackColor);
            e.Graphics.SmoothingMode=System.Drawing.Drawing2D.SmoothingMode.AntiAlias;
            using(Pen p=new Pen(hc?SystemColors.WindowText:FocusInk,Math.Max(1.5f,1.5f*scale))) {
                p.StartCap=p.EndCap=System.Drawing.Drawing2D.LineCap.Round;
                p.LineJoin=System.Drawing.Drawing2D.LineJoin.Round;
                if(!hc && hasCornerCue) {
                    e.Graphics.DrawLines(p,new PointF[]{new PointF(x,y+b),new PointF(x,y),new PointF(x+a,y)});
                    e.Graphics.DrawLines(p,new PointF[]{new PointF(right-a,y),new PointF(right,y),new PointF(right,y+b)});
                    e.Graphics.DrawLines(p,new PointF[]{new PointF(x,bottom-b),new PointF(x,bottom),new PointF(x+a,bottom)});
                    e.Graphics.DrawLines(p,new PointF[]{new PointF(right-a,bottom),new PointF(right,bottom),new PointF(right,bottom-b)});
                }
                // Existing directional affordances retain their actual direction
                // admission and tip coordinates; they no longer join a full frame.
                // Preserve the established crisp directional tip raster. Corners
                // remain antialiased; the independent arrows retain legacy joins.
                e.Graphics.SmoothingMode=System.Drawing.Drawing2D.SmoothingMode.None;
                p.StartCap=System.Drawing.Drawing2D.LineCap.Flat;
                p.EndCap=System.Drawing.Drawing2D.LineCap.Flat;
                p.LineJoin=System.Drawing.Drawing2D.LineJoin.Miter;
                float rowScale=Height/60f,cx=(arrowBounds.Left+arrowBounds.Right)/2f;
                float half=Math.Min(arrowBounds.Width/6f,Math.Max(4f,7f*rowScale));
                if(ManageMoveUp) {
                    float top=Math.Max(arrowBounds.Top,(float)Math.Floor(5f*rowScale));
                    e.Graphics.DrawLines(p,new PointF[]{new PointF(cx-half,top),new PointF(cx,1f),new PointF(cx+half,top)});
                }
                if(ManageMoveDown) {
                    float low=Math.Min(arrowBounds.Bottom,Height-(float)Math.Floor(5f*rowScale));
                    e.Graphics.DrawLines(p,new PointF[]{new PointF(cx+half,low),new PointF(cx,Height-2f),new PointF(cx-half,low)});
                }
            }
        } finally { e.Graphics.Restore(saved); }
    }
}
'@
    Add-Type -ReferencedAssemblies @('System.Windows.Forms','System.Drawing') -TypeDefinition $keyboardSource -ErrorAction Stop
    if ('LenovoFocusInk' -as [type]) {
        [LenovoNormalBootKeyboardRow]::FocusInk = [LenovoFocusInk]::Ink([LenovoFocusRole]::Neutral)
        [LenovoNormalBootKeyboardRow]::VisibleFocusBoundsProvider = [LenovoFocusInk]::VisibleBoundsProvider
        [LenovoNormalBootKeyboardRow]::KeyboardVisibilityProvider = [LenovoFocusInk]::KeyboardVisibilityProvider
    }
    if ('LenovoSatinMaterial' -as [type]) {
        [LenovoNormalBootKeyboardRow]::IdleSurfacePainter = [LenovoSatinMaterial]::SecondaryRowPainter
    }
}

# One pointer focus owner for custom keyboard rows and native controls. No
# business action, global cue override or synthetic input is performed here.
function Set-LenovoPointerFocus {
    param([Windows.Forms.Control]$Control)
    if (-not $Control -or $Control.IsDisposed -or -not $Control.Enabled -or -not $Control.CanFocus) { return }
    if ('LenovoFocusInk' -as [type]) { [LenovoFocusInk]::NotePointerInput() }
    if ($Control.PSObject.Methods['FocusForPointer']) { [void]$Control.FocusForPointer() }
    else { [void]$Control.Focus() }
}

# Keep the canonical BootNext controller as the sole selection owner. This
# shared helper is called by both the existing pointer handler and keyboard
# activation; moving focus never calls it.
function Invoke-NormalBootTargetSelection {
    param([string]$Guid)
    $guid = [string]$Guid
    if (-not $guid -or $script:IsManageEntriesMode) { return }
    try {
        $entry = Get-EntryByGuid $guid
        Start-BootNextSelection -Guid $guid
    }
    catch {
        Show-LenovoNoticeDialog -Title (Get-LocalizedString -Key 'Boot.ChangeErrorTitle') -Heading (Get-LocalizedString -Key 'Boot.ChangeErrorHeading') -Message (Get-LocalizedString -Key 'Boot.ChangeErrorMessage') -Kind Error
    }
}

# Works with the existing EntryScroll control, including when the content
# panel has been moved by the custom scrollbar's ValueChanged handler.
function Set-NormalBootRowVisible {
    param($Row)
    if (-not $Row -or $Row.IsDisposed -or -not $Row.Parent -or
        $Row.Parent.Name -ne 'EntryContent') { return }
    $content = $Row.Parent
    $list = $content.Parent
    if (-not $list -or $list.Name -ne 'EntryList') { return }
    $scroll = $list.Controls['EntryScroll']
    if (-not $scroll -or -not $scroll.Visible) { return }
    $current = [int]$scroll.Value
    $viewport = [Math]::Max(1,[int]$list.ClientSize.Height)
    $desired = $current
    if ($Row.Top -lt $current) { $desired = [int]$Row.Top }
    elseif ($Row.Bottom -gt ($current + $viewport)) {
        $desired = [int]$Row.Bottom - $viewport
    }
    $desired = [Math]::Max(0,[Math]::Min([int]$scroll.Maximum,$desired))
    if ($scroll.Value -ne $desired) { $scroll.Value = $desired }
    $content.Top = -[int]$scroll.Value
}

function Move-NormalBootKeyboardFocus {
    param($Row,[System.Windows.Forms.Keys]$Key)
    if ($script:IsManageEntriesMode -or -not $Row -or $Row.IsDisposed -or
        -not $Row.Parent -or $Row.Parent.Name -ne 'EntryContent') { return }
    $rows = @($Row.Parent.Controls | Where-Object {
        $_.Name -eq 'BootRow' -and -not $_.IsDisposed -and $_.Enabled -and $_.Visible
    } | Sort-Object Top)
    if ($rows.Count -eq 0) { return }
    $index = -1
    for ($i = 0; $i -lt $rows.Count; $i++) {
        if ([object]::ReferenceEquals($rows[$i],$Row)) { $index = $i; break }
    }
    if ($index -lt 0) { return }
    switch ($Key) {
        ([System.Windows.Forms.Keys]::Down) { $index = [Math]::Min($rows.Count-1,$index+1); break }
        ([System.Windows.Forms.Keys]::Up) { $index = [Math]::Max(0,$index-1); break }
        ([System.Windows.Forms.Keys]::Home) { $index = 0; break }
        ([System.Windows.Forms.Keys]::End) { $index = $rows.Count-1; break }
        default { return }
    }
    $target = $rows[$index]
    [void]$target.Focus()
    Set-NormalBootRowVisible -Row $target
}

# LBS-178: focused Manage rows own their shortcuts; the native TextBox
# and OLE drag retain independent input and cancellation semantics.
function Test-ManageRowKeyboardAdmission {
    param($Row)
    return ($script:IsManageEntriesMode -and $Row -and -not $Row.IsDisposed -and $Row.Focused -and
        $Row.Parent -and $Row.Parent.Name -eq 'EntryContent' -and
        -not $script:ManageAliasEditGuid -and -not $script:ManageActiveDragGuid -and
        (Test-GuidInList -Guid ([string]$Row.Tag) -List @($script:CurrentEntries | ForEach-Object { $_.Guid })) -and
        [bool](Get-CurrentSystemFunctionsCapabilities).CanManageEntries)
}

function Update-ManageKeyboardEditCue {
    param($Row,[bool]$Active)
    if (-not $Row -or $Row.IsDisposed -or -not $Row.PSObject.Methods['SetManageEditCue']) { return }
    if (-not $Active -or -not (Test-ManageRowKeyboardAdmission -Row $Row)) {
        $Row.SetManageEditCue($false,$false,$false)
        return
    }
    $entries = @(Get-OrderedEntriesForUi -IncludeHidden -UseManageDraft)
    $position = -1
    for ($i=0; $i -lt $entries.Count; $i++) {
        if ([string]$entries[$i].Guid -eq [string]$Row.Tag) { $position=$i; break }
    }
    $Row.SetManageEditCue(($position -ge 0),($position -gt 0),($position -ge 0 -and $position -lt $entries.Count-1))
}

function Update-ManageKeyboardRowPresentation {
    param($Row)
    if (-not $Row -or $Row.IsDisposed -or -not $Row.Parent -or -not $Row.PSObject.Properties['ManageKeyboardMode'] -or -not $Row.ManageKeyboardMode) { return }
    $entries = @($Row.Parent.Controls | Where-Object { $_.Name -eq 'BootRow' -and -not $_.IsDisposed } | Sort-Object Top)
    $position = 0
    for ($i=0; $i -lt $entries.Count; $i++) {
        if ([object]::ReferenceEquals($entries[$i],$Row)) { $position=$i+1; break }
    }
    if (-not $position) { return }
    $title = $Row.Controls['BootTitleLabel']
    if ($title) { $Row.AccessibleName = [string]$title.Text }
    $state = if (Test-ManageEntryHidden -Guid ([string]$Row.Tag)) { Get-LocalizedString -Key 'Manage.HiddenAccessible' } else { Get-LocalizedString -Key 'Manage.VisibleAccessible' }
    $values = @{ Position=$position; Count=$entries.Count }
    $Row.AccessibleDescription = ('{0}. {1}. {2}' -f (Get-LocalizedString -Key 'Manage.KeyboardPosition' -Values $values),$state,(Get-LocalizedString -Key 'Manage.KeyboardInstructions'))
    if ($Row.ManageEditCueActive) { Update-ManageKeyboardEditCue -Row $Row -Active:$true }
    if ($Row.Focused -and $script:Popup) {
        $hint = $script:Popup.Controls.Find('ManageKeyboardHint',$true) | Select-Object -First 1
        if ($hint) { $hint.Text = Get-LocalizedString -Key 'Manage.KeyboardPositionHint' -Values $values }
    }
}

function Get-ManageKeyboardPageStep {
    param($Row)
    $bar = if ($Row -and $Row.Parent -and $Row.Parent.Parent) { $Row.Parent.Parent.Controls['EntryScroll'] } else { $null }
    if (-not $bar -or $bar.SmallChange -le 0) { return 1 }
    return [Math]::Max(1,[int][Math]::Floor([double]$bar.LargeChange / [double]$bar.SmallChange))
}

function Invoke-ManageRowKeyboardMove {
    param($Row,[System.Windows.Forms.Keys]$Key,[bool]$Reorder)
    $entries = @(Get-OrderedEntriesForUi -IncludeHidden -UseManageDraft)
    $index = -1
    for ($i=0; $i -lt $entries.Count; $i++) {
        if ([string]$entries[$i].Guid -eq [string]$Row.Tag) { $index=$i; break }
    }
    if ($index -lt 0) { return }
    $pageStep = Get-ManageKeyboardPageStep -Row $Row
    $target = switch ($Key) {
        ([System.Windows.Forms.Keys]::Up) { [Math]::Max(0,$index-1); break }
        ([System.Windows.Forms.Keys]::Down) { [Math]::Min($entries.Count-1,$index+1); break }
        ([System.Windows.Forms.Keys]::PageUp) { [Math]::Max(0,$index-$pageStep); break }
        ([System.Windows.Forms.Keys]::PageDown) { [Math]::Min($entries.Count-1,$index+$pageStep); break }
        ([System.Windows.Forms.Keys]::Home) { 0; break }
        ([System.Windows.Forms.Keys]::End) { $entries.Count-1; break }
        default { $index }
    }
    if ($target -eq $index) { return }
    if ($Reorder) {
        $visualCommit = Start-PopupVisualCommit -Reason 'manage-keyboard-reorder'
        try {
            $guid = [string]$Row.Tag
            $editCue = [bool]$Row.ManageEditCueActive
            Move-ManageEntry -MovedGuid $guid -TargetGuid ([string]$entries[$target].Guid) -After:($target -gt $index)
            $script:LastStatusText = Get-LocalizedString -Key 'Manage.KeyboardPosition' -Values @{Position=($target+1);Count=$entries.Count}
            Update-PopupRows -Reason 'manage-keyboard-reorder'
            Restore-ManageRowFocus -Guid $guid -EditCue:$editCue
        }
        finally { Stop-PopupVisualCommit -Commit $visualCommit }
    }
    else {
        if ($Key -in @([Windows.Forms.Keys]::PageUp,[Windows.Forms.Keys]::PageDown)) {
            $bar = $Row.Parent.Parent.Controls['EntryScroll']
            if ($bar -and $bar.Visible) {
                $direction = if ($Key -eq [Windows.Forms.Keys]::PageUp) { -1 } else { 1 }
                $bar.Value = $bar.Value + ($direction * $pageStep * $bar.SmallChange)
            }
        }
        Restore-ManageRowFocus -Guid ([string]$entries[$target].Guid) -KeyboardCue:$true
    }
}

function Connect-ManageRowKeyboard {
    param($Row)
    $Row.Add_ManageEditCueChanged({
        param($sender,$eventArgs)
        foreach ($name in @('ManageReorderGrip','AliasEditButton')) {
            $glyph = $sender.Controls[$name]
            if ($glyph -and -not $glyph.IsDisposed) { Update-ManageEditGlyphInk -Control $glyph }
        }
    })
    $Row.Add_GotFocus({
        param($sender,$eventArgs)
        Set-NormalBootRowVisible -Row $sender
        Update-ManageKeyboardRowPresentation -Row $sender
    })
    $Row.Add_LostFocus({
        if ($script:Popup -and -not $script:Popup.IsDisposed) {
            $hint = $script:Popup.Controls.Find('ManageKeyboardHint',$true) | Select-Object -First 1
            if ($hint) { $hint.Text = Get-LocalizedString -Key 'Manage.KeyboardHint' }
        }
    })
    $Row.Add_KeyDown({
        param($sender,$eventArgs)
        if (-not (Test-ManageRowKeyboardAdmission -Row $sender)) {
            Update-ManageKeyboardEditCue -Row $sender -Active:$false
            return
        }
        $key=$eventArgs.KeyCode
        $modifiers=$eventArgs.Modifiers
        $controlKey = $key -in @([Windows.Forms.Keys]::ControlKey,[Windows.Forms.Keys]::LControlKey,[Windows.Forms.Keys]::RControlKey)
        Update-ManageKeyboardEditCue -Row $sender -Active:($modifiers -eq [Windows.Forms.Keys]::Control -or ($controlKey -and $modifiers -eq [Windows.Forms.Keys]::None))
        if ($modifiers -eq [Windows.Forms.Keys]::None -and $key -in @([Windows.Forms.Keys]::Up,[Windows.Forms.Keys]::Down,[Windows.Forms.Keys]::Home,[Windows.Forms.Keys]::End,[Windows.Forms.Keys]::PageUp,[Windows.Forms.Keys]::PageDown)) {
            $eventArgs.SuppressKeyPress=$true
            Invoke-ManageRowKeyboardMove -Row $sender -Key $key -Reorder:$false
        }
        elseif ($modifiers -eq [Windows.Forms.Keys]::Control -and $key -in @([Windows.Forms.Keys]::Up,[Windows.Forms.Keys]::Down,[Windows.Forms.Keys]::Home,[Windows.Forms.Keys]::End,[Windows.Forms.Keys]::PageUp,[Windows.Forms.Keys]::PageDown)) {
            $eventArgs.SuppressKeyPress=$true
            Invoke-ManageRowKeyboardMove -Row $sender -Key $key -Reorder:$true
        }
        elseif ($modifiers -eq [Windows.Forms.Keys]::None -and $key -eq [Windows.Forms.Keys]::Space) {
            # SuppressKeyPress would also suppress KeyUp. Arm once until release.
            $eventArgs.Handled=$true
            $sender.ManageSpaceArmed=$true
        }
        elseif ($modifiers -eq [Windows.Forms.Keys]::Control -and $key -eq [Windows.Forms.Keys]::E) {
            $eventArgs.SuppressKeyPress=$true
            Update-ManageKeyboardEditCue -Row $sender -Active:$false
            Start-ManageRowAliasEdit -Guid ([string]$sender.Tag)
        }
        elseif ($modifiers -eq [Windows.Forms.Keys]::None -and $key -eq [Windows.Forms.Keys]::Enter) {
            $eventArgs.SuppressKeyPress=$true
        }
    })
    $Row.Add_KeyUp({
        param($sender,$eventArgs)
        if ($eventArgs.KeyCode -in @([Windows.Forms.Keys]::ControlKey,[Windows.Forms.Keys]::LControlKey,[Windows.Forms.Keys]::RControlKey) -or $eventArgs.Modifiers -ne [Windows.Forms.Keys]::Control) {
            Update-ManageKeyboardEditCue -Row $sender -Active:$false
        }
        if ($eventArgs.KeyCode -ne [Windows.Forms.Keys]::Space) { return }
        $armed=$sender.ManageSpaceArmed
        $sender.ManageSpaceArmed=$false
        if (-not $armed -or $eventArgs.Modifiers -ne [Windows.Forms.Keys]::None -or -not (Test-ManageRowKeyboardAdmission -Row $sender)) { return }
        $eventArgs.Handled=$true
        $guid=[string]$sender.Tag
        Invoke-ManageRowVisibility -Guid $guid
        Restore-ManageRowFocus -Guid $guid
    })
}

function New-BootEntryRow {
    param(
        [Parameter(Mandatory=$true)]$Entry,
        [Parameter(Mandatory=$true)][int]$Y,
        [Parameter(Mandatory=$true)][int]$BaseRowHeight,
        [Parameter(Mandatory=$true)]$Handlers
    )

$guidNormalized = ([string]$entry.Guid).ToLowerInvariant()
$aliasEditActive = $script:IsManageEntriesMode -and $script:ManageAliasEditGuid -and ($guidNormalized -eq $script:ManageAliasEditGuid)
$rowHeight = if ($aliasEditActive) { 92 } else { $baseRowHeight }

if ($aliasEditActive) {
    $row = New-Object System.Windows.Forms.Panel
    $row.TabStop = $false
}
else {
    Initialize-NormalBootKeyboardRow
    $row = New-Object LenovoNormalBootKeyboardRow
    $row.ManageKeyboardMode = [bool]$script:IsManageEntriesMode
    $row.SatinIdleColor = $script:ColorRow
}
$row.Name = 'BootRow'
$row.Tag = $entry.Guid
$row.Location = New-Object Drawing.Point(0, $y)
$row.Size = New-Object Drawing.Size(390, $rowHeight)
$row.BackColor = $script:ColorRow
$row.Cursor = if ($aliasEditActive) { [System.Windows.Forms.Cursors]::Default } else { [System.Windows.Forms.Cursors]::Hand }
$row.AllowDrop = ($script:IsManageEntriesMode -and -not $aliasEditActive)
if ($script:IsManageEntriesMode) { $row.Add_Paint({ param($sender,$eventArgs) Paint-ManageDropCue -Row $sender -Graphics $eventArgs.Graphics }) }

$isHidden = $script:IsManageEntriesMode -and (Test-ManageEntryHidden -Guid $entry.Guid)
$rowDisplay = if ($script:IsManageEntriesMode) { 'idle' } else { Resolve-BootNextRowDisplayCore -EntryGuid $entry.Guid -ConfirmedGuid $script:SelectedGuid -PendingGuid $script:BootNextPendingGuid }
$isSelected = ($rowDisplay -eq 'selected')
$isPending = ($rowDisplay -eq 'pending')
if ($isPending) { $row.BackColor = [Drawing.Color]::FromArgb(46,40,27) }
elseif ($isSelected) { $row.BackColor = $script:ColorSelectedRow }
elseif ($isHidden) { $row.BackColor = [Drawing.Color]::FromArgb(27,27,27) }

$marker = New-Object System.Windows.Forms.Panel
$marker.Location = New-Object Drawing.Point(0, 0)
$marker.Size = New-Object Drawing.Size(3, $rowHeight)
$marker.BackColor = $script:ColorRow
if ($isPending) { $marker.BackColor = $script:ColorWarning }
elseif ($isSelected -or ($script:IsManageEntriesMode -and -not $isHidden)) { $marker.BackColor = $script:ColorAccent }
elseif ($isHidden) { $marker.BackColor = [Drawing.Color]::FromArgb(70,70,70) }
$marker.Tag = $entry.Guid
$marker.AllowDrop = $script:IsManageEntriesMode
$row.Controls.Add($marker)

$iconColor = if ($isHidden) { [Drawing.Color]::FromArgb(115,115,115) } else { $entry.Accent }
$titleColor = if ($isHidden) { [Drawing.Color]::FromArgb(175,175,175) } else { $script:ColorPrimary }
$subtitleColor = if ($isHidden) { [Drawing.Color]::FromArgb(155,155,155) } else { $script:ColorSecondary }

$icon = New-Label -Text $entry.Symbol -Font (New-Object Drawing.Font('Segoe UI Symbol', 18, [Drawing.FontStyle]::Regular)) `
    -ForeColor $iconColor -X 22 -Y 7 -Width 28 -Height 44
$icon.Name = 'BootTypeGlyph'
$icon.Tag = $entry.Guid
$icon.Cursor = [System.Windows.Forms.Cursors]::Hand
$icon.AllowDrop = $script:IsManageEntriesMode
if ($script:BootTypeToolTip -and $entry.TypeTooltip) {
    $typeHint = [string]$entry.TypeTooltip
    if ($isHidden) { $typeHint += [Environment]::NewLine + (Get-LocalizedString -Key 'Tooltip.HiddenType') }
    $icon.AccessibleDescription = $typeHint
    $script:BootTypeToolTip.SetToolTip($icon, $typeHint)
    # Native SetToolTip proved unreliable on the transparent symbol label
    # on the target PC. MouseHover explicitly shows the same tooltip and
    # MouseLeave closes it, while the semantic text remains on the circle only.
    $icon.Add_MouseHover({
        param($sender, $eventArgs)
        try {
            $text = [string]$script:BootTypeToolTip.GetToolTip($sender)
            if ($text) { $script:BootTypeToolTip.Show($text, $sender, 18, [Math]::Max(18, $sender.Height - 2), 8000) }
        } catch { }
    })
    $icon.Add_MouseLeave({ param($sender, $eventArgs) try { $script:BootTypeToolTip.Hide($sender) } catch { } })
}
$row.Controls.Add($icon)

$alias = if ($script:IsManageEntriesMode) {
    Get-EntryAlias -Guid ([string]$entry.Guid) -UseManageDraft
}
else {
    Get-EntryAlias -Guid ([string]$entry.Guid)
}
$rowText = Get-BootEntryRowText -Entry $entry
$titleWidth = if ($script:IsManageEntriesMode) { if ($aliasEditActive) { 318 } else { 220 } } else { 284 }
$titleText = [string]$rowText.Title
if (-not $script:IsManageEntriesMode) {
    $row.AccessibleRole = [System.Windows.Forms.AccessibleRole]::PushButton
    $row.AccessibleName = [string]$rowText.Title
    $row.AccessibleDescription = [string]$rowText.Subtitle
}
elseif (-not $aliasEditActive) {
    $row.AccessibleRole = [System.Windows.Forms.AccessibleRole]::ListItem
    $row.AccessibleName = [string]$rowText.Title
    $row.AccessibleDescription = Get-LocalizedString -Key 'Manage.KeyboardInstructions'
}
$title = New-Label -Text $titleText -Font (New-Object Drawing.Font('Segoe UI', 10.0, [Drawing.FontStyle]::Bold)) `
    -ForeColor $titleColor -X 58 -Y 6 -Width $titleWidth -Height 21
$title.Name = 'BootTitleLabel'
# At high DPI, WinForms AutoEllipsis can suppress the entire label if its
# vertical rectangle is considered insufficient. Keep text visible; the
# full name is also available in the tooltip and accessible description.
$title.AutoEllipsis = $false
$title.AccessibleDescription = [string]$titleText
if ($script:BootTypeToolTip) { $script:BootTypeToolTip.SetToolTip($title, [string]$titleText) }
$title.Tag = $entry.Guid
$title.Cursor = if ($aliasEditActive) { [System.Windows.Forms.Cursors]::Default } else { [System.Windows.Forms.Cursors]::Hand }
$title.AllowDrop = ($script:IsManageEntriesMode -and -not $aliasEditActive)
$row.Controls.Add($title)

$subtitle = $null
if (-not $aliasEditActive) {
    $subtitleWidth = if ($script:IsManageEntriesMode) { 220 } else { 284 }
    $subtitleText = [string]$rowText.Subtitle
    $subtitle = New-Label -Text $subtitleText -Font (New-Object Drawing.Font('Segoe UI', 9.0, [Drawing.FontStyle]::Regular)) `
        -ForeColor $subtitleColor -X 58 -Y 28 -Width $subtitleWidth -Height 26
    $subtitle.Name = 'BootSubtitleLabel'
    $subtitle.AutoEllipsis = $false
    $subtitle.AccessibleDescription = [string]$subtitleText
    if ($script:BootTypeToolTip) { $script:BootTypeToolTip.SetToolTip($subtitle, [string]$subtitleText) }
    $subtitle.Tag = $entry.Guid
    $subtitle.Cursor = [System.Windows.Forms.Cursors]::Hand
    $subtitle.AllowDrop = $script:IsManageEntriesMode
    $row.Controls.Add($subtitle)
}

    if ($script:IsManageEntriesMode) {
        if ($aliasEditActive) {
            Add-BootEntryAliasEditor -Row $row -Entry $entry -Alias $alias
            $rowControls = @()
        }
        else {
            $rowControls = @(Add-ManageBootEntryControls -Row $row -Entry $entry -IsHidden ([bool]$isHidden) -Marker $marker -Icon $icon -Title $title -Subtitle $subtitle)
        }
    }
    else {
        $rowControls = @(Add-NormalBootEntryControls -Row $row -Entry $entry -IsSelected ([bool]$isSelected) -Marker $marker -Icon $icon -Title $title -Subtitle $subtitle)
        Update-NormalBootEntryTooltips -Row $row -Entry $entry
    }

    if ($rowControls.Count -gt 0) {
        Connect-BootEntryRowInteractions -RowControls $rowControls -Handlers $Handlers
    }

    if ($script:IsManageEntriesMode -and -not $aliasEditActive) {
        Connect-ManageRowKeyboard -Row $row
    }
    if (-not $script:IsManageEntriesMode) {
        # Input keys are supplied by LenovoNormalBootKeyboardRow, not by
        # intercepting global Form shortcuts or the Manage Entries editor.
        $row.Add_KeyDown({
            param($sender,$eventArgs)
            if ($script:IsManageEntriesMode -or
                $eventArgs.Modifiers -ne [System.Windows.Forms.Keys]::None) { return }
            $key = $eventArgs.KeyCode
            if ($key -in @([System.Windows.Forms.Keys]::Up,
                           [System.Windows.Forms.Keys]::Down,
                           [System.Windows.Forms.Keys]::Home,
                           [System.Windows.Forms.Keys]::End)) {
                Move-NormalBootKeyboardFocus -Row $sender -Key $key
                $eventArgs.Handled = $true
                $eventArgs.SuppressKeyPress = $true
            }
            elseif ($key -eq [System.Windows.Forms.Keys]::Return -or
                    $key -eq [System.Windows.Forms.Keys]::Space) {
                # Arm exactly one selection for the matching KeyUp. Do not
                # SuppressKeyPress: WinForms also suppresses KeyUp for that
                # physical keystroke (Microsoft keyboard event contract).
                $eventArgs.Handled = $true
                $script:NormalBootActivationArmedRow = $sender
                $script:NormalBootActivationArmedKey = $key
            }
        })
        $row.Add_KeyUp({
            param($sender,$eventArgs)
            $armed = [object]::ReferenceEquals($script:NormalBootActivationArmedRow,$sender) -and
                ($script:NormalBootActivationArmedKey -eq $eventArgs.KeyCode)
            if ($armed) {
                $script:NormalBootActivationArmedRow = $null
                $script:NormalBootActivationArmedKey = [System.Windows.Forms.Keys]::None
            }
            if ($script:IsManageEntriesMode -or
                $eventArgs.Modifiers -ne [System.Windows.Forms.Keys]::None -or -not $armed) { return }
            if (($eventArgs.KeyCode -eq [System.Windows.Forms.Keys]::Return -or
                 $eventArgs.KeyCode -eq [System.Windows.Forms.Keys]::Space) -and
                $sender.Focused) {
                $eventArgs.Handled = $true
                Invoke-NormalBootTargetSelection -Guid ([string]$sender.Tag)
            }
        })
        $row.Add_LostFocus({
            param($sender,$eventArgs)
            if ([object]::ReferenceEquals($script:NormalBootActivationArmedRow,$sender)) {
                $script:NormalBootActivationArmedRow = $null
                $script:NormalBootActivationArmedKey = [System.Windows.Forms.Keys]::None
            }
        })
    }

    return [pscustomobject]@{
        Row = $row
        Height = $rowHeight
    }
}

function Update-BootEntryScrollLayout {
    param(
        [Parameter(Mandatory=$true)]$ListPanel,
        [Parameter(Mandatory=$true)]$ContentPanel,
        $ScrollBar,
        [Parameter(Mandatory=$true)][int]$ContentBottom,
        [Parameter(Mandatory=$true)][int]$BaseRowHeight,
        [Parameter(Mandatory=$true)][int]$RowGap
    )

$viewportHeight = $ListPanel.ClientSize.Height
$contentHeight = [Math]::Max($viewportHeight, $ContentBottom)
$ContentPanel.Size = New-Object Drawing.Size($ListPanel.ClientSize.Width, $contentHeight)
if ($ScrollBar) {
    $maxScroll = [Math]::Max(0, $contentHeight - $viewportHeight)
    $ScrollBar.LargeChange = [Math]::Max(1, $viewportHeight)
    $ScrollBar.SmallChange = $BaseRowHeight + $RowGap
    $ScrollBar.Maximum = $maxScroll
    $ScrollBar.Visible = ($maxScroll -gt 0)
    if (-not $ScrollBar.Visible) { $ScrollBar.Value = 0 }
    elseif ($ScrollBar.Value -gt $maxScroll) { $ScrollBar.Value = $maxScroll }
    $ContentPanel.Top = -1 * $ScrollBar.Value
}
}
