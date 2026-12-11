#requires -version 5.1
[CmdletBinding()]
param(
    [switch]$HideConsole,
    [switch]$BackgroundRefresh,
    [switch]$BootNextWorker,
    [switch]$DefaultTargetWorker,
    [string]$DefaultTargetGuid,
    [switch]$DefaultTargetClear,
    [string]$DefaultTargetResultPath,
    [string]$DefaultTargetProgressPath,
    [string]$BootNextGuid,
    [string]$BootNextResultPath,
    [string]$BackgroundResultPath,
    [switch]$BackgroundRefreshStorage,
    [switch]$BackgroundRefreshFirmware,
    [switch]$BackgroundRestartVerification,
    [switch]$UpdateCheck,
    [switch]$UpdatePrepare,
    [string]$UpdateResultPath,
    [string]$UpdateManifestPath,
    [string]$RuntimeSessionId
)

$ErrorActionPreference = 'Stop'

function Start-LenovoBootSelectorHidden {
    $launcherPath = Join-Path $PSScriptRoot 'Start-LenovoBootMenuTray.vbs'
    if (-not (Test-Path -LiteralPath $launcherPath)) { return $false }

    try {
        $wscriptPath = Join-Path $env:SystemRoot 'System32\wscript.exe'
        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = $wscriptPath
        $psi.Arguments = ('"{0}"' -f $launcherPath)
        $psi.UseShellExecute = $false
        $psi.CreateNoWindow = $true
        [void][System.Diagnostics.Process]::Start($psi)
        return $true
    }
    catch {
        return $false
    }
}

# LBS-17: pure localization is loaded before startup recovery so duplicate-instance
# and fatal-startup UI can honor the persisted locale safely.
# @include src/Core/Localization.ps1
# @include src/Core/EntryPreferences.ps1
# @include src/Core/PortablePreferences.ps1
# @include src/Core/SceneLibrary.ps1
# @include src/Core/SceneReadiness.ps1
# @include src/Core/SceneExecution.ps1
# @include src/Core/BootNextOwnership.ps1
# @include src/Core/BootNextSelectionState.ps1
# @include src/UI/StartupRecoveryDialog.ps1
# @include src/Infrastructure/InstanceActivation.ps1

# v0.2.18: The tray intentionally runs unelevated. Privileged firmware operations
# are delegated to fixed, pre-authorized Windows Scheduled Tasks. No custom EXE
# runs under SYSTEM.

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

# v0.3.3: item-local ToolStrip renderer coordinate hotfix; v0.2.22 TaskBroker security architecture remains unchanged.
Add-Type -TypeDefinition @"
using System;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Runtime.InteropServices;
using System.Windows.Forms;

public sealed class LenovoMenuColorTable : ProfessionalColorTable
{
    private readonly Color accent = Color.FromArgb(225, 37, 27);
    private readonly Color bg = Color.FromArgb(22, 22, 22);
    private readonly Color selected = Color.FromArgb(64, 31, 29);

    public LenovoMenuColorTable() { UseSystemColors = false; }
    public override Color ToolStripDropDownBackground { get { return bg; } }
    public override Color ImageMarginGradientBegin { get { return bg; } }
    public override Color ImageMarginGradientMiddle { get { return bg; } }
    public override Color ImageMarginGradientEnd { get { return bg; } }
    public override Color ImageMarginRevealedGradientBegin { get { return bg; } }
    public override Color ImageMarginRevealedGradientMiddle { get { return bg; } }
    public override Color ImageMarginRevealedGradientEnd { get { return bg; } }
    public override Color MenuBorder { get { return bg; } }
    public override Color MenuItemBorder { get { return selected; } }
    public override Color MenuItemSelected { get { return selected; } }
    public override Color MenuItemSelectedGradientBegin { get { return selected; } }
    public override Color MenuItemSelectedGradientEnd { get { return selected; } }
    public override Color MenuItemPressedGradientBegin { get { return selected; } }
    public override Color MenuItemPressedGradientMiddle { get { return selected; } }
    public override Color MenuItemPressedGradientEnd { get { return selected; } }
    public override Color SeparatorDark { get { return accent; } }
    public override Color SeparatorLight { get { return bg; } }
    public override Color CheckBackground { get { return bg; } }
    public override Color CheckSelectedBackground { get { return selected; } }
    public override Color CheckPressedBackground { get { return selected; } }
    public override Color ButtonSelectedHighlight { get { return selected; } }
    public override Color ButtonSelectedHighlightBorder { get { return selected; } }
    public override Color ToolStripBorder { get { return bg; } }
    public override Color ToolStripGradientBegin { get { return bg; } }
    public override Color ToolStripGradientMiddle { get { return bg; } }
    public override Color ToolStripGradientEnd { get { return bg; } }
}

// Small, deterministic country flags shared by the Language submenu and settings.
// Drawn locally at the active DPI; no emoji fonts, native image gutters or assets.
public static class LenovoLocaleFlags
{
    private const string MenuName = "LenovoLanguageDropDown";
    private static int Scale(int value, float dpi)
    {
        return Math.Max(1, (int)Math.Round(value * Math.Max(96f, dpi) / 96f));
    }

    // Graphics.DpiX is the native GDI pixel density of the paint surface.
    // Glyph dimensions use this density, not (font.SizeInPoints / 9), since
    // typographic point sizes must remain constant across monitor scales.

    public static string GetLocale(ToolStripItem item)
    {
        if (item == null || item.Owner == null || item.Owner.Name != MenuName)
            return null;
        if (item.Name == "LocaleFlag.en-US") return "en-US";
        if (item.Name == "LocaleFlag.de-DE") return "de-DE";
        return null;
    }

    public static Rectangle GetBounds(ToolStripItem item, Rectangle row, float dpi)
    {
        if (GetLocale(item) == null) return Rectangle.Empty;
        int width = Scale(16, dpi);
        int height = Scale(12, dpi);
        return new Rectangle(row.Left + Scale(10, dpi),
            row.Top + Math.Max(0, (row.Height - height) / 2), width, height);
    }

    public static int TextLeft(ToolStripItem item, Rectangle row, float dpi)
    {
        if (GetLocale(item) == null) return row.Left;
        return row.Left + Scale(34, dpi);
    }

    public static Rectangle GetTextBounds(ToolStripItem item, Rectangle row, float dpi)
    {
        if (GetLocale(item) == null) return Rectangle.Empty;
        int left = TextLeft(item, row, dpi);
        // Reserve the right-side checkmark independently of WinForms' original
        // TextRectangle. The native rectangle may be only a few pixels wide
        // because the menu deliberately suppresses the image/check gutters.
        int right = row.Right - Scale(32, dpi);
        return new Rectangle(left, row.Top, Math.Max(0, right - left), row.Height);
    }

    public static void Draw(Graphics g, ToolStripItem item, Rectangle row)
    {
        string locale = GetLocale(item);
        if (locale == null || g == null) return;
        DrawFlag(g, locale, GetBounds(item, row, g.DpiX));
    }

    public static void DrawFlag(Graphics g, string locale, Rectangle flag)
    {
        if (g == null || flag.Width <= 0 || flag.Height <= 0 ||
            (locale != "de-DE" && locale != "en-US")) return;
        GraphicsState saved = g.Save();
        try
        {
            g.SmoothingMode = SmoothingMode.None;
            g.SetClip(flag, CombineMode.Intersect);
            if (locale == "de-DE")
            {
                Color[] bands = { Color.Black, Color.FromArgb(221, 0, 0), Color.FromArgb(255, 206, 0) };
                for (int i = 0; i < bands.Length; i++)
                {
                    using (Brush brush = new SolidBrush(bands[i]))
                        g.FillRectangle(brush, new RectangleF(flag.Left, flag.Top + i * flag.Height / 3f,
                            flag.Width, flag.Height / 3f + 0.3f));
                }
            }
            else
            {
                using (Brush white = new SolidBrush(Color.White))
                    g.FillRectangle(white, flag);
                // Rasterize all thirteen official stripes onto the available pixels.
                // Pixel-center sampling keeps the first and last stripes red,
                // including at 16x12 where one logical stripe cannot get a row.
                using (Brush red = new SolidBrush(Color.FromArgb(178, 34, 52)))
                    for (int y = 0; y < flag.Height; y++)
                    {
                        int stripe = Math.Min(12, (int)Math.Floor((y + 0.5) * 13.0 / flag.Height));
                        if ((stripe % 2) == 0)
                            g.FillRectangle(red, flag.Left, flag.Top + y, flag.Width, 1);
                    }
                RectangleF canton = new RectangleF(flag.Left, flag.Top,
                    flag.Width * 0.47f, flag.Height * 7f / 13f);
                using (Brush blue = new SolidBrush(Color.FromArgb(60, 59, 110)))
                    g.FillRectangle(blue, canton);
                // At this icon size, light star dots are legible without tiny glyphs.
                using (Brush stars = new SolidBrush(Color.White))
                {
                    float dot = Math.Max(1f, g.DpiX / 96f);
                    for (int rowIndex = 0; rowIndex < 3; rowIndex++)
                        for (int col = 0; col < 3; col++)
                            g.FillRectangle(stars, canton.Left + (col + 0.5f) * canton.Width / 3f,
                                canton.Top + (rowIndex + 0.5f) * canton.Height / 3f, dot, dot);
                }
            }
        }
        finally { g.Restore(saved); }
    }
}

// LBS-270: action hover is independent of status, selection and operation ink.
// LBS-338: bounded, opaque satin material. The caller owns semantic state,
// geometry, hit testing and paint order. Every brush is owned by its caller.
public enum LenovoSatinRole { Card, Tab, Action, Chrome, SecondaryRow, GroupHeading }

public static class LenovoSatinMaterial
{
    private static Color Lift(Color color, int delta)
    {
        return Color.FromArgb(Math.Min(255,color.R+delta),Math.Min(255,color.G+delta),Math.Min(255,color.B+delta));
    }

    public static Brush CreateSurfaceBrush(Rectangle bounds, Color surface, LenovoSatinRole role, bool highContrast)
    {
        if (highContrast || bounds.Width<2 || bounds.Height<2)
            return new SolidBrush(surface);
        int lift=role==LenovoSatinRole.Card?22:role==LenovoSatinRole.Action?18:role==LenovoSatinRole.Tab?14:14;
        float depth=role==LenovoSatinRole.Card?0.24f:role==LenovoSatinRole.Action?0.88f:role==LenovoSatinRole.Tab?0.82f:0.10f;
        if (role==LenovoSatinRole.SecondaryRow) { lift=14; depth=0.42f; }
        else if (role==LenovoSatinRole.GroupHeading) { lift=10; depth=0.88f; }
        var brush=new LinearGradientBrush(bounds,Lift(surface,lift),surface,LinearGradientMode.Vertical);
        try {
            var blend=new ColorBlend(4);
            blend.Colors=new Color[]{Lift(surface,lift),Lift(surface,lift/2),surface,surface};
            blend.Positions=new float[]{0f,depth*0.36f,depth,1f};
            brush.InterpolationColors=blend;
            return brush;
        } catch { brush.Dispose(); throw; }
    }

    public static Brush CreateEdgeBrush(Rectangle bounds, Color lowerEdge, bool highContrast)
    {
        return CreateEdgeBrush(bounds,lowerEdge,36,highContrast);
    }

    // Neutral contours may use a restrained role-specific lift; semantic
    // hover/pressed/disabled and system-owned edges retain their prior path.
    public static Brush CreateEdgeBrush(Rectangle bounds, Color lowerEdge, int lift, bool highContrast)
    {
        if (highContrast || bounds.Width<2 || bounds.Height<2)
            return new SolidBrush(lowerEdge);
        return new LinearGradientBrush(bounds,Lift(lowerEdge,lift),lowerEdge,LinearGradientMode.Vertical);
    }

    // Native buttons keep native text, borders, default and focus paint.
    // The thin inner highlight belongs only to a neutral idle action.
    public static void DrawNeutralInnerEdge(Graphics g, Rectangle bounds, Color border, int inset)
    {
        if (SystemInformation.HighContrast || border.A==0 || border.R!=border.G || border.G!=border.B ||
            inset<1 || bounds.Width<=2*inset+4 || bounds.Height<=2*inset+4) return;
        using (var ink=new SolidBrush(Lift(border,24)))
            g.FillRectangle(ink,bounds.Left+inset+2,bounds.Top+inset,bounds.Width-2*inset-4,1);
    }

    // The independently compiled entry-row owner binds this typed painter once.
    // The semantic base color and the focus/drag/input owners remain unchanged.
    public static Action<Graphics,Rectangle,Color> SecondaryRowPainter { get { return PaintSecondaryRow; } }

    private static void PaintSecondaryRow(Graphics g, Rectangle bounds, Color surface)
    {
        bool hc=SystemInformation.HighContrast;
        using (Brush fill=CreateSurfaceBrush(bounds,surface,LenovoSatinRole.SecondaryRow,hc))
            g.FillRectangle(fill,bounds);
        if (!hc && bounds.Width>2 && bounds.Height>2)
            using (Brush edge=new SolidBrush(Lift(surface,20)))
                g.FillRectangle(edge,bounds.Left,bounds.Top,bounds.Width,1);
    }

    // The operation group ends use only a visual bottom-corner mask. The
    // native rectangle remains the hit/focus/keyboard owner for every state.
    public static void PaintGroupEnd(Graphics g, Rectangle b, Color surface, Color backdrop)
    {
        g.Clear(backdrop);
        if (b.Width<4 || b.Height<4) { g.Clear(surface); return; }
        int radius=Math.Max(1,Math.Min(Math.Min(b.Width/2,b.Height/2),(int)Math.Round(4f*g.DpiX/96f)));
        int d=2*radius;
        var saved=g.Save();
        try {
            g.SmoothingMode=SmoothingMode.AntiAlias;
            using (var path=new GraphicsPath())
            using (var fill=new SolidBrush(surface)) {
                path.AddLine(b.Left,b.Top,b.Right,b.Top);
                path.AddLine(b.Right,b.Top,b.Right,b.Bottom-radius);
                path.AddArc(b.Right-d,b.Bottom-d,d,d,0,90);
                path.AddArc(b.Left,b.Bottom-d,d,d,90,90);
                path.AddLine(b.Left,b.Bottom-radius,b.Left,b.Top);
                path.CloseFigure();
                g.FillPath(fill,path);
            }
        } finally { g.Restore(saved); }
    }

    public static Color RaisedNeutral(Color surface) { return Lift(surface,5); }
}

// The same noninteractive panel background serves chrome and filled passive
// summary cards. Native background painting remains authoritative for
// transparency, background images, and Windows High Contrast.
public class LenovoSatinSurfacePanel : Panel
{
    private readonly LenovoSatinRole materialRole;
    public LenovoSatinSurfacePanel(LenovoSatinRole role)
    {
        materialRole=role;
        SetStyle(ControlStyles.UserPaint|ControlStyles.AllPaintingInWmPaint|ControlStyles.OptimizedDoubleBuffer|ControlStyles.ResizeRedraw,true);
    }
    protected override void OnSystemColorsChanged(EventArgs e) {
        base.OnSystemColorsChanged(e); Invalidate(true);
    }
    protected override void OnPaintBackground(PaintEventArgs e)
    {
        if (SystemInformation.HighContrast || BackColor.A!=255 || BackgroundImage!=null) {
            base.OnPaintBackground(e);
            return;
        }
        using (var fill=LenovoSatinMaterial.CreateSurfaceBrush(ClientRectangle,BackColor,materialRole,false))
            e.Graphics.FillRectangle(fill,ClientRectangle);
    }
}
public sealed class LenovoSatinChromePanel : LenovoSatinSurfacePanel
{
    public LenovoSatinChromePanel() : base(LenovoSatinRole.Chrome) { }
}

// A passive native label, not a new focus or action target. Only the heading
// background receives rounded top corners; the existing hit/layout rectangles
// and child-control ownership of the settings rows are untouched.
public sealed class LenovoSatinGroupHeading : Label
{
    public static readonly Color DisplayInk=Color.FromArgb(255,118,109);
    private static readonly Color Surface=Color.FromArgb(37,37,37);
    private Color fallbackInk=Color.FromArgb(184,184,184);
    private int textInset=8;
    public bool PaintSurface { get; set; }
    public Color FallbackInk {
        get { return fallbackInk; }
        set { fallbackInk=value; ApplyPalette(); }
    }
    public int TextInset {
        get { return textInset; }
        set { textInset=Math.Max(0,value); ApplyPalette(); }
    }
    public LenovoSatinGroupHeading()
    {
        SetStyle(ControlStyles.UserPaint|ControlStyles.AllPaintingInWmPaint|ControlStyles.OptimizedDoubleBuffer|ControlStyles.ResizeRedraw,true);
        BackColor=Color.Transparent;
        TabStop=false;
        PaintSurface=true;
        ApplyPalette();
    }
    private void ApplyPalette()
    {
        bool hc=SystemInformation.HighContrast;
        ForeColor=hc?fallbackInk:DisplayInk;
        Padding=new Padding(hc?0:textInset,0,0,0);
    }
    protected override void OnSystemColorsChanged(EventArgs e)
    {
        base.OnSystemColorsChanged(e);
        ApplyPalette();
        Invalidate();
    }
    protected override void OnPaintBackground(PaintEventArgs e)
    {
        base.OnPaintBackground(e);
        Rectangle b=ClientRectangle;
        if (!PaintSurface || SystemInformation.HighContrast || b.Width<4 || b.Height<4) return;
        int radius=Math.Max(1,Math.Min(Math.Min(b.Width/2,b.Height/2),(int)Math.Round(4f*e.Graphics.DpiX/96f)));
        int d=2*radius;
        var saved=e.Graphics.Save();
        try {
            e.Graphics.SmoothingMode=SmoothingMode.AntiAlias;
            using (var path=new GraphicsPath())
            using (var fill=LenovoSatinMaterial.CreateSurfaceBrush(b,Surface,LenovoSatinRole.GroupHeading,false)) {
                path.AddArc(b.Left,b.Top,d,d,180,90);
                path.AddArc(b.Right-d,b.Top,d,d,270,90);
                path.AddLine(b.Right,b.Top+radius,b.Right,b.Bottom);
                path.AddLine(b.Right,b.Bottom,b.Left,b.Bottom);
                path.AddLine(b.Left,b.Bottom,b.Left,b.Top+radius);
                path.CloseFigure();
                e.Graphics.FillPath(fill,path);
            }
        } finally { e.Graphics.Restore(saved); }
    }
}

public static class LenovoInteractionPalette
{
    public static readonly Color Hover = Color.FromArgb(255,110,102);
    public static readonly Color Normal = Color.FromArgb(184,184,184);
    public static readonly Color Disabled = Color.FromArgb(119,119,119);
    public static readonly Color DisabledText = Color.FromArgb(146,146,146);
    public static readonly Color Active = Color.FromArgb(225,37,27);
    // The full-frame and inline treatments share a single hover token.
    // Keep both pure white and the configured #FCFCFC text at >= 4.5:1.
    public static readonly Color PrimaryHover = Color.FromArgb(225,41,32);
    public static Color Tint(Color surface)
    {
        return Color.FromArgb((int)Math.Round(surface.R*0.88+Hover.R*0.12),
            (int)Math.Round(surface.G*0.88+Hover.G*0.12),
            (int)Math.Round(surface.B*0.88+Hover.B*0.12));
    }
    public static Color ButtonHoverSurface(Color surface)
    {
        return surface.ToArgb() == Active.ToArgb() ? PrimaryHover : Tint(surface);
    }
    public static void DrawHoverFrame(Graphics g, Rectangle bounds, int inset)
    {
        if (SystemInformation.HighContrast) return;
        int line = Math.Max(1,(int)Math.Round(g.DpiX / 96f));
        bounds.Inflate(-inset*line,-inset*line);
        if (bounds.Width < 2*line || bounds.Height < 2*line) return;
        using (Brush brush = new SolidBrush(Hover)) {
            g.FillRectangle(brush,bounds.Left,bounds.Top,bounds.Width,line);
            g.FillRectangle(brush,bounds.Left,bounds.Bottom-line,bounds.Width,line);
            g.FillRectangle(brush,bounds.Left,bounds.Top+line,line,bounds.Height-2*line);
            g.FillRectangle(brush,bounds.Right-line,bounds.Top+line,line,bounds.Height-2*line);
        }
    }
    public static void DrawInlineUnderline(Graphics g, Rectangle bounds, string text, Font font)
    { DrawInlineUnderline(g,bounds,text,font,false); }
    public static void DrawInlineUnderline(Graphics g, Rectangle bounds, string text, Font font, bool leftAligned)
    {
        if (SystemInformation.HighContrast || bounds.Width < 6 || bounds.Height < 6) return;
        int px=Math.Max(1,(int)Math.Round(g.DpiX / 96f));
        int width=Math.Min(bounds.Width-4*px,TextRenderer.MeasureText(g,text,font,
            new Size(bounds.Width,bounds.Height),TextFormatFlags.SingleLine|TextFormatFlags.NoPadding).Width);
        if (width <= 0) return;
        using (Brush brush=new SolidBrush(Hover))
            g.FillRectangle(brush,leftAligned ? bounds.Left+2*px : bounds.Left+(bounds.Width-width)/2,bounds.Bottom-3*px,width,2*px);
    }
    public static void DrawIconHalo(Graphics g, Rectangle bounds)
    {
        if (SystemInformation.HighContrast) return;
        int side=Math.Min(bounds.Width,bounds.Height);
        int inset=Math.Max(2,side/10);
        side-=2*inset;
        if (side <= 0) return;
        var state=g.Save();
        try {
            g.SmoothingMode=System.Drawing.Drawing2D.SmoothingMode.AntiAlias;
            using (Brush brush=new SolidBrush(Color.FromArgb(31,Hover)))
                g.FillEllipse(brush,bounds.Left+(bounds.Width-side)/2,bounds.Top+(bounds.Height-side)/2,side,side);
        } finally { g.Restore(state); }
    }
}

// LBS-274: semantic status ink is independent of interaction and selection.
public enum LenovoStatusKind { Success, Warning, Error, Info, Busy, Unknown }

public static class LenovoStatusIconRenderer
{
    public static Color Ink(LenovoStatusKind kind, bool highContrast)
    {
        if (highContrast) return SystemColors.WindowText;
        switch (kind) {
            case LenovoStatusKind.Success: return Color.FromArgb(129,184,149);
            case LenovoStatusKind.Warning: return Color.FromArgb(234,182,94);
            case LenovoStatusKind.Error: return Color.FromArgb(240,93,85);
            case LenovoStatusKind.Info: return Color.FromArgb(120,169,227);
            case LenovoStatusKind.Busy: return Color.FromArgb(184,194,206);
            case LenovoStatusKind.Unknown: return Color.FromArgb(153,153,153);
            default: throw new ArgumentOutOfRangeException("kind");
        }
    }

    // All coordinates use the approved 32-unit optical reference.
    // The host supplies its actual layout scale, not a second font/DPI multiplier.
    public static void Draw(Graphics g, Rectangle bounds, int designSize,
                            float scale, LenovoStatusKind kind, bool highContrast)
    {
        float stroke;
        switch (designSize) {
            case 16: stroke=1.5f; break;
            case 24: stroke=2f; break;
            case 40: stroke=3f; break;
            default: throw new ArgumentOutOfRangeException("designSize");
        }
        float side=Math.Min(designSize*scale,Math.Min(bounds.Width,bounds.Height));
        if (side < 2f) return;
        Color ink=Ink(kind,highContrast);
        var saved=g.Save();
        try {
            g.SetClip(bounds,System.Drawing.Drawing2D.CombineMode.Intersect);
            g.TranslateTransform(bounds.Left+(bounds.Width-side)/2f,bounds.Top+(bounds.Height-side)/2f);
            g.ScaleTransform(side/32f,side/32f);
            g.SmoothingMode=System.Drawing.Drawing2D.SmoothingMode.AntiAlias;
            using (Pen p=new Pen(ink,stroke*32f/designSize)) {
                p.StartCap=p.EndCap=System.Drawing.Drawing2D.LineCap.Round;
                p.LineJoin=System.Drawing.Drawing2D.LineJoin.Round;
                if (kind==LenovoStatusKind.Warning) {
                    using (var triangle=new System.Drawing.Drawing2D.GraphicsPath()) {
                        triangle.StartFigure();
                        triangle.AddLine(14.4f,4.1f,3f,24.5f);
                        triangle.AddBezier(3f,24.5f,1.5f,27.5f,2.5f,28f,5f,28f);
                        triangle.AddLine(5f,28f,27f,28f);
                        triangle.AddBezier(27f,28f,29.5f,28f,30.5f,27.5f,29f,24.5f);
                        triangle.AddLine(29f,24.5f,17.6f,4.1f);
                        triangle.AddBezier(17.6f,4.1f,16.7f,2.4f,15.3f,2.4f,14.4f,4.1f);
                        triangle.CloseFigure();
                        g.DrawPath(p,triangle);
                    }
                    g.DrawLine(p,16f,11f,16f,19f);
                    Dot(g,p,16f,23f);
                } else if (kind==LenovoStatusKind.Busy) {
                    if (!highContrast) {
                        using (Pen track=new Pen(Color.FromArgb(56,ink),p.Width))
                            g.DrawEllipse(track,3f,3f,26f,26f);
                    }
                    g.DrawArc(p,3f,3f,26f,26f,-90f,270f);
                } else {
                    g.DrawEllipse(p,3f,3f,26f,26f);
                    switch (kind) {
                        case LenovoStatusKind.Success:
                            g.DrawLines(p,new PointF[] {new PointF(9.5f,16f),new PointF(14f,20.5f),new PointF(22.5f,11.5f)});
                            break;
                        case LenovoStatusKind.Error:
                            g.DrawLine(p,11f,11f,21f,21f);
                            g.DrawLine(p,21f,11f,11f,21f);
                            break;
                        case LenovoStatusKind.Info:
                            g.DrawLine(p,16f,14f,16f,22f);
                            Dot(g,p,16f,9.5f);
                            break;
                        case LenovoStatusKind.Unknown:
                            using (var question=new System.Drawing.Drawing2D.GraphicsPath()) {
                                question.AddBezier(11.5f,11f,11.5f,5f,20.5f,5f,20.5f,11f);
                                question.AddBezier(20.5f,11f,20.5f,15f,16f,15f,16f,19f);
                                g.DrawPath(p,question);
                            }
                            Dot(g,p,16f,23f);
                            break;
                    }
                }
            }
        } finally { g.Restore(saved); }
    }

    private static void Dot(Graphics g, Pen p, float x, float y)
    {
        using (Brush b=new SolidBrush(p.Color))
            g.FillEllipse(b,x-p.Width/2f,y-p.Width/2f,p.Width,p.Width);
    }
}

// A native non-selectable Label: no action, timer, font glyph or image cache.
// Existing layout owners retain control of the physical bounds.
public sealed class LenovoStatusIcon : Label
{
    private LenovoStatusKind kind;
    private readonly int designSize;
    private readonly int designHostWidth;
    public LenovoStatusIcon(LenovoStatusKind value, int size, int hostWidth)
    {
        if (size!=16 && size!=24 && size!=40) throw new ArgumentOutOfRangeException("size");
        if (hostWidth<=0) throw new ArgumentOutOfRangeException("hostWidth");
        designSize=size; designHostWidth=hostWidth;
        AutoSize=false; TabStop=false; UseMnemonic=false;
        AccessibleRole=AccessibleRole.StaticText;
        BackColor=Color.Transparent;
        kind=value;
        ForeColor=LenovoStatusIconRenderer.Ink(kind,SystemInformation.HighContrast);
        SetStyle(ControlStyles.ResizeRedraw,true);
    }
    public LenovoStatusKind Kind {
        get { return kind; }
        set {
            if (kind==value) return;
            kind=value;
            ForeColor=LenovoStatusIconRenderer.Ink(kind,SystemInformation.HighContrast);
            Invalidate();
        }
    }
    public int DesignSize { get { return designSize; } }
    protected override void OnSystemColorsChanged(EventArgs e) {
        base.OnSystemColorsChanged(e);
        ForeColor=LenovoStatusIconRenderer.Ink(kind,SystemInformation.HighContrast);
        Invalidate();
    }
    protected override void OnPaintBackground(PaintEventArgs e) {
        if (SystemInformation.HighContrast) {
            using (Brush b=new SolidBrush(SystemColors.Window)) e.Graphics.FillRectangle(b,ClientRectangle);
        } else base.OnPaintBackground(e);
    }
    protected override void OnPaint(PaintEventArgs e) {
        base.OnPaint(e);
        LenovoStatusIconRenderer.Draw(e.Graphics,ClientRectangle,designSize,
            ClientSize.Width/(float)designHostWidth,kind,SystemInformation.HighContrast);
    }
}

// LBS-310: paint-only keyboard cue roles. Existing controls retain their
// native focus/admission policy, selection, hover, press and default state.
// Adaptive Satin: one normal-theme ink, geometry selected by the real
// paint owner. The role argument remains compatible with existing consumers.
public enum LenovoFocusRole { Neutral, Selected, Primary }
public enum LenovoFocusGeometry { Contour, Circle, Capsule, Tab, Corners, Underline, Brackets }
public static class LenovoFocusInk
{
    public static Color Ink(LenovoFocusRole role) { return Color.FromArgb(228,230,233); }

    // LBS-355: one transient modality owner per application UI thread.
    // Observe queued application messages without consuming/replaying input
    // or altering native focus, activation, selection or OS-wide UI state.
    [ThreadStatic] private static InputModalityFilter modality;
    private sealed class InputModalityFilter : IMessageFilter {
        internal bool Pointer;
        public bool PreFilterMessage(ref Message message) {
            int id=message.Msg;
            bool pointer=id==0x201 || id==0x203 || id==0x204 || id==0x206 ||
                id==0x207 || id==0x209 || id==0x20B || id==0x20D ||
                id==0x20A || id==0x20E;
            bool keyboard=id==0x100 || id==0x104;
            if (!pointer && !keyboard) return false;
            Control target=Control.FromChildHandle(message.HWnd);
            if (target!=null && !target.IsDisposed) ChangeModality(pointer,target);
            return false;
        }
    }
    public static void InstallInputModality() {
        if (modality!=null) return;
        modality=new InputModalityFilter();
        Application.AddMessageFilter(modality);
    }
    public static void RemoveInputModality() {
        if (modality==null) return;
        Application.RemoveMessageFilter(modality);
        modality=null;
    }
    public static bool KeyboardCueVisible(bool legacy) {
        return modality==null || SystemInformation.HighContrast ? legacy : !modality.Pointer;
    }
    // Bound to independently compiled row types; isolated row-only fixtures
    // retain their pre-existing local cue policy when no UI filter is installed.
    public static readonly Func<bool,bool> KeyboardVisibilityProvider=KeyboardCueVisible;
    public static void NotePointerInput() { ChangeModality(true,null); }
    private static void ChangeModality(bool pointer, Control target) {
        if (modality==null || modality.Pointer==pointer) return;
        modality.Pointer=pointer;
        foreach (Form form in Application.OpenForms) InvalidateModalityPath(form);
        // ToolStrip-hosted choices are not necessarily in OpenForms.
        for (Control c=target;c!=null;c=c.Parent) {
            if (c.IsDisposed) break;
            if (c.ContainsFocus) InvalidateModalityPath(c);
        }
    }
    private static void InvalidateModalityPath(Control control) {
        if (control==null || control.IsDisposed || !control.ContainsFocus) return;
        if (control.Focused) {
            control.Invalidate();
            // The real native editor owns caret/selection. Its parent and
            // underline sibling own the separate decorative focus cue.
            if (control is TextBoxBase && control.Parent!=null)
                control.Parent.Invalidate(true);
            return;
        }
        foreach (Control child in control.Controls) {
            if (child.ContainsFocus) { InvalidateModalityPath(child); break; }
        }
    }

    public static Rectangle Inset(Rectangle bounds, float scale, float units) {
        int inset=Math.Max(1,(int)Math.Round(units*scale));
        bounds.Inflate(-inset,-inset);
        return bounds;
    }
    // Resolve the real visible client surface in screen coordinates. Only
    // the two known overlay owners can reserve a scrollbar footprint;
    // ordinary rows and the scene dropdown's already reserved gutter do not.
    public static Rectangle VisibleClientBounds(Control control) {
        if (control==null || control.IsDisposed || !control.Visible) return Rectangle.Empty;
        if (!control.IsHandleCreated) return control.ClientRectangle;
        Rectangle visible=control.RectangleToScreen(control.ClientRectangle);
        for (Control child=control; child.Parent!=null; child=child.Parent) {
            Control parent=child.Parent;
            if (!parent.Visible || !parent.IsHandleCreated) return Rectangle.Empty;
            visible=Rectangle.Intersect(visible,parent.RectangleToScreen(parent.ClientRectangle));
            if (visible.Width<=0 || visible.Height<=0) return Rectangle.Empty;
            string overlayName=parent.Name=="EntryList" && child.Name=="EntryContent"?"EntryScroll":
                parent.Name=="AuxiliaryViewport" && child.Name=="AuxiliaryBody"?"AuxiliaryScroll":null;
            Control overlay=overlayName==null?null:parent.Controls[overlayName];
            if (overlay!=null && overlay.Visible && overlay.IsHandleCreated &&
                parent.Controls.GetChildIndex(overlay)<parent.Controls.GetChildIndex(child)) {
                Rectangle cover=Rectangle.Intersect(visible,overlay.RectangleToScreen(overlay.ClientRectangle));
                if (cover.Width>0 && cover.Height>0) {
                    int leftSpace=cover.Left-visible.Left,rightSpace=visible.Right-cover.Right;
                    // Current overlay tracks occupy the right edge. Respect
                    // the measured footprint, even if layout moves it.
                    if (leftSpace>=rightSpace)
                        visible=Rectangle.FromLTRB(visible.Left,visible.Top,cover.Left,visible.Bottom);
                    else
                        visible=Rectangle.FromLTRB(cover.Right,visible.Top,visible.Right,visible.Bottom);
                    if (visible.Width<=0 || visible.Height<=0) return Rectangle.Empty;
                }
            }
        }
        return control.RectangleToClient(visible);
    }
    // The independently compiled row paint owner uses the same production
    // geometry provider without acquiring a new dependency in row-only tests.
    public static readonly Func<Control,Rectangle> VisibleBoundsProvider=VisibleClientBounds;
    public static void InvalidateFocusedDescendant(Control control) {
        if (control==null || control.IsDisposed || !control.ContainsFocus) return;
        if (control.Focused) { control.Invalidate(); return; }
        foreach (Control child in control.Controls) {
            if (child.ContainsFocus) { InvalidateFocusedDescendant(child); break; }
        }
    }
    public static Rectangle ActionContourBounds(Rectangle bounds,float scale,int contentWidth,int contentHeight) {
        int baseline=Math.Max(1,(int)Math.Round(3f*scale));
        int preferred=Math.Max(baseline,(int)Math.Round(4f*scale));
        // Extra separation is admitted only when the centered content has
        // enough clearance for the complete stroke. Compact controls retain
        // the previously qualified contour; no content or hit-area resizing.
        float margin=Math.Min((bounds.Width-contentWidth)/2f,(bounds.Height-contentHeight)/2f);
        int safe=(int)Math.Floor(margin-Math.Max(.75f,.75f*scale));
        int inset=Math.Min(preferred,Math.Max(baseline,safe));
        bounds.Inflate(-inset,-inset);
        return bounds;
    }
    public static Rectangle InlineBounds(Graphics g, Rectangle bounds, string text, Font font, bool leftAligned, float scale) {
        int gap=Math.Max(2,(int)Math.Round(5f*scale));
        int edge=Math.Max(1,(int)Math.Round(2f*scale));
        int textWidth=Math.Min(Math.Max(1,bounds.Width-2*edge),TextRenderer.MeasureText(g,text??String.Empty,font,
            new Size(32767,Math.Max(1,bounds.Height)),TextFormatFlags.SingleLine|TextFormatFlags.NoPadding|TextFormatFlags.NoPrefix).Width);
        int left=leftAligned?bounds.Left+edge:bounds.Left+(bounds.Width-textWidth)/2;
        int x=Math.Max(bounds.Left+edge,left-gap);
        int right=Math.Min(bounds.Right-edge,left+textWidth+gap);
        // A short mark around the optical middle of the caption, rather
        // than a mechanical bracket spanning the full native line height.
        int h=Math.Min(bounds.Height-2*edge,Math.Max(5,(int)Math.Round(font.Height*.65f)));
        return new Rectangle(x,bounds.Top+(bounds.Height-h)/2,Math.Max(1,right-x),Math.Max(1,h));
    }
    public static void Draw(Graphics g, Rectangle focus, float scale, LenovoFocusRole role,
        bool highContrast, Color nativeForeground, Color nativeBackground) {
        DrawGeometry(g,focus,scale,LenovoFocusGeometry.Contour,highContrast,nativeForeground,nativeBackground);
    }
    public static void DrawGeometry(Graphics g, Rectangle focus, float scale, LenovoFocusGeometry geometry,
        bool highContrast, Color nativeForeground, Color nativeBackground) {
        if (focus.Width<4 || focus.Height<4) return;
        // High Contrast remains system-owned, irrespective of regular-theme geometry.
        if (highContrast) {
            ControlPaint.DrawFocusRectangle(g,focus,nativeForeground,nativeBackground);
            return;
        }
        float x=focus.Left,y=focus.Top,w=focus.Width-1,h=focus.Height-1;
        float right=x+w,bottom=y+h;
        bool shortInk=geometry==LenovoFocusGeometry.Corners || geometry==LenovoFocusGeometry.Underline;
        var state=g.Save();
        try {
            g.SmoothingMode=SmoothingMode.AntiAlias;
            using(var pen=new Pen(Ink(LenovoFocusRole.Neutral),Math.Max(1.25f,(shortInk?1.5f:1.25f)*scale))) {
                pen.StartCap=pen.EndCap=LineCap.Round;
                pen.LineJoin=LineJoin.Round;
                switch(geometry) {
                    case LenovoFocusGeometry.Circle:
                        float side=Math.Min(w,h);
                        g.DrawEllipse(pen,x+(w-side)/2f,y+(h-side)/2f,side,side);
                        break;
                    case LenovoFocusGeometry.Tab:
                        // Match the existing open curved tab contour; never stroke its seam.
                        float extra=Math.Min(w/8f,3f*scale);
                        float left=x+extra,end=right-extra;
                        float shoulder=Math.Min((end-left)/4f,14f*scale);
                        using(var path=new GraphicsPath()) {
                            path.AddBezier(left,bottom,left+shoulder*.5f,bottom,left+shoulder*.5f,y,left+shoulder,y);
                            path.AddLine(left+shoulder,y,end-shoulder,y);
                            path.AddBezier(end-shoulder,y,end-shoulder*.5f,y,end-shoulder*.5f,bottom,end,bottom);
                            g.DrawPath(pen,path);
                        }
                        break;
                    case LenovoFocusGeometry.Corners:
                        float a=Math.Min(w/5f,12f*scale),b=Math.Min(h/4f,7f*scale);
                        g.DrawLines(pen,new PointF[]{new PointF(x,y+b),new PointF(x,y),new PointF(x+a,y)});
                        g.DrawLines(pen,new PointF[]{new PointF(right-a,y),new PointF(right,y),new PointF(right,y+b)});
                        g.DrawLines(pen,new PointF[]{new PointF(x,bottom-b),new PointF(x,bottom),new PointF(x+a,bottom)});
                        g.DrawLines(pen,new PointF[]{new PointF(right-a,bottom),new PointF(right,bottom),new PointF(right,bottom-b)});
                        break;
                    case LenovoFocusGeometry.Underline:
                        g.DrawLine(pen,x,bottom,right,bottom);
                        break;
                    case LenovoFocusGeometry.Brackets:
                        float arm=Math.Min(w/8f,2.5f*scale);
                        float turn=Math.Min(h/3f,Math.Max(1f,2.5f*scale));
                        using(var path=new GraphicsPath()) {
                            path.AddBezier(x+arm,y,x+arm*.35f,y,x,y+turn*.35f,x,y+turn);
                            path.AddLine(x,y+turn,x,bottom-turn);
                            path.AddBezier(x,bottom-turn,x,bottom-turn*.35f,x+arm*.35f,bottom,x+arm,bottom);
                            path.StartFigure();
                            path.AddBezier(right-arm,y,right-arm*.35f,y,right,y+turn*.35f,right,y+turn);
                            path.AddLine(right,y+turn,right,bottom-turn);
                            path.AddBezier(right,bottom-turn,right,bottom-turn*.35f,right-arm*.35f,bottom,right-arm,bottom);
                            g.DrawPath(pen,path);
                        }
                        break;
                    default:
                        float diameter=geometry==LenovoFocusGeometry.Capsule?Math.Min(w,h):Math.Min(Math.Min(w,h),Math.Max(2f,4f*scale));
                        using(var path=new GraphicsPath()) {
                            path.AddArc(x,y,diameter,diameter,180,90);
                            path.AddArc(right-diameter,y,diameter,diameter,270,90);
                            path.AddArc(right-diameter,bottom-diameter,diameter,diameter,0,90);
                            path.AddArc(x,bottom-diameter,diameter,diameter,90,90);
                            path.CloseFigure();
                            g.DrawPath(pen,path);
                        }
                        break;
                }
            }
        } finally { g.Restore(state); }
    }
}

// Normal flat native buttons retain ButtonBase input, accessibility and
// default/pressed paint. Suppress only the old focus adornment during that
// one base paint, never the control's actual focus or system UI-cue state.
public class LenovoFocusButton : Button
{
    public LenovoFocusGeometry FocusGeometry { get; set; }
    private bool paintingNativeBody;
    protected override bool ShowFocusCues {
        get { return !paintingNativeBody && LenovoFocusInk.KeyboardCueVisible(base.ShowFocusCues); }
    }
    private bool UsesModernFocus {
        get { return FlatStyle==FlatStyle.Flat && !SystemInformation.HighContrast; }
    }
    protected void PaintNativeBody(PaintEventArgs e) {
        paintingNativeBody=UsesModernFocus;
        try { base.OnPaint(e); }
        finally { paintingNativeBody=false; }
    }
    protected void PaintModernFocus(PaintEventArgs e, LenovoFocusRole role) {
        PaintModernFocus(e,role,FocusGeometry);
    }
    protected void PaintModernFocus(PaintEventArgs e, LenovoFocusRole role, LenovoFocusGeometry geometry) {
        if (!UsesModernFocus || !Enabled || !Focused || !ShowFocusCues) return;
        float scale=Math.Max(1f,e.Graphics.DpiX/96f);
        Rectangle bounds=geometry==LenovoFocusGeometry.Brackets
            ? LenovoFocusInk.InlineBounds(e.Graphics,ClientRectangle,Text,Font,TextAlign==ContentAlignment.MiddleLeft,scale)
            : LenovoFocusInk.Inset(ClientRectangle,scale,3f);
        if (geometry==LenovoFocusGeometry.Contour && TextAlign==ContentAlignment.MiddleCenter &&
            Image==null && !String.IsNullOrEmpty(Text)) {
            Size text=TextRenderer.MeasureText(e.Graphics,Text,Font,new Size(32767,Math.Max(1,Height)),
                TextFormatFlags.SingleLine|TextFormatFlags.NoPadding|TextFormatFlags.NoPrefix);
            bounds=LenovoFocusInk.ActionContourBounds(ClientRectangle,scale,text.Width+Padding.Horizontal,
                Math.Max(Font.Height,text.Height)+Padding.Vertical);
        }
        LenovoFocusInk.DrawGeometry(e.Graphics,bounds,scale,geometry,false,ForeColor,BackColor);
    }
    protected override void OnPaint(PaintEventArgs e) {
        PaintNativeBody(e);
        PaintModernFocus(e,LenovoFocusRole.Neutral);
    }
    protected override void OnGotFocus(EventArgs e) { base.OnGotFocus(e); Invalidate(); }
    protected override void OnLostFocus(EventArgs e) { base.OnLostFocus(e); Invalidate(); }
    protected override void OnChangeUICues(UICuesEventArgs e) { base.OnChangeUICues(e); Invalidate(); }
    protected override void OnSystemColorsChanged(EventArgs e) { base.OnSystemColorsChanged(e); Invalidate(); }
}

// Scene radio groups retain native exclusive checking and navigation. The
// native Paint event draws existing symbol/selection/hover ink first; one
// focus owner then overlays the inner perimeter in the normal dark theme.
public sealed class LenovoSceneFocusRadioButton : RadioButton
{
    private bool paintingNativeBody;
    public bool AlwaysShowFocusedCue { get; set; }
    public LenovoFocusGeometry FocusGeometry { get; set; }
    protected override bool ShowFocusCues {
        get { return !paintingNativeBody && LenovoFocusInk.KeyboardCueVisible(base.ShowFocusCues); }
    }
    protected override void OnPaint(PaintEventArgs e) {
        bool hc=SystemInformation.HighContrast;
        paintingNativeBody=!hc && FlatStyle==FlatStyle.Flat;
        try { base.OnPaint(e); }
        finally { paintingNativeBody=false; }
        if(!Enabled || !Focused || !LenovoFocusInk.KeyboardCueVisible(AlwaysShowFocusedCue || ShowFocusCues)) return;
        // A symbol's historical always-visible focus is preserved even if
        // the system hides ordinary native cues. Never duplicate a native
        // High Contrast cue that was already painted by RadioButton.
        if(hc && ShowFocusCues) return;
        if(!hc && FlatStyle!=FlatStyle.Flat) return;
        float scale=Math.Max(0.1f,Height/32f);
        LenovoFocusInk.DrawGeometry(e.Graphics,LenovoFocusInk.Inset(ClientRectangle,scale,3f),scale,
            FocusGeometry,hc,
            Checked?SystemColors.HighlightText:SystemColors.ControlText,
            Checked?SystemColors.Highlight:SystemColors.Control);
    }
    protected override void OnGotFocus(EventArgs e) { base.OnGotFocus(e); Invalidate(); }
    protected override void OnLostFocus(EventArgs e) { base.OnLostFocus(e); Invalidate(); }
    protected override void OnChangeUICues(UICuesEventArgs e) { base.OnChangeUICues(e); Invalidate(); }
}

// Native Button retains input, accessibility, DialogResult and default painting.
// Pointer appearance and the normal-theme focus adornment are independent.
public sealed class LenovoActionButton : LenovoFocusButton
{
    public bool InlineAction { get; set; }
    public bool PreserveSelection { get; set; }
    // The independently compiled common action owner has no scene-type dependency.
    public Func<LenovoActionButton,PaintEventArgs,bool,bool,bool> SceneThemePaint { get; set; }
    public event PaintEventHandler SceneThemePaintGlyph;
    // LBS-297: opt-in painted icon for the existing 32x31 design-unit segment.
    public bool DrawDropdownTriangle { get; set; }
    private bool hovered, styled, keyPressed, mousePressed;
    private Color oldSurface, oldInk;
    // LBS-274: opt-in status feedback on the copy action only. Keep the
    // native button's text, focus, hit target and hover/pressed behavior.
    private LenovoStatusKind? feedbackKind;
    private Padding feedbackIdlePadding;
    public bool HasStatusFeedback { get { return feedbackKind.HasValue; } }
    public LenovoStatusKind StatusFeedbackKind { get { return feedbackKind.GetValueOrDefault(); } }
    private float FeedbackScale { get { return ClientSize.Height/34f; } }
    private int FeedbackReserve { get { return Math.Max(1,(int)Math.Round(24f*FeedbackScale)); } }
    public void SetStatusFeedback(LenovoStatusKind value) {
        if (!feedbackKind.HasValue) feedbackIdlePadding=Padding;
        feedbackKind=value;
        UpdateFeedbackPadding();
        ForeColor=LenovoStatusIconRenderer.Ink(value,SystemInformation.HighContrast);
        Invalidate();
    }
    public void ClearStatusFeedback() {
        if (!feedbackKind.HasValue) return;
        feedbackKind=null;
        Padding=feedbackIdlePadding;
        Invalidate();
    }
    private void UpdateFeedbackPadding() {
        if (!feedbackKind.HasValue) return;
        Padding=new Padding(feedbackIdlePadding.Left,feedbackIdlePadding.Top,
            feedbackIdlePadding.Right+FeedbackReserve,feedbackIdlePadding.Bottom);
    }
    protected override void OnSizeChanged(EventArgs e) {
        base.OnSizeChanged(e);
        UpdateFeedbackPadding();
    }
    private void DrawStatusFeedback(Graphics g) {
        if (!feedbackKind.HasValue) return;
        int reserve=FeedbackReserve;
        int right=ClientSize.Width-feedbackIdlePadding.Right;
        Rectangle bounds=new Rectangle(right-reserve,0,reserve,ClientSize.Height);
        bool highContrast=SystemInformation.HighContrast;
        if (highContrast) {
            int side=Math.Min(reserve,Math.Max(1,(int)Math.Round(16f*FeedbackScale)));
            using (Brush b=new SolidBrush(SystemColors.Window))
                g.FillRectangle(b,bounds.Left+(bounds.Width-side)/2,bounds.Top+(bounds.Height-side)/2,side,side);
        }
        LenovoStatusIconRenderer.Draw(g,bounds,16,FeedbackScale,feedbackKind.Value,highContrast);
    }
    private void ApplyPointerStyle()
    {
        bool hot=Enabled && hovered && !SystemInformation.HighContrast;
        if (hot) {
            if (!styled) {
                oldSurface=FlatAppearance.MouseOverBackColor;
                oldInk=ForeColor;
                styled=true;
            }
            FlatAppearance.MouseOverBackColor=InlineAction ? BackColor :
                PreserveSelection ? BackColor : LenovoInteractionPalette.ButtonHoverSurface(BackColor);
            if (InlineAction) ForeColor=LenovoInteractionPalette.Hover;
        } else if (styled) {
            styled=false;
            FlatAppearance.MouseOverBackColor=oldSurface;
            if (InlineAction) ForeColor=oldInk;
        }
    }
    protected override void OnMouseEnter(EventArgs e) {
        hovered=Enabled; ApplyPointerStyle(); base.OnMouseEnter(e); Invalidate();
    }
    protected override void OnMouseLeave(EventArgs e) {
        hovered=false; ApplyPointerStyle(); base.OnMouseLeave(e); Invalidate();
    }
    protected override void OnEnabledChanged(EventArgs e) {
        mousePressed=keyPressed=false;
        hovered=Enabled && IsHandleCreated && Visible && ClientRectangle.Contains(PointToClient(Cursor.Position));
        ApplyPointerStyle(); base.OnEnabledChanged(e); Invalidate();
    }
    protected override void OnBackColorChanged(EventArgs e) {
        base.OnBackColorChanged(e);
        if (hovered) ApplyPointerStyle();
    }
    protected override void OnSystemColorsChanged(EventArgs e) {
        base.OnSystemColorsChanged(e);
        if (feedbackKind.HasValue) ForeColor=LenovoStatusIconRenderer.Ink(feedbackKind.Value,SystemInformation.HighContrast);
        ApplyPointerStyle(); Invalidate();
    }
    protected override void OnVisibleChanged(EventArgs e) {
        if (!Visible) { hovered=false; mousePressed=keyPressed=false; ApplyPointerStyle(); }
        base.OnVisibleChanged(e);
    }
    protected override void OnMouseDown(MouseEventArgs e) {
        mousePressed=e.Button==MouseButtons.Left; base.OnMouseDown(e); Invalidate();
    }
    protected override void OnMouseUp(MouseEventArgs e) {
        mousePressed=false; base.OnMouseUp(e); Invalidate();
    }
    protected override void OnMouseCaptureChanged(EventArgs e) {
        mousePressed=false; base.OnMouseCaptureChanged(e); Invalidate();
    }
    protected override void OnKeyDown(KeyEventArgs e) {
        if (e.KeyCode==Keys.Space) keyPressed=true; base.OnKeyDown(e); Invalidate();
    }
    protected override void OnKeyUp(KeyEventArgs e) {
        if (e.KeyCode==Keys.Space) keyPressed=false; base.OnKeyUp(e); Invalidate();
    }
    protected override void OnLostFocus(EventArgs e) {
        keyPressed=false; base.OnLostFocus(e); Invalidate();
    }
    private void PaintDropdownTriangle(Graphics g) {
        if (!DrawDropdownTriangle || ClientSize.Width < 4 || ClientSize.Height < 4) return;
        // The popup has already scaled the native control bounds. Derive the
        // physical icon from that same geometry, avoiding a second DPI multiplier.
        float scale = Math.Max(0.1f, Math.Min(ClientSize.Width/32f, ClientSize.Height/31f));
        float halfWidth = 6f*scale, halfHeight = 4f*scale;
        float cx = (ClientSize.Width-1)/2f, cy = (ClientSize.Height-1)/2f;
        Color ink = SystemInformation.HighContrast
            ? (Enabled ? SystemColors.ControlText : SystemColors.GrayText)
            : (Enabled ? ForeColor : Color.FromArgb(146,146,146));
        System.Drawing.Drawing2D.GraphicsState saved = g.Save();
        try {
            g.SmoothingMode = System.Drawing.Drawing2D.SmoothingMode.AntiAlias;
            using (Brush brush = new SolidBrush(ink))
                g.FillPolygon(brush, new PointF[] {
                    new PointF(cx-halfWidth,cy-halfHeight),
                    new PointF(cx+halfWidth,cy-halfHeight),
                    new PointF(cx,cy+halfHeight)
                });
        } finally { g.Restore(saved); }
    }
    // Native FlatStyle disabled text ignores ForeColor. Paint only the
    // disabled, text-only flat surface explicitly; enabled and glyph paths
    // keep their original native rendering and dispatch.
    private void PaintDisabledText(Graphics g) {
        bool hc=SystemInformation.HighContrast;
        Color surface=hc?SystemColors.Control:
            (BackColor.ToArgb()==LenovoInteractionPalette.Active.ToArgb()?Color.FromArgb(36,36,36):BackColor);
        Color ink=hc?SystemColors.GrayText:LenovoInteractionPalette.DisabledText;
        g.Clear(surface);
        int border=FlatAppearance.BorderSize;
        if(border>0 && Width>2*border && Height>2*border) {
            using(var pen=new Pen(hc?SystemColors.ControlText:FlatAppearance.BorderColor,border)) {
                float half=border/2f;
                g.DrawRectangle(pen,half,half,Width-border,Height-border);
            }
        }
        Rectangle r=new Rectangle(border+Padding.Left+2,border+Padding.Top,
            Math.Max(1,Width-2*border-Padding.Horizontal-4),Math.Max(1,Height-2*border-Padding.Vertical));
        TextFormatFlags flags=TextFormatFlags.WordBreak|TextFormatFlags.EndEllipsis;
        if(!UseMnemonic) flags|=TextFormatFlags.NoPrefix;
        else flags|=TextFormatFlags.HidePrefix;
        if(RightToLeft==RightToLeft.Yes) flags|=TextFormatFlags.RightToLeft;
        switch(TextAlign) {
            case ContentAlignment.TopLeft: case ContentAlignment.MiddleLeft: case ContentAlignment.BottomLeft: flags|=TextFormatFlags.Left; break;
            case ContentAlignment.TopRight: case ContentAlignment.MiddleRight: case ContentAlignment.BottomRight: flags|=TextFormatFlags.Right; break;
            default: flags|=TextFormatFlags.HorizontalCenter; break;
        }
        switch(TextAlign) {
            case ContentAlignment.TopLeft: case ContentAlignment.TopCenter: case ContentAlignment.TopRight: flags|=TextFormatFlags.Top; break;
            case ContentAlignment.BottomLeft: case ContentAlignment.BottomCenter: case ContentAlignment.BottomRight: flags|=TextFormatFlags.Bottom; break;
            default: flags|=TextFormatFlags.VerticalCenter; break;
        }
        TextRenderer.DrawText(g,Text,Font,r,ink,flags);
    }
    protected override void OnPaint(PaintEventArgs e) {
        if(SceneThemePaint!=null && SceneThemePaintGlyph!=null &&
            SceneThemePaint(this,e,hovered,Enabled && (keyPressed||mousePressed))) {
            SceneThemePaintGlyph(this,e);
            PaintModernFocus(e,LenovoFocusRole.Neutral,FocusGeometry);
            return;
        }
        PaintNativeBody(e);
        if(!Enabled && FlatStyle==FlatStyle.Flat && !String.IsNullOrEmpty(Text) && Image==null && !DrawDropdownTriangle)
            PaintDisabledText(e.Graphics);
        DrawStatusFeedback(e.Graphics);
        PaintDropdownTriangle(e.Graphics);
        Form owner=FindForm();
        if (Enabled && !hovered && !keyPressed && !mousePressed && !(Focused && LenovoFocusInk.KeyboardCueVisible(true)) && !InlineAction &&
            !PreserveSelection && !feedbackKind.HasValue && FlatStyle==FlatStyle.Flat &&
            BackColor.R==BackColor.G && BackColor.G==BackColor.B &&
            (owner==null || owner.AcceptButton!=this) &&
            (Control.MouseButtons & System.Windows.Forms.MouseButtons.Left)==0)
            LenovoSatinMaterial.DrawNeutralInnerEdge(e.Graphics,ClientRectangle,FlatAppearance.BorderColor,FlatAppearance.BorderSize);
        if (Enabled && hovered && !SystemInformation.HighContrast && !keyPressed && !mousePressed &&
            (Control.MouseButtons & System.Windows.Forms.MouseButtons.Left) == 0) {
            if (InlineAction) LenovoInteractionPalette.DrawInlineUnderline(e.Graphics,ClientRectangle,Text,Font,TextAlign==ContentAlignment.MiddleLeft);
            else LenovoInteractionPalette.DrawHoverFrame(e.Graphics,ClientRectangle,PreserveSelection ? 1 : 0);
        }
        PaintModernFocus(e,LenovoFocusRole.Neutral,InlineAction?LenovoFocusGeometry.Brackets:FocusGeometry);
    }
}

// Native glyph controls retain their original hit area, focus and dispatch.
// Hover is inferred only from the established pointer-owned hover ink.
public sealed class LenovoHoverGlyphLabel : Label
{
    protected override void OnPaintBackground(PaintEventArgs e)
    {
        base.OnPaintBackground(e);
        if (Enabled && ForeColor.ToArgb()==LenovoInteractionPalette.Hover.ToArgb() &&
            (Control.MouseButtons & System.Windows.Forms.MouseButtons.Left)==0)
            LenovoInteractionPalette.DrawIconHalo(e.Graphics,ClientRectangle);
    }
}
public sealed class LenovoHoverGlyphButton : LenovoFocusButton
{
    protected override void OnPaint(PaintEventArgs e)
    {
        PaintNativeBody(e);
        if (Enabled && !SystemInformation.HighContrast && ForeColor.ToArgb()==LenovoInteractionPalette.Hover.ToArgb() &&
            (Control.MouseButtons & System.Windows.Forms.MouseButtons.Left)==0) {
            LenovoInteractionPalette.DrawIconHalo(e.Graphics,ClientRectangle);
            TextRenderer.DrawText(e.Graphics,Text,Font,ClientRectangle,ForeColor,
                TextFormatFlags.HorizontalCenter|TextFormatFlags.VerticalCenter|
                TextFormatFlags.SingleLine|TextFormatFlags.NoPrefix|TextFormatFlags.PreserveGraphicsClipping);
        }
        PaintModernFocus(e,LenovoFocusRole.Neutral,LenovoFocusGeometry.Circle);
    }
}

// LBS-283: only the shared auxiliary close button opts into optical ink
// centering. Keep the existing font, native Button input and focus perimeter.
public sealed class LenovoAuxiliaryCloseButton : LenovoFocusButton
{
    public bool SuppressNativeFocusOutline { get; set; }
    private bool measured;
    private Size measuredSize;
    private float measuredDpiX, measuredDpiY;
    private Point glyphOffset;
    private const TextFormatFlags GlyphFlags = TextFormatFlags.HorizontalCenter |
        TextFormatFlags.VerticalCenter | TextFormatFlags.SingleLine |
        TextFormatFlags.NoPrefix | TextFormatFlags.PreserveGraphicsClipping;

    protected override void OnFontChanged(EventArgs e) {
        measured=false; base.OnFontChanged(e);
    }
    protected override void OnTextChanged(EventArgs e) {
        measured=false; base.OnTextChanged(e);
    }

    private Point GetGlyphOffset(Graphics target)
    {
        Size size=ClientSize;
        if (measured && measuredSize==size && measuredDpiX==target.DpiX &&
            measuredDpiY==target.DpiY) return glyphOffset;
        glyphOffset=Point.Empty;
        if (size.Width<=0 || size.Height<=0) return glyphOffset;
        // Measure the actual GDI text ink at the drawing DPI, rather than the
        // font's line box. Cache only the offset, not a colored bitmap.
        using (Bitmap sample=new Bitmap(size.Width,size.Height)) {
            sample.SetResolution(target.DpiX,target.DpiY);
            using (Graphics g=Graphics.FromImage(sample)) {
                g.Clear(Color.Black);
                TextRenderer.DrawText(g,Text,Font,new Rectangle(Point.Empty,size),
                    Color.White,GlyphFlags);
            }
            int x0=size.Width,y0=size.Height,x1=-1,y1=-1;
            for (int y=0;y<size.Height;y++) for (int x=0;x<size.Width;x++) {
                Color pixel=sample.GetPixel(x,y);
                if (pixel.R<180 || pixel.G<180 || pixel.B<180) continue;
                x0=Math.Min(x0,x); x1=Math.Max(x1,x);
                y0=Math.Min(y0,y); y1=Math.Max(y1,y);
            }
            if (x1>=x0 && y1>=y0) {
                // Same integer-centered circle geometry as DrawIconHalo.
                int side=Math.Min(size.Width,size.Height);
                side-=2*Math.Max(2,side/10);
                if (side>0) {
                    double cx=(size.Width-side)/2+side/2.0;
                    double cy=(size.Height-side)/2+side/2.0;
                    glyphOffset=new Point(
                        (int)Math.Round(cx-(x0+x1)/2.0,MidpointRounding.AwayFromZero),
                        (int)Math.Round(cy-(y0+y1)/2.0,MidpointRounding.AwayFromZero));
                }
            }
        }
        measured=true; measuredSize=size;
        measuredDpiX=target.DpiX; measuredDpiY=target.DpiY;
        return glyphOffset;
    }

    protected override void OnPaint(PaintEventArgs e)
    {
        // The native Paint event updates the modal-owner suppression flag.
        PaintNativeBody(e);
        if (SystemInformation.HighContrast || ClientSize.Width<=0 ||
            ClientSize.Height<=0) return;
        Rectangle erase=ClientRectangle;
        if (!SuppressNativeFocusOutline) {
            // Keep the native focused/default perimeter; clear only the old
            // central text. The existing halo still uses the original bounds.
            int edge=Math.Max(3,(int)Math.Round(3*e.Graphics.DpiX/96f));
            erase.Inflate(-edge,-edge);
        }
        if (erase.Width>0 && erase.Height>0) {
            using (Brush brush=new SolidBrush(BackColor))
                e.Graphics.FillRectangle(brush,erase);
        }
        if (Enabled && ForeColor.ToArgb()==LenovoInteractionPalette.Hover.ToArgb() &&
            (Control.MouseButtons & System.Windows.Forms.MouseButtons.Left)==0)
            LenovoInteractionPalette.DrawIconHalo(e.Graphics,ClientRectangle);
        Rectangle textBounds=ClientRectangle;
        textBounds.Offset(GetGlyphOffset(e.Graphics));
        TextRenderer.DrawText(e.Graphics,Text,Font,textBounds,ForeColor,GlyphFlags);
        if (!SuppressNativeFocusOutline) PaintModernFocus(e,LenovoFocusRole.Neutral,LenovoFocusGeometry.Circle);
    }
}

// LBS-279: compose the main popup's native child HWNDs together, including
// the temporary cover's final reveal. Do not apply this style to dialogs,
// menus or other windows. Establish it at construction, not by recreating
// or modifying an active window's handle.
public sealed class LenovoCompositedPopup : Form
{
    protected override CreateParams CreateParams
    {
        get
        {
            CreateParams cp = base.CreateParams;
            cp.ExStyle |= 0x02000000; // WS_EX_COMPOSITED
            return cp;
        }
    }
}

// LBS-279: keep one coherent client frame visible while the real HWND tree
// is synchronously reconciled. This is not a second interactive popup.
public sealed class LenovoPopupVisualCommit : Control
{
    private readonly Form parent;
    private readonly Control source;
    private Bitmap frame;
    private Point frameOffset;
    public int FramePaintCount { get; private set; }

    [System.Runtime.InteropServices.DllImport("user32.dll")]
    private static extern bool RedrawWindow(IntPtr hwnd, IntPtr rect, IntPtr region, uint flags);

    [System.Runtime.InteropServices.DllImport("user32.dll")]
    private static extern bool PrintWindow(IntPtr hwnd, IntPtr dc, uint flags);

    private LenovoPopupVisualCommit(Form owner, Control client)
    {
        parent = owner;
        source = client;
        Name = "LenovoPopupVisualCommit";
        // Never introduce another top-level HWND: even a nominally
        // nonactivating owned Form participates in window activation.
        Visible = false;
        TabStop = false;
        SetStyle(ControlStyles.Selectable, false);
        SetStyle(ControlStyles.AllPaintingInWmPaint | ControlStyles.UserPaint |
            ControlStyles.OptimizedDoubleBuffer, true);
    }

    protected override void WndProc(ref Message m)
    {
        if (m.Msg == 0x0084) { m.Result = new IntPtr(-1); return; } // HTTRANSPARENT
        if (m.Msg == 0x0021) { m.Result = new IntPtr(3); return; } // MA_NOACTIVATE
        base.WndProc(ref m);
    }

    public static LenovoPopupVisualCommit Begin(Form owner)
    {
        if (owner == null || owner.IsDisposed || owner.Disposing ||
            !owner.Visible || !owner.IsHandleCreated) return null;
        Control root = owner.Controls["PopupRoot"];
        if (root == null || root.IsDisposed || !root.Visible ||
            !root.IsHandleCreated || root.ClientSize.Width <= 0 || root.ClientSize.Height <= 0) return null;
        foreach (Control child in owner.Controls)
            if (child is LenovoPopupVisualCommit && !child.IsDisposed) return null;

        // Clip the snapshot to the visible owner client, including high DPI.
        Rectangle rootBounds = root.RectangleToScreen(root.ClientRectangle);
        Rectangle visibleBounds = Rectangle.Intersect(rootBounds,
            owner.RectangleToScreen(owner.ClientRectangle));
        visibleBounds = Rectangle.Intersect(visibleBounds, SystemInformation.VirtualScreen);
        if (visibleBounds.Width <= 0 || visibleBounds.Height <= 0) return null;

        var cover = new LenovoPopupVisualCommit(owner, root);
        try
        {
            // DrawToBitmap replays overlapping WinForms children in an order
            // that can differ from the visible native surface. Request the
            // composed client of this exact HWND instead; never read the desktop.
            // PW_CLIENTONLY | PW_RENDERFULLCONTENT; RGB avoids GDI alpha artifacts.
            cover.frame = new Bitmap(owner.ClientSize.Width, owner.ClientSize.Height,
                System.Drawing.Imaging.PixelFormat.Format32bppRgb);
            using (Graphics graphics = Graphics.FromImage(cover.frame))
            {
                IntPtr dc = graphics.GetHdc();
                try
                {
                    if (!PrintWindow(owner.Handle, dc, 0x00000003))
                        throw new InvalidOperationException("Native owner client capture unavailable.");
                }
                finally { graphics.ReleaseHdc(dc); }
            }
            Rectangle clientBounds = owner.RectangleToScreen(owner.ClientRectangle);
            cover.frameOffset = new Point(clientBounds.Left - visibleBounds.Left,
                clientBounds.Top - visibleBounds.Top);
            cover.Bounds = owner.RectangleToClient(visibleBounds);
            owner.Controls.Add(cover);
            cover.BringToFront();
            cover.Show();
            cover.Invalidate();
            cover.Update();
            if (!cover.Visible || cover.FramePaintCount == 0 ||
                cover.RectangleToScreen(cover.ClientRectangle) != visibleBounds ||
                cover.TopLevelControl != owner || cover.ContainsFocus)
                throw new InvalidOperationException("Visual commit child was not presented inside the visible owner.");
            return cover;
        }
        catch
        {
            cover.Dispose();
            throw;
        }
    }

    protected override void OnPaintBackground(PaintEventArgs e) { }
    protected override void OnPaint(PaintEventArgs e)
    {
        if (frame != null)
        {
            e.Graphics.DrawImageUnscaled(frame, frameOffset.X, frameOffset.Y);
            FramePaintCount++;
        }
    }

    public void Complete()
    {
        // Do not request a redundant clipped source repaint behind the cover.
        // Release the child and compose the entire exposed owner subtree in one
        // native redraw. The owner is never hidden or activated by this scope.
        try { Dispose(); }
        finally
        {
            if (!parent.IsDisposed && !parent.Disposing && parent.Visible &&
                parent.IsHandleCreated && !source.IsDisposed && source.IsHandleCreated)
            {
                // RDW_INVALIDATE | RDW_ERASE | RDW_ALLCHILDREN | RDW_UPDATENOW.
                if (!RedrawWindow(parent.Handle, IntPtr.Zero, IntPtr.Zero, 0x0185))
                    parent.Refresh();
            }
        }
    }

    protected override void Dispose(bool disposing)
    {
        if (disposing && frame != null)
        {
            frame.Dispose();
            frame = null;
        }
        base.Dispose(disposing);
    }
}

public sealed class LenovoMenuRenderer : ToolStripProfessionalRenderer
{
    private readonly Color accent = Color.FromArgb(225, 37, 27);
    private readonly Color rootBg = Color.FromArgb(22, 22, 22);
    private readonly Color submenuBg = Color.FromArgb(32, 32, 32);
    private readonly Color submenuEdge = Color.FromArgb(68, 68, 68);
    private readonly Color selected = Color.FromArgb(64, 31, 29);
    private readonly Color arrow = Color.FromArgb(214, 214, 214);
    private readonly Color disabled = Color.FromArgb(105, 105, 105);

    public LenovoMenuRenderer() : base(new LenovoMenuColorTable()) { }

    private static bool IsSubmenu(ToolStrip strip)
    {
        ToolStripDropDown dd = strip as ToolStripDropDown;
        return dd != null && dd.OwnerItem != null;
    }

    private static bool IsPowerMenu(ToolStrip strip)
    {
        return strip != null && String.Equals(strip.Name, "LenovoPowerActionMenu", StringComparison.Ordinal);
    }

    private static Rectangle FullRowBounds(ToolStripDropDown menu, ToolStripItem item)
    {
        int inset = IsPowerMenu(menu) ? Math.Max(1,menu.Padding.Left) : (IsSubmenu(menu) ? 1 : 0);

        // ToolStrip item render callbacks use an item-local Graphics origin.
        // Convert the DropDown client edges into that local coordinate system
        // instead of applying the item offset a second time.
        int left = inset - item.Bounds.Left;
        int right = menu.ClientRectangle.Right - inset - item.Bounds.Left;
        int width = Math.Max(1, right - left);
        return new Rectangle(left, 0, width, Math.Max(1, item.Height));
    }

    private static int Ui(int value, float scale)
    {
        return Math.Max(1, (int)Math.Round(value * scale));
    }

    private void DrawRightCheck(Graphics g, Rectangle row, bool enabled, float dpi)
    {
        float scale = Math.Max(1f, dpi / 96f);
        int size = Ui(14, scale);
        int x = Math.Max(row.Left + Ui(2, scale), row.Right - Ui(24, scale));
        int y = row.Top + Math.Max(1, (row.Height - size) / 2);
        Rectangle box = new Rectangle(x, y, size, size);
        SmoothingMode oldMode = g.SmoothingMode;
        g.SmoothingMode = SmoothingMode.AntiAlias;
        using (Brush brush = new SolidBrush(enabled ? accent : disabled))
            g.FillRectangle(brush, box);
        using (Pen pen = new Pen(Color.White, Math.Max(1f, 1.8f * scale)))
        {
            pen.StartCap = LineCap.Round;
            pen.EndCap = LineCap.Round;
            g.DrawLines(pen, new Point[] {
                new Point(box.Left + Ui(3, scale), box.Top + Ui(7, scale)),
                new Point(box.Left + Ui(6, scale), box.Top + Ui(10, scale)),
                new Point(box.Left + Ui(11, scale), box.Top + Ui(4, scale))
            });
        }
        g.SmoothingMode = oldMode;
    }

    private void DrawRightArrow(Graphics g, Rectangle row, bool enabled, float dpi)
    {
        float scale = Math.Max(1f, dpi / 96f);
        int cx = row.Right - Ui(15, scale);
        int cy = row.Top + (row.Height / 2);
        Color c = enabled ? arrow : disabled;
        using (Brush brush = new SolidBrush(c))
        {
            Point[] points = new Point[] {
                new Point(cx - Ui(2, scale), cy - Ui(4, scale)),
                new Point(cx + Ui(2, scale), cy),
                new Point(cx - Ui(2, scale), cy + Ui(4, scale))
            };
            g.FillPolygon(brush, points);
        }
    }

    protected override void OnRenderToolStripBackground(ToolStripRenderEventArgs e)
    {
        ToolStripDropDown dropDown = e.ToolStrip as ToolStripDropDown;
        if (dropDown == null)
        {
            base.OnRenderToolStripBackground(e);
            return;
        }

        bool submenu = IsSubmenu(dropDown);
        bool powerMenu = IsPowerMenu(dropDown);
        // ToolStripDropDownMenu normalizes its native Padding at layout time.
        // Own the visible frame/margins in the renderer, not that coerced property.
        LenovoContextMenuStrip power = powerMenu ? dropDown as LenovoContextMenuStrip : null;
        float powerScale = power != null ? Math.Max(1f, power.TargetWidth/216f) : 1f;
        int powerInset = Math.Max(2,(int)Math.Round(3f*powerScale));
        Color surface = powerMenu
            ? (SystemInformation.HighContrast ? SystemColors.Window : dropDown.BackColor)
            : (submenu ? submenuBg : rootBg);
        GraphicsState ownerState = e.Graphics.Save();
        e.Graphics.ResetClip();
        Rectangle menuBounds=new Rectangle(Point.Empty,dropDown.ClientRectangle.Size);
        using (Brush bgBrush = new SolidBrush(surface))
            e.Graphics.FillRectangle(bgBrush,menuBounds);
        // Keep the full menu body matte; the narrow top band never replaces
        // the independently owned selection/hover surface.
        if (!SystemInformation.HighContrast && menuBounds.Width>1 && menuBounds.Height>1) {
            Rectangle band=new Rectangle(0,0,menuBounds.Width,Math.Min(menuBounds.Height,Math.Max(2,(int)Math.Round(6f*e.Graphics.DpiY/96f))));
            using (Brush sheen=LenovoSatinMaterial.CreateSurfaceBrush(band,surface,LenovoSatinRole.Action,false))
                e.Graphics.FillRectangle(sheen,band);
        }

        // v0.3.4: Paint the active row in ToolStrip owner coordinates.
        // Per-item renderer Graphics instances are clipped by WinForms to the
        // item/content area and cannot reliably cover the reserved right-side
        // padding/grip region. The ToolStrip background renderer owns the full
        // client surface, so the highlight can extend to the true client edge.
        ToolStripMenuItem hotItem = LenovoMenuLayout.GetVisualHotItem(dropDown);
        if (hotItem != null && hotItem.Enabled)
        {
            int inset = powerMenu ? powerInset : (submenu ? 1 : 0);
            int left = dropDown.ClientRectangle.Left + inset;
            int right = dropDown.ClientRectangle.Right - inset;
            int top = Math.Max(dropDown.ClientRectangle.Top + (powerMenu ? powerInset : 0), hotItem.Bounds.Top);
            int bottom = Math.Min(dropDown.ClientRectangle.Bottom - (powerMenu ? powerInset : 0), hotItem.Bounds.Bottom);
            if (right > left && bottom > top)
            {
                bool pointerHot = !SystemInformation.HighContrast && !hotItem.Pressed &&
                    Object.ReferenceEquals(LenovoMenuLayout.HitTestRow(dropDown,dropDown.PointToClient(Control.MousePosition)),hotItem);
                Color rowSurface = powerMenu && SystemInformation.HighContrast ? SystemColors.Highlight
                    : (pointerHot ? LenovoInteractionPalette.Tint(surface) : selected);
                using (Brush selectionBrush = new SolidBrush(rowSurface))
                    e.Graphics.FillRectangle(selectionBrush, new Rectangle(left, top, right - left, bottom - top));
            }
        }

        // Submenus retain their original subdued edge. The standard-target
        // root dropdown alone needs a neutral contrast boundary against the
        // main popup's near-identical dark surfaces (#161616 vs #191919).
        if (submenu && dropDown.ClientSize.Width > 1 && dropDown.ClientSize.Height > 1)
        {
            using (Pen edgePen = new Pen(submenuEdge, 1f))
                e.Graphics.DrawRectangle(edgePen, 0, 0, dropDown.ClientSize.Width - 1, dropDown.ClientSize.Height - 1);
        }
        if (!submenu &&
            String.Equals(dropDown.Name, "DefaultTargetContextMenu", StringComparison.Ordinal) &&
            dropDown.ClientSize.Width > 1 && dropDown.ClientSize.Height > 1)
        {
            float edgeWidth = Math.Max(1f, (float)Math.Round(e.Graphics.DpiX / 96f));
            float offset = edgeWidth / 2f;
            using (Pen edgePen = new Pen(Color.FromArgb(108, 108, 108), edgeWidth))
                e.Graphics.DrawRectangle(edgePen, offset, offset,
                    Math.Max(0f, dropDown.ClientSize.Width - edgeWidth),
                    Math.Max(0f, dropDown.ClientSize.Height - edgeWidth));
        }
        // The power action opens over the popup footer, not a desktop.
        // Preserve the independently scaled inset around the highlighted row
        // and paint a crisp client-owned contrast edge on all four sides.
        if (powerMenu && dropDown.ClientSize.Width > 1 && dropDown.ClientSize.Height > 1)
        {
            int w = dropDown.ClientSize.Width, h = dropDown.ClientSize.Height;
            int edge = Math.Min(Math.Min(w,h)/2, Math.Max(1,(int)Math.Round(powerScale)));
            Color edgeInk = SystemInformation.HighContrast ? SystemColors.WindowFrame : Color.FromArgb(108,108,108);
            using (Brush border = new SolidBrush(edgeInk)) {
                e.Graphics.FillRectangle(border,0,0,w,edge);
                e.Graphics.FillRectangle(border,0,h-edge,w,edge);
                e.Graphics.FillRectangle(border,0,edge,edge,h-2*edge);
                e.Graphics.FillRectangle(border,w-edge,edge,edge,h-2*edge);
            }
        }
        e.Graphics.Restore(ownerState);
    }

    protected override void OnRenderToolStripBorder(ToolStripRenderEventArgs e)
    {
        if (e.ToolStrip is ToolStripDropDown) return;
        base.OnRenderToolStripBorder(e);
    }

    protected override void OnRenderSeparator(ToolStripSeparatorRenderEventArgs e)
    {
        ToolStripDropDown dropDown = e.ToolStrip as ToolStripDropDown;
        if (dropDown == null)
        {
            base.OnRenderSeparator(e);
            return;
        }

        bool submenu = IsSubmenu(dropDown);
        int inset = submenu ? 1 : 0;

        // Separator render callbacks are item-local as well. Translate only
        // the horizontal DropDown client edges; Y starts at this item.
        int left = inset - e.Item.Bounds.Left;
        int right = dropDown.ClientRectangle.Right - 1 - inset - e.Item.Bounds.Left;
        int y = Math.Max(0, e.Item.Height / 2);
        GraphicsState state = e.Graphics.Save();
        e.Graphics.ResetClip();
        using (Pen pen = new Pen(accent, 1f))
            e.Graphics.DrawLine(pen, left, y, Math.Max(left + 1, right), y);
        e.Graphics.Restore(state);
    }

    protected override void OnRenderMenuItemBackground(ToolStripItemRenderEventArgs e)
    {
        ToolStripDropDown dropDown = e.ToolStrip as ToolStripDropDown;
        ToolStripMenuItem item = e.Item as ToolStripMenuItem;
        if (dropDown == null || item == null)
        {
            base.OnRenderMenuItemBackground(e);
            return;
        }

        Rectangle row = FullRowBounds(dropDown, item);
        GraphicsState state = e.Graphics.Save();
        e.Graphics.ResetClip();

        // v0.3.4: The full-width selection background is painted once in
        // OnRenderToolStripBackground, where the Graphics surface spans the
        // actual DropDown client area. Keep this item-local pass for indicators
        // only; drawing the highlight here reintroduces the right-edge clipping.

        // Indicators remain item-local and are painted after the background.
        if (item.HasDropDownItems)
            DrawRightArrow(e.Graphics, row, item.Enabled, e.Graphics.DpiX);
        else if (item.Checked)
            DrawRightCheck(e.Graphics, row, item.Enabled, e.Graphics.DpiX);

        LenovoLocaleFlags.Draw(e.Graphics, item, row);
        e.Graphics.Restore(state);
    }

    protected override void OnRenderItemText(ToolStripItemTextRenderEventArgs e)
    {
        ToolStripDropDown owner = e.ToolStrip as ToolStripDropDown;
        if (owner == null || e.Item == null || e.Graphics == null)
        {
            base.OnRenderItemText(e);
            return;
        }
        // LBS-144 native 240-DPI raster RED: base.OnRenderItemText printed
        // a 12px glyph on both 96-DPI and 240-DPI GDI+ surfaces, whereas
        // Graphics.DrawString produces 12px and 30px respectively. Do not
        // multiply 9pt fonts: render typographic points on the target HDC.
        Rectangle row = FullRowBounds(owner, e.Item);
        Rectangle text;
        bool startupScenes;
        bool startupGlyph=LenovoMainViewGlyph.TryGetStartupView(e.Item,out startupScenes);
        if (LenovoLocaleFlags.GetLocale(e.Item) != null)
        {
            // Preserve the full language label and dedicated, DPI-scaled flag.
            text = LenovoLocaleFlags.GetTextBounds(e.Item, row, e.Graphics.DpiX);
            // LBS-117: language labels expose their expanded text rectangle.
            e.TextRectangle = text;
        }
        else if (startupGlyph)
        {
            float scale=Math.Max(1f,e.Graphics.DpiX/96f);
            int left=row.Left+Ui(34,scale), right=row.Right-Ui(32,scale);
            text=new Rectangle(left,row.Top,Math.Max(0,right-left),row.Height);
            e.TextRectangle=text;
        }
        else
        {
            // The native item TextRectangle may carry a stale 96-DPI height
            // or a hidden image gutter. Use full item-local row coordinates.
            int left = row.Left + Math.Max(0, e.Item.Padding.Left);
            int right = row.Right - Math.Max(0, e.Item.Padding.Right);
            text = new Rectangle(left, row.Top, Math.Max(0, right - left), row.Height);
        }
        if (text.Width <= 0 || text.Height <= 0) return;
        GraphicsState state = e.Graphics.Save();
        try
        {
            e.Graphics.ResetClip();
            using (StringFormat format = (StringFormat)StringFormat.GenericTypographic.Clone())
            using (Brush brush = new SolidBrush(!SystemInformation.HighContrast && e.Item.Enabled && !e.Item.Pressed && Object.ReferenceEquals(LenovoMenuLayout.GetVisualHotItem(owner), e.Item) && Object.ReferenceEquals(LenovoMenuLayout.HitTestRow(owner, owner.PointToClient(Control.MousePosition)), e.Item) ? LenovoInteractionPalette.Hover : e.TextColor))
            {
                format.Alignment = StringAlignment.Near;
                format.LineAlignment = StringAlignment.Center;
                format.FormatFlags |= StringFormatFlags.NoWrap;
                format.Trimming = StringTrimming.EllipsisCharacter;
                format.HotkeyPrefix = System.Drawing.Text.HotkeyPrefix.Show;
                Font font = e.TextFont ?? e.Item.Font;
                if(startupGlyph) {
                    float scale=Math.Max(1f,e.Graphics.DpiX/96f);
                    int side=Ui(16,scale);
                    var glyphBounds=new Rectangle(row.Left+Ui(10,scale),row.Top+(row.Height-side)/2,side,side);
                    LenovoMainViewGlyph.Draw(e.Graphics,startupScenes,glyphBounds,((SolidBrush)brush).Color);
                }
                e.Graphics.DrawString(e.Text ?? String.Empty, font, brush, text, format);
            }
        }
        finally { e.Graphics.Restore(state); }
    }

    protected override void OnRenderItemCheck(ToolStripItemImageRenderEventArgs e)
    {
        // Checked state is rendered centrally by OnRenderMenuItemBackground.
    }

    protected override void OnRenderArrow(ToolStripArrowRenderEventArgs e)
    {
        // Submenu arrows are rendered centrally by OnRenderMenuItemBackground.
    }
}

public static class LenovoMenuLayout
{
    // ToolStrip's default Down key may leave an unavailable or disabled menu
    // item selected. Navigate the visible enabled actions explicitly while
    // retaining native Right/Left/Enter/Escape handling and actual Click events.
    public static bool SelectEnabledArrowItem(ToolStripDropDown menu, Keys keyData)
    {
        Keys key = keyData & Keys.KeyCode;
        if (key != Keys.Up && key != Keys.Down) return false;
        if (menu == null || menu.IsDisposed) return true;
        int count = menu.Items.Count;
        if (count == 0) return true;
        int start = key == Keys.Up ? 0 : -1;
        for (int i = 0; i < count; i++)
            if (menu.Items[i].Selected) { start = i; break; }
        int direction = key == Keys.Up ? -1 : 1;
        for (int offset = 1; offset <= count; offset++)
        {
            int index = ((start + direction * offset) % count + count) % count;
            ToolStripMenuItem candidate = menu.Items[index] as ToolStripMenuItem;
            if (candidate == null || !candidate.Available || !candidate.Enabled) continue;
            candidate.Select();
            InvalidateWholeMenu(menu);
            return true;
        }
        return true;
    }

    public static ToolStripItem HitTestRow(ToolStripDropDown menu, Point clientPoint)
    {
        if (menu == null || menu.IsDisposed || !menu.ClientRectangle.Contains(clientPoint)) return null;
        foreach (ToolStripItem item in menu.Items)
        {
            if (item == null || !item.Available || !(item is ToolStripMenuItem)) continue;
            Rectangle bounds = item.Bounds;
            if (clientPoint.Y >= bounds.Top && clientPoint.Y < bounds.Bottom)
                return item;
        }
        return null;
    }

    public static ToolStripMenuItem GetVisualHotItem(ToolStripDropDown menu)
    {
        if (menu == null || menu.IsDisposed) return null;
        // Native keyboard selection must outrank the last stationary pointer
        // position. WinForms also updates Selected during actual mouse hover,
        // retaining pointer behavior while keeping arrow focus visible.
        foreach (ToolStripItem candidate in menu.Items)
        {
            ToolStripMenuItem menuItem = candidate as ToolStripMenuItem;
            if (menuItem == null || !menuItem.Available) continue;
            if (menuItem.Pressed || menuItem.Selected) return menuItem;
        }
        try
        {
            Point point = menu.PointToClient(Control.MousePosition);
            if (menu.ClientRectangle.Contains(point))
            {
                ToolStripMenuItem hit = HitTestRow(menu, point) as ToolStripMenuItem;
                if (hit != null && hit.Available) return hit;
            }
        }
        catch { }
        return null;
    }

    public static void StretchItems(ToolStripDropDown menu)
    {
        if (menu == null || menu.IsDisposed) return;
        int width = Math.Max(1, menu.ClientSize.Width - menu.Padding.Horizontal);
        foreach (ToolStripItem item in menu.Items)
        {
            if (item == null || !item.Available) continue;
            item.Margin = Padding.Empty;
            int height = Math.Max(1, item.Height);
            if (height <= 1)
                height = Math.Max(1, item.GetPreferredSize(Size.Empty).Height);
            item.AutoSize = false;
            if (item.Width != width || item.Height != height)
                item.Size = new Size(width, height);
        }
    }

    public static void PrepareItems(ToolStripDropDown menu)
    {
        if (menu == null || menu.IsDisposed) return;
        StretchItems(menu);
        InvalidateWholeMenu(menu);
    }

    public static void InvalidateWholeMenu(ToolStripDropDown menu)
    {
        if (menu == null || menu.IsDisposed || !menu.IsHandleCreated) return;
        try
        {
            menu.Invalidate(new Rectangle(Point.Empty, menu.ClientSize), false);
            menu.Update();
        }
        catch { }
    }
}

public sealed class LenovoContextMenuStrip : ContextMenuStrip
{
    [DllImport("user32.dll")]
    private static extern bool SetForegroundWindow(IntPtr window);

    public int TargetWidth { get; set; }
    public bool SelectFirstActionOnOpen { get; set; }
    public LenovoContextMenuStrip()
    {
        TargetWidth = 260;
        ShowCheckMargin = false;
        ShowImageMargin = false;
    }

    // NotifyIcon's native context-menu path establishes a foreground HWND.
    // This tray menu is manually positioned (mixed-DPI safety), so restore
    // native keyboard activation without touching its placement or handlers.
    protected override void OnOpened(EventArgs e)
    {
        base.OnOpened(e);
        if (Visible && AutoClose && IsHandleCreated)
        {
            SetForegroundWindow(Handle);
            Focus();
            // The native button opens on Space release. Selection does not
            // invoke Click; a subsequent deliberate key/click is still required.
            if (SelectFirstActionOnOpen) {
                foreach (ToolStripItem item in Items) {
                    ToolStripMenuItem action = item as ToolStripMenuItem;
                    if (action == null || !action.Available || !action.Enabled) continue;
                    action.Select();
                    LenovoMenuLayout.InvalidateWholeMenu(this);
                    break;
                }
            }
        }
    }

    protected override bool ProcessDialogKey(Keys keyData)
    {
        if (LenovoMenuLayout.SelectEnabledArrowItem(this, keyData)) return true;
        return base.ProcessDialogKey(keyData);
    }

    public override Size GetPreferredSize(Size constrainingSize)
    {
        Size size = base.GetPreferredSize(constrainingSize);
        if (size.Width < TargetWidth) size.Width = TargetWidth;
        return size;
    }

    protected override void OnLayout(LayoutEventArgs e)
    {
        base.OnLayout(e);
        LenovoMenuLayout.StretchItems(this);
    }

    protected override void OnMouseMove(MouseEventArgs e)
    {
        base.OnMouseMove(e);
        LenovoMenuLayout.InvalidateWholeMenu(this);
    }

    protected override void OnMouseLeave(EventArgs e)
    {
        base.OnMouseLeave(e);
        LenovoMenuLayout.InvalidateWholeMenu(this);
    }
}

public sealed class LenovoDropDownMenu : ToolStripDropDownMenu
{
    public int TargetWidth { get; set; }
    public LenovoDropDownMenu()
    {
        TargetWidth = 260;
        ShowCheckMargin = false;
        ShowImageMargin = false;
    }

    protected override bool ProcessDialogKey(Keys keyData)
    {
        if (LenovoMenuLayout.SelectEnabledArrowItem(this, keyData)) return true;
        return base.ProcessDialogKey(keyData);
    }

    public override Size GetPreferredSize(Size constrainingSize)
    {
        Size size = base.GetPreferredSize(constrainingSize);
        if (size.Width < TargetWidth) size.Width = TargetWidth;
        return size;
    }

    protected override void OnLayout(LayoutEventArgs e)
    {
        base.OnLayout(e);
        LenovoMenuLayout.StretchItems(this);
    }

    protected override void OnMouseMove(MouseEventArgs e)
    {
        base.OnMouseMove(e);
        LenovoMenuLayout.InvalidateWholeMenu(this);
    }

    protected override void OnMouseLeave(EventArgs e)
    {
        base.OnMouseLeave(e);
        LenovoMenuLayout.InvalidateWholeMenu(this);
    }
}

public static class LenovoMenuChrome
{
    private const int GWL_STYLE = -16;
    private const int GWL_EXSTYLE = -20;

    private const long WS_BORDER = 0x00800000L;
    private const long WS_DLGFRAME = 0x00400000L;
    private const long WS_THICKFRAME = 0x00040000L;
    private const long WS_EX_DLGMODALFRAME = 0x00000001L;
    private const long WS_EX_WINDOWEDGE = 0x00000100L;
    private const long WS_EX_CLIENTEDGE = 0x00000200L;
    private const long WS_EX_STATICEDGE = 0x00020000L;

    private const uint SWP_NOSIZE = 0x0001;
    private const uint SWP_NOMOVE = 0x0002;
    private const uint SWP_NOZORDER = 0x0004;
    private const uint SWP_NOACTIVATE = 0x0010;
    private const uint SWP_FRAMECHANGED = 0x0020;

    private const int DWMWA_NCRENDERING_POLICY = 2;
    private const int DWMNCRP_DISABLED = 1;
    private const int DWMWA_BORDER_COLOR = 34;
    private const uint DWMWA_COLOR_NONE = 0xFFFFFFFEu;

    [DllImport("user32.dll", EntryPoint = "GetWindowLongPtrW")]
    private static extern IntPtr GetWindowLongPtr64(IntPtr hWnd, int nIndex);
    [DllImport("user32.dll", EntryPoint = "GetWindowLongW")]
    private static extern IntPtr GetWindowLong32(IntPtr hWnd, int nIndex);
    [DllImport("user32.dll", EntryPoint = "SetWindowLongPtrW")]
    private static extern IntPtr SetWindowLongPtr64(IntPtr hWnd, int nIndex, IntPtr dwNewLong);
    [DllImport("user32.dll", EntryPoint = "SetWindowLongW")]
    private static extern IntPtr SetWindowLong32(IntPtr hWnd, int nIndex, IntPtr dwNewLong);
    [DllImport("user32.dll")]
    private static extern bool SetWindowPos(IntPtr hWnd, IntPtr hWndInsertAfter, int X, int Y, int cx, int cy, uint uFlags);
    [DllImport("dwmapi.dll")]
    private static extern int DwmSetWindowAttribute(IntPtr hwnd, int dwAttribute, ref int pvAttribute, int cbAttribute);
    [DllImport("dwmapi.dll", EntryPoint = "DwmSetWindowAttribute")]
    private static extern int DwmSetWindowAttributeUInt(IntPtr hwnd, int dwAttribute, ref uint pvAttribute, int cbAttribute);

    private static IntPtr GetWindowLongPtr(IntPtr hWnd, int nIndex)
    {
        return IntPtr.Size == 8 ? GetWindowLongPtr64(hWnd, nIndex) : GetWindowLong32(hWnd, nIndex);
    }

    private static IntPtr SetWindowLongPtr(IntPtr hWnd, int nIndex, IntPtr value)
    {
        return IntPtr.Size == 8 ? SetWindowLongPtr64(hWnd, nIndex, value) : SetWindowLong32(hWnd, nIndex, value);
    }

    public static void Apply(ToolStripDropDown menu)
    {
        if (menu == null || menu.IsDisposed || !menu.IsHandleCreated) return;

        IntPtr hwnd = menu.Handle;
        long style = GetWindowLongPtr(hwnd, GWL_STYLE).ToInt64();
        long exStyle = GetWindowLongPtr(hwnd, GWL_EXSTYLE).ToInt64();

        style &= ~(WS_BORDER | WS_DLGFRAME | WS_THICKFRAME);
        exStyle &= ~(WS_EX_DLGMODALFRAME | WS_EX_WINDOWEDGE | WS_EX_CLIENTEDGE | WS_EX_STATICEDGE);

        SetWindowLongPtr(hwnd, GWL_STYLE, new IntPtr(style));
        SetWindowLongPtr(hwnd, GWL_EXSTYLE, new IntPtr(exStyle));

        try
        {
            int policy = DWMNCRP_DISABLED;
            DwmSetWindowAttribute(hwnd, DWMWA_NCRENDERING_POLICY, ref policy, sizeof(int));
        }
        catch { }

        // Windows 11 can draw a DWM frame border even for popup/tool windows.
        // Explicitly suppress that system border; the client renderer owns all visible menu chrome.
        try
        {
            uint noBorder = DWMWA_COLOR_NONE;
            DwmSetWindowAttributeUInt(hwnd, DWMWA_BORDER_COLOR, ref noBorder, sizeof(uint));
        }
        catch { }

        SetWindowPos(
            hwnd,
            IntPtr.Zero,
            0, 0, 0, 0,
            SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE | SWP_FRAMECHANGED
        );
    }
}

public sealed class LenovoCheckBox : CheckBox
{
    public Color AccentColor { get; set; }
    public Color BoxBackColor { get; set; }
    public Color BoxBorderColor { get; set; }
    public Color HoverColor { get; set; }
    private bool hovering;

    public LenovoCheckBox()
    {
        SetStyle(ControlStyles.AllPaintingInWmPaint | ControlStyles.OptimizedDoubleBuffer | ControlStyles.ResizeRedraw | ControlStyles.UserPaint, true);
        AccentColor = Color.FromArgb(225, 37, 27);
        BoxBackColor = Color.FromArgb(30, 30, 30);
        BoxBorderColor = Color.FromArgb(82, 82, 82);
        HoverColor = LenovoInteractionPalette.Hover;
        Cursor = Cursors.Hand;
        AutoSize = false;
    }

    protected override void OnMouseEnter(EventArgs e) { hovering = true; Invalidate(); base.OnMouseEnter(e); }
    protected override void OnMouseLeave(EventArgs e) { hovering = false; Invalidate(); base.OnMouseLeave(e); }

    // The popup scales the control bounds from immutable 96-DPI geometry.
    // Scale this owner-drawn glyph exactly once from its paint-surface DPI;
    // the Windows SystemAware host will map the resulting pixels to a 100%
    // secondary display. Neither OS display position nor Font.Size is scaled.
    public static Rectangle GetGlyphBounds(Size clientSize, float dpi)
    {
        if (clientSize.Width <= 0 || clientSize.Height <= 0) return Rectangle.Empty;
        float scale = dpi > 0f ? Math.Max(1f, Math.Min(5f, dpi / 96f)) : 1f;
        int designSide = (int)Math.Round(18f * scale, MidpointRounding.AwayFromZero);
        int availableSide = Math.Min(clientSize.Width - 2, clientSize.Height - 2);
        if (availableSide < 1) return Rectangle.Empty;
        int side = Math.Min(designSide, availableSide);
        return new Rectangle((clientSize.Width - side) / 2,
                             (clientSize.Height - side) / 2, side, side);
    }

    protected override void OnPaint(PaintEventArgs e)
    {
        e.Graphics.Clear(BackColor);
        e.Graphics.SmoothingMode = SmoothingMode.AntiAlias;
        float scale = e.Graphics.DpiX > 0f ? Math.Max(1f, Math.Min(5f, e.Graphics.DpiX / 96f)) : 1f;
        Rectangle box = GetGlyphBounds(ClientSize, e.Graphics.DpiX);
        if (!box.IsEmpty)
        {
            Color fill = Checked ? AccentColor : BoxBackColor;
            using (Brush b = new SolidBrush(fill)) e.Graphics.FillRectangle(b, box);
            using (Pen p = new Pen(Enabled && hovering && !SystemInformation.HighContrast ? HoverColor : Checked ? AccentColor : BoxBorderColor, Math.Max(1f, scale)))
                e.Graphics.DrawRectangle(p, box);
            if (Checked)
            {
                using (Pen p = new Pen(Color.White, 1.8f * scale))
                {
                    p.StartCap = System.Drawing.Drawing2D.LineCap.Round;
                    p.EndCap = System.Drawing.Drawing2D.LineCap.Round;
                    e.Graphics.DrawLines(p, new PointF[] {
                        new PointF(box.Left + box.Width * 0.24f, box.Top + box.Height * 0.52f),
                        new PointF(box.Left + box.Width * 0.42f, box.Top + box.Height * 0.72f),
                        new PointF(box.Left + box.Width * 0.76f, box.Top + box.Height * 0.29f)
                    });
                }
            }
        }
        int textLeft = (int)Math.Round(24f * scale, MidpointRounding.AwayFromZero);
        if (!String.IsNullOrEmpty(Text))
            TextRenderer.DrawText(e.Graphics, Text, Font,
                new Rectangle(textLeft, 0, Math.Max(0, Width - textLeft), Height),
                Enabled ? ForeColor : Color.FromArgb(105,105,105),
                TextFormatFlags.VerticalCenter | TextFormatFlags.Left | TextFormatFlags.EndEllipsis);
    }
}


// Configuration-only drawing. Native Button and CheckBox retain input,
// enabled state, tab order and click semantics; painting does not dispatch.
public static class LenovoSettingsInk
{
    public static int Px(float dpi, int value)
    { return Math.Max(1, (int)Math.Round(value * Math.Max(96f, dpi) / 96f)); }

    public static Color Muted(bool enabled)
    { return SystemInformation.HighContrast ? (enabled ? SystemColors.ControlText : SystemColors.GrayText)
        : (enabled ? Color.FromArgb(184,184,184) : Color.FromArgb(146,146,146)); }

    public static void DrawIcon(Graphics g, string key, Rectangle bounds, Color ink)
    {
        if (bounds.Width <= 0 || bounds.Height <= 0) return;
        GraphicsState state = g.Save();
        try {
            g.TranslateTransform(bounds.X, bounds.Y);
            g.ScaleTransform(bounds.Width / 24f, bounds.Height / 24f);
            g.SmoothingMode = SmoothingMode.AntiAlias;
            using (Pen p = new Pen(ink, 1.6f)) {
                p.StartCap = p.EndCap = LineCap.Round;
                p.LineJoin = LineJoin.Round;
                switch (key) {
                    case "autostart":
                        g.DrawArc(p, 4, 4, 16, 16, -55, 290);
                        g.DrawLine(p, 12, 2, 12, 11); break;
                    case "system-setup":
                        g.DrawLines(p, new Point[] { new Point(20,3), new Point(15,3), new Point(12,6), new Point(13,10), new Point(4,19), new Point(7,22), new Point(16,13), new Point(20,14), new Point(23,10), new Point(23,6), new Point(19,10), new Point(16,7), new Point(20,3) }); break;
                    case "system-remove":
                        g.DrawLine(p, 4, 6, 20, 6);
                        g.DrawLines(p,new Point[] { new Point(8,6),new Point(8,3),new Point(16,3),new Point(16,6) });
                        g.DrawLines(p,new Point[] { new Point(6,7),new Point(7,21),new Point(17,21),new Point(18,7) });
                        g.DrawLine(p,10,10,10,17); g.DrawLine(p,14,10,14,17); break;
                    case "update-check":
                        g.DrawArc(p,4,4,16,16,-75,310);
                        g.DrawLines(p,new Point[] { new Point(20,3),new Point(20,10),new Point(13,10) }); break;
                    case "update-install":
                    case "diagnostics-upload":
                        bool up = key == "diagnostics-upload";
                        g.DrawLine(p,12,3,12,16);
                        if (up) g.DrawLines(p,new Point[] { new Point(7,8),new Point(12,3),new Point(17,8) });
                        else g.DrawLines(p,new Point[] { new Point(7,11),new Point(12,16),new Point(17,11) });
                        g.DrawLines(p,new Point[] { new Point(4,15),new Point(4,21),new Point(20,21),new Point(20,15) }); break;
                    case "preferences-drive":
                        g.DrawRectangle(p,3,5,18,14); g.DrawLine(p,3,14,21,14); g.DrawEllipse(p,6,16,1,1); g.DrawLine(p,10,17,17,17); break;
                    case "preferences-json":
                        g.DrawLines(p,new Point[] {new Point(5,3),new Point(14,3),new Point(19,8),new Point(19,21),new Point(5,21),new Point(5,3)});
                        g.DrawLines(p,new Point[] {new Point(14,3),new Point(14,8),new Point(19,8)});
                        g.DrawLines(p,new Point[] {new Point(10,11),new Point(8,11),new Point(8,14),new Point(7,15),new Point(8,16),new Point(8,19),new Point(10,19)});
                        g.DrawLines(p,new Point[] {new Point(14,11),new Point(16,11),new Point(16,14),new Point(17,15),new Point(16,16),new Point(16,19),new Point(14,19)}); break;
                    case "preferences-language":
                        g.DrawEllipse(p,3,3,18,18); g.DrawEllipse(p,8,3,8,18); g.DrawLine(p,3,12,21,12); break;
                    case "preferences-alias":
                        g.DrawLines(p,new Point[] {new Point(4,6),new Point(13,6),new Point(21,14),new Point(14,21),new Point(4,11),new Point(4,6)}); g.DrawEllipse(p,7,8,2,2); break;
                    case "preferences-visible":
                        g.DrawArc(p,2,5,20,14,180,180); g.DrawArc(p,2,5,20,14,0,180); g.DrawEllipse(p,9,9,6,6); break;
                    case "preferences-order":
                        g.DrawLine(p,7,4,7,20); g.DrawLines(p,new Point[] {new Point(3,8),new Point(7,4),new Point(11,8)});
                        g.DrawLine(p,17,4,17,20); g.DrawLines(p,new Point[] {new Point(13,16),new Point(17,20),new Point(21,16)}); break;
                    case "preferences-shield":
                        g.DrawLines(p,new Point[] {new Point(12,3),new Point(21,6),new Point(20,15),new Point(12,22),new Point(4,15),new Point(3,6),new Point(12,3)});
                        g.DrawLines(p,new Point[] {new Point(8,12),new Point(11,15),new Point(16,9)}); break;
                    case "preferences-lock":
                        g.DrawArc(p,7,3,10,12,180,180); g.DrawRectangle(p,5,10,14,11); g.DrawLine(p,12,14,12,17); break;
                    case "preferences-export":
                    case "preferences-import":
                        g.DrawLines(p,new Point[] { new Point(4,3),new Point(13,3),new Point(18,8),new Point(18,21),new Point(4,21),new Point(4,3) });
                        g.DrawLines(p,new Point[] { new Point(13,3),new Point(13,8),new Point(18,8) });
                        if (key == "preferences-export") {
                            g.DrawLine(p,8,14,22,14);
                            g.DrawLines(p,new Point[] { new Point(18,10),new Point(22,14),new Point(18,18) });
                        } else {
                            g.DrawLine(p,22,14,8,14);
                            g.DrawLines(p,new Point[] { new Point(12,10),new Point(8,14),new Point(12,18) });
                        }
                        break;
                    case "diagnostics-save":
                        g.DrawLines(p,new Point[] { new Point(5,3),new Point(14,3),new Point(19,8),new Point(19,21),new Point(5,21),new Point(5,3) });
                        g.DrawLines(p,new Point[] { new Point(14,3),new Point(14,8),new Point(19,8) });
                        g.DrawLine(p,8,12,16,12); g.DrawLine(p,8,16,16,16); break;
                }
            }
        } finally { g.Restore(state); }
    }

    public static Rectangle TextBounds(Rectangle bounds, float dpi, bool language)
    {
        int left = Px(dpi, language ? 42 : 44), right = Px(dpi, language ? 9 : 12);
        return new Rectangle(left, 0, Math.Max(0, bounds.Width-left-right), bounds.Height);
    }

    public static void DrawTextPair(Graphics g, Rectangle bounds, Font titleFont, Font subtitleFont,
        string title, string subtitle, Color titleInk, Color secondaryInk)
    {
        int top = Px(g.DpiX,5);
        int h = Math.Max(1,(bounds.Height-top*2)/2);
        TextFormatFlags flags = TextFormatFlags.Left | TextFormatFlags.VerticalCenter |
            TextFormatFlags.SingleLine | TextFormatFlags.EndEllipsis | TextFormatFlags.NoPrefix |
            TextFormatFlags.PreserveGraphicsClipping;
        TextRenderer.DrawText(g,title ?? "",titleFont,new Rectangle(bounds.X,top,bounds.Width,h),titleInk,flags);
        TextRenderer.DrawText(g,subtitle ?? "",subtitleFont,new Rectangle(bounds.X,top+h,bounds.Width,h),secondaryInk,flags);
    }

    public static void DrawFocus(Graphics g, Rectangle bounds, Color fg, Color bg, LenovoFocusGeometry geometry)
    {
        bounds.Inflate(-Px(g.DpiX,3),-Px(g.DpiX,3));
        LenovoFocusInk.DrawGeometry(g,bounds,Math.Max(1f,g.DpiX/96f),
            geometry,SystemInformation.HighContrast,fg,bg);
    }
}

// LBS-252: the same glyph renderer and layout are used in every state.
// Header icon ink is independent of native disabled text rendering.
// Keep the native Button adapter, focus cues, and all input/admission semantics.
public sealed class LenovoHeaderIconButton : LenovoFocusButton
{
    public bool InfoIcon { get; set; }
    public bool OperationActive { get; set; }
    private bool modalActive;
    public bool ModalActive { get { return modalActive; } set { modalActive = value; Invalidate(); } }
    public LenovoHeaderIconButton()
    {
        SetStyle(ControlStyles.OptimizedDoubleBuffer | ControlStyles.ResizeRedraw, true);
    }

    protected override void OnEnabledChanged(EventArgs e)
    { base.OnEnabledChanged(e); Invalidate(); }

    protected override void OnPaint(PaintEventArgs e)
    {
        PaintNativeBody(e);
        bool activeInfo = InfoIcon && ModalActive;
        bool active = activeInfo || OperationActive;
        Color ink = SystemInformation.HighContrast
            ? (Enabled || active ? SystemColors.ControlText : SystemColors.GrayText)
            : (active ? LenovoInteractionPalette.Active : (Enabled ? ForeColor : LenovoInteractionPalette.Disabled));
        if (SystemInformation.HighContrast) {
            Rectangle center = ClientRectangle;
            int inset = Math.Max(2, Math.Min(center.Width,center.Height)/7);
            center.Inflate(-inset,-inset);
            using (SolidBrush surface = new SolidBrush(SystemColors.Control))
                if (center.Width > 0 && center.Height > 0) e.Graphics.FillRectangle(surface,center);
        }
        if (Enabled && !active && ForeColor.ToArgb()==LenovoInteractionPalette.Hover.ToArgb() &&
            (Control.MouseButtons & System.Windows.Forms.MouseButtons.Left)==0)
            LenovoInteractionPalette.DrawIconHalo(e.Graphics,ClientRectangle);
        float size = Math.Min(ClientSize.Width,ClientSize.Height) * 0.60f;
        if (size <= 0) return;
        GraphicsState saved = e.Graphics.Save();
        try {
            e.Graphics.TranslateTransform((ClientSize.Width-size)/2f,(ClientSize.Height-size)/2f);
            e.Graphics.ScaleTransform(size/24f,size/24f);
            e.Graphics.SmoothingMode = SmoothingMode.AntiAlias;
            using (Pen p = new Pen(ink,2.4f)) {
                p.StartCap = p.EndCap = LineCap.Round;
                p.LineJoin = LineJoin.Round;
                if (InfoIcon) {
                    e.Graphics.DrawEllipse(p,2.5f,2.5f,19f,19f);
                    e.Graphics.DrawLine(p,12f,11f,12f,17f);
                    using (SolidBrush dot = new SolidBrush(ink))
                        e.Graphics.FillEllipse(dot,10.7f,6.1f,2.6f,2.6f);
                } else {
                    e.Graphics.DrawArc(p,3f,3f,18f,18f,185f,153f);
                    e.Graphics.DrawLines(p,new PointF[] { new PointF(16f,8f),new PointF(21f,8f),new PointF(21f,3f) });
                    e.Graphics.DrawArc(p,3f,3f,18f,18f,5f,153f);
                    e.Graphics.DrawLines(p,new PointF[] { new PointF(8f,16f),new PointF(3f,16f),new PointF(3f,21f) });
                }
            }
        }
        finally { e.Graphics.Restore(saved); }
        PaintModernFocus(e,LenovoFocusRole.Neutral,LenovoFocusGeometry.Circle);
    }
}

// Button retains native input, accessibility, Enabled and Click semantics.
public sealed class LenovoCustomizeButton : Button
{
    private bool hovering, mousePressed, keyPressed;
    public bool PointerActivation { get; private set; }

    // Scope provenance to the native mouse-up dispatch, not hover or a stale press.
    // Keyboard/PerformClick activation retains the ordinary keyboard cue.
    protected override void WndProc(ref Message m)
    {
        if (m.Msg != 0x0202) { base.WndProc(ref m); return; } // WM_LBUTTONUP
        PointerActivation = true;
        try { base.WndProc(ref m); }
        finally { PointerActivation = false; }
    }

    public LenovoCustomizeButton()
    {
        SetStyle(ControlStyles.UserPaint | ControlStyles.AllPaintingInWmPaint |
            ControlStyles.OptimizedDoubleBuffer | ControlStyles.ResizeRedraw, true);
    }

    protected override void OnMouseEnter(EventArgs e)
    { base.OnMouseEnter(e); hovering = true; Invalidate(); }
    protected override void OnMouseLeave(EventArgs e)
    { base.OnMouseLeave(e); hovering = false; Invalidate(); }
    protected override void OnMouseDown(MouseEventArgs e)
    { mousePressed = e.Button == MouseButtons.Left; base.OnMouseDown(e); Invalidate(); }
    protected override void OnMouseUp(MouseEventArgs e)
    { mousePressed = false; base.OnMouseUp(e); Invalidate(); }
    protected override void OnMouseCaptureChanged(EventArgs e)
    { mousePressed = false; base.OnMouseCaptureChanged(e); Invalidate(); }
    protected override void OnKeyDown(KeyEventArgs e)
    { if (e.KeyCode == Keys.Space) keyPressed = true; base.OnKeyDown(e); Invalidate(); }
    protected override void OnKeyUp(KeyEventArgs e)
    { if (e.KeyCode == Keys.Space) keyPressed = false; base.OnKeyUp(e); Invalidate(); }
    protected override void OnGotFocus(EventArgs e)
    { base.OnGotFocus(e); Invalidate(); }
    protected override void OnLostFocus(EventArgs e)
    { keyPressed = false; base.OnLostFocus(e); Invalidate(); }
    protected override void OnEnabledChanged(EventArgs e)
    {
        mousePressed = keyPressed = false;
        hovering = Enabled && IsHandleCreated && Visible &&
            ClientRectangle.Contains(PointToClient(Cursor.Position));
        base.OnEnabledChanged(e);
        Invalidate();
    }

    protected override void OnPaint(PaintEventArgs e)
    {
        bool pressed = Enabled && (keyPressed || (mousePressed && hovering));
        Color bg = pressed ? FlatAppearance.MouseDownBackColor :
            Enabled && hovering ? FlatAppearance.MouseOverBackColor : BackColor;
        if (bg.IsEmpty) bg = BackColor;
        Color ink = Enabled ? (hovering && !pressed && !SystemInformation.HighContrast ? LenovoInteractionPalette.Hover : ForeColor) : Color.FromArgb(138,138,138);
        using (SolidBrush brush = new SolidBrush(bg))
            e.Graphics.FillRectangle(brush, ClientRectangle);
        TextRenderer.DrawText(e.Graphics, Text, Font, ClientRectangle, ink,
            TextFormatFlags.HorizontalCenter | TextFormatFlags.VerticalCenter |
            TextFormatFlags.SingleLine | TextFormatFlags.NoPrefix |
            TextFormatFlags.PreserveGraphicsClipping);
        if (Enabled && hovering && !pressed && !SystemInformation.HighContrast)
            LenovoInteractionPalette.DrawInlineUnderline(e.Graphics,ClientRectangle,Text,Font);
        if (Enabled && Focused && LenovoFocusInk.KeyboardCueVisible(ShowFocusCues)) {
            float scale=Math.Max(1f,e.Graphics.DpiX/96f);
            bool hc=SystemInformation.HighContrast;
            Rectangle focus=hc?LenovoFocusInk.Inset(ClientRectangle,scale,3f):
                LenovoFocusInk.InlineBounds(e.Graphics,ClientRectangle,Text,Font,false,scale);
            LenovoFocusInk.DrawGeometry(e.Graphics,focus,scale,LenovoFocusGeometry.Brackets,hc,ink,bg);
        }
    }
}

public sealed class LenovoSettingsActionButton : Button
{
    public string ActionIcon { get; set; }
    public string LocaleCode { get; set; }
    public string Subtitle { get; set; }
    public Font TitleFont { get; set; }
    public Font SubtitleFont { get; set; }
    public Color HoverSurface { get; set; }
    public Color SelectedSurface { get; set; }
    public Color AccentColor { get; set; }
    public string StartupViewCode { get; set; }
    public bool ChoiceSelected { get; set; }
    public bool LanguageSelected { get { return ChoiceSelected; } set { ChoiceSelected = value; } }
    public bool Destructive { get; set; }
    public bool Separator { get; set; }
    public bool SecondaryGroupEnd { get; set; }
    private bool hovering, pressed;

    public LenovoSettingsActionButton()
    {
        SetStyle(ControlStyles.UserPaint | ControlStyles.AllPaintingInWmPaint |
            ControlStyles.OptimizedDoubleBuffer | ControlStyles.ResizeRedraw, true);
        HoverSurface = Color.FromArgb(41,41,41);
        SelectedSurface = Color.FromArgb(44,25,24);
        AccentColor = Color.FromArgb(225,37,27);
    }
    protected override void OnMouseEnter(EventArgs e) { hovering = true; Invalidate(); base.OnMouseEnter(e); }
    protected override void OnMouseLeave(EventArgs e) { hovering = false; Invalidate(); base.OnMouseLeave(e); }
    protected override void OnMouseDown(MouseEventArgs e) { pressed = e.Button == MouseButtons.Left; Invalidate(); base.OnMouseDown(e); }
    protected override void OnMouseUp(MouseEventArgs e) { pressed = false; Invalidate(); base.OnMouseUp(e); }
    protected override void OnMouseCaptureChanged(EventArgs e) { pressed = false; Invalidate(); base.OnMouseCaptureChanged(e); }
    protected override void OnGotFocus(EventArgs e) { base.OnGotFocus(e); Invalidate(); }
    protected override void OnLostFocus(EventArgs e) { base.OnLostFocus(e); Invalidate(); }

    protected override AccessibleObject CreateAccessibilityInstance()
    {
        if (String.IsNullOrEmpty(LocaleCode) && String.IsNullOrEmpty(StartupViewCode)) return base.CreateAccessibilityInstance();
        return new LanguageAccessible(this);
    }
    private sealed class LanguageAccessible : Control.ControlAccessibleObject
    {
        private readonly LenovoSettingsActionButton button;
        public LanguageAccessible(LenovoSettingsActionButton owner) : base(owner) { button = owner; }
        public override AccessibleRole Role { get { return AccessibleRole.RadioButton; } }
        public override AccessibleStates State {
            get { return base.State | AccessibleStates.Selectable |
                (button.LanguageSelected ? AccessibleStates.Selected | AccessibleStates.Checked : AccessibleStates.None); }
        }
        public override void DoDefaultAction() { if (button.Enabled) button.PerformClick(); }
    }

    protected override void OnPaint(PaintEventArgs e)
    {
        Graphics g = e.Graphics;
        bool language = !String.IsNullOrEmpty(LocaleCode) || !String.IsNullOrEmpty(StartupViewCode);
        bool hc = SystemInformation.HighContrast;
        Color bg = hc ? (LanguageSelected ? SystemColors.Highlight : SystemColors.Control) :
            (Enabled && (LanguageSelected || pressed) ? SelectedSurface : Enabled && hovering ? HoverSurface : BackColor);
        Color fg = hc ? (Enabled ? (LanguageSelected ? SystemColors.HighlightText : SystemColors.ControlText) : SystemColors.GrayText) :
            (!Enabled ? LenovoSettingsInk.Muted(false) : Destructive ? Color.FromArgb(239,86,78) : ForeColor);
        if (!hc && Enabled && hovering && !pressed) fg = LenovoInteractionPalette.Hover;
        if (!hc && !language && SecondaryGroupEnd && Parent!=null && Parent.BackColor.A==255)
            LenovoSatinMaterial.PaintGroupEnd(g,ClientRectangle,bg,Parent.BackColor);
        else g.Clear(bg);
        if (!hc && Enabled && language && !LanguageSelected && !pressed && !hovering && !(Focused && LenovoFocusInk.KeyboardCueVisible(true)))
            using (Brush satin=LenovoSatinMaterial.CreateSurfaceBrush(ClientRectangle,bg,LenovoSatinRole.Action,false))
                g.FillRectangle(satin,ClientRectangle);
        float dpi = g.DpiX;
        int px = LenovoSettingsInk.Px(dpi,1);
        Rectangle text = LenovoSettingsInk.TextBounds(ClientRectangle,dpi,language);
        if (language) {
            int fw = LenovoSettingsInk.Px(dpi,16), fh = LenovoSettingsInk.Px(dpi,12);
            if (!String.IsNullOrEmpty(StartupViewCode)) {
                int side = LenovoSettingsInk.Px(dpi,16);
                LenovoMainViewGlyph.Draw(g, StartupViewCode == "BootScenes", new Rectangle(LenovoSettingsInk.Px(dpi,12),(Height-side)/2,side,side), fg);
            } else LenovoLocaleFlags.DrawFlag(g,LocaleCode,new Rectangle(LenovoSettingsInk.Px(dpi,12),(Height-fh)/2,fw,fh));
            TextRenderer.DrawText(g,Text,Font,text,fg,TextFormatFlags.Left | TextFormatFlags.VerticalCenter |
                TextFormatFlags.SingleLine | TextFormatFlags.NoPrefix | TextFormatFlags.EndEllipsis);
            using (Pen border = new Pen(hc ? SystemColors.ControlText : LanguageSelected ? AccentColor : Color.FromArgb(68,68,68),px))
                g.DrawRectangle(border,px/2,px/2,Math.Max(0,Width-px-1),Math.Max(0,Height-px-1));
            if (!hc && Enabled && hovering && !pressed)
                LenovoInteractionPalette.DrawHoverFrame(g,ClientRectangle,LanguageSelected ? 1 : 0);
        } else {
            int side = LenovoSettingsInk.Px(dpi,22);
            LenovoSettingsInk.DrawIcon(g,ActionIcon,new Rectangle(LenovoSettingsInk.Px(dpi,11),(Height-side)/2,side,side),
                Enabled && hovering && !pressed && !hc ? LenovoInteractionPalette.Hover : Destructive && Enabled ? fg : LenovoSettingsInk.Muted(Enabled));
            LenovoSettingsInk.DrawTextPair(g,text,TitleFont ?? Font,SubtitleFont ?? Font,Text,Subtitle,fg,LenovoSettingsInk.Muted(Enabled));
            if (Separator) using (Pen p = new Pen(hc ? SystemColors.ControlDark : Color.FromArgb(57,57,57),px))
                g.DrawLine(p,LenovoSettingsInk.Px(dpi,44),Height-px,Math.Max(0,Width-LenovoSettingsInk.Px(dpi,12)),Height-px);
        }
        if (Enabled && Focused && LenovoFocusInk.KeyboardCueVisible(ShowFocusCues)) {
            Rectangle cueSurface=language || hc?ClientRectangle:LenovoFocusInk.VisibleClientBounds(this);
            LenovoSettingsInk.DrawFocus(g,cueSurface,fg,bg,language?LenovoFocusGeometry.Contour:LenovoFocusGeometry.Corners);
        }
    }
}

public sealed class LenovoSettingsAutostartLabel : Label
{
    public string Subtitle { get; set; }
    public Font TitleFont { get; set; }
    public Font SubtitleFont { get; set; }
    public Color HoverSurface { get; set; }
    internal bool TileHovered { get; set; }
    public LenovoSettingsAutostartLabel()
    {
        SetStyle(ControlStyles.UserPaint | ControlStyles.AllPaintingInWmPaint |
            ControlStyles.OptimizedDoubleBuffer | ControlStyles.ResizeRedraw, true);
    }
    protected override void OnPaint(PaintEventArgs e)
    {
        Graphics g=e.Graphics;
        bool hc=SystemInformation.HighContrast;
        g.Clear(hc ? SystemColors.Control : Enabled && TileHovered ? HoverSurface : BackColor);
        int side=LenovoSettingsInk.Px(g.DpiX,22), left=LenovoSettingsInk.Px(g.DpiX,44);
        Color fg=hc ? (Enabled ? SystemColors.ControlText : SystemColors.GrayText) :
            (Enabled ? ForeColor : LenovoSettingsInk.Muted(false));
        if (!hc && Enabled && TileHovered) fg=LenovoInteractionPalette.Hover;
        LenovoSettingsInk.DrawIcon(g,"autostart",new Rectangle(LenovoSettingsInk.Px(g.DpiX,11),(Height-side)/2,side,side),!hc && Enabled && TileHovered ? LenovoInteractionPalette.Hover : LenovoSettingsInk.Muted(Enabled));
        LenovoSettingsInk.DrawTextPair(g,new Rectangle(left,0,Math.Max(0,Width-left-LenovoSettingsInk.Px(g.DpiX,3)),Height),
            TitleFont ?? Font,SubtitleFont ?? Font,Text,Subtitle,fg,LenovoSettingsInk.Muted(Enabled));
    }
}

public sealed class LenovoSettingsToggle : CheckBox
{
    public Color AccentColor { get; set; }
    public Color HoverSurface { get; set; }
    internal bool TileHovered { get; set; }
    public LenovoSettingsToggle()
    {
        AutoCheck=false; AutoSize=false;
        SetStyle(ControlStyles.UserPaint | ControlStyles.AllPaintingInWmPaint |
            ControlStyles.OptimizedDoubleBuffer | ControlStyles.ResizeRedraw,true);
    }
    protected override void OnGotFocus(EventArgs e) { base.OnGotFocus(e); Invalidate(); }
    protected override void OnLostFocus(EventArgs e) { base.OnLostFocus(e); Invalidate(); }
    protected override void OnPaint(PaintEventArgs e)
    {
        Graphics g=e.Graphics;
        bool hc=SystemInformation.HighContrast;
        Color bg=hc ? SystemColors.Control : Enabled && TileHovered ? HoverSurface : BackColor;
        g.Clear(bg);
        int w=Math.Min(Math.Max(0,Width-4),LenovoSettingsInk.Px(g.DpiX,38));
        int h=Math.Min(Math.Max(0,Height-4),LenovoSettingsInk.Px(g.DpiX,22));
        if (w >= h && h >= 4) {
            Rectangle r=new Rectangle((Width-w)/2,(Height-h)/2,w,h);
            Color fill=hc ? (Checked ? SystemColors.Highlight : SystemColors.ControlDark) :
                (Checked && Enabled ? AccentColor : Color.FromArgb(85,85,85));
            g.SmoothingMode=SmoothingMode.AntiAlias;
            using (GraphicsPath path=new GraphicsPath()) {
                path.AddArc(r.Left,r.Top,h,h,90,180);
                path.AddArc(r.Right-h,r.Top,h,h,270,180);
                path.CloseFigure();
                using (Brush brush=LenovoSatinMaterial.CreateSurfaceBrush(r,fill,LenovoSatinRole.Action,
                    hc || Checked || !Enabled || TileHovered))
                    g.FillPath(brush,path);
                // Hover belongs to the switch, not its keyboard focus perimeter.
                if (!hc && Enabled && TileHovered)
                    using (Pen pen=new Pen(LenovoInteractionPalette.Hover,Math.Max(1f,LenovoSettingsInk.Px(g.DpiX,2)))) g.DrawPath(pen,path);
            }
            int pad=LenovoSettingsInk.Px(g.DpiX,3), d=Math.Max(1,h-2*pad);
            using (Brush brush=new SolidBrush(hc ? SystemColors.ControlText : Enabled ? Color.White : Color.FromArgb(155,155,155)))
                g.FillEllipse(brush,Checked ? r.Right-pad-d : r.Left+pad,r.Top+pad,d,d);
            if(!hc && Enabled && Focused && LenovoFocusInk.KeyboardCueVisible(true)) {
                Rectangle focus=r;
                focus.Inflate(LenovoSettingsInk.Px(g.DpiX,3),LenovoSettingsInk.Px(g.DpiX,3));
                focus.Intersect(LenovoFocusInk.Inset(ClientRectangle,Math.Max(1f,g.DpiX/96f),1f));
                LenovoFocusInk.DrawGeometry(g,focus,Math.Max(1f,g.DpiX/96f),LenovoFocusGeometry.Capsule,false,SystemColors.ControlText,bg);
            }
        }
        // The settings switch is the initial keyboard target even after a
        // mouse-open. Show its real focus immediately, without changing the
        // system's cue policy or the focus state of any other control.
        if (hc && Enabled && Focused) LenovoSettingsInk.DrawFocus(g,ClientRectangle,SystemColors.ControlText,bg,LenovoFocusGeometry.Contour);
    }
}

// One hover owner for both native autostart hit areas. Screen coordinates
// preserve the highlight across sibling transitions and clipped scrolling.
// Settings input is independent of business actions. Native hit testing
// distinguishes a visible pointer target from keyboard focus, and the modal
// enable state rejects hover underneath a nested dialog.
public static class LenovoSettingsWindowInput
{
    [DllImport("user32.dll")]
    private static extern IntPtr WindowFromPoint(Point point);
    [DllImport("user32.dll")]
    private static extern IntPtr GetAncestor(IntPtr window, uint flags);
    [DllImport("user32.dll")]
    private static extern bool IsWindowEnabled(IntPtr window);
    [DllImport("user32.dll")]
    private static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")]
    private static extern bool SetForegroundWindow(IntPtr window);

    public static bool IsPointerOnSurface(Form form, Point pointer)
    {
        if (form == null || form.IsDisposed || !form.Visible ||
            !form.IsHandleCreated || !IsWindowEnabled(form.Handle)) return false;
        IntPtr hit = WindowFromPoint(pointer);
        return hit != IntPtr.Zero && GetAncestor(hit, 2) == form.Handle;
    }

    // Called once, at the end of the user-initiated settings Shown event
    // after the owner dimmer/connector has been shown. Respect OS foreground
    // restrictions; never use periodic activation or injected input.
    public static void ActivateInitialSurface(Form form)
    {
        if (form == null || form.IsDisposed || !form.Visible ||
            !form.IsHandleCreated || !IsWindowEnabled(form.Handle)) return;
        if (GetForegroundWindow() != form.Handle) SetForegroundWindow(form.Handle);
        if (!form.ContainsFocus) form.Activate();
    }
}

public sealed class LenovoSettingsAutostartHover
{
    private readonly LenovoSettingsAutostartLabel label;
    private readonly LenovoSettingsToggle toggle;
    private readonly Form form;

    public LenovoSettingsAutostartHover(LenovoSettingsAutostartLabel label, LenovoSettingsToggle toggle)
    {
        this.label = label;
        this.toggle = toggle;
        form = label.FindForm();
        foreach (Control control in new Control[] { label, toggle }) {
            control.MouseEnter += Refresh;
            control.MouseLeave += Refresh;
            control.MouseMove += Refresh;
            control.EnabledChanged += Refresh;
            control.VisibleChanged += Refresh;
            control.LocationChanged += Refresh;
            control.SizeChanged += Refresh;
        }
        for (Control parent = label.Parent; parent != null; parent = parent.Parent) {
            parent.LocationChanged += Refresh;
            parent.SizeChanged += Refresh;
        }
        if (form != null) {
            form.Activated += Refresh;
            form.Deactivate += Clear;
        }
    }

    private static bool ContainsVisiblePoint(Control control, Point screen)
    {
        for (Control current = control; current != null; current = current.Parent) {
            if (!current.Visible || !current.IsHandleCreated ||
                !current.RectangleToScreen(current.ClientRectangle).Contains(screen)) return false;
        }
        return true;
    }

    private void Refresh(object sender, EventArgs e)
    {
        if (label.IsDisposed || toggle.IsDisposed) return;
        Point pointer = Control.MousePosition;
        SetHovered(label.Enabled && toggle.Enabled && LenovoSettingsWindowInput.IsPointerOnSurface(form, pointer) &&
            (ContainsVisiblePoint(label, pointer) || ContainsVisiblePoint(toggle, pointer)));
    }

    private void Clear(object sender, EventArgs e) { SetHovered(false); }

    private void SetHovered(bool hovered)
    {
        if (label.IsDisposed || toggle.IsDisposed) return;
        if (label.TileHovered == hovered && toggle.TileHovered == hovered) return;
        label.TileHovered = toggle.TileHovered = hovered;
        label.Invalidate();
        toggle.Invalidate();
    }
}


public static class LenovoSceneCardStyle
{
    public const int CornerRadiusDesign = 6;
    public const int CompactWidthDesign = 175;
    public const int WideWidthDesign = 358;
    public const int HeightDesign = 184;
    public const int GapDesign = 8;
    public const int ValueGlyphSlotDesign = 16;
    public const int ValueTextInsetDesign = 20;
}
// Native Button keeps activation, tab focus and keyboard dispatch. The
// visual navigation surface is independent of action-button hover framing.
// LBS-325: one square, monochrome vector geometry for all main-view consumers.
public static class LenovoMainViewGlyph
{
    public static bool TryGetStartupView(ToolStripItem item, out bool scenes)
    {
        scenes=false;
        if (item==null || item.Owner==null || item.Owner.Name!="LenovoStartupViewDropDown") return false;
        if (item.Name=="StartupView.BootScenes") { scenes=true; return true; }
        return item.Name=="StartupView.BootTargets";
    }

    public static void Draw(Graphics g, bool scenes, Rectangle bounds, Color ink)
    {
        float side=Math.Min(bounds.Width,bounds.Height);
        if (side<=0) return;
        var saved=g.Save();
        try {
            g.SetClip(bounds,CombineMode.Intersect);
            g.TranslateTransform(bounds.Left+(bounds.Width-side)/2f,bounds.Top+(bounds.Height-side)/2f);
            g.ScaleTransform(side/16f,side/16f);
            g.SmoothingMode=SmoothingMode.AntiAlias;
            using(var pen=new Pen(ink,1.3f)) {
                pen.StartCap=pen.EndCap=LineCap.Round;
                pen.LineJoin=LineJoin.Round;
                if(scenes) {
                    for(int y=0;y<2;y++) for(int x=0;x<2;x++) {
                        float left=1.5f+x*7.5f, top=1.5f+y*7.5f, size=5.5f, diameter=2.4f;
                        using(var tile=new GraphicsPath()) {
                            tile.AddArc(left,top,diameter,diameter,180,90);
                            tile.AddArc(left+size-diameter,top,diameter,diameter,270,90);
                            tile.AddArc(left+size-diameter,top+size-diameter,diameter,diameter,0,90);
                            tile.AddArc(left,top+size-diameter,diameter,diameter,90,90);
                            tile.CloseFigure();
                            g.DrawPath(pen,tile);
                        }
                    }
                } else {
                    using(var dot=new SolidBrush(ink))
                        for(int i=0;i<3;i++) {
                            float y=3f+5f*i;
                            g.FillEllipse(dot,1.1f,y-1.1f,2.2f,2.2f);
                            g.DrawLine(pen,5.5f,y,14.4f,y);
                        }
                }
            }
        } finally { g.Restore(saved); }
    }
}

// Paint only: native Button owns all hit testing, focus, selection and activation.
public static class LenovoMainViewTabStyle
{
    public static Color Surface(Color content, bool selected, bool enabled, bool hot, bool pressed, bool hc)
    {
        if (selected) return hc ? SystemColors.Window : content;
        if (hc) return enabled && (hot||pressed) ? SystemColors.ControlLight : SystemColors.Control;
        Color idle=Color.FromArgb(25,25,25);
        if (!enabled) return idle;
        return pressed ? Color.FromArgb(42,42,42) : hot ? LenovoInteractionPalette.Tint(idle) : idle;
    }

    public static Color Ink(Color normal, bool selected, bool enabled, bool hot, bool pressed, bool hc)
    {
        if (hc) return !enabled ? SystemColors.GrayText : selected ? SystemColors.WindowText : SystemColors.ControlText;
        if (!enabled) return LenovoInteractionPalette.Disabled;
        if (pressed) return LenovoInteractionPalette.Normal;
        return hot ? LenovoInteractionPalette.Hover : normal;
    }

    public static void DrawSurface(Graphics g, Rectangle bounds, Color content, bool selected,
                                   bool enabled, bool hot, bool pressed, bool hc)
    {
        if(bounds.Width<4 || bounds.Height<4) return;
        float scale=Math.Max(0.1f,bounds.Height/28f);
        int line=Math.Max(1,(int)Math.Round(scale));
        float w=bounds.Width,h=bounds.Height,top=line/2f,bottom=h-line/2f;
        float shoulder=Math.Min(w/4f,14f*scale);
        Color boundary=hc?SystemColors.Highlight:LenovoInteractionPalette.Active;
        Color neutral=hc?SystemColors.ControlDark:Color.FromArgb(82,82,82);
        Color backdrop=hc?SystemColors.Control:Color.FromArgb(25,25,25);
        Color surface=Surface(content,selected,enabled,hot,pressed,hc);
        var saved=g.Save();
        try {
            g.TranslateTransform(bounds.Left,bounds.Top);
            g.SetClip(new Rectangle(0,0,bounds.Width,bounds.Height),CombineMode.Intersect);
            using(var background=new SolidBrush(backdrop)) g.FillRectangle(background,0,0,w,h);
            g.SmoothingMode=SmoothingMode.AntiAlias;
            using(var contour=new GraphicsPath())
            using(var fill=LenovoSatinMaterial.CreateSurfaceBrush(new Rectangle(0,0,bounds.Width,bounds.Height),surface,LenovoSatinRole.Tab,hc))
            using(var pen=new Pen(selected?boundary:neutral,line)) {
                contour.StartFigure();
                contour.AddBezier(0,bottom,shoulder*0.50f,bottom,shoulder*0.50f,top,shoulder,top);
                contour.AddLine(shoulder,top,w-shoulder,top);
                contour.AddBezier(w-shoulder,top,w-shoulder*0.50f,top,w-shoulder*0.50f,bottom,w,bottom);
                // Fill closes the path; its stroke is deliberately open at the content edge.
                g.FillPath(fill,contour);
                if(selected) {
                    // Fill the final device-pixel row explicitly to avoid a translucent seam.
                    g.SmoothingMode=SmoothingMode.None;
                    using(var seam=new SolidBrush(surface)) g.FillRectangle(seam,0,h-line,w,line);
                    g.SmoothingMode=SmoothingMode.AntiAlias;
                }
                g.DrawPath(pen,contour);
                // Keep the straight top edge device-pixel crisp; only the
                // curved shoulders require antialiasing.
                g.SmoothingMode=SmoothingMode.None;
                using(var topInk=new SolidBrush(selected?boundary:neutral))
                    g.FillRectangle(topInk,shoulder,0,Math.Max(0,w-2*shoulder),line);
            }
            if(!selected) {
                g.SmoothingMode=SmoothingMode.None;
                using(var brush=new SolidBrush(boundary)) g.FillRectangle(brush,0,h-line,w,line);
            }
        } finally { g.Restore(saved); }
    }
}

public sealed class LenovoSceneNavigationTab : Button
{
    private bool selected, hot, pressed;
    public bool IsSceneTab { get; set; }
    public bool Selected {
        get { return selected; }
        set {
            if (selected==value) return;
            selected=value;
            Invalidate();
            AccessibilityNotifyClients(AccessibleEvents.StateChange,-1);
        }
    }
    public LenovoSceneNavigationTab() {
        SetStyle(ControlStyles.UserPaint|ControlStyles.AllPaintingInWmPaint|ControlStyles.OptimizedDoubleBuffer|ControlStyles.ResizeRedraw,true);
        FlatStyle=FlatStyle.Flat; FlatAppearance.BorderSize=0;
        UseVisualStyleBackColor=false; UseMnemonic=false;
        Cursor=Cursors.Hand; TabStop=true;
    }
    protected override AccessibleObject CreateAccessibilityInstance() {
        return new SceneTabAccessibleObject(this);
    }
    private sealed class SceneTabAccessibleObject : Control.ControlAccessibleObject {
        private readonly LenovoSceneNavigationTab tab;
        public SceneTabAccessibleObject(LenovoSceneNavigationTab owner) : base(owner) { tab=owner; }
        public override AccessibleRole Role { get { return AccessibleRole.PageTab; } }
        public override AccessibleStates State {
            get {
                return base.State | AccessibleStates.Selectable |
                    (tab.Selected ? AccessibleStates.Selected : AccessibleStates.None);
            }
        }
        public override string DefaultAction { get { return tab.AccessibleName; } }
        public override void DoDefaultAction() { if (tab.Enabled && tab.Visible) tab.PerformClick(); }
    }
    protected override void OnMouseEnter(EventArgs e) { hot=true; base.OnMouseEnter(e); Invalidate(); }
    protected override void OnMouseLeave(EventArgs e) { hot=false; base.OnMouseLeave(e); Invalidate(); }
    protected override void OnMouseDown(MouseEventArgs e) { pressed=e.Button==MouseButtons.Left; base.OnMouseDown(e); Invalidate(); }
    protected override void OnMouseUp(MouseEventArgs e) { pressed=false; base.OnMouseUp(e); Invalidate(); }
    protected override void OnMouseCaptureChanged(EventArgs e) { pressed=false; base.OnMouseCaptureChanged(e); Invalidate(); }
    protected override void OnEnabledChanged(EventArgs e) { pressed=false; base.OnEnabledChanged(e); Invalidate(); }
    protected override void OnGotFocus(EventArgs e) { base.OnGotFocus(e); Invalidate(); }
    protected override void OnLostFocus(EventArgs e) { base.OnLostFocus(e); Invalidate(); }
    protected override void OnKeyDown(KeyEventArgs e) { if(e.KeyCode==Keys.Space) pressed=true; base.OnKeyDown(e); Invalidate(); }
    protected override void OnKeyUp(KeyEventArgs e) { pressed=false; base.OnKeyUp(e); Invalidate(); }
    protected override void OnPaint(PaintEventArgs e) {
        bool hc=SystemInformation.HighContrast;
        float scale=Math.Max(0.1f,Height/28f);
        Color surface=LenovoMainViewTabStyle.Surface(BackColor,Selected,Enabled,hot,pressed,hc);
        Color ink=LenovoMainViewTabStyle.Ink(ForeColor,Selected,Enabled,hot,pressed,hc);
        LenovoMainViewTabStyle.DrawSurface(e.Graphics,ClientRectangle,BackColor,Selected,Enabled,hot,pressed,hc);
        int side=Math.Max(1,(int)Math.Round(15*scale));
        int gap=Math.Max(1,(int)Math.Round(6*scale));
        int margin=Math.Max(1,(int)Math.Round(14*scale));
        int contentHeight=Math.Max(1,Height-2*Math.Max(1,(int)Math.Round(scale)));
        var flags=TextFormatFlags.SingleLine|TextFormatFlags.VerticalCenter|TextFormatFlags.NoPadding|TextFormatFlags.NoPrefix|TextFormatFlags.EndEllipsis;
        int available=Math.Max(0,Width-2*margin-side-gap);
        int textWidth=Math.Min(available,TextRenderer.MeasureText(e.Graphics,Text,Font,new Size(32767,contentHeight),flags).Width);
        if(textWidth>0) {
            int left=(Width-side-gap-textWidth)/2;
            int top=Math.Max(0,(Height-side)/2);
            LenovoMainViewGlyph.Draw(e.Graphics,IsSceneTab,new Rectangle(left,top,side,side),ink);
            TextRenderer.DrawText(e.Graphics,Text,Font,new Rectangle(left+side+gap,(Height-contentHeight)/2,textWidth,contentHeight),ink,flags);
        }
        if(Focused && Enabled && LenovoFocusInk.KeyboardCueVisible(true)) {
            int vertical=Math.Max(2,(int)Math.Round(3*scale));
            var focus=hc?new Rectangle(margin,vertical,Width-2*margin,Height-2*vertical):
                LenovoFocusInk.Inset(ClientRectangle,scale,3f);
            LenovoFocusInk.DrawGeometry(e.Graphics,focus,scale,LenovoFocusGeometry.Tab,hc,ink,surface);
        }
    }
}

// Scene-only action visual owner. Native Button retains click, focus and
// accessibility semantics; explicit ink avoids the native disabled-text override.
// LBS-364: one scene-specific Restart vector for every scene surface.
public static class LenovoScenePowerGlyph
{
    public static void DrawRestart(Graphics g,Pen pen,float size) {
        float u=size/24f;
        g.DrawArc(pen,3f*u,3f*u,18*u,18*u,32f,303f);
        g.DrawLines(pen,new PointF[]{new PointF(20.2f*u,2.2f*u),new PointF(20.2f*u,8.2f*u),new PointF(14.2f*u,8.2f*u)});
    }
}
public sealed class LenovoSceneActionButton : Button
{
    private string glyph="";
    private bool emphasized, hot, pressed, keyPressed;
    public bool FooterAction { get; set; }
    public bool PrimaryAction { get; set; }
    public string Glyph { get { return glyph; } set { glyph=value; Invalidate(); } }
    public bool Emphasized { get { return emphasized; } set { emphasized=value; Invalidate(); } }
    public LenovoSceneActionButton() {
        SetStyle(ControlStyles.UserPaint|ControlStyles.AllPaintingInWmPaint|ControlStyles.OptimizedDoubleBuffer|ControlStyles.ResizeRedraw,true);
        FlatStyle=FlatStyle.Flat; FlatAppearance.BorderSize=0;
        UseVisualStyleBackColor=false; UseMnemonic=false; Cursor=Cursors.Hand;
    }
    protected override void OnMouseEnter(EventArgs e) { hot=Enabled; base.OnMouseEnter(e); Invalidate(); }
    protected override void OnMouseLeave(EventArgs e) { hot=false; base.OnMouseLeave(e); Invalidate(); }
    protected override void OnMouseDown(MouseEventArgs e) { pressed=Enabled && e.Button==MouseButtons.Left; base.OnMouseDown(e); Invalidate(); }
    protected override void OnMouseUp(MouseEventArgs e) { pressed=false; base.OnMouseUp(e); Invalidate(); }
    protected override void OnMouseCaptureChanged(EventArgs e) { pressed=false; base.OnMouseCaptureChanged(e); Invalidate(); }
    protected override void OnKeyDown(KeyEventArgs e) { if(e.KeyCode==Keys.Space) keyPressed=Enabled; base.OnKeyDown(e); Invalidate(); }
    protected override void OnKeyUp(KeyEventArgs e) { keyPressed=false; base.OnKeyUp(e); Invalidate(); }
    protected override void OnGotFocus(EventArgs e) { base.OnGotFocus(e); Invalidate(); }
    protected override void OnLostFocus(EventArgs e) { keyPressed=false; base.OnLostFocus(e); Invalidate(); }
    protected override void OnEnabledChanged(EventArgs e) { hot=pressed=keyPressed=false; base.OnEnabledChanged(e); Invalidate(); }
    protected override void OnVisibleChanged(EventArgs e) { if(!Visible) hot=pressed=keyPressed=false; base.OnVisibleChanged(e); Invalidate(); }
    protected override void OnSystemColorsChanged(EventArgs e) { base.OnSystemColorsChanged(e); Invalidate(); }
    private GraphicsPath SurfacePath(float radius) {
        float w=Math.Max(1,Width-1),h=Math.Max(1,Height-1);
        float d=Math.Min(Math.Min(w,h),Math.Max(1,radius*2));
        var p=new GraphicsPath();
        p.AddArc(0,0,d,d,180,90); p.AddArc(w-d,0,d,d,270,90);
        p.AddArc(w-d,h-d,d,d,0,90); p.AddArc(0,h-d,d,d,90,90); p.CloseFigure();
        return p;
    }
    protected override void OnPaint(PaintEventArgs e) {
        bool hc=SystemInformation.HighContrast;
        float scale=Math.Max(0.1f,Height/(FooterAction?36f:28f));
        bool down=Enabled && (pressed||keyPressed);
        Color background=Parent==null?BackColor:Parent.BackColor;
        Color surface=hc?SystemColors.Control:
            (!Enabled?Color.FromArgb(36,36,36):FooterAction?BackColor:Emphasized?Color.FromArgb(48,48,48):background);
        var sceneCard=Parent as LenovoScenePreviewCard;
        var theme=!hc && sceneCard!=null && sceneCard.HasCustomTheme && Glyph=="play"?sceneCard.ThemeMaterial:null;
        bool tactile=FooterAction || (Parent is LenovoScenePreviewCard && Glyph=="play");
        if(!hc && Enabled && tactile && !PrimaryAction) surface=LenovoSatinMaterial.RaisedNeutral(surface);
        if(Enabled && (hot||down)) surface=hc?SystemColors.ControlLight:
            (down?(PrimaryAction?Color.FromArgb(185,30,22):Color.FromArgb(52,52,52)):LenovoInteractionPalette.ButtonHoverSurface(surface));
        Color ink=hc?(Enabled?SystemColors.ControlText:SystemColors.GrayText):
            (!Enabled?LenovoInteractionPalette.DisabledText:FooterAction?ForeColor:Emphasized?Color.FromArgb(237,237,237):LenovoInteractionPalette.Normal);
        if(theme!=null) { surface=theme.ActionSurface(Enabled,hot,down); ink=theme.ActionInk(Enabled); }
        e.Graphics.Clear(background);
        e.Graphics.SmoothingMode=SmoothingMode.AntiAlias;
        using(var path=SurfacePath(4*scale)) {
            bool satin=!hc && Enabled && tactile && !PrimaryAction && !down;
            using(var brush=theme!=null?theme.ActionBrush(ClientRectangle,Enabled,hot,down):LenovoSatinMaterial.CreateSurfaceBrush(ClientRectangle,surface,LenovoSatinRole.Action,!satin)) e.Graphics.FillPath(brush,path);
            if(!Enabled || hc || (tactile && !PrimaryAction)) {
                bool quietExecute=satin && !hot && Parent is LenovoScenePreviewCard && Glyph=="play";
                Color edge=hc?SystemColors.ControlText:!Enabled?Color.FromArgb(65,65,65):
                    quietExecute?Color.FromArgb(62,62,62):FlatAppearance.BorderColor;
                using(var brush=theme!=null?new SolidBrush(theme.ActionEdge(Enabled,hot,down)):LenovoSatinMaterial.CreateEdgeBrush(ClientRectangle,edge,quietExecute?12:36,!satin))
                using(var pen=new Pen(brush)) e.Graphics.DrawPath(pen,path);
            }
        }
        int side=Math.Max(1,(int)Math.Round(16*scale));
        int gap=Math.Max(1,(int)Math.Round(6*scale));
        int inset=Math.Max(1,(int)Math.Round(10*scale));
        var flags=TextFormatFlags.SingleLine|TextFormatFlags.VerticalCenter|TextFormatFlags.NoPadding|TextFormatFlags.NoPrefix|TextFormatFlags.EndEllipsis;
        int available=Math.Max(1,Width-2*inset-side-gap);
        int textWidth=Math.Min(available,TextRenderer.MeasureText(e.Graphics,Text,Font,new Size(Width,Height),flags).Width);
        int left=Math.Max(0,(Width-side-gap-textWidth)/2);
        int top=Math.Max(0,(Height-side)/2);
        var saved=e.Graphics.Save();
        try {
            e.Graphics.TranslateTransform(left,top);
            e.Graphics.ScaleTransform(side/16f,side/16f);
            using(var pen=new Pen(ink,1.6f)) {
                pen.StartCap=LineCap.Round; pen.EndCap=LineCap.Round; pen.LineJoin=LineJoin.Round;
                switch(Glyph) {
                    case "edit":
                        e.Graphics.DrawLines(pen,new PointF[]{new PointF(2,14),new PointF(3,10),new PointF(11,2),new PointF(14,5),new PointF(6,13),new PointF(2,14)});
                        e.Graphics.DrawLine(pen,9,4,12,7); break;
                    case "plus": e.Graphics.DrawLine(pen,3,8,13,8); e.Graphics.DrawLine(pen,8,3,8,13); break;
                    case "check": e.Graphics.DrawLines(pen,new PointF[]{new PointF(2,8),new PointF(6,12),new PointF(14,4)}); break;
                    case "play": e.Graphics.DrawPolygon(pen,new PointF[]{new PointF(4,2),new PointF(13,8),new PointF(4,14)}); break;
                    case "inspect": e.Graphics.DrawEllipse(pen,2,2,8,8); e.Graphics.DrawLine(pen,9,9,14,14); break;
                    case "restart": LenovoScenePowerGlyph.DrawRestart(e.Graphics,pen,16f); break;
                    case "shutdown":
                        e.Graphics.DrawArc(pen,2.5f,2.5f,11f,11f,-55f,290f);
                        e.Graphics.DrawLine(pen,8f,1.5f,8f,7.5f); break;
                    case "x": e.Graphics.DrawLine(pen,3,3,13,13); e.Graphics.DrawLine(pen,13,3,3,13); break;
                }
            }
        } finally { e.Graphics.Restore(saved); }
        TextRenderer.DrawText(e.Graphics,Text,Font,new Rectangle(left+side+gap,0,textWidth,Height),ink,flags);
        if(theme==null && Enabled && hot && !down) LenovoInteractionPalette.DrawHoverFrame(e.Graphics,ClientRectangle,0);
        if(Enabled && Focused && LenovoFocusInk.KeyboardCueVisible(true)) {
            Rectangle focusBounds=hc?LenovoFocusInk.Inset(ClientRectangle,scale,3f):
                LenovoFocusInk.ActionContourBounds(ClientRectangle,scale,side+gap+textWidth,Math.Max(side,Font.Height));
            LenovoFocusInk.DrawGeometry(e.Graphics,focusBounds,scale,LenovoFocusGeometry.Contour,hc,ink,surface);
        }
    }
}

// Preserve the complete native label Text and accessibility while explicitly
// laying out at most two lines. Native Label ellipsis does not reliably wrap.
public sealed class LenovoSceneTitleLabel : Label
{
    private const TextFormatFlags LineFlags = TextFormatFlags.SingleLine|TextFormatFlags.NoPadding|TextFormatFlags.NoPrefix;
    public LenovoSceneTitleLabel() {
        SetStyle(ControlStyles.UserPaint|ControlStyles.AllPaintingInWmPaint|ControlStyles.OptimizedDoubleBuffer|ControlStyles.ResizeRedraw,true);
        AutoSize=false; AutoEllipsis=true; UseMnemonic=false;
        TextAlign=ContentAlignment.MiddleLeft;
    }
    public float RenderedFontSizeInPoints { get; private set; }
    public int RenderedLineCount { get; private set; }
    private int Measure(Graphics g,string value,Font font) {
        return TextRenderer.MeasureText(g,value,font,new Size(int.MaxValue,Height),LineFlags).Width;
    }
    private int FindSplit(Graphics g,string value,Font font) {
        int fit=0,lastSpace=0;
        var elements=System.Globalization.StringInfo.GetTextElementEnumerator(value);
        while(elements.MoveNext()) {
            int start=elements.ElementIndex;
            string element=elements.GetTextElement();
            int end=start+element.Length;
            if(Measure(g,value.Substring(0,end),font)>Width) break;
            fit=end;
            if(Char.IsWhiteSpace(value,start)) lastSpace=start;
        }
        if(fit>=value.Length) return value.Length;
        return lastSpace>0?lastSpace:fit;
    }
    protected override void OnPaint(PaintEventArgs e) {
        string value=Text??"";
        RenderedLineCount=0; RenderedFontSizeInPoints=Font.SizeInPoints;
        if(value.Length==0 || Width<1 || Height<1) return;
        // A 10pt fit always remains 10pt. A genuine wrap uses exactly 9pt
        // (never progressive shrinking), with the original full Text retained.
        using(var compact=new Font(Font.FontFamily,9f,Font.Style,GraphicsUnit.Point)) {
            Font display=Font;
            string first=value,second="";
            int lineHeight=Math.Max(1,(int)Math.Floor(Font.GetHeight(e.Graphics)));
            int compactHeight=Math.Max(1,(int)Math.Floor(compact.GetHeight(e.Graphics)));
            if(Measure(e.Graphics,value,Font)>Width && Height>=2*compactHeight) {
                int split=FindSplit(e.Graphics,value,compact);
                if(split>=value.Length) split=FindSplit(e.Graphics,value,Font);
                if(split>0 && split<value.Length) {
                    display=compact; lineHeight=compactHeight;
                    first=value.Substring(0,split).TrimEnd();
                    second=value.Substring(split).TrimStart();
                }
            }
            int count=second.Length>0?2:1;
            RenderedFontSizeInPoints=display.SizeInPoints; RenderedLineCount=count;
            int y=Math.Max(0,(Height-count*lineHeight)/2);
            Color ink=SystemInformation.HighContrast?SystemColors.WindowText:ForeColor;
            var flags=LineFlags|TextFormatFlags.EndEllipsis|TextFormatFlags.VerticalCenter;
            TextRenderer.DrawText(e.Graphics,first,display,new Rectangle(0,y,Width,Math.Min(Height-y,lineHeight)),ink,flags);
            if(count==2 && y+lineHeight<Height)
                TextRenderer.DrawText(e.Graphics,second,display,new Rectangle(0,y+lineHeight,Width,Math.Min(Height-y-lineHeight,lineHeight)),ink,flags);
        }
    }
}

// Read-only status, not an action. Paint icon and localized text as a single
// right-aligned group; native accessible Label.Text remains unchanged.
public sealed class LenovoSceneStatusLabel : Label
{
    private string statusKind="draft";
    public string StatusKind { get { return statusKind; } set { statusKind=value; Invalidate(); } }
    public LenovoSceneStatusLabel() {
        SetStyle(ControlStyles.UserPaint|ControlStyles.AllPaintingInWmPaint|ControlStyles.OptimizedDoubleBuffer|ControlStyles.ResizeRedraw,true);
        AutoSize=false; AutoEllipsis=true; UseMnemonic=false; TabStop=false;
        TextAlign=ContentAlignment.MiddleRight;
    }
    protected override void OnPaint(PaintEventArgs e) {
        bool hc=SystemInformation.HighContrast;
        Color ink=hc?SystemColors.WindowText:statusKind=="dirty"?Color.FromArgb(234,182,94):Color.FromArgb(153,153,153);
        float scale=Math.Max(0.1f,Height/16f);
        int side=Math.Max(1,(int)Math.Round(12*scale)),gap=Math.Max(1,(int)Math.Round(5*scale));
        var flags=TextFormatFlags.SingleLine|TextFormatFlags.VerticalCenter|TextFormatFlags.NoPrefix|TextFormatFlags.NoPadding|TextFormatFlags.EndEllipsis;
        int textWidth=Math.Min(Math.Max(1,Width-side-gap),TextRenderer.MeasureText(e.Graphics,Text,Font,new Size(Width,Height),flags).Width);
        int left=TextAlign==ContentAlignment.MiddleLeft?0:Math.Max(0,Width-side-gap-textWidth);
        var saved=e.Graphics.Save();
        try {
            e.Graphics.TranslateTransform(left,(Height-side)/2f);
            e.Graphics.ScaleTransform(side/16f,side/16f);
            e.Graphics.SmoothingMode=SmoothingMode.AntiAlias;
            using(var pen=new Pen(ink,1.5f)) {
                pen.StartCap=LineCap.Round; pen.EndCap=LineCap.Round;
                e.Graphics.DrawEllipse(pen,1.5f,1.5f,13,13);
                if(statusKind=="unchanged") e.Graphics.DrawLines(pen,new PointF[]{new PointF(4.5f,8),new PointF(7,10.5f),new PointF(11.5f,5.5f)});
                else if(statusKind=="dirty") using(var brush=new SolidBrush(ink)) e.Graphics.FillEllipse(brush,5,5,6,6);
                else e.Graphics.DrawLine(pen,5,8,11,8);
            }
        }finally{e.Graphics.Restore(saved);}
        TextRenderer.DrawText(e.Graphics,Text,Font,new Rectangle(left+side+gap,0,textWidth,Height),ink,flags);
    }
}

// LBS-304: curated Premium Satin scene material. The original Graphite
// path remains canonical; a null material means no override.
public sealed class LenovoSceneThemeMaterial
{
    public readonly Color Base, HeaderMiddle, HeaderTop, Contour, Divider, Symbol;
    public readonly Color Primary, Secondary, ActionTop, ActionBase, ActionBorder;
    public readonly Color HoverTop, HoverBase, HoverBorder, Pressed, DisabledSurface, DisabledInk, DisabledBorder;
    private static Color C(string hex) { return ColorTranslator.FromHtml("#"+hex); }
    private LenovoSceneThemeMaterial(string surface,string middle,string top,string contour,string divider,string symbol,
        string hoverTop,string hoverBase,string pressed,string disabled) {
        Base=C(surface); HeaderMiddle=C(middle); HeaderTop=C(top); Contour=C(contour); Divider=C(divider); Symbol=C(symbol);
        Primary=C("FCFCFC"); Secondary=C("B8B8B8");
        ActionTop=C(middle); ActionBase=C(surface); ActionBorder=C(contour);
        HoverTop=C(hoverTop); HoverBase=C(hoverBase); HoverBorder=C(symbol); Pressed=C(pressed);
        DisabledSurface=C(disabled); DisabledInk=C("969696"); DisabledBorder=C(divider);
    }
    private static readonly System.Collections.Generic.Dictionary<string,LenovoSceneThemeMaterial> Themes =
        new System.Collections.Generic.Dictionary<string,LenovoSceneThemeMaterial>(StringComparer.Ordinal) {
            { "acid-green", new LenovoSceneThemeMaterial("1C2417","303D20","495C2A","3B492E","35432B","8FFE09","46582C","303D20","303D20","242D1D") },
            { "ocean-blue", new LenovoSceneThemeMaterial("142333","1C354B","255675","30465A","2B4053","59B8FF","285A79","1C354B","1C354B","1A2D3E") },
            { "copper-amber", new LenovoSceneThemeMaterial("2B2119","403024","65482D","514031","45362A","FFBB68","66492F","403024","403024","32281F") },
            { "arctic-cyan", new LenovoSceneThemeMaterial("142729","203D41","315B63","395357","304448","6EE7F0","345D63","203D41","203D41","1D3032") },
            { "titanium-silver", new LenovoSceneThemeMaterial("26292D","373D44","505962","535C65","42484F","D4DFEB","515C67","373D44","373D44","2D3339") },
            { "midnight-indigo", new LenovoSceneThemeMaterial("191E36","282F51","3C4779","3C4666","333D59","95A9FF","414D7A","282F51","282F51","222740") },
            { "bordeaux", new LenovoSceneThemeMaterial("2B181F","41252F","623644","573540","493039","F296B1","633B48","41252F","41252F","34222A") }
        };
    public static readonly Func<LenovoActionButton,PaintEventArgs,bool,bool,bool> ManagementPaintProvider=PaintManagementAction;
    // Static illustration is a paint-only projection, never an enabled state.
    public static bool IsIllustratedManagementAction(LenovoActionButton button) {
        var card=button.Parent as LenovoScenePreviewCard;
        return !button.Enabled && card!=null && card.Name=="SceneEditorPreview" &&
            (button.Name=="SceneAction-Edit" || button.Name=="SceneAction-Duplicate" || button.Name=="SceneAction-Delete");
    }
    private static bool PaintManagementAction(LenovoActionButton button,PaintEventArgs e,bool hovered,bool down) {
        var sceneCard=button.Parent as LenovoScenePreviewCard;
        if(sceneCard==null || SystemInformation.HighContrast) return false;
        var theme=sceneCard.ThemeMaterial;
        bool illustrated=IsIllustratedManagementAction(button);
        bool visualEnabled=button.Enabled || illustrated;
        if(illustrated) { hovered=button.Name!="SceneAction-Duplicate"; down=false; }
        // Graphite retains canonical saved idle/pressed/disabled paths.
        if(theme==null && (!visualEnabled || !hovered || down)) {
            if(illustrated) { e.Graphics.Clear(sceneCard.BackColor); return true; }
            return false;
        }
        Color edge=theme==null?LenovoInteractionPalette.Hover:theme.ActionEdge(visualEnabled,hovered,down);
        if(visualEnabled && hovered && button.Name=="SceneAction-Delete") edge=LenovoInteractionPalette.Hover;
        e.Graphics.Clear(sceneCard.BackColor);
        e.Graphics.SmoothingMode=SmoothingMode.AntiAlias;
        int inset=Math.Max(1,(int)Math.Round(button.Width/28f));
        var bounds=new Rectangle(inset,inset,Math.Max(1,button.Width-2*inset-1),Math.Max(1,button.Height-2*inset-1));
        using(var fill=theme==null?new SolidBrush(button.FlatAppearance.MouseOverBackColor):theme.ActionBrush(bounds,visualEnabled,hovered,down)) e.Graphics.FillEllipse(fill,bounds);
        using(var pen=new Pen(edge)) e.Graphics.DrawEllipse(pen,bounds);
        return true;
    }
    public static LenovoSceneThemeMaterial Resolve(string id) {
        if(id=="graphite-grey") return null;
        LenovoSceneThemeMaterial value;
        if(!Themes.TryGetValue(id,out value)) throw new ArgumentException("InvalidSceneThemeId");
        return value;
    }
    private static double Linear(int c) {
        double v=c/255.0; return v<=0.04045?v/12.92:Math.Pow((v+0.055)/1.055,2.4);
    }
    private static double Luminance(Color c) {
        return .2126*Linear(c.R)+.7152*Linear(c.G)+.0722*Linear(c.B);
    }
    public static double Contrast(Color a,Color b) {
        double x=Luminance(a),y=Luminance(b); return (Math.Max(x,y)+.05)/(Math.Min(x,y)+.05);
    }
    public Brush CardBrush(Rectangle bounds) {
        if(bounds.Width<2 || bounds.Height<2) return new SolidBrush(Base);
        var brush=new LinearGradientBrush(bounds,HeaderTop,Base,LinearGradientMode.Vertical);
        try {
            var blend=new ColorBlend(4);
            blend.Colors=new Color[]{HeaderTop,HeaderMiddle,Base,Base};
            blend.Positions=new float[]{0f,0.0864f,0.24f,1f};
            brush.InterpolationColors=blend;
            return brush;
        } catch { brush.Dispose(); throw; }
    }
    public Color ActionSurface(bool enabled,bool hover,bool pressed) {
        return !enabled?DisabledSurface:pressed?Pressed:hover?HoverBase:ActionBase;
    }
    public Color ActionInk(bool enabled) { return enabled?Primary:DisabledInk; }
    public Color ActionEdge(bool enabled,bool hover,bool pressed) {
        return !enabled?DisabledBorder:pressed?ActionBorder:hover?HoverBorder:ActionBorder;
    }
    public Brush ActionBrush(Rectangle bounds,bool enabled,bool hover,bool pressed) {
        Color bottom=ActionSurface(enabled,hover,pressed);
        if(!enabled || pressed || bounds.Width<2 || bounds.Height<2) return new SolidBrush(bottom);
        Color top=hover?HoverTop:ActionTop;
        var brush=new LinearGradientBrush(bounds,top,bottom,LinearGradientMode.Vertical);
        try {
            var blend=new ColorBlend(3);
            blend.Colors=new Color[]{top,bottom,bottom};
            blend.Positions=new float[]{0f,0.88f,1f};
            brush.InterpolationColors=blend;
            return brush;
        } catch { brush.Dispose(); throw; }
    }
}

// Native exclusive radio selection keeps keyboard, accessibility and click
// semantics; the preview uses the same curated card material as saved cards.
public sealed class LenovoSceneThemeOption : RadioButton
{
    public LenovoSceneThemeMaterial ThemeMaterial { get; set; }
    public Color GraphiteSurface { get; set; }
    private bool hot;
    public LenovoSceneThemeOption() {
        SetStyle(ControlStyles.UserPaint|ControlStyles.AllPaintingInWmPaint|ControlStyles.OptimizedDoubleBuffer|ControlStyles.ResizeRedraw,true);
        Appearance=System.Windows.Forms.Appearance.Button; FlatStyle=FlatStyle.Flat; AutoSize=false;
        AccessibleRole=AccessibleRole.RadioButton; UseMnemonic=false; Cursor=Cursors.Hand;
    }
    protected override void OnCheckedChanged(EventArgs e) { base.OnCheckedChanged(e); Invalidate(); }
    protected override void OnMouseEnter(EventArgs e) { hot=Enabled; base.OnMouseEnter(e); Invalidate(); }
    protected override void OnMouseLeave(EventArgs e) { hot=false; base.OnMouseLeave(e); Invalidate(); }
    protected override void OnGotFocus(EventArgs e) { base.OnGotFocus(e); Invalidate(); }
    protected override void OnLostFocus(EventArgs e) { base.OnLostFocus(e); Invalidate(); }
    protected override void OnSystemColorsChanged(EventArgs e) { base.OnSystemColorsChanged(e); Invalidate(); }
    protected override void OnPaint(PaintEventArgs e) {
        bool hc=SystemInformation.HighContrast;
        float scale=Math.Max(.1f,Height/34f);
        Color surface=hc?SystemColors.Control:BackColor;
        Color ink=hc?SystemColors.ControlText:ForeColor;
        e.Graphics.Clear(surface);
        int inset=Math.Max(2,(int)Math.Round(3*scale));
        Rectangle sample=new Rectangle(inset,inset,Math.Max(1,Width-2*inset),Math.Max(1,Height-2*inset));
        e.Graphics.SmoothingMode=SmoothingMode.AntiAlias;
        using(var path=LenovoSceneChoiceSurface.Path(sample,3*scale))
        using(var fill=hc?new SolidBrush(Checked?SystemColors.Highlight:SystemColors.Window):ThemeMaterial==null?
            LenovoSatinMaterial.CreateSurfaceBrush(sample,GraphiteSurface,LenovoSatinRole.Card,false):ThemeMaterial.CardBrush(sample)) {
            e.Graphics.FillPath(fill,path);
            Color border=hc?SystemColors.WindowText:ThemeMaterial==null?Color.FromArgb(62,62,62):ThemeMaterial.Contour;
            using(var pen=new Pen(border)) e.Graphics.DrawPath(pen,path);
        }
        Color symbol=hc?(Checked?SystemColors.HighlightText:SystemColors.WindowText):ThemeMaterial==null?LenovoInteractionPalette.Hover:ThemeMaterial.Symbol;
        int dot=Math.Max(2,(int)Math.Round(5*scale));
        using(var brush=new SolidBrush(symbol)) e.Graphics.FillEllipse(brush,sample.X+inset,sample.Y+inset,dot,dot);
        if(Checked)
            LenovoSceneChoiceSurface.DrawSelectionCheck(e.Graphics,Width/2f-6*scale,Height/2f-6*scale,scale,
                hc?SystemColors.HighlightText:LenovoInteractionPalette.Hover);
        if(Checked || hot)
            using(var path=LenovoSceneChoiceSurface.Path(new Rectangle(1,1,Math.Max(1,Width-2),Math.Max(1,Height-2)),4*scale))
            using(var pen=new Pen(hc?SystemColors.Highlight:Checked?Color.FromArgb(225,37,27):Color.FromArgb(128,128,128),Checked?Math.Max(1,scale):1))
                e.Graphics.DrawPath(pen,path);
        if(Focused && LenovoFocusInk.KeyboardCueVisible(true))
            LenovoFocusInk.DrawGeometry(e.Graphics,LenovoFocusInk.Inset(ClientRectangle,scale,3f),scale,LenovoFocusGeometry.Contour,hc,ink,surface);
    }
}

public sealed class LenovoScenePreviewCard : Panel
{
    private double designScale=1.0;
    public double DesignScale {
        get { return designScale; }
        set { designScale=value; Invalidate(); }
    }
    public int CornerRadius { get { return Math.Max(1,(int)Math.Round(LenovoSceneCardStyle.CornerRadiusDesign*designScale)); } }
    public LenovoSceneThemeMaterial ThemeMaterial { get; set; }
    public bool HasCustomTheme { get { return ThemeMaterial!=null && !SystemInformation.HighContrast; } }
    public bool ShowDividers { get; set; }
    public int DividerY { get { return (int)Math.Round(36*designScale); } }
    public int StatusDividerY { get { return (int)Math.Round(148*designScale); } }
    private GraphicsPath CardPath()
    {
        float w=Math.Max(1,ClientSize.Width-1), h=Math.Max(1,ClientSize.Height-1);
        float d=Math.Min(Math.Min(w,h),CornerRadius*2);
        var path=new GraphicsPath();
        path.AddArc(0,0,d,d,180,90); path.AddArc(w-d,0,d,d,270,90);
        path.AddArc(w-d,h-d,d,d,0,90); path.AddArc(0,h-d,d,d,90,90); path.CloseFigure();
        return path;
    }
    public LenovoScenePreviewCard()
    {
        SetStyle(ControlStyles.UserPaint|ControlStyles.AllPaintingInWmPaint|ControlStyles.OptimizedDoubleBuffer|ControlStyles.ResizeRedraw,true);
        TabStop=false;
        ShowDividers=true;
    }
    protected override void OnPaintBackground(PaintEventArgs e)
    {
        e.Graphics.Clear(Parent==null?BackColor:Parent.BackColor);
        e.Graphics.SmoothingMode=SmoothingMode.AntiAlias;
        bool hc=SystemInformation.HighContrast;
        using(var path=CardPath())
        using(var fill=HasCustomTheme?ThemeMaterial.CardBrush(ClientRectangle):LenovoSatinMaterial.CreateSurfaceBrush(ClientRectangle,hc?SystemColors.Window:BackColor,LenovoSatinRole.Card,hc))
            e.Graphics.FillPath(fill,path);
    }
    protected override void OnPaint(PaintEventArgs e)
    {
        base.OnPaint(e);
        e.Graphics.SmoothingMode=SmoothingMode.AntiAlias;
        Color border=SystemInformation.HighContrast?SystemColors.WindowText:HasCustomTheme?ThemeMaterial.Contour:Color.FromArgb(62,62,62);
        using(var path=CardPath())
        using(var edge=LenovoSatinMaterial.CreateEdgeBrush(ClientRectangle,border,24,SystemInformation.HighContrast))
        using(var pen=new Pen(edge)) e.Graphics.DrawPath(pen,path);
        if (!ShowDividers) return;
        int inset=(int)Math.Round(8*designScale);
        using(var pen=new Pen(SystemInformation.HighContrast?SystemColors.WindowText:HasCustomTheme?ThemeMaterial.Divider:Color.FromArgb(49,49,49))) {
            e.Graphics.DrawLine(pen,inset,DividerY,Math.Max(inset,Width-inset),DividerY);
            e.Graphics.DrawLine(pen,inset,StatusDividerY,Math.Max(inset,Width-inset),StatusDividerY);
        }
    }
}

// Scene-specific rounded selection surfaces; focus and selection admission
// stay with the existing native controls. Popup list rows remain rectangular.
public static class LenovoSceneChoiceSurface
{
    public const int RadiusDesign=4;
    internal static GraphicsPath Path(Rectangle b,float radius) {
        float w=Math.Max(1,b.Width-1),h=Math.Max(1,b.Height-1);
        float d=Math.Min(Math.Min(w,h),Math.Max(1,radius*2));
        float x=b.Left,y=b.Top;
        var p=new GraphicsPath();
        p.AddArc(x,y,d,d,180,90); p.AddArc(x+w-d,y,d,d,270,90);
        p.AddArc(x+w-d,y+h-d,d,d,0,90); p.AddArc(x,y+h-d,d,d,90,90); p.CloseFigure();
        return p;
    }
    // Shared persistent-selection check; focus and admission remain native.
    public static void DrawSelectionCheck(Graphics g,float x,float y,float scale,Color ink) {
        var state=g.Save();
        try {
            g.SmoothingMode=SmoothingMode.AntiAlias;
            using(var pen=new Pen(ink,Math.Max(1,1.6f*scale))) {
                pen.StartCap=LineCap.Round; pen.EndCap=LineCap.Round; pen.LineJoin=LineJoin.Round;
                g.DrawLines(pen,new PointF[]{new PointF(x,y+6*scale),new PointF(x+4*scale,y+10*scale),new PointF(x+12*scale,y+2*scale)});
            }
        }finally{g.Restore(state);}
    }
    public static void PaintField(Graphics g,Rectangle bounds,Color background,Color fill,Color border,float scale,bool satin) {
        var state=g.Save();
        try {
            using(var bg=new SolidBrush(background)) g.FillRectangle(bg,bounds);
            g.SmoothingMode=SmoothingMode.AntiAlias;
            using(var path=Path(bounds,RadiusDesign*scale)) {
                using(var brush=LenovoSatinMaterial.CreateSurfaceBrush(bounds,fill,LenovoSatinRole.Action,!satin || SystemInformation.HighContrast)) g.FillPath(brush,path);
                using(var pen=new Pen(border)) g.DrawPath(pen,path);
            }
        }finally{g.Restore(state);}
    }
    // Preserve native radio painting, text, focus cues and pressed/checked
    // state; change only the outside corners and perimeter.
    public static void RoundRadioEdges(Graphics g,RadioButton radio,bool hover) {
        if(SystemInformation.HighContrast || radio.Parent==null) return;
        var state=g.Save();
        try {
            Rectangle b=radio.ClientRectangle;
            using(var path=Path(b,RadiusDesign*radio.Height/32f)) {
                g.SetClip(path,CombineMode.Exclude);
                using(var bg=new SolidBrush(radio.Parent.BackColor)) g.FillRectangle(bg,b);
                g.Restore(state); state=g.Save();
                if(radio.FlatAppearance.BorderSize>0 || hover) {
                    g.SmoothingMode=SmoothingMode.AntiAlias;
                    Color border=radio.Checked?radio.FlatAppearance.BorderColor: hover?LenovoInteractionPalette.Hover:radio.FlatAppearance.BorderColor;
                    using(var pen=new Pen(border)) g.DrawPath(pen,path);
                }
            }
        }finally{g.Restore(state);}
    }
}

// One passive value renderer shared by saved and draft scene cards.
// Keep unchanged is an explicit intent, not the absence of a category color.
public sealed class LenovoSceneTargetValueLabel : Label
{
    private Color dotAccent=Color.Empty;
    private bool keepUnchanged;
    public Color DotAccent { get { return dotAccent; } set { dotAccent=value; Invalidate(); } }
    public bool KeepUnchanged { get { return keepUnchanged; } set { keepUnchanged=value; Invalidate(); } }
    public LenovoSceneTargetValueLabel() {
        SetStyle(ControlStyles.UserPaint|ControlStyles.AllPaintingInWmPaint|ControlStyles.OptimizedDoubleBuffer|ControlStyles.ResizeRedraw,true);
        AutoSize=false; AutoEllipsis=true; UseMnemonic=false; TextAlign=ContentAlignment.MiddleLeft; TabStop=false;
    }
    public static void DrawKeepUnchanged(Graphics g, Rectangle bounds, bool highContrast) { DrawKeepUnchanged(g,bounds,highContrast,Color.Empty); }
    public static void DrawKeepUnchanged(Graphics g, Rectangle bounds, bool highContrast, Color customInk) {
        float side=Math.Min(bounds.Width,bounds.Height);
        if(side<=0) return;
        Color ink=highContrast?SystemColors.WindowText:customInk.IsEmpty?Color.FromArgb(184,184,184):customInk;
        var state=g.Save();
        try {
            g.SetClip(bounds,CombineMode.Intersect);
            g.TranslateTransform(bounds.Left+(bounds.Width-side)/2f,bounds.Top+(bounds.Height-side)/2f);
            g.ScaleTransform(side/16f,side/16f);
            g.SmoothingMode=SmoothingMode.AntiAlias;
            using(var pen=new Pen(ink,1.4f)) {
                pen.StartCap=pen.EndCap=LineCap.Round;
                g.DrawEllipse(pen,2,2,12,12);
                g.DrawLine(pen,5.3f,6.5f,10.7f,6.5f);
                g.DrawLine(pen,5.3f,9.5f,10.7f,9.5f);
            }
        }finally{g.Restore(state);}
    }
    protected override void OnPaint(PaintEventArgs e) {
        var card=Parent as LenovoScenePreviewCard;
        double scale=card==null?1:card.DesignScale;
        int slot=Math.Max(1,(int)Math.Round(LenovoSceneCardStyle.ValueGlyphSlotDesign*scale));
        int inset=Math.Max(1,(int)Math.Round(LenovoSceneCardStyle.ValueTextInsetDesign*scale));
        bool hc=SystemInformation.HighContrast;
        if(keepUnchanged) {
            DrawKeepUnchanged(e.Graphics,new Rectangle(0,0,slot,Height),hc,card!=null && card.HasCustomTheme?ForeColor:Color.Empty);
        } else if(!dotAccent.IsEmpty) {
            int side=Math.Max(1,(int)Math.Round(8*scale));
            Color ink=hc?SystemColors.WindowText:dotAccent;
            var state=e.Graphics.Save();
            try {
                e.Graphics.SmoothingMode=SmoothingMode.AntiAlias;
                using(var brush=new SolidBrush(ink)) e.Graphics.FillEllipse(brush,(slot-side)/2f,(Height-side)/2f,side,side);
                if(!hc && card!=null && card.HasCustomTheme && LenovoSceneThemeMaterial.Contrast(ink,card.BackColor)<3) {
                    using(var outline=new Pen(card.ThemeMaterial.Primary,Math.Max(1,(float)scale)))
                        e.Graphics.DrawEllipse(outline,(slot-side)/2f,(Height-side)/2f,side,side);
                }
            }finally{e.Graphics.Restore(state);}
        }
        TextRenderer.DrawText(e.Graphics,Text,Font,new Rectangle(inset,0,Math.Max(1,Width-inset),Height),
            hc?SystemColors.WindowText:ForeColor,TextFormatFlags.NoPrefix|TextFormatFlags.NoPadding|TextFormatFlags.SingleLine|TextFormatFlags.VerticalCenter|TextFormatFlags.EndEllipsis);
    }
}

public sealed class LenovoSceneTargetChoice
{
    public string Guid { get; set; }
    public string Label { get; set; }
    public string Title { get; set; }
    public string Subtitle { get; set; }
    public string Symbol { get; set; }
    public Color Accent { get; set; }
    public bool Hidden { get; set; }
    public static Color ResolveDisplayAccent(Color accent,bool hidden) {
        if (!hidden) return accent;
        return Color.FromArgb((int)Math.Round(accent.R * 0.5, MidpointRounding.AwayFromZero),
            (int)Math.Round(accent.G * 0.5, MidpointRounding.AwayFromZero),
            (int)Math.Round(accent.B * 0.5, MidpointRounding.AwayFromZero));
    }
    public Color DisplayAccent { get { return ResolveDisplayAccent(Accent,Hidden); } }
    public override string ToString() { return Label ?? String.Empty; }
}

public sealed class LenovoSceneEyePaintEventArgs : EventArgs
{
    public Graphics Graphics { get; private set; }
    public Rectangle Bounds { get; private set; }
    public Color Ink { get; private set; }
    public LenovoSceneEyePaintEventArgs(Graphics graphics, Rectangle bounds, Color ink)
    { Graphics = graphics; Bounds = bounds; Ink = ink; }
}

public sealed class LenovoSceneTargetSelector : Button
{
    private sealed class DarkRenderer : ToolStripProfessionalRenderer
    {
        public DarkRenderer() : base(new LenovoMenuColorTable()) { RoundedEdges = false; }
        protected override void OnRenderToolStripBorder(ToolStripRenderEventArgs e)
        {
            using (var p = new Pen(SystemInformation.HighContrast ? SystemColors.WindowText : Color.FromArgb(85,85,85)))
                e.Graphics.DrawRectangle(p, 0, 0, Math.Max(0,e.ToolStrip.Width-1), Math.Max(0,e.ToolStrip.Height-1));
        }
    }
    private sealed class ChoicePopup : ToolStripDropDown
    {
        private readonly LenovoSceneTargetSelector owner;
        public ChoicePopup(LenovoSceneTargetSelector value) { owner=value; }
        protected override bool ProcessDialogKey(Keys keys)
        { return owner.HandleChoiceKey(keys) || base.ProcessDialogKey(keys); }
    }
    private sealed class ChoiceRow : Button
    {
        private readonly LenovoSceneTargetSelector owner;
        private readonly int index;
        private bool hot, pressed;
        public ChoiceRow(LenovoSceneTargetSelector value, int i)
        {
            owner=value; index=i; TabStop=true; AutoSize=false;
            FlatStyle=FlatStyle.Flat; FlatAppearance.BorderSize=0;
            UseVisualStyleBackColor=false;
            SetStyle(ControlStyles.UserPaint|ControlStyles.AllPaintingInWmPaint|ControlStyles.OptimizedDoubleBuffer|ControlStyles.ResizeRedraw,true);
            AccessibleRole=AccessibleRole.ListItem;
            AccessibleName=owner.Items[i].Label;
            AccessibleDescription=owner.Items[i].Label;
            Text=owner.Items[i].Label;
            Cursor=Cursors.Hand;
        }
        protected override void OnPaint(PaintEventArgs e)
        { owner.PaintChoice(e.Graphics, ClientRectangle, index, false, hot, Focused, pressed, Enabled); }
        protected override void OnClick(EventArgs e) { owner.CommitChoice(index); base.OnClick(e); }
        protected override void OnMouseEnter(EventArgs e) { hot=true; Invalidate(); base.OnMouseEnter(e); }
        protected override void OnMouseLeave(EventArgs e) { hot=false; Invalidate(); base.OnMouseLeave(e); }
        protected override void OnMouseDown(MouseEventArgs e) { pressed=Enabled && e.Button==MouseButtons.Left; base.OnMouseDown(e); Invalidate(); }
        protected override void OnMouseUp(MouseEventArgs e) { pressed=false; base.OnMouseUp(e); Invalidate(); }
        protected override void OnMouseCaptureChanged(EventArgs e) { pressed=false; base.OnMouseCaptureChanged(e); Invalidate(); }
        protected override void OnEnabledChanged(EventArgs e) { hot=pressed=false; base.OnEnabledChanged(e); Invalidate(); }
        protected override void OnGotFocus(EventArgs e) { owner.Reveal(index); Invalidate(); base.OnGotFocus(e); }
        protected override void OnLostFocus(EventArgs e) { Invalidate(); base.OnLostFocus(e); }
        protected override bool ProcessCmdKey(ref Message m, Keys keys)
        { return owner.HandleChoiceKey(keys) || base.ProcessCmdKey(ref m,keys); }
        protected override void OnMouseWheel(MouseEventArgs e) { owner.ScrollChoices(e.Delta); }
    }
    private readonly System.Collections.Generic.List<LenovoSceneTargetChoice> items =
        new System.Collections.Generic.List<LenovoSceneTargetChoice>();
    private readonly System.Collections.Generic.List<ChoiceRow> rows =
        new System.Collections.Generic.List<ChoiceRow>();
    private ChoicePopup drop;
    private Panel viewport;
    private LenovoVerticalScrollBar scrollbar;
    private int selected=-1, rowHeight, visibleCount;
    private bool hot, restoreFocus;
    private bool pointerPress, suppressPointerClick;
    private int ownerDismissMessage=-1;
    [DllImport("user32.dll")] private static extern int GetMessageTime();
    public System.Collections.Generic.List<LenovoSceneTargetChoice> Items { get { return items; } }
    public int FieldDesignHeight { get; set; }
    public Font TitleFont { get; set; }
    public Font SubtitleFont { get; set; }
    public Font GlyphFont { get; set; }
    public string EmptyText { get; set; }
    public Color PrimaryInk { get; set; }
    public Color SecondaryInk { get; set; }
    public Color SelectedSurface { get; set; }
    public Color AccentColor { get; set; }
    public event EventHandler SelectedIndexChanged;
    public event EventHandler<LenovoSceneEyePaintEventArgs> PaintHiddenEye;
    public bool DropDownVisible { get { return drop != null && !drop.IsDisposed && drop.Visible; } }
    public Button[] ChoiceButtons { get { return rows.ToArray(); } }
    public int SelectedIndex {
        get { return selected; }
        set {
            if (value < -1 || value >= items.Count) throw new ArgumentOutOfRangeException("value");
            if (selected == value) return;
            selected=value;
            Text=SelectedItem == null ? EmptyText : SelectedItem.Label;
            AccessibleDescription=Text;
            Invalidate();
            if (SelectedIndexChanged != null) SelectedIndexChanged(this,EventArgs.Empty);
        }
    }
    public LenovoSceneTargetChoice SelectedItem { get { return selected>=0 && selected<items.Count ? items[selected] : null; } }
    public LenovoSceneTargetSelector()
    {
        AutoSize=false; TabStop=true; FlatStyle=FlatStyle.Flat; FlatAppearance.BorderSize=0;
        UseVisualStyleBackColor=false; AccessibleRole=AccessibleRole.ComboBox; Cursor=Cursors.Hand;
        BackColor=Color.FromArgb(36,36,36); PrimaryInk=Color.FromArgb(238,238,238);
        SecondaryInk=Color.FromArgb(184,184,184); SelectedSurface=Color.FromArgb(50,50,50);
        AccentColor=Color.FromArgb(225,37,27); FieldDesignHeight=42;
        SetStyle(ControlStyles.UserPaint|ControlStyles.AllPaintingInWmPaint|ControlStyles.OptimizedDoubleBuffer|ControlStyles.ResizeRedraw,true);
    }
    private float DesignScale { get { return Height/(float)Math.Max(1,FieldDesignHeight); } }
    private int U(double units) { return Math.Max(1,(int)Math.Round(units * DesignScale)); }
    // Closed two-line fields keep their fixed height. Measure GDI line
    // metrics in the actual paint context instead of assuming 18/16 pixels.
    // Only the compact projection may use a smaller font; popup and
    // single-line fields retain the canonical fonts and geometry.
    private int[] LayoutCompactText(Graphics g,Rectangle bounds,string title,string subtitle,Color ink,Color secondary,bool draw) {
        Font originalTitle=TitleFont??Font, originalSubtitle=SubtitleFont??Font;
        Font titleFont=originalTitle, subtitleFont=originalSubtitle;
        int inset=U(1), available=Math.Max(1,bounds.Height-2*inset);
        var measureFlags=TextFormatFlags.NoPadding|TextFormatFlags.NoPrefix|TextFormatFlags.SingleLine;
        var probe=new Size(32767,32767);
        string titleProbe=String.IsNullOrEmpty(title)?"Ag":title;
        string subtitleProbe=String.IsNullOrEmpty(subtitle)?"Ag":subtitle;
        int titleHeight=0,subtitleHeight=0;
        try {
            for(int step=0;step<=8;step++) {
                titleHeight=Math.Max(TextRenderer.MeasureText(g,titleProbe,titleFont,probe,measureFlags).Height,TextRenderer.MeasureText(g,"Ag",titleFont,probe,measureFlags).Height);
                subtitleHeight=Math.Max(TextRenderer.MeasureText(g,subtitleProbe,subtitleFont,probe,measureFlags).Height,TextRenderer.MeasureText(g,"Ag",subtitleFont,probe,measureFlags).Height);
                if(titleHeight+subtitleHeight<=available || step==8) break;
                float nextTitle=Math.Max(8f,originalTitle.SizeInPoints-(step+1)*0.5f);
                float nextSubtitle=Math.Max(8f,originalSubtitle.SizeInPoints-(step+1)*0.5f);
                if(nextTitle>=titleFont.SizeInPoints && nextSubtitle>=subtitleFont.SizeInPoints) break;
                if(!Object.ReferenceEquals(titleFont,originalTitle)) titleFont.Dispose();
                if(!Object.ReferenceEquals(subtitleFont,originalSubtitle)) subtitleFont.Dispose();
                titleFont=originalTitle; subtitleFont=originalSubtitle;
                titleFont=new Font(originalTitle.FontFamily,nextTitle,originalTitle.Style,GraphicsUnit.Point);
                subtitleFont=new Font(originalSubtitle.FontFamily,nextSubtitle,originalSubtitle.Style,GraphicsUnit.Point);
            }
            int upper=Math.Min(titleHeight,Math.Max(1,available-1));
            int lower=Math.Min(subtitleHeight,Math.Max(0,available-upper));
            int gap=Math.Min(U(1),Math.Max(0,available-upper-lower));
            int top=Math.Max(inset,(bounds.Height-upper-lower-gap)/2);
            int lowerTop=top+upper+gap;
            if(draw) {
                var flags=measureFlags|TextFormatFlags.VerticalCenter|TextFormatFlags.EndEllipsis;
                TextRenderer.DrawText(g,title??String.Empty,titleFont,new Rectangle(bounds.Left,bounds.Top+top,bounds.Width,upper),ink,flags);
                if(lower>0) TextRenderer.DrawText(g,subtitle??String.Empty,subtitleFont,new Rectangle(bounds.Left,bounds.Top+lowerTop,bounds.Width,lower),secondary,flags);
            }
            return new int[]{titleHeight,subtitleHeight,upper,lower,top,lowerTop,(int)Math.Round(titleFont.SizeInPoints*10),(int)Math.Round(subtitleFont.SizeInPoints*10)};
        }finally{
            if(!Object.ReferenceEquals(titleFont,originalTitle)) titleFont.Dispose();
            if(!Object.ReferenceEquals(subtitleFont,originalSubtitle)) subtitleFont.Dispose();
        }
    }
    public int[] GetCompactTextMetrics(Graphics g) {
        var item=SelectedItem;
        return LayoutCompactText(g,ClientRectangle,item==null?EmptyText:item.Title,item==null?String.Empty:item.Subtitle,PrimaryInk,SecondaryInk,false);
    }
    private void PaintChoice(Graphics g, Rectangle b, int index, bool field, bool hover, bool focus, bool pressed, bool enabled)
    {
        bool hc=SystemInformation.HighContrast;
        bool chosen=!field && index==selected;
        hover=enabled && hover; pressed=enabled && pressed; focus=enabled && focus;
        Color surface=hc ? (!enabled?SystemColors.Control:(chosen || hover) ? SystemColors.Highlight : SystemColors.Window) :
            (!enabled?BackColor:pressed?Color.FromArgb(65,65,65):hover?Color.FromArgb(58,58,58):chosen?SelectedSurface:BackColor);
        Color ink=hc ? (!enabled?SystemColors.GrayText:(chosen || hover) ? SystemColors.HighlightText : SystemColors.WindowText) :
            (enabled?PrimaryInk:LenovoInteractionPalette.DisabledText);
        Color secondary=hc || !enabled ? ink : SecondaryInk;
        Color border=hc?SystemColors.WindowText:(!enabled?Color.FromArgb(65,65,65):pressed?Color.FromArgb(148,148,148):hover?Color.FromArgb(112,112,112):Color.FromArgb(80,80,80));
        if(field && !hc) LenovoSceneChoiceSurface.PaintField(g,b,Parent==null?BackColor:Parent.BackColor,surface,border,DesignScale,enabled && !hover && !focus && !pressed);
        else using (var brush=new SolidBrush(surface)) g.FillRectangle(brush,b);
        if (chosen) using (var brush=new SolidBrush(hc ? ink : enabled?Color.FromArgb(158,158,158):LenovoInteractionPalette.Disabled))
            g.FillRectangle(brush,b.Left,b.Top,U(3),b.Height);
        LenovoSceneTargetChoice item=index>=0 && index<items.Count ? items[index] : null;
        int right=b.Right-U(8);
        int action=U(22), eyeWidth=U(28);
        Rectangle actionRect=new Rectangle(right-action,b.Top,action,b.Height);
        right-=action;
        if (item!=null && item.Hidden) {
            Rectangle eye=new Rectangle(right-eyeWidth,b.Top,eyeWidth,b.Height);
            right-=eyeWidth;
            if (PaintHiddenEye!=null) PaintHiddenEye(this,new LenovoSceneEyePaintEventArgs(g,eye,hc?ink:Color.FromArgb(115,115,115)));
        }
        int left=b.Left+U(12);
        var flags=TextFormatFlags.NoPadding|TextFormatFlags.NoPrefix|TextFormatFlags.SingleLine|TextFormatFlags.VerticalCenter|TextFormatFlags.EndEllipsis;
        if (item!=null) {
            Color category=hc || !enabled ? ink : item.DisplayAccent;
            if (item.Hidden && !hc && enabled) { ink=Color.FromArgb(150,150,150); secondary=Color.FromArgb(128,128,128); }
            Rectangle symbol=new Rectangle(left,b.Top,U(22),b.Height);
            TextRenderer.DrawText(g,item.Symbol??String.Empty,GlyphFont??Font,symbol,category,flags|TextFormatFlags.HorizontalCenter);
            left+=U(28);
        }
        int width=Math.Max(1,right-left-U(4));
        string title=item==null ? EmptyText : item.Title;
        string subtitle=item==null ? String.Empty : item.Subtitle;
        if (String.IsNullOrEmpty(subtitle)) {
            TextRenderer.DrawText(g,title??String.Empty,TitleFont??Font,new Rectangle(left,b.Top,width,b.Height),ink,flags);
        } else {
            if(field && FieldDesignHeight==36) {
                LayoutCompactText(g,new Rectangle(left,b.Top,width,b.Height),title,subtitle,ink,secondary,true);
            } else {
                int upper=U(21);
                TextRenderer.DrawText(g,title??String.Empty,TitleFont??Font,new Rectangle(left,b.Top+U(2),width,upper),ink,flags);
                TextRenderer.DrawText(g,subtitle,SubtitleFont??Font,new Rectangle(left,b.Top+upper+U(1),width,Math.Max(1,b.Height-upper-U(3))),secondary,flags);
            }
        }
        if (field || chosen) {
            float cx=actionRect.Left+actionRect.Width/2f, cy=b.Top+b.Height/2f;
            using (var pen=new Pen(hc || !enabled?ink:(chosen||hover?PrimaryInk:SecondaryInk),U(1.5))) {
                pen.StartCap=LineCap.Round; pen.EndCap=LineCap.Round; pen.LineJoin=LineJoin.Round;
                if (field) g.DrawLines(pen,new PointF[]{new PointF(cx-U(5),cy-U(2)),new PointF(cx,cy+U(3)),new PointF(cx+U(5),cy-U(2))});
                else g.DrawLines(pen,new PointF[]{new PointF(cx-U(6),cy),new PointF(cx-U(1),cy+U(4)),new PointF(cx+U(6),cy-U(4))});
            }
        }
        focus=focus && LenovoFocusInk.KeyboardCueVisible(true);
        if (field || focus) {
            if(hc) using (var pen=new Pen(border)) g.DrawRectangle(pen,b.Left,b.Top,Math.Max(0,b.Width-1),Math.Max(0,b.Height-1));
            if (focus) LenovoFocusInk.DrawGeometry(g,Rectangle.Inflate(b,-U(3),-U(3)),DesignScale,
                field?LenovoFocusGeometry.Contour:LenovoFocusGeometry.Corners,hc,ink,surface);
        }
    }
    protected override void OnPaint(PaintEventArgs e)
    { PaintChoice(e.Graphics,ClientRectangle,selected,true,hot||DropDownVisible,Focused&&!DropDownVisible,pointerPress,Enabled); }
    protected override void OnMouseEnter(EventArgs e) { hot=true; Invalidate(); base.OnMouseEnter(e); }
    protected override void OnMouseLeave(EventArgs e) { hot=false; Invalidate(); base.OnMouseLeave(e); }
    protected override void OnGotFocus(EventArgs e) { Invalidate(); base.OnGotFocus(e); }
    protected override void OnLostFocus(EventArgs e) { Invalidate(); base.OnLostFocus(e); }
    protected override void OnMouseDown(MouseEventArgs e)
    {
        if(e.Button==MouseButtons.Left) {
            pointerPress=true;
            suppressPointerClick=DropDownVisible || ownerDismissMessage==GetMessageTime();
            ownerDismissMessage=-1;
        }
        base.OnMouseDown(e);
    }
    protected override void OnMouseUp(MouseEventArgs e)
    {
        try { base.OnMouseUp(e); }
        finally { if(e.Button==MouseButtons.Left) { pointerPress=false; suppressPointerClick=false; ownerDismissMessage=-1; } }
    }
    protected override void OnClick(EventArgs e)
    {
        if (suppressPointerClick || DropDownVisible) CloseChoices(true);
        else OpenChoices();
        suppressPointerClick=false;
        base.OnClick(e);
    }
    protected override bool ProcessCmdKey(ref Message m,Keys keys)
    {
        if (DropDownVisible && HandleChoiceKey(keys)) return true;
        if (keys==Keys.F4 || keys==(Keys.Alt|Keys.Down) || keys==Keys.Down || keys==Keys.Up) {
            OpenChoices(); return true;
        }
        return base.ProcessCmdKey(ref m,keys);
    }
    public void OpenChoices()
    {
        if (!Enabled || !Visible || items.Count==0 || DropDownVisible) return;
        if (drop!=null) { drop.Dispose(); drop=null; }
        rows.Clear(); restoreFocus=false;
        Rectangle field=RectangleToScreen(ClientRectangle), work=Screen.FromControl(this).WorkingArea;
        rowHeight=U(42);
        int below=work.Bottom-field.Bottom, above=field.Top-work.Top;
        bool useBelow=below>=Math.Min(items.Count,6)*rowHeight+2 || below>=above;
        int room=useBelow?below:above;
        visibleCount=Math.Min(items.Count,Math.Min(6,Math.Max(0,(room-2)/Math.Max(1,rowHeight))));
        if (visibleCount<1) return;
        int width=Math.Max(1,Math.Min(Width,work.Width-2)), height=visibleCount*rowHeight;
        int gutter=items.Count>visibleCount?U(9):0;
        var panel=new Panel { Name="SceneTargetDropdown", Size=new Size(width,height), BackColor=BackColor, Margin=Padding.Empty, AutoScroll=false };
        viewport=new Panel { Size=new Size(Math.Max(1,width-gutter),height), BackColor=BackColor, AutoScroll=false };
        panel.Controls.Add(viewport);
        for(int i=0;i<items.Count;i++) {
            var row=new ChoiceRow(this,i) { Size=new Size(viewport.Width,rowHeight), TabIndex=i, Name="SceneTargetChoice-"+i };
            rows.Add(row); viewport.Controls.Add(row);
        }
        scrollbar=new LenovoVerticalScrollBar {
            Name="SceneTargetScroll", Bounds=new Rectangle(width-gutter,0,gutter,height),
            Maximum=Math.Max(0,items.Count-visibleCount), LargeChange=visibleCount, SmallChange=1,
            TrackColor=SystemInformation.HighContrast?SystemColors.Control:BackColor,
            ThumbColor=SystemInformation.HighContrast?SystemColors.Highlight:AccentColor,
            ThumbHoverColor=SystemInformation.HighContrast?SystemColors.Highlight:LenovoInteractionPalette.Hover,
            Visible=gutter>0
        };
        scrollbar.ValueChanged+=delegate { LayoutRows(); };
        panel.Controls.Add(scrollbar);
        panel.MouseWheel+=delegate(object sender,MouseEventArgs e){ScrollChoices(e.Delta);};
        viewport.MouseWheel+=delegate(object sender,MouseEventArgs e){ScrollChoices(e.Delta);};
        var host=new ToolStripControlHost(panel) { AutoSize=false, Size=panel.Size, Margin=Padding.Empty, Padding=Padding.Empty };
        drop=new ChoicePopup(this) { AutoSize=false, AutoClose=true, Padding=new Padding(1), Margin=Padding.Empty,
            BackColor=BackColor, Renderer=new DarkRenderer(), Size=new Size(width+2,height+2) };
        drop.Items.Add(host);
        drop.Closing+=delegate(object sender,ToolStripDropDownClosingEventArgs e) {
            if(e.CloseReason==ToolStripDropDownCloseReason.AppClicked &&
                RectangleToScreen(ClientRectangle).Contains(Cursor.Position)) {
                ownerDismissMessage=GetMessageTime();
                if(pointerPress) suppressPointerClick=true;
            }
        };
        drop.Closed+=delegate {
            bool focus=restoreFocus; restoreFocus=false; Invalidate();
            if (focus && !IsDisposed && CanFocus) Focus();
        };
        scrollbar.Value=Math.Max(0,Math.Min(selected,scrollbar.Maximum));
        LayoutRows();
        int x=Math.Max(work.Left,Math.Min(field.Left,work.Right-drop.Width));
        int y=useBelow?field.Bottom:field.Top-drop.Height;
        drop.Show(this,PointToClient(new Point(x,y)));
        if (rows.Count>0) rows[Math.Max(0,selected)].Focus();
        Invalidate();
    }
    private void LayoutRows()
    {
        if (scrollbar==null || viewport==null) return;
        int first=scrollbar.Value;
        for(int i=0;i<rows.Count;i++) {
            rows[i].Location=new Point(0,(i-first)*rowHeight);
            rows[i].Visible=i>=first && i<first+visibleCount;
        }
    }
    private void Reveal(int index)
    {
        if (scrollbar==null) return;
        if(index<scrollbar.Value) scrollbar.Value=index;
        else if(index>=scrollbar.Value+visibleCount) scrollbar.Value=index-visibleCount+1;
    }
    private void ScrollChoices(int delta)
    {
        if(scrollbar!=null && delta!=0) scrollbar.Value-=Math.Sign(delta)*Math.Max(1,Math.Abs(delta)/120);
    }
    private bool HandleChoiceKey(Keys key)
    {
        if (!DropDownVisible) return false;
        int index=rows.FindIndex(r=>r.Focused);
        if(index<0) index=Math.Max(0,selected);
        if(key==Keys.Escape || key==Keys.F4 || key==(Keys.Alt|Keys.Up)) { CloseChoices(true); return true; }
        if(key==Keys.Enter || key==Keys.Space) { CommitChoice(index); return true; }
        if(key==Keys.Up) index--;
        else if(key==Keys.Down) index++;
        else if(key==Keys.Home) index=0;
        else if(key==Keys.End) index=rows.Count-1;
        else if(key==Keys.PageUp) index-=visibleCount;
        else if(key==Keys.PageDown) index+=visibleCount;
        else if(key==Keys.Tab || key==(Keys.Shift|Keys.Tab)) {
            CloseChoices(true);
            Form form=FindForm();
            if(form!=null) form.SelectNextControl(this,key==Keys.Tab,true,true,true);
            return true;
        } else return false;
        index=Math.Max(0,Math.Min(rows.Count-1,index));
        Reveal(index); rows[index].Focus(); return true;
    }
    private void CommitChoice(int index) { SelectedIndex=index; CloseChoices(true); }
    public void CloseChoices(bool focus)
    {
        restoreFocus=focus;
        if(DropDownVisible) drop.Close(ToolStripDropDownCloseReason.CloseCalled);
    }
    protected override void OnVisibleChanged(EventArgs e)
    { if(!Visible) CloseChoices(false); base.OnVisibleChanged(e); }
    protected override void Dispose(bool disposing)
    {
        if(disposing && drop!=null) { drop.Dispose(); drop=null; rows.Clear(); }
        base.Dispose(disposing);
    }
}

public sealed class LenovoVerticalScrollBar : Control
{
    private int minimum = 0;
    private int maximum = 0;
    private int value = 0;
    private int largeChange = 100;
    private int smallChange = 32;
    private bool dragging = false;
    private bool hoverThumb = false;
    private int dragOffset = 0;

    public event EventHandler ValueChanged;

    public Color TrackColor { get; set; }
    public Color ThumbColor { get; set; }
    public Color ThumbHoverColor { get; set; }
    public Color? ThumbDragColor { get; set; }
    public static readonly Color IdleThumbColor = Color.FromArgb(112,112,112);

    public LenovoVerticalScrollBar()
    {
        SetStyle(ControlStyles.AllPaintingInWmPaint | ControlStyles.OptimizedDoubleBuffer | ControlStyles.ResizeRedraw | ControlStyles.UserPaint, true);
        TrackColor = Color.FromArgb(18, 18, 18);
        ThumbColor = Color.FromArgb(225, 37, 27);
        ThumbHoverColor = LenovoInteractionPalette.Hover;
        Width = 12;
        Cursor = Cursors.Hand;
        TabStop = false;
    }

    public int Minimum
    {
        get { return minimum; }
        set { minimum = value; if (maximum < minimum) maximum = minimum; Value = this.value; Invalidate(); }
    }

    public int Maximum
    {
        get { return maximum; }
        set { maximum = Math.Max(minimum, value); Value = this.value; Invalidate(); }
    }

    public int LargeChange
    {
        get { return largeChange; }
        set { largeChange = Math.Max(1, value); Invalidate(); }
    }

    public int SmallChange
    {
        get { return smallChange; }
        set { smallChange = Math.Max(1, value); }
    }

    public int Value
    {
        get { return value; }
        set
        {
            int next = Math.Max(minimum, Math.Min(maximum, value));
            if (next == this.value) return;
            this.value = next;
            Invalidate();
            if (ValueChanged != null) ValueChanged(this, EventArgs.Empty);
        }
    }

    private Rectangle GetThumbRectangle()
    {
        if (Height <= 0 || maximum <= minimum) return Rectangle.Empty;
        int logicalRange = Math.Max(1, maximum - minimum);
        int thumbHeight = (int)Math.Round((double)Height * largeChange / (logicalRange + largeChange));
        thumbHeight = Math.Max(34, Math.Min(Height, thumbHeight));
        int travel = Math.Max(0, Height - thumbHeight);
        int top = travel == 0 ? 0 : (int)Math.Round((double)(value - minimum) / logicalRange * travel);
        return new Rectangle(2, top, Math.Max(3, Width - 4), thumbHeight);
    }

    protected override void OnPaint(PaintEventArgs e)
    {
        e.Graphics.Clear(TrackColor);
        Rectangle thumb = GetThumbRectangle();
        if (!thumb.IsEmpty)
        {
            using (Brush b = new SolidBrush(Enabled && !SystemInformation.HighContrast ? (dragging ? (ThumbDragColor ?? ThumbColor) : (hoverThumb ? ThumbHoverColor : IdleThumbColor)) : ThumbColor))
                e.Graphics.FillRectangle(b, thumb);
        }
    }

    protected override void OnMouseDown(MouseEventArgs e)
    {
        base.OnMouseDown(e);
        if (e.Button != MouseButtons.Left) return;
        Rectangle thumb = GetThumbRectangle();
        if (!thumb.IsEmpty && e.Y >= thumb.Top && e.Y < thumb.Bottom)
        {
            dragging = true;
            dragOffset = e.Y - thumb.Top;
            Capture = true;
            Invalidate();
        }
        else if (e.Y < thumb.Top) Value -= largeChange;
        else Value += largeChange;
    }

    protected override void OnMouseMove(MouseEventArgs e)
    {
        base.OnMouseMove(e);
        Rectangle thumb = GetThumbRectangle();
        bool nextHover = thumb.Contains(e.Location);
        if (nextHover != hoverThumb) { hoverThumb = nextHover; Invalidate(); }
        if (!dragging || thumb.IsEmpty) return;
        int travel = Math.Max(1, Height - thumb.Height);
        int top = Math.Max(0, Math.Min(travel, e.Y - dragOffset));
        int logicalRange = Math.Max(1, maximum - minimum);
        Value = minimum + (int)Math.Round((double)top / travel * logicalRange);
    }

    protected override void OnMouseUp(MouseEventArgs e)
    {
        base.OnMouseUp(e);
        dragging = false;
        hoverThumb = GetThumbRectangle().Contains(e.Location);
        Capture = false;
        Invalidate();
    }

    protected override void OnMouseCaptureChanged(EventArgs e)
    {
        base.OnMouseCaptureChanged(e);
        if (!Capture && dragging) {
            dragging = false;
            hoverThumb = false;
            Invalidate();
        }
    }

    protected override void OnEnabledChanged(EventArgs e)
    {
        base.OnEnabledChanged(e);
        if (!Enabled) {
            dragging = false;
            hoverThumb = false;
            Capture = false;
        }
        Invalidate();
    }

    protected override void OnMouseLeave(EventArgs e)
    {
        base.OnMouseLeave(e);
        if (!dragging) { hoverThumb = false; Invalidate(); }
    }
}
"@ -ReferencedAssemblies System.Windows.Forms,System.Drawing,Accessibility

if ($HideConsole) {
    Add-Type @"
using System;
using System.Runtime.InteropServices;
public static class LenovoBootSelectorConsoleWindow {
    [DllImport("kernel32.dll")]
    public static extern IntPtr GetConsoleWindow();
    [DllImport("user32.dll")]
    public static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);
}
"@
    $consoleHandle = [LenovoBootSelectorConsoleWindow]::GetConsoleWindow()
    if ($consoleHandle -ne [IntPtr]::Zero) {
        [LenovoBootSelectorConsoleWindow]::ShowWindow($consoleHandle, 0) | Out-Null
    }
}

# Prevent duplicate tray instances. Internal background-refresh workers deliberately
# skip the tray mutex because they do not create UI or a NotifyIcon. Ownership is
# tested explicitly: an existing-but-free named mutex is not an active instance.
$mutex = $null
$mutexOwned = $false
$activationEvent = $null
$activationListener = $null
$singleInstanceMutexState = 'not-applicable'
$singleInstanceGraceMs = 500
if (-not $BootNextWorker -and -not $BackgroundRefresh -and -not $UpdateCheck -and -not $UpdatePrepare -and -not $DefaultTargetWorker) {
    $singleInstanceMutexState = 'busy'
    $mutex = [System.Threading.Mutex]::new($false, 'Local\LenovoBootMenuTray')
    try {
        try {
            $mutexOwned = $mutex.WaitOne(0, $false)
            if ($mutexOwned) { $singleInstanceMutexState = 'acquired' }
        }
        catch [System.Threading.AbandonedMutexException] {
            # WaitOne transfers ownership to this thread before throwing.
            $mutexOwned = $true
            $singleInstanceMutexState = 'abandoned-recovered'
        }

        # A short grace retry only affects a competing launch. It allows a process
        # that is already shutting down to release the mutex without delaying the
        # normal first-instance startup path.
        if (-not $mutexOwned) {
            try {
                $mutexOwned = $mutex.WaitOne($singleInstanceGraceMs, $false)
                if ($mutexOwned) { $singleInstanceMutexState = 'acquired-after-grace' }
            }
            catch [System.Threading.AbandonedMutexException] {
                $mutexOwned = $true
                $singleInstanceMutexState = 'abandoned-recovered'
            }
        }
    }
    catch {
        try { $mutex.Dispose() } catch { }
        $mutex = $null
        throw
    }

    if (-not $mutexOwned) {
        try { $mutex.Dispose() } catch { }
        $mutex = $null
        if (Send-LbsActivationRequest) { exit 0 }
        # A genuine failed handoff is not treated as a successful activation.
        $startupLocale = Get-StartupRecoveryLocale
        Show-FatalMessage (Get-LocalizedStringCore -Key 'Startup.AlreadyRunningMessage' -Locale $startupLocale) -AllowRestart $false | Out-Null
        exit 2
    }
    # Publish the signal immediately after mutex ownership. If the primary
    # instance is still initializing, the AutoReset event retains the request
    # until its UI listener is installed (no polling or second tray owner).
    $activationEvent = New-LbsActivationEvent
}

$script:AppVersion = '@APP_VERSION@'
$script:Popup = $null
$script:TrayIcon = $null
$script:CurrentEntries = @()
$script:SelectedGuid = $null
$script:BootNextPendingGuid = $null
$script:BootNextSelectionDeferred = $false
$script:BootNextSelectionStartedUtc = [datetime]::MinValue
$script:BootNextSelectionResultPath = $null
$script:BootNextSelectionProcess = $null
$script:BootNextSelectionTimer = $null
$script:RestartButton = $null
$script:RestartMenuButton = $null
$script:PowerActionMenu = $null
$script:PowerActionMenuActive = $false
$script:RestartVerification = $null
$script:NextBootFirmwareReadVerified = $false
$script:LastStatusText = ''
$script:ExitRequested = $false
$script:StorageContext = $null
$script:SceneStorageObservation = $null
$script:SceneTargetPresentationCache = @{}
$script:AutostartCheckbox = $null
$script:AutostartTextLabel = $null
$script:AutostartMenuItem = $null
$script:UpdatingAutostartUi = $false
$script:ScriptPath = $PSCommandPath
if (-not $script:ScriptPath) { $script:ScriptPath = $MyInvocation.MyCommand.Path }

$script:RuntimeDiagnosticsRoot = Join-Path $env:LOCALAPPDATA 'Lenovo Boot Menu Tray\Diagnostics\Runtime'
# Preserve the command-line parent-session input before active diagnostics state
# reuses the RuntimeSessionId name in script scope.
$script:InheritedRuntimeSessionId = [string]$RuntimeSessionId
$script:RuntimeSessionId = $null
$script:RuntimeSessionDir = $null
$script:RuntimeEventsPath = $null
$script:RuntimeSessionStartedUtc = [datetime]::UtcNow
$script:RuntimeDiagnosticsAvailable = $false
$script:RuntimeDiagnosticsErrorCount = 0
$script:LastRuntimeDiagnosticPackage = $null
$script:RuntimeDiagnosticMenuItem = $null
$script:DiagnosticsUploadMenuItem = $null
$script:DiagnosticsUploadState = $null
$script:DiagnosticsUploadTimer = $null

$script:SupportedTaskBrokerVersions = @('0.2.16')
$script:TaskBrokerStateDir = Join-Path $env:ProgramData 'Lenovo Boot Selector\TaskBroker'
$script:TaskBrokerMetadataPath = Join-Path $script:TaskBrokerStateDir 'task-broker.json'
$script:LegacyTaskBrokerStateDir = Join-Path $env:ProgramData 'Lenovo Boot Menu\TaskBroker'
$script:LegacyTaskBrokerMetadataPath = Join-Path $script:LegacyTaskBrokerStateDir 'task-broker.json'
$script:TaskBrokerInstallScript = Join-Path $PSScriptRoot 'Install-LenovoBootMenuTasks.ps1'
$script:TaskBrokerUninstallScript = Join-Path $PSScriptRoot 'Uninstall-LenovoBootMenuTasks.ps1'
$script:TaskBrokerLocalDir = Join-Path $env:LOCALAPPDATA 'Lenovo Boot Menu Tray\TaskBroker'
$script:TaskBrokerTimeoutMs = 10000
$script:TaskBrokerMetadata = $null
$script:TaskBrokerInstallProcess = $null
$script:TaskBrokerInstallTimer = $null
$script:TaskBrokerSetupMenuItem = $null
$script:TaskBrokerRemoveMenuItem = $null
$script:TaskBrokerInstallInProgress = $false
$script:TaskBrokerInstallDiagnosticStartedUtc = $null
$script:TaskBrokerRemoveInProgress = $false
$script:TaskBrokerRemoveDiagnosticStartedUtc = $null
$script:TaskBrokerRemoveProcess = $null
$script:TaskBrokerRemoveTimer = $null
$script:ManagerCacheText = $null
$script:ManagerCacheUtc = [datetime]::MinValue
$script:FirmwareCacheText = $null
$script:FirmwareCacheUtc = [datetime]::MinValue
$script:TaskBrokerReadyCached = $null
$script:TaskBrokerReadyCachedUtc = [datetime]::MinValue
$script:BackgroundRefreshState = $null
$script:MaintenanceState = $null
$script:BootTargetDriftState = $null
$script:UpdateState = $null
$script:UpdateCheckMenuItem = $null
$script:UpdateInstallMenuItem = $null
$script:TrayOpenMenuItem = $null
$script:LanguageMenuRoot = $null
$script:LanguageEnglishMenuItem = $null
$script:LanguageGermanMenuItem = $null
$script:StartupViewMenuRoot = $null
$script:StartupScenesMenuItem = $null
$script:StartupTargetsMenuItem = $null
$script:MaintenanceRootMenuItem = $null
$script:PreferencesMenuRoot = $null
$script:PreferencesExportMenuItem = $null
$script:PreferencesImportMenuItem = $null
$script:PreferencesUiActive = $false
$script:TrayExitMenuItem = $null
$script:RefreshButton = $null
$script:SystemStatusButton = $null
$script:SystemStatusCapabilities = $null
$script:SystemStatusManagerObservedUtc = $null
$script:SystemStatusManagerObservedHash = $null
$script:SystemStatusEntriesObservedUtc = $null
$script:SystemStatusEntriesObservedHash = $null
$script:SystemStatusReadinessObservedUtc = $null
$script:SystemStatusNextObservedUtc = $null
$script:SystemStatusDefaultObservedUtc = $null
$script:SystemStatusDefaultEvidence = 'unknown'
$script:SystemStatusLastRefresh = 'unknown'
$script:SystemStatusDriftFailed = $false
$script:RefreshButtonHovered = $false
$script:HeaderTitleLabel = $null
$script:HeaderStatusLabel = $null
$script:LegacyAutostartTaskName = 'Lenovo Boot Menu Tray Autostart'
$script:AutostartRunValueName = 'Lenovo Boot Selector'
$script:LegacyAutostartRunValueName = 'Lenovo Boot Menu Tray'
$script:SettingsDir = Join-Path $env:LOCALAPPDATA 'Lenovo Boot Menu Tray'
$script:SettingsPath = Join-Path $script:SettingsDir 'settings.json'
$script:SettingsLoadState = $null
$script:UiLocale = 'en-US'
$script:LocalePreferenceSource = 'default'
$script:LocalePreferenceNeedsConfirmation = $false
$script:DefaultGuid = $null
$script:DefaultTargetReadUncertain = $false
$script:DefaultTargetChangePending = $false
$script:DefaultTargetChangeRequestedGuid = $null
$script:DefaultTargetChangeOperation = ''
$script:DefaultTargetChangeStage = ''
$script:DefaultTargetChangeWorkerStarted = $false
$script:DefaultTargetChangeStartedUtc = [datetime]::MinValue
$script:DefaultTargetChangeProcess = $null
$script:DefaultTargetChangeTimer = $null
$script:DefaultTargetChangeResultPath = $null
$script:DefaultTargetChangeProgressPath = $null
$script:LegacyDefaultGuid = $null
$script:DefaultButton = $null
$script:DefaultValueLabel = $null
$script:DefaultArrowLabel = $null
$script:DefaultInteractionEnabled = $false
$script:RestartTargetLabel = $null
$script:RestartUseDefaultButton = $null
$script:ActiveAuxiliaryPopup = $null
$script:ActiveOwnedDialog = $null
$script:DefaultContextRoot = $null
$script:LegacySessionRestoreRegistryPath = 'HKCU:\Volatile Environment'
$script:LegacySessionRestoreValueName = 'LenovoBootMenuTrayDefaultRestoreProcessed'
$script:RestartMenuItem = $null
$script:EntryOrder = @()
$script:HiddenEntryGuids = @()
$script:EntryAliases = @{}
$script:IsManageEntriesMode = $false
$script:ManageUndoHistory = $null
$script:ManageUndoInventory = @()
$script:ManageEntryOrder = @()
$script:ManageHiddenEntryGuids = @()
$script:ManageEntryAliases = @{}
$script:ManageBaselineEntryOrder = @()
$script:ManageBaselineHiddenEntryGuids = @()
$script:ManageBaselineEntryAliases = @{}
$script:ManageSaveButton = $null
$script:ManageAliasEditGuid = $null
$script:ManageDragGuid = $null
$script:ManageDragStartX = 0
$script:ManageDragStartY = 0
$script:ManageLastDragUtc = [datetime]::MinValue
$script:ManageEntriesButton = $null
$script:ManageEntriesMenuItem = $null

# Reference palette from the supplied visual example.
$script:ColorHeader = [Drawing.Color]::FromArgb(25, 25, 25)     # #191919; shared graphite chrome
$script:ColorBackground = [Drawing.Color]::FromArgb(31, 31, 31) # #1F1F1F
$script:ColorRow = [Drawing.Color]::FromArgb(31, 31, 31)
$script:ColorHover = [Drawing.Color]::FromArgb(41, 41, 41)
$script:ColorSelectedRow = [Drawing.Color]::FromArgb(44, 25, 24)
$script:ColorSurface = [Drawing.Color]::FromArgb(25, 25, 25)
$script:ColorPrimary = [Drawing.Color]::FromArgb(252, 252, 252)
$script:ColorSecondary = [Drawing.Color]::FromArgb(184, 184, 184)
$script:ColorAccent = [Drawing.Color]::FromArgb(225, 37, 27)    # Lenovo Red from supplied reference #E1251B
$script:ColorWarning = [Drawing.Color]::FromArgb(247, 179, 43)
$script:ColorBlue = [Drawing.Color]::FromArgb(78, 168, 222)
$script:ColorPurple = [Drawing.Color]::FromArgb(161, 103, 218)
$script:ColorCyan = [Drawing.Color]::FromArgb(70, 205, 207)
$script:MenuRenderer = New-Object LenovoMenuRenderer

# @include src/Application/MaintenanceRuntime.ps1
# @include src/Application/BootTargetDrift.ps1
# @include src/Core/UpdateModel.ps1
# @include src/Application/UpdateRuntime.ps1

$script:MaintenanceState = New-MaintenanceRuntimeState
$script:BootTargetDriftState = New-BootTargetDriftRuntimeState
$script:UpdateState = New-UpdateRuntimeState

# @include src/UI/DpiWindowDiagnostics.ps1
# @include src/UI/MenuAppearance.ps1

# @include src/UI/RefreshPresentation.ps1

# @include src/Infrastructure/DiagnosticsIdentity.ps1
# @include src/Infrastructure/DiagnosticsUploadTransport.ps1
# @include src/Infrastructure/RuntimeDiagnostics.ps1
# @include src/Infrastructure/UpdateTransport.ps1
# @include src/Infrastructure/UpdateClient.ps1
# @include src/Application/UpdateController.ps1

# @include src/UI/DiagnosticsPresentation.ps1
# @include src/UI/UpdatePresentation.ps1

# @include src/Infrastructure/Autostart.ps1

# @include src/UI/AutostartPresentation.ps1

# @include src/Application/LocalizationService.ps1





# @include src/UI/ManageEntriesState.ps1

# @include src/Infrastructure/SettingsRepository.ps1
# @include src/Infrastructure/PreferencesFileRepository.ps1

# @include src/Application/SettingsService.ps1
# @include src/Application/PortablePreferencesService.ps1
# @include src/Application/SceneLibraryService.ps1
# @include src/UI/LanguagePresentation.ps1

function Get-EntryAlias {
    param(
        [Parameter(Mandatory=$true)][string]$Guid,
        [switch]$UseManageDraft
    )
    $normalized = $Guid.ToLowerInvariant()
    $map = if ($UseManageDraft) { $script:ManageEntryAliases } else { $script:EntryAliases }
    if ($map -and $map.ContainsKey($normalized)) {
        $value = ([string]$map[$normalized]).Trim()
        if ($value) { return $value }
    }
    return $null
}

function Get-EntryDisplayTitle {
    param(
        [Parameter(Mandatory=$true)]$Entry,
        [switch]$UseManageDraft
    )
    $alias = Get-EntryAlias -Guid ([string]$Entry.Guid) -UseManageDraft:$UseManageDraft
    if ($alias) { return $alias }
    return [string]$Entry.Title
}

# @include src/UI/ManageEntries.ps1

# @include src/UI/DefaultTargetPresentation.ps1

function Refresh-SystemDefaultState {
    $script:DefaultGuid = $null
    $script:DefaultTargetReadUncertain = $true
    try {
        $script:DefaultGuid = Get-TaskBrokerDefaultTargetGuid
        $script:DefaultTargetReadUncertain = $false
    }
    catch {
        $script:DefaultGuid = $null
        Write-RuntimeDiagnosticEvent -Event 'DEFAULT_STATE_READ' -Stage 'default-read' -Success $false -ErrorRecord $_ -Level warning
    }

    Update-DefaultUi
    return $script:DefaultGuid
}

function Complete-LegacyDefaultMigration {
    if (-not $script:LegacyDefaultGuid) { return }
    $script:LegacyDefaultGuid = $null
    try { Save-AppSettings } catch { }
}

function Set-DefaultGuid {
    param([AllowNull()][string]$Guid, [AllowNull()][string]$ProgressPath)
    if ($script:RestartVerification) { throw 'Restart verification is active.' }
    if ($script:DefaultTargetChangePending) { throw 'Ein Standardzielwechsel wird noch überprüft.' }
    if ($script:BootNextPendingGuid) { throw 'Eine manuelle BootNext-Auswahl wird noch verifiziert.' }
    $capabilities = Get-CurrentSystemFunctionsCapabilities -ProbeReadiness
    if ([string]$capabilities.State -eq 'Busy') { throw 'Während der Wartung kann das Standard-Startziel nicht geändert werden.' }
    if ([string]$capabilities.State -eq 'ReinitializeRequired') { throw 'Nach einer Änderung der Startziele müssen die Systemfunktionen zuerst neu initialisiert werden.' }
    if (-not $capabilities.CanUseDefaultTarget) { throw 'Das Standard-Startziel ist erst nach Einrichtung der Systemfunktionen verfügbar.' }
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $operation = if ($Guid) { 'set' } else { 'clear' }
    try {
        if ($Guid) {
            $normalized = $Guid.ToLowerInvariant()
            Set-TaskBrokerDefaultTarget -Guid $normalized
            if ($ProgressPath) {
                try { [IO.File]::WriteAllText($ProgressPath,'verifying',(New-Object Text.UTF8Encoding($false))) }
                catch { }
            }
            [void](Refresh-SystemDefaultState)
            if (-not $script:DefaultGuid -or $script:DefaultGuid -ne $normalized) {
                throw 'Das systemweite Standardziel konnte nach der Aufgaben-Ausführung nicht verifiziert werden.'
            }

            $entry = Get-EntryByGuid $normalized
            $name = if ($entry) { Get-EntryDisplayTitle -Entry $entry } else { $normalized }
            $script:LastStatusText = Get-LocalizedString -Key 'Default.SystemSavedStatus' -Values @{ Name=$name }
        }
        else {
            Clear-TaskBrokerDefaultTarget
            if ($ProgressPath) {
                try { [IO.File]::WriteAllText($ProgressPath,'verifying',(New-Object Text.UTF8Encoding($false))) }
                catch { }
            }
            [void](Refresh-SystemDefaultState)
            if ($script:DefaultGuid) { throw 'Das systemweite Standardziel konnte nicht deaktiviert werden.' }
            $script:LastStatusText = Get-LocalizedString -Key 'Default.SystemDisabledStatus'
        }

        # DefaultSet may have synchronized the effective next-boot target inside
        # the privileged SYSTEM task. Re-read firmware before showing success.
        try { [void](Refresh-EffectiveNextBootState) }
        catch {
            $script:NextBootFirmwareReadVerified = $false
            Update-RestartTargetUi
        }
        Complete-LegacyDefaultMigration
        if ($script:Popup -and -not $script:Popup.IsDisposed) {
            $matches = $script:Popup.Controls.Find('StatusLabel', $true)
            if ($matches.Count -gt 0) { $matches[0].Text = $script:LastStatusText }
        }
        $sw.Stop()
        Write-RuntimeDiagnosticEvent -Event 'DEFAULT_TARGET_CHANGE' -Stage 'default' -Success $true -DurationMs $sw.ElapsedMilliseconds -Data (New-RuntimeDiagnosticData @{ operation = $operation; guid = $(if ($Guid) { $Guid.ToLowerInvariant() } else { $null }) })
    }
    catch {
        # Default persistence can succeed before a subsequent BootNext verification
        # fails. Reflect both authoritative states rather than claiming a rollback.
        try { [void](Refresh-SystemDefaultState) } catch { }
        try { [void](Refresh-EffectiveNextBootState) } catch { $script:NextBootFirmwareReadVerified = $false }
        Update-RestartTargetUi
        $sw.Stop()
        Write-RuntimeDiagnosticEvent -Event 'DEFAULT_TARGET_CHANGE' -Stage 'default' -Success $false -DurationMs $sw.ElapsedMilliseconds -ErrorRecord $_ -Data (New-RuntimeDiagnosticData @{ operation = $operation; guid = $(if ($Guid) { $Guid.ToLowerInvariant() } else { $null }) }) -Level error
        throw
    }
}

# @include src/UI/DefaultTargetMenu.ps1

# @include src/UI/Dialogs.ps1
# @include src/UI/PortablePreferencesPresentation.ps1

# @include src/UI/MaintenancePresentation.ps1

function Refresh-EffectiveNextBootState {
    try {
        $managerText = Get-TaskBrokerFirmwareManagerText -Force
        $manager = ConvertFrom-FirmwareManagerText -Text ([string]$managerText)
        $script:SelectedGuid = if ($manager.SelectedGuid) { ([string]$manager.SelectedGuid).ToLowerInvariant() } else { $null }
        $script:NextBootFirmwareReadVerified = $true
        $script:SystemStatusNextObservedUtc = $script:SystemStatusManagerObservedUtc
        Update-RestartTargetUi
        return $script:SelectedGuid
    }
    catch {
        $script:NextBootFirmwareReadVerified = $false
        $script:SystemStatusNextObservedUtc = $null
        $script:SelectedGuid = $null
        Update-RestartTargetUi
        throw
    }
}

function Get-NextBootTargetDisplayName {
    if (-not $script:NextBootFirmwareReadVerified) { return (Get-LocalizedString -Key 'BootNext.Unknown') }
    if ($script:SelectedGuid) {
        $selectedEntry = Get-EntryByGuid $script:SelectedGuid
        if ($selectedEntry) { return [string](Get-EntryDisplayTitle -Entry $selectedEntry) }
        return (Get-LocalizedString -Key 'Settings.DefaultTargetUnavailable')
    }
    return (Get-LocalizedString -Key 'Boot.DefaultOrder')
}

function Use-DefaultForNextRestart {
    # LBS-206 Hotfix: use the very same guarded async selection controller
    # as a manual row activation. Do not call the synchronous firmware writer
    # here: the controller paints pending immediately, interlocks Restart,
    # and only confirms the new target after independent firmware readback.
    if ($script:RestartVerification -or $script:BootNextPendingGuid -or $script:DefaultTargetChangePending -or $script:IsManageEntriesMode) { return }
    $capabilities = Get-CurrentSystemFunctionsCapabilities -ProbeReadiness
    if (-not $capabilities.CanSetBootNext -or -not $script:DefaultGuid -or
        -not $script:NextBootFirmwareReadVerified -or -not $script:SelectedGuid -or
        $script:SelectedGuid -eq $script:DefaultGuid) { return }
    # Neither stale/unavailable target nor default may cross the task allowlist.
    if (-not (Get-EntryByGuid ([string]$script:DefaultGuid)) -or
        -not (Get-EntryByGuid ([string]$script:SelectedGuid))) { return }
    Invoke-NormalBootTargetSelection -Guid ([string]$script:DefaultGuid)
}

function Update-RestartTargetUi {
    # The persistent default is saved off-thread; no prior firmware value
    # may be presented as newly confirmed until both readbacks complete.
    if (-not $script:RestartTargetLabel -or $script:RestartTargetLabel.IsDisposed) { return }
    if ($script:RestartVerification) {
        $prefix=if ($script:RestartVerification.Action -eq 'Shutdown') { 'Shutdown' } else { 'Restart' }
        $suffix=if ($script:RestartVerification.Stage -eq 'waiting-refresh') { 'WaitingRefreshStatus' } elseif ($script:RestartVerification.Stage -in @('dispatching','requested')) { 'RequestedStatus' } else { 'VerifyingStatus' }
        $label=Get-LocalizedString -Key ($prefix+'.'+$suffix)
        $script:RestartTargetLabel.Text=$label
        $script:RestartTargetLabel.ForeColor=$script:ColorSecondary
        $script:RestartTargetLabel.AccessibleName=$label
        $script:RestartTargetLabel.AccessibleDescription=$label
        if ($script:BootTypeToolTip) { $script:BootTypeToolTip.SetToolTip($script:RestartTargetLabel,$label) }
        Update-BootNextRestartInterlock
        return
    }
    if ($script:DefaultTargetChangePending) {
        $entry = if ($script:DefaultTargetChangeRequestedGuid) { Get-EntryByGuid ([string]$script:DefaultTargetChangeRequestedGuid) } else { $null }
        $target = if ($entry) { Get-EntryDisplayTitle -Entry $entry } else { Get-LocalizedString -Key 'Settings.NoDefaultTarget' }
        $key = if ($script:DefaultTargetChangeStage -eq 'verifying') { 'Default.ChangeVerifyingFooter' } else { 'Default.ChangeSavingFooter' }
        $label = Get-LocalizedString -Key $key -Values @{ Target = $target }
        $script:RestartTargetLabel.Text = $label
        $script:RestartTargetLabel.ForeColor = $script:ColorWarning
        $script:RestartTargetLabel.TabStop = $false
        $script:RestartTargetLabel.AccessibleName = $label
        $script:RestartTargetLabel.AccessibleDescription = $label
        if ($script:BootTypeToolTip) { $script:BootTypeToolTip.SetToolTip($script:RestartTargetLabel,$label) }
        if ($script:RestartUseDefaultButton -and -not $script:RestartUseDefaultButton.IsDisposed) {
            $script:RestartUseDefaultButton.Visible = $false
            $script:RestartUseDefaultButton.Enabled = $false
            $script:RestartUseDefaultButton.TabStop = $false
        }
        Update-BootNextRestartInterlock
        return
    }
    $hasTarget = (-not $script:SelectedGuid -or $null -ne (Get-EntryByGuid $script:SelectedGuid))
    $model = Resolve-BootNextDisplayStateCore -DefaultGuid $script:DefaultGuid -EffectiveNextGuid $script:SelectedGuid -FirmwareReadSucceeded ([bool]$script:NextBootFirmwareReadVerified) -Checking $false -EffectiveTargetKnown $hasTarget
    $next = Get-NextBootTargetDisplayName
    $default = Get-DefaultEntryTitle
    switch ($model) {
        'unknown'        { $labelKey = 'BootNext.LayoutUnknown' }
        'firmware-order' { $labelKey = 'BootNext.LayoutFirmwareOrder' }
        'aligned'        { $labelKey = 'BootNext.LayoutAligned' }
        'different'      { $labelKey = 'BootNext.LayoutDifferent' }
        'unavailable'    { $labelKey = 'BootNext.LayoutUnavailable' }
        default          { $labelKey = 'BootNext.LayoutUnknown' }
    }
    $label = Get-LocalizedString -Key $labelKey -Values @{ Next=$next; Default=$default }
    $script:RestartTargetLabel.Text = $label
    $script:RestartTargetLabel.AccessibleName = $label
    $script:RestartTargetLabel.AccessibleDescription = $label
    $script:RestartTargetLabel.TabStop = $false
    $script:RestartTargetLabel.Cursor = [Windows.Forms.Cursors]::Default
    $script:RestartTargetLabel.ForeColor = if ($model -in @('unknown','unavailable')) {
        $script:ColorWarning
    } elseif ($model -in @('aligned','different')) {
        $script:ColorPrimary
    } else { $script:ColorSecondary }
    if ($script:BootTypeToolTip) { $script:BootTypeToolTip.SetToolTip($script:RestartTargetLabel,$label) }

    # This gate is presentation-only; actual activation retains the existing
    # ProbeReadiness, fixed task, firmware re-read and verification in
    # Use-DefaultForNextRestart. No settings/default write is added here.
    $capabilities = Get-CurrentSystemFunctionsCapabilities
    $canApply = ($model -eq 'different') -and
        [bool]$script:DefaultGuid -and
        ($null -ne (Get-EntryByGuid ([string]$script:DefaultGuid))) -and
        [bool]$capabilities.CanSetBootNext -and
        -not [bool]$script:BootNextPendingGuid
    if ($script:RestartUseDefaultButton -and -not $script:RestartUseDefaultButton.IsDisposed) {
        $action = $script:RestartUseDefaultButton
        $action.Text = Get-LocalizedString -Key 'BootNext.UseDefaultOnce'
        $action.AccessibleName = $action.Text
        $action.AccessibleDescription = Get-LocalizedString -Key 'BootNext.UseDefaultHint' -Values @{ Default=$default }
        if ($script:BootTypeToolTip -and $script:BootTypeToolTip.GetToolTip($action) -cne $action.AccessibleDescription) { $script:BootTypeToolTip.SetToolTip($action,$action.AccessibleDescription) }
        $action.Visible = [bool]$canApply
        $action.Enabled = [bool]$canApply
        $action.TabStop = [bool]$canApply
        $action.Cursor = if ($canApply) { [Windows.Forms.Cursors]::Hand } else { [Windows.Forms.Cursors]::Default }
    }
    if ($script:RestartButton -and -not $script:RestartButton.IsDisposed -and $script:RestartButton.Parent) {
        # Every bound is derived from the parent's current physical width,
        # never from a second DPI conversion. This reapplies after rescaling.
        $scale = [double]$script:RestartButton.Parent.Width / 390.0
        $x = if ($canApply) { 229 } else { 16 }
        $left = [int][Math]::Round($x*$scale)
        $split = [int][Math]::Round(342*$scale)
        $right = [int][Math]::Round(374*$scale)
        $top = [int][Math]::Round(30*$scale)
        $height = [Math]::Max(1,[int][Math]::Round(31*$scale))
        $hasMenu = $script:RestartMenuButton -and -not $script:RestartMenuButton.IsDisposed -and $script:RestartMenuButton.Parent -eq $script:RestartButton.Parent
        $edge = if ($hasMenu) { $split } else { $right }
        $script:RestartButton.Bounds = [Drawing.Rectangle]::new($left,$top,([Math]::Max(1,$edge-$left)),$height)
        $script:RestartButton.Text = Get-LocalizedString -Key $(if ($canApply -and $hasMenu) { 'Restart.Action' } else { 'Action.RestartWindows' })
        $script:RestartButton.AccessibleName = Get-LocalizedString -Key 'Action.RestartWindows'
        if ($hasMenu) {
            $script:RestartMenuButton.Bounds = [Drawing.Rectangle]::new($split,$top,([Math]::Max(1,$right-$split)),$height)
        }
    }
    Update-BootNextRestartInterlock
}

function Restart-Windows {
    if ($script:BootNextPendingGuid) { return }
    if ($script:DefaultTargetChangePending) { return }
    Start-VerifiedRestart -ExpectedGuid $script:SelectedGuid -ExpectedVerified ([bool]$script:NextBootFirmwareReadVerified)
}

function Shutdown-Windows {
    if ($script:BootNextPendingGuid) { return }
    if ($script:DefaultTargetChangePending) { return }
    Start-VerifiedRestart -ExpectedGuid $script:SelectedGuid -ExpectedVerified ([bool]$script:NextBootFirmwareReadVerified) -Action Shutdown
}

# @include src/Application/RestartController.ps1

# @include src/Infrastructure/TaskBroker.ps1
# @include src/Infrastructure/SceneReadback.ps1
# @include src/Infrastructure/SceneExecutionJournal.ps1
# @include src/Application/SystemCapabilities.ps1
# @include src/Application/SceneReadinessService.ps1
# @include src/Application/SceneExecutionController.ps1

function Test-BootTargetDriftDetected {
    return (Test-BootTargetDriftRuntimeDetected -State $script:BootTargetDriftState)
}

function Test-BootTargetDriftHasNewTargets {
    return (Test-BootTargetDriftRuntimeHasNewTargets -State $script:BootTargetDriftState)
}

function Update-BootTargetDriftState {
    if (Test-MaintenanceBusy) { return $false }
    $meta = Get-TaskBrokerMetadata
    if (-not $meta -or -not (Test-TaskBrokerMetadataCompatible)) {
        [void](Clear-BootTargetDriftRuntimeState -State $script:BootTargetDriftState)
        return $false
    }

    try {
        $managerText = Get-TaskBrokerFirmwareManagerText -UseExistingCache
        $firmwareText = Get-TaskBrokerFirmwareEntriesText -UseExistingCache
        $manager = ConvertFrom-FirmwareManagerText -Text $managerText
        $descriptions = ConvertFrom-FirmwareEntriesText -Text $firmwareText
        $drift = Compare-BootTargetDriftCore -InstalledTargets @($meta.targets) -Descriptions $descriptions -DisplayOrder @($manager.DisplayOrder)
        [void](Set-BootTargetDriftRuntimeState -State $script:BootTargetDriftState -Drift $drift)
        $script:SystemStatusDriftFailed = $false
        Write-RuntimeDiagnosticEvent -Event 'BOOT_TARGET_DRIFT_CHECK' -Stage 'drift' -Success $true -Data (New-RuntimeDiagnosticData @{
            hasDrift = [bool]$drift.HasDrift
            hasNewTargets = [bool]$drift.HasNewTargets
            addedCount = @($drift.AddedGuids).Count
            removedCount = @($drift.RemovedGuids).Count
            addedGuids = @($drift.AddedGuids)
            removedGuids = @($drift.RemovedGuids)
        }) -Level $(if ($drift.HasDrift) { 'warning' } else { 'info' })
        return [bool]$drift.HasDrift
    }
    catch {
        $script:SystemStatusDriftFailed = $true
        Write-RuntimeDiagnosticEvent -Event 'BOOT_TARGET_DRIFT_CHECK' -Stage 'drift' -Success $false -ErrorRecord $_ -Level warning
        return $false
    }
}

function Show-BootTargetDriftNotificationIfNeeded {
    if (-not (Test-BootTargetDriftDetected)) { return }
    if ($script:BootTargetDriftState.NotificationShown) { return }
    [void](Set-BootTargetDriftNotificationShown -State $script:BootTargetDriftState)
    if (-not $script:Popup -or $script:Popup.IsDisposed) { $script:Popup = New-PopupForm }
    Update-MaintenanceUi
    Update-PopupRows
    if (-not $script:Popup.Visible) {
        Position-Popup
        $script:Popup.Show()
        $script:Popup.Activate()
    }
}


function Update-TaskBrokerUiState {
    param([switch]$Fast)
    $capabilities = Get-CurrentSystemFunctionsCapabilities -ProbeReadiness:(-not $Fast)
    $state = [string]$capabilities.State

    if ($script:TaskBrokerSetupMenuItem) {
        $script:TaskBrokerSetupMenuItem.Enabled = [bool]($capabilities.CanConfigureSystemFunctions -and -not $script:RestartVerification)
        if ($state -eq 'Busy') {
            $mode = [string]$capabilities.MaintenanceMode
            $script:TaskBrokerSetupMenuItem.Text = if ($mode -eq 'Remove') { Get-LocalizedString -Key 'Maintenance.Menu.Generic' } elseif ($mode -eq 'Reinitialize') { Get-LocalizedString -Key 'Maintenance.Menu.Reinitializing' } elseif ($mode -eq 'Repair' -or $mode -eq 'Migrate') { Get-LocalizedString -Key 'Maintenance.Menu.Repairing' } else { Get-LocalizedString -Key 'Maintenance.Menu.SettingUp' }
        }
        elseif ($state -eq 'ReinitializeRequired') {
            $script:TaskBrokerSetupMenuItem.Text = Get-LocalizedString -Key 'Maintenance.Menu.Reinitialize'
        }
        elseif ($state -eq 'SetupRequired') {
            $script:TaskBrokerSetupMenuItem.Text = Get-LocalizedString -Key 'Maintenance.Setup'
        }
        else {
            $script:TaskBrokerSetupMenuItem.Text = Get-LocalizedString -Key 'Maintenance.Menu.Repair'
        }
    }

    if ($script:TaskBrokerRemoveMenuItem) {
        # Cleanup is intentionally available even when metadata is already gone;
        # it also knows historical/probe task names from pre-TaskBroker builds.
        $script:TaskBrokerRemoveMenuItem.Enabled = [bool]($capabilities.CanRemoveSystemFunctions -and -not $script:RestartVerification)
    }
    if ($script:DefaultContextRoot) { $script:DefaultContextRoot.Enabled = [bool]($capabilities.CanUseDefaultTarget -and -not $script:RestartVerification) }
    if ($script:RestartMenuItem) { $script:RestartMenuItem.Enabled = [bool]($capabilities.CanRestart -and -not $script:RestartVerification) }
    Update-MaintenanceUi
    return [bool]$capabilities.IsReady
}

function Enter-SystemFunctionsMaintenance {
    param([Parameter(Mandatory=$true)][ValidateSet('Setup','Repair','Migrate','Reinitialize','Remove')][string]$Mode)
    [void](Set-MaintenanceRuntimeActive -State $script:MaintenanceState -Mode $Mode)
    $script:IsManageEntriesMode = $false
    $script:ManageUndoHistory = $null
    $script:ManageUndoInventory = @()
    $script:ManageAliasEditGuid = $null
    Stop-BackgroundBootRefreshForMaintenance -Reason $Mode
    $script:LastStatusText = Get-MaintenanceBusyStatusText
    Update-PopupRows
    Update-TaskBrokerUiState -Fast | Out-Null
    Write-RuntimeDiagnosticEvent -Event 'MAINTENANCE_UI_STATE' -Stage 'maintenance' -Success $true -Data (New-RuntimeDiagnosticData @{ state = 'busy'; mode = $Mode })
}

function Exit-SystemFunctionsMaintenance {
    param([Parameter(Mandatory=$true)][string]$Reason)
    $mode = Get-MaintenanceMode
    [void](Clear-MaintenanceRuntimeState -State $script:MaintenanceState)
    Write-RuntimeDiagnosticEvent -Event 'MAINTENANCE_UI_STATE' -Stage 'maintenance' -Success $true -Data (New-RuntimeDiagnosticData @{ state = 'idle'; mode = $mode; reason = $Reason })
    Update-TaskBrokerUiState -Fast | Out-Null
    Update-PopupRows
}

function Complete-TaskBrokerInstall {
    param([int]$ExitCode)
    $diagStarted = $script:TaskBrokerInstallDiagnosticStartedUtc
    $completedMode = Get-MaintenanceMode
    if (-not $completedMode) { $completedMode = 'Setup' }

    $script:TaskBrokerInstallInProgress = $false
    if ($script:TaskBrokerInstallTimer) {
        try { $script:TaskBrokerInstallTimer.Stop() } catch { }
        try { $script:TaskBrokerInstallTimer.Dispose() } catch { }
        $script:TaskBrokerInstallTimer = $null
    }
    $script:TaskBrokerInstallProcess = $null
    $script:TaskBrokerMetadata = $null
    Reset-TaskBrokerReadyCache
    $script:ManagerCacheText = $null
    $script:FirmwareCacheText = $null
    [void](Clear-BootTargetDriftRuntimeState -State $script:BootTargetDriftState)

    $setupSuccess = ($ExitCode -eq 0 -and (Test-TaskBrokerReady))
    if ($setupSuccess) {
        $script:LastStatusText = Get-LocalizedString -Key 'Status.SystemFunctionsInstalled'
        try {
            Refresh-BootState -RefreshStorage
            [void](Refresh-SystemDefaultState)
            Complete-LegacyDefaultMigration
        } catch {
            $script:LastStatusText = Get-LocalizedString -Key 'Status.SetupCompleteRefreshing'
        }
    }
    else {
        $script:LastStatusText = Get-LocalizedString -Key 'Status.SystemFunctionsNotInstalled'
    }

    $durationMs = $null
    if ($diagStarted) { $durationMs = [int64](([datetime]::UtcNow - $diagStarted).TotalMilliseconds) }
    Write-RuntimeDiagnosticEvent -Event 'SYSTEM_FUNCTIONS_SETUP_COMPLETED' -Stage 'maintenance' -Success $setupSuccess -DurationMs $durationMs -Data (New-RuntimeDiagnosticData @{ exitCode = $ExitCode; mode = $completedMode; installerDiagnostic = [System.IO.Path]::GetFileName((Get-LatestTaskBrokerDiagnosticPath)) }) -Level $(if ($setupSuccess) { 'info' } else { 'error' })

    Exit-SystemFunctionsMaintenance -Reason $(if ($setupSuccess) { 'completed' } else { 'failed' })
    Update-DefaultUi
    if ($setupSuccess) {
        Show-MaintenanceSuccessDialog -Mode $completedMode
    }
    else {
        # Technical details remain in the installer diagnostic; the UI stays user-facing.
        Show-LenovoNoticeDialog -Title (Get-LocalizedString -Key 'Maintenance.SetupIncompleteTitle') -Heading (Get-LocalizedString -Key 'Maintenance.SetupIncompleteHeading') -Message (Get-LocalizedString -Key 'Maintenance.SetupIncompleteMessage') -Kind Error
    }
}

function Start-TaskBrokerInstall {
    param([ValidateSet('Setup','Repair','Migrate','Reinitialize')][string]$Mode = 'Setup')
    if ($script:RestartVerification -or $script:DefaultTargetChangePending -or $script:TaskBrokerInstallInProgress -or $script:TaskBrokerRemoveInProgress -or (Test-MaintenanceBusy)) { return }
    $script:TaskBrokerInstallDiagnosticStartedUtc = [datetime]::UtcNow
    Write-RuntimeDiagnosticEvent -Event 'SYSTEM_FUNCTIONS_SETUP_STARTED' -Stage 'maintenance' -Success $true -Data (New-RuntimeDiagnosticData @{ mode = $Mode })
    if (-not (Test-Path -LiteralPath $script:TaskBrokerInstallScript)) {
        Show-LenovoNoticeDialog -Title (Get-LocalizedString -Key 'Maintenance.FileMissingTitle') -Heading (Get-LocalizedString -Key 'Maintenance.FileMissingHeading') -Message (Get-LocalizedString -Key 'Maintenance.FileMissingMessage') -Kind Error
        return
    }

    $legacyAutostart = (Get-LegacyAutostartInfo).Enabled
    $sid = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    if (-not (Test-Path -LiteralPath $script:TaskBrokerLocalDir)) {
        [void](New-Item -ItemType Directory -Path $script:TaskBrokerLocalDir -Force)
    }

    Enter-SystemFunctionsMaintenance -Mode $Mode

    $ps = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $legacyDefaultArg = if ($script:LegacyDefaultGuid) { [string]$script:LegacyDefaultGuid } else { '' }
    $args = @(
        '-NoProfile', '-ExecutionPolicy', 'Bypass', '-WindowStyle', 'Hidden', '-File', ('"{0}"' -f $script:TaskBrokerInstallScript),
        '-StateDir', ('"{0}"' -f $script:TaskBrokerStateDir),
        '-UserStateDir', ('"{0}"' -f $script:TaskBrokerLocalDir),
        '-UserSid', ('"{0}"' -f $sid),
        '-LegacyDefaultGuid', ('"{0}"' -f $legacyDefaultArg)
    )

    try {
        $proc = Start-Process -FilePath $ps -ArgumentList ($args -join ' ') -Verb RunAs -WindowStyle Hidden -PassThru
    }
    catch {
        $cancelled = ($_.Exception.Message -match 'canceled|cancelled|abgebrochen|1223')
        $script:LastStatusText = if ($cancelled) { Get-LocalizedString -Key 'Maintenance.SetupCancelledStatus' } else { Get-LocalizedString -Key 'Maintenance.SetupStartFailedStatus' }
        Write-RuntimeDiagnosticEvent -Event 'SYSTEM_FUNCTIONS_SETUP_LAUNCH' -Stage 'maintenance' -Success $false -ErrorRecord $_ -Data (New-RuntimeDiagnosticData @{ mode = $Mode }) -Level $(if ($cancelled) { 'warning' } else { 'error' })
        Exit-SystemFunctionsMaintenance -Reason $(if ($cancelled) { 'cancelled' } else { 'launch-failed' })
        if (-not $cancelled) {
            Show-LenovoNoticeDialog -Title (Get-LocalizedString -Key 'Maintenance.SetupNotStartedTitle') -Heading (Get-LocalizedString -Key 'Maintenance.ConfirmationFailedHeading') -Message (Get-LocalizedString -Key 'Common.TryAgain') -Kind Error
        }
        return
    }

    Write-RuntimeDiagnosticEvent -Event 'SYSTEM_FUNCTIONS_SETUP_LAUNCH' -Stage 'maintenance' -Success $true -Data (New-RuntimeDiagnosticData @{ processId = $proc.Id; mode = $Mode })
    $script:TaskBrokerInstallProcess = $proc
    $script:TaskBrokerInstallInProgress = $true
    Update-MaintenanceUi
    Update-TaskBrokerUiState -Fast | Out-Null

    if ($legacyAutostart) { try { Set-AutostartEnabled -Enabled:$true } catch { } }

    $timer = New-Object System.Windows.Forms.Timer
    $timer.Interval = 250
    $timer.Add_Tick({
        try {
            if (-not $script:TaskBrokerInstallProcess) { return }
            $script:TaskBrokerInstallProcess.Refresh()
            if ($script:TaskBrokerInstallProcess.HasExited) {
                $code = $script:TaskBrokerInstallProcess.ExitCode
                Complete-TaskBrokerInstall -ExitCode $code
            }
        }
        catch {
            Complete-TaskBrokerInstall -ExitCode 1
        }
    })
    $script:TaskBrokerInstallTimer = $timer
    $timer.Start()
}

function Prompt-TaskBrokerInstall {
    if ($script:RestartVerification) { return }
    $capabilities = Get-CurrentSystemFunctionsCapabilities -ProbeReadiness
    if ([string]$capabilities.State -eq 'Busy') { return }
    $mode = if ([string]$capabilities.State -eq 'ReinitializeRequired') {
        'Reinitialize'
    }
    elseif ([string]$capabilities.State -eq 'Ready') {
        'Repair'
    }
    elseif ([string]$capabilities.State -eq 'SetupRequired') {
        'Setup'
    }
    elseif ($capabilities.InstallationPresent) {
        'Migrate'
    }
    else {
        'Repair'
    }
    $choice = Show-LenovoSystemFunctionsDialog -Mode $mode
    if ($choice -eq [System.Windows.Forms.DialogResult]::Yes) { Start-TaskBrokerInstall -Mode $mode }
}

function Prompt-TaskBrokerReinitialize {
    if ($script:RestartVerification) { return }
    $capabilities = Get-CurrentSystemFunctionsCapabilities
    if ([string]$capabilities.State -ne 'ReinitializeRequired') { return }
    $choice = Show-LenovoSystemFunctionsDialog -Mode 'Reinitialize'
    if ($choice -eq [System.Windows.Forms.DialogResult]::Yes) { Start-TaskBrokerInstall -Mode 'Reinitialize' }
}

function Complete-TaskBrokerRemove {
    param([int]$ExitCode)
    $diagStarted = $script:TaskBrokerRemoveDiagnosticStartedUtc

    $script:TaskBrokerRemoveInProgress = $false
    if ($script:TaskBrokerRemoveTimer) {
        try { $script:TaskBrokerRemoveTimer.Stop() } catch { }
        try { $script:TaskBrokerRemoveTimer.Dispose() } catch { }
        $script:TaskBrokerRemoveTimer = $null
    }
    $script:TaskBrokerRemoveProcess = $null
    $script:SystemStatusManagerObservedUtc = $null
    $script:SystemStatusManagerObservedHash = $null
    $script:SystemStatusEntriesObservedUtc = $null
    $script:SystemStatusEntriesObservedHash = $null
    $script:SystemStatusReadinessObservedUtc = $null
    $script:SystemStatusNextObservedUtc = $null
    $script:SystemStatusDefaultObservedUtc = $null
    $script:SystemStatusDefaultEvidence = 'unknown'
    $script:SystemStatusLastRefresh = 'unknown'
    $script:TaskBrokerMetadata = $null
    $script:ManagerCacheText = $null
    $script:FirmwareCacheText = $null
    $script:DefaultGuid = $null
    $script:IsManageEntriesMode = $false
    $script:ManageUndoHistory = $null
    $script:ManageUndoInventory = @()
    $script:ManageEntryOrder = @()
    $script:ManageHiddenEntryGuids = @()
    $script:ManageEntryAliases = @{}
    $script:ManageAliasEditGuid = $null
    [void](Clear-BootTargetDriftRuntimeState -State $script:BootTargetDriftState)

    $removeSuccess = ($ExitCode -eq 0 -and -not (Test-TaskBrokerInstallationPresent))
    if ($removeSuccess) {
        $script:TaskBrokerReadyCached = $false
        $script:TaskBrokerReadyCachedUtc = [datetime]::UtcNow
        $script:CurrentEntries = @()
        $script:SelectedGuid = $null
        $script:LastStatusText = Get-LocalizedString -Key 'Status.SystemFunctionsRemoved'
    }
    else {
        Reset-TaskBrokerReadyCache
        $script:LastStatusText = Get-LocalizedString -Key 'Status.SystemFunctionsRemoveIncomplete'
    }

    $durationMs = $null
    if ($diagStarted) { $durationMs = [int64](([datetime]::UtcNow - $diagStarted).TotalMilliseconds) }
    Write-RuntimeDiagnosticEvent -Event 'SYSTEM_FUNCTIONS_REMOVE_COMPLETED' -Stage 'maintenance' -Success $removeSuccess -DurationMs $durationMs -Data (New-RuntimeDiagnosticData @{ exitCode = $ExitCode }) -Level $(if ($removeSuccess) { 'info' } else { 'error' })

    Exit-SystemFunctionsMaintenance -Reason $(if ($removeSuccess) { 'completed' } else { 'failed' })
    Update-ManageEntriesUiState
    Update-DefaultUi
    if ($removeSuccess) {
        Show-MaintenanceSuccessDialog -Mode 'Remove'
    }
    else {
        Show-LenovoNoticeDialog -Title (Get-LocalizedString -Key 'Maintenance.RemoveIncompleteTitle') -Heading (Get-LocalizedString -Key 'Maintenance.RemoveIncompleteHeading') -Message (Get-LocalizedString -Key 'Maintenance.RemoveIncompleteMessage') -Kind Error
    }
}

function Start-TaskBrokerRemove {
    if ($script:RestartVerification -or $script:DefaultTargetChangePending -or $script:TaskBrokerInstallInProgress -or $script:TaskBrokerRemoveInProgress -or (Test-MaintenanceBusy)) { return }
    $script:TaskBrokerRemoveDiagnosticStartedUtc = [datetime]::UtcNow
    Write-RuntimeDiagnosticEvent -Event 'SYSTEM_FUNCTIONS_REMOVE_STARTED' -Stage 'maintenance' -Success $true
    if (-not (Test-Path -LiteralPath $script:TaskBrokerUninstallScript)) {
        Show-LenovoNoticeDialog -Title (Get-LocalizedString -Key 'Maintenance.RemoveNotPossibleTitle') -Heading (Get-LocalizedString -Key 'Maintenance.FileMissingHeading') -Message (Get-LocalizedString -Key 'Maintenance.FileMissingMessage') -Kind Error
        return
    }

    Enter-SystemFunctionsMaintenance -Mode 'Remove'

    $ps = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $args = @('-NoProfile','-ExecutionPolicy','Bypass','-WindowStyle','Hidden','-File',('"{0}"' -f $script:TaskBrokerUninstallScript))
    try {
        $proc = Start-Process -FilePath $ps -ArgumentList ($args -join ' ') -Verb RunAs -WindowStyle Hidden -PassThru
    }
    catch {
        $cancelled = ($_.Exception.Message -match 'canceled|cancelled|abgebrochen|1223')
        $script:LastStatusText = if ($cancelled) { Get-LocalizedString -Key 'Maintenance.RemoveCancelledStatus' } else { Get-LocalizedString -Key 'Maintenance.RemoveFailedStatus' }
        Write-RuntimeDiagnosticEvent -Event 'SYSTEM_FUNCTIONS_REMOVE_LAUNCH' -Stage 'maintenance' -Success $false -ErrorRecord $_ -Level $(if ($cancelled) { 'warning' } else { 'error' })
        Exit-SystemFunctionsMaintenance -Reason $(if ($cancelled) { 'cancelled' } else { 'launch-failed' })
        if (-not $cancelled) {
            Show-LenovoNoticeDialog -Title (Get-LocalizedString -Key 'Maintenance.RemoveNotStartedTitle') -Heading (Get-LocalizedString -Key 'Maintenance.ConfirmationFailedHeading') -Message (Get-LocalizedString -Key 'Common.TryAgain') -Kind Error
        }
        return
    }

    Write-RuntimeDiagnosticEvent -Event 'SYSTEM_FUNCTIONS_REMOVE_LAUNCH' -Stage 'maintenance' -Success $true -Data (New-RuntimeDiagnosticData @{ processId = $proc.Id })
    $script:TaskBrokerRemoveProcess = $proc
    $script:TaskBrokerRemoveInProgress = $true
    Update-MaintenanceUi
    Update-TaskBrokerUiState -Fast | Out-Null

    $timer = New-Object System.Windows.Forms.Timer
    $timer.Interval = 250
    $timer.Add_Tick({
        try {
            if (-not $script:TaskBrokerRemoveProcess) { return }
            $script:TaskBrokerRemoveProcess.Refresh()
            if ($script:TaskBrokerRemoveProcess.HasExited) {
                $code = $script:TaskBrokerRemoveProcess.ExitCode
                Complete-TaskBrokerRemove -ExitCode $code
            }
        }
        catch { Complete-TaskBrokerRemove -ExitCode 1 }
    })
    $script:TaskBrokerRemoveTimer = $timer
    $timer.Start()
}

function Prompt-TaskBrokerRemove {
    if ($script:RestartVerification) { return }
    if (Test-MaintenanceBusy) { return }
    $choice = Show-LenovoSystemFunctionsDialog -Mode 'Remove'
    if ($choice -eq [System.Windows.Forms.DialogResult]::Yes) { Start-TaskBrokerRemove }
}

# @include src/Core/StorageResolution.ps1
# @include src/Infrastructure/Storage.ps1

# @include src/Core/BootTargetModel.ps1

function Get-FriendlyBootEntry {
    param(
        [string]$Guid,
        [string]$RawDescription,
        $StorageContext
    )

    $model = Get-FriendlyBootEntryCore -Guid $Guid -RawDescription $RawDescription -StorageContext $StorageContext -Locale (Get-ActiveLocale)
    $accent = switch ([string]$model.AccentRole) {
        'Accent' { $script:ColorAccent; break }
        'Blue' { $script:ColorBlue; break }
        'Warning' { $script:ColorWarning; break }
        'Purple' { $script:ColorPurple; break }
        'Cyan' { $script:ColorCyan; break }
        default { $script:ColorSecondary; break }
    }

    [pscustomobject]@{
        Guid = [string]$model.Guid
        Title = [string]$model.Title
        Subtitle = [string]$model.Subtitle
        RawDescription = [string]$model.RawDescription
        Accent = $accent
        Symbol = [string]$model.Symbol
        TypeTooltip = [string]$model.TypeTooltip
        Resolution = $model.Resolution
        ResolutionReason = $model.ResolutionReason
        # Keep the exact original raw input (including empty descriptions)
        # and associated storage snapshot for presentation-only relocalization.
        LocalizationRawDescription = [string]$RawDescription
        LocalizationStorageContext = $StorageContext
    }
}


# @include src/Core/FirmwareParsing.ps1
# @include src/Core/BootTargetDrift.ps1

# @include src/Application/BootService.ps1
# @include src/Infrastructure/BackgroundRefreshWorker.ps1
# @include src/Infrastructure/BootNextSelectionWorker.ps1
# @include src/Infrastructure/DefaultTargetChangeWorker.ps1
# @include src/Application/RefreshRuntime.ps1
# @include src/Application/BootNextSelectionController.ps1
# @include src/Application/DefaultTargetChangeController.ps1
# @include src/Application/RefreshController.ps1

$script:BackgroundRefreshState = New-BackgroundRefreshRuntimeState


function Get-FirmwareBootState {
    param(
        [switch]$RefreshStorage,
        [switch]$UseExistingCache,
        [switch]$ForceManagerRefresh
    )

    $snapshot = Get-BootServiceFirmwareSnapshot -UseExistingCache:$UseExistingCache -ForceManagerRefresh:$ForceManagerRefresh
    $descriptions = $snapshot.Descriptions
    $managerState = $snapshot.ManagerState
    $displayOrder = @($managerState.DisplayOrder)
    $selectedGuid = $managerState.SelectedGuid

    # Find Lenovo's actual firmware "Boot Menu" application dynamically.
    $bootMenuGuid = $null
    foreach ($key in $descriptions.Keys) {
        if ($descriptions[$key] -eq 'Boot Menu') {
            $bootMenuGuid = $key
            break
        }
    }

    $orderedGuids = New-Object System.Collections.Generic.List[string]
    if ($bootMenuGuid) { $orderedGuids.Add($bootMenuGuid) }
    foreach ($guid in $displayOrder) {
        if (-not $orderedGuids.Contains($guid)) { $orderedGuids.Add($guid) }
    }

    # If the active BootSequence points at an entry not in the display order, keep it visible.
    if ($selectedGuid -and -not $orderedGuids.Contains($selectedGuid)) {
        $orderedGuids.Insert(0, $selectedGuid)
    }

    if ($RefreshStorage -or ((-not $UseExistingCache) -and -not $script:StorageContext)) {
        $script:StorageContext = Get-StorageContext
    }
    $storageContext = $script:StorageContext

    $entries = @()
    foreach ($guid in $orderedGuids) {
        $raw = if ($descriptions.ContainsKey($guid)) { [string]$descriptions[$guid] } else { '' }
        $entries += Get-FriendlyBootEntry -Guid $guid -RawDescription $raw -StorageContext $storageContext
    }

    [pscustomobject]@{
        Entries = $entries
        SelectedGuid = $selectedGuid
        BootMenuGuid = $bootMenuGuid
        StorageContext = $storageContext
    }
}

function Set-BootNextTarget {
    param([Parameter(Mandatory=$true)][string]$Guid)
    if ($script:RestartVerification) { throw 'Restart verification is active.' }
    $capabilities = Get-CurrentSystemFunctionsCapabilities -ProbeReadiness
    if (-not $capabilities.CanSetBootNext) { throw 'Das Startziel ist derzeit nicht verfügbar.' }
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    try {
        $result = Set-BootNextTargetService -Guid $Guid
        if ($result.ExitCode -ne 0) { throw 'Das Startziel konnte nicht gesetzt werden.' }
        $sw.Stop()
        Write-RuntimeDiagnosticEvent -Event 'BOOTNEXT_SET' -Stage 'bootnext' -Success $true -DurationMs $sw.ElapsedMilliseconds -Data (New-RuntimeDiagnosticData @{ guid = $Guid.ToLowerInvariant(); exitCode = $result.ExitCode })
    }
    catch {
        $sw.Stop()
        Write-RuntimeDiagnosticEvent -Event 'BOOTNEXT_SET' -Stage 'bootnext' -Success $false -DurationMs $sw.ElapsedMilliseconds -ErrorRecord $_ -Data (New-RuntimeDiagnosticData @{ guid = $Guid.ToLowerInvariant() }) -Level error
        throw
    }
}

function Get-EntryByGuid([string]$Guid) {
    if (-not $Guid) { return $null }
    return $script:CurrentEntries | Where-Object { $_.Guid -eq $Guid.ToLowerInvariant() } | Select-Object -First 1
}

# @include src/UI/PopupDpiLayout.ps1
# @include src/UI/BootEntryRows.ps1
# @include src/UI/BootEntryList.ps1


function Apply-FirmwareBootState {
    param([Parameter(Mandatory=$true)]$State, [switch]$VerifiedFresh)
    if ($script:BootNextPendingGuid) {
        Write-RuntimeDiagnosticEvent -Event 'BACKGROUND_REFRESH_RESULT_DEFERRED_FOR_BOOTNEXT' -Stage 'bootnext' -Success $true
        return
    }

    $script:CurrentEntries = @($State.Entries)
    if($VerifiedFresh){
        # Optional scene-result display history must never affect boot state.
        try {Update-SceneTargetPresentationCache -Entries $script:CurrentEntries}
        catch {$script:SceneTargetPresentationCache=@{}}
    }
    $script:SelectedGuid = if ($State.SelectedGuid) { $State.SelectedGuid.ToLowerInvariant() } else { $null }
    $script:NextBootFirmwareReadVerified = [bool]$VerifiedFresh
    $script:SystemStatusNextObservedUtc = if ($VerifiedFresh) { $script:SystemStatusManagerObservedUtc } else { $null }

    if ($script:SelectedGuid) {
        $selected = Get-EntryByGuid $script:SelectedGuid
        $script:LastStatusText = if ($selected) { Get-LocalizedString -Key 'Status.NextBootTarget' -Values @{ Title=(Get-EntryDisplayTitle -Entry $selected) } } else { Get-LocalizedString -Key 'Status.OneTimeNextBootSet' }
    }
    else {
        $script:LastStatusText = Get-LocalizedString -Key 'Status.NoOneTimeNextBoot'
    }

    $capabilities = Get-CurrentSystemFunctionsCapabilities
    if ($capabilities.CanUseCachedBootState) { [void](Refresh-SystemDefaultState) }
    if ($null -ne $script:ManageUndoHistory) { Update-ManageUndoInventory }
    Update-PopupRows -Reason 'firmware-state'
}

function Refresh-BootState {
    param([switch]$RefreshStorage)
    if ($script:RestartVerification) { return }
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    if ($RefreshStorage) {
        $script:ManagerCacheText = $null
        $script:FirmwareCacheText = $null
    }
    try {
        $state = Get-FirmwareBootState -RefreshStorage:$RefreshStorage -ForceManagerRefresh
        [void](Update-BootTargetDriftState)
        Apply-FirmwareBootState -State $state -VerifiedFresh
        $script:SystemStatusLastRefresh = 'success'
        $sw.Stop()
        Write-RuntimeDiagnosticEvent -Event 'BOOT_STATE_REFRESH' -Stage 'boot-state' -Success $true -DurationMs $sw.ElapsedMilliseconds -Data (New-RuntimeDiagnosticData @{ refreshStorage = [bool]$RefreshStorage; entryCount = @($state.Entries).Count; selectedGuid = $state.SelectedGuid })
    }
    catch {
        $script:NextBootFirmwareReadVerified = $false
        $script:SystemStatusLastRefresh = 'error'
        $sw.Stop()
        Write-RuntimeDiagnosticEvent -Event 'BOOT_STATE_REFRESH' -Stage 'boot-state' -Success $false -DurationMs $sw.ElapsedMilliseconds -ErrorRecord $_ -Data (New-RuntimeDiagnosticData @{ refreshStorage = [bool]$RefreshStorage }) -Level error
        $script:LastStatusText = Get-LocalizedString -Key 'Status.BootTargetsReadFailed'
        if ($script:Popup -and -not $script:Popup.IsDisposed) {
            $matches = $script:Popup.Controls.Find('StatusLabel', $true)
            if ($matches.Count -gt 0) { $matches[0].Text = $script:LastStatusText }
        }
        throw
    }
}

function Load-BootStateFromExistingCache {
    try {
        $state = Get-FirmwareBootState -UseExistingCache
        [void](Update-BootTargetDriftState)
        Apply-FirmwareBootState -State $state
        return $true
    }
    catch {
        return $false
    }
}

# @include src/UI/PopupComposition.ps1
# @include src/UI/ScenePresentation.ps1
# @include src/UI/SceneExecutionPresentation.ps1
# @include src/Core/SystemStatus.ps1
# @include src/UI/SystemStatusPresentation.ps1
# @include src/UI/PopupPosition.ps1
# @include src/UI/Popup.ps1

Initialize-RuntimeDiagnostics
if (-not ($BootNextWorker -or $BackgroundRefresh -or $UpdateCheck -or $UpdatePrepare -or $DefaultTargetWorker)) {
    try { [void](Get-DiagnosticsInstallationId -SettingsDirectory $script:SettingsDir) }
    catch { Write-RuntimeDiagnosticEvent -Event 'DIAGNOSTIC_INSTALLATION_ID_UNAVAILABLE' -Stage 'startup' -Success $false -ErrorRecord $_ -Level warning }
}
if (-not $BackgroundRefresh) {
    if ($singleInstanceMutexState -eq 'abandoned-recovered') {
        Write-RuntimeDiagnosticEvent -Event 'SINGLE_INSTANCE_MUTEX_ABANDONED_RECOVERED' -Stage 'startup' -Success $true -Data (New-RuntimeDiagnosticData @{ state = $singleInstanceMutexState; graceMs = $singleInstanceGraceMs }) -Level warning
    }
    elseif ($mutexOwned) {
        Write-RuntimeDiagnosticEvent -Event 'SINGLE_INSTANCE_MUTEX_ACQUIRED' -Stage 'startup' -Success $true -Data (New-RuntimeDiagnosticData @{ state = $singleInstanceMutexState; graceMs = $singleInstanceGraceMs })
    }
}

if ($BootNextWorker) {
    $exitCode = Invoke-BootNextSelectionWorker -Guid $BootNextGuid -ResultPath $BootNextResultPath
    exit $exitCode
}
if ($DefaultTargetWorker) {
    $exitCode = Invoke-DefaultTargetWorker -Guid $DefaultTargetGuid -Clear ([bool]$DefaultTargetClear) -ResultPath $DefaultTargetResultPath -ProgressPath $DefaultTargetProgressPath
    exit $exitCode
}
if ($BackgroundRefresh) {
    $exitCode = Invoke-BackgroundRefreshWorker -RefreshStorage ([bool]$BackgroundRefreshStorage) -RefreshFirmware ([bool]$BackgroundRefreshFirmware) -ResultPath $BackgroundResultPath -VerifyRestart:$BackgroundRestartVerification
    exit $exitCode
}
if ($UpdateCheck) {
    $exitCode = Invoke-UpdateCheckWorker
    exit $exitCode
}
if ($UpdatePrepare) {
    $exitCode = Invoke-UpdatePrepareWorker
    exit $exitCode
}

try {
    [System.Windows.Forms.Application]::EnableVisualStyles()
    [LenovoFocusInk]::InstallInputModality()
    try {
        [System.Windows.Forms.Application]::add_ThreadException({
            param($sender,$eventArgs)
            Write-RuntimeDiagnosticEvent -Event 'UI_THREAD_EXCEPTION' -Stage 'ui' -Success $false -ErrorRecord $eventArgs.Exception -Level error
        })
    } catch { }
    try {
        [AppDomain]::CurrentDomain.add_UnhandledException({
            param($sender,$eventArgs)
            Write-RuntimeDiagnosticEvent -Event 'APPDOMAIN_UNHANDLED_EXCEPTION' -Stage 'runtime' -Success $false -ErrorRecord $eventArgs.ExceptionObject -Level error
        })
    } catch { }
    # Establish the DPI context before constructing the first WinForms HWND.
    $uiDpi = Initialize-LenovoUiDpiAwareness
    Write-RuntimeDiagnosticEvent -Event 'UI_DPI_AWARENESS_INITIALIZED' -Stage 'ui-layout' -Success ([bool]$uiDpi.Success) -Data (New-RuntimeDiagnosticData @{
        awareness = [string]$uiDpi.Awareness
    }) -Level $(if ($uiDpi.Success) { 'info' } else { 'warning' })
    Write-RuntimeDiagnosticEvent -Event 'TRAY_STARTUP' -Stage 'startup' -Success $true
    Load-AppSettings
    [void](Resolve-PendingLocalePreference)
    $script:LastStatusText = Get-LocalizedString -Key 'Status.Ready'
    Repair-AutostartLauncherIfNeeded

    $initialPopupScale = Get-LenovoUiCoordinateScale -Screen ([System.Windows.Forms.Screen]::PrimaryScreen)
    $script:Popup = New-PopupForm -TargetScale ([double]$initialPopupScale.Factor) -ScaleSource ([string]$initialPopupScale.Source)
    # The pre-handle Screen.WorkingArea can be DPI-virtualized at 250%.
    # Capture both sides to distinguish DPI initialization from menu geometry.
    $preHandleWork = [System.Windows.Forms.Screen]::PrimaryScreen.WorkingArea
    Initialize-LenovoTrayDpiContext -Popup $script:Popup
    $postHandleWork = [System.Windows.Forms.Screen]::PrimaryScreen.WorkingArea
    Write-RuntimeDiagnosticEvent -Event 'TRAY_DPI_CONTEXT_INITIALIZED' -Stage 'ui-layout' -Success $true -Data (New-RuntimeDiagnosticData @{
        preHandleWorkWidth = [int]$preHandleWork.Width
        preHandleWorkHeight = [int]$preHandleWork.Height
        postHandleWorkWidth = [int]$postHandleWork.Width
        postHandleWorkHeight = [int]$postHandleWork.Height
        popupHandleCreated = [bool]$script:Popup.IsHandleCreated
        popupVisible = [bool]$script:Popup.Visible
    })
    Write-LenovoMonitorTopologyEvent -Phase 'startup' -Screen ([System.Windows.Forms.Screen]::PrimaryScreen)
    $activationListener = Start-LbsActivationListener -Signal $activationEvent -OnActivate {
        try {
            Show-OrActivatePopup
            Write-RuntimeDiagnosticEvent -Event 'SINGLE_INSTANCE_ACTIVATED' -Stage 'ui' -Success $true
        }
        catch {
            Write-RuntimeDiagnosticEvent -Event 'SINGLE_INSTANCE_ACTIVATION_FAILED' -Stage 'ui' -Success $false -ErrorRecord $_ -Level warning
        }
    }
    $script:TrayIcon = New-Object System.Windows.Forms.NotifyIcon
    $script:TrayIcon.Icon = Load-TrayIcon
    $script:TrayIcon.Text = 'Lenovo Boot Selector'
    $script:TrayIcon.Visible = $true

    $context = New-Object LenovoContextMenuStrip
    $context.BackColor = [Drawing.Color]::FromArgb(22, 22, 22)
    $context.ForeColor = $script:ColorPrimary
    $context.Renderer = $script:MenuRenderer
    $context.Font = New-Object Drawing.Font('Segoe UI', 9.0, [Drawing.FontStyle]::Regular)
    $context.Padding = New-Object System.Windows.Forms.Padding(0, 2, 0, 2)
    $context.TargetWidth = 260
    Initialize-LenovoMenuAppearance -Menu $context

    $openItem = New-Object System.Windows.Forms.ToolStripMenuItem
    $openItem.Text = Get-LocalizedString -Key 'Tray.Open'
    $script:TrayOpenMenuItem = $openItem
    $openItem.Font = New-Object Drawing.Font('Segoe UI', 9.0, [Drawing.FontStyle]::Bold)
    $openItem.ForeColor = [Drawing.Color]::FromArgb(255,110,102)
    $openItem.Add_Click({ Show-OrTogglePopup -FromTrayClick })
    [void]$context.Items.Add($openItem)

    # v0.2.32: Refresh and Standard-Startziel remain in the main popup only.
    # The tray menu is intentionally reduced to quick actions and maintenance.
    $autostartItem = New-Object System.Windows.Forms.ToolStripMenuItem
    $autostartItem.Text = Get-LocalizedString -Key 'Settings.Autostart'
    $autostartItem.Add_Click({
        $desired = -not (Get-AutostartInfo).Enabled
        Set-AutostartFromUi -Enabled:$desired
    })
    $script:AutostartMenuItem = $autostartItem
    [void]$context.Items.Add($autostartItem)

    $languageRoot = New-Object System.Windows.Forms.ToolStripMenuItem
    $languageRoot.Text = Get-LocalizedString -Key 'Settings.Language'
    $languageRoot.DropDown = New-Object LenovoDropDownMenu
    $languageRoot.DropDown.TargetWidth = 220
    $languageRoot.DropDown.Name = 'LenovoLanguageDropDown'
    Initialize-LenovoMenuAppearance -Menu $languageRoot.DropDown
    $languageRoot.Add_DropDownOpening({ Initialize-LenovoMenuAppearance -Menu $this.DropDown })
    $script:LanguageMenuRoot = $languageRoot

    $languageEnglish = New-Object System.Windows.Forms.ToolStripMenuItem
    $languageEnglish.Name = 'LocaleFlag.en-US'
    $languageEnglish.Text = Get-LocalizedString -Key 'Language.English'
    $languageEnglish.Padding = New-Object System.Windows.Forms.Padding(38, 4, 32, 4)
    $languageEnglish.Add_Click({ [void](Set-LanguageFromUi -Locale 'en-US') })
    $script:LanguageEnglishMenuItem = $languageEnglish
    [void]$languageRoot.DropDownItems.Add($languageEnglish)

    $languageGerman = New-Object System.Windows.Forms.ToolStripMenuItem
    $languageGerman.Name = 'LocaleFlag.de-DE'
    $languageGerman.Text = Get-LocalizedString -Key 'Language.German'
    $languageGerman.Padding = New-Object System.Windows.Forms.Padding(38, 4, 32, 4)
    $languageGerman.Add_Click({ [void](Set-LanguageFromUi -Locale 'de-DE') })
    $script:LanguageGermanMenuItem = $languageGerman
    [void]$languageRoot.DropDownItems.Add($languageGerman)

    Update-LanguageMenuState
    [void]$context.Items.Add($languageRoot)
    [void]$context.Items.Add((New-StartupViewTrayMenu))

    $preferencesRoot = New-Object Windows.Forms.ToolStripMenuItem
    $preferencesRoot.Text = Get-LocalizedString -Key 'Preferences.Menu'
    $preferencesRoot.DropDown = New-Object LenovoDropDownMenu
    $preferencesRoot.DropDown.TargetWidth = 260
    Initialize-LenovoMenuAppearance -Menu $preferencesRoot.DropDown
    $preferencesRoot.Add_DropDownOpening({
        Initialize-LenovoMenuAppearance -Menu $this.DropDown
        Update-PortablePreferencesMenuState
    })
    $script:PreferencesMenuRoot = $preferencesRoot
    $exportItem = New-Object Windows.Forms.ToolStripMenuItem
    $exportItem.Text = Get-LocalizedString -Key 'Preferences.Export'
    $exportItem.Padding = New-LenovoSubmenuActionPadding
    $exportItem.Add_Click({ Show-PortablePreferencesFromUi -Mode Export })
    $script:PreferencesExportMenuItem = $exportItem
    [void]$preferencesRoot.DropDownItems.Add($exportItem)
    $importItem = New-Object Windows.Forms.ToolStripMenuItem
    $importItem.Text = Get-LocalizedString -Key 'Preferences.Import'
    $importItem.Padding = New-LenovoSubmenuActionPadding
    $importItem.Add_Click({ Show-PortablePreferencesFromUi -Mode Import })
    $script:PreferencesImportMenuItem = $importItem
    [void]$preferencesRoot.DropDownItems.Add($importItem)
    [void]$context.Items.Add($preferencesRoot)

    $script:DefaultContextRoot = $null
    $script:ManageEntriesMenuItem = $null

    $maintenanceRoot = New-Object System.Windows.Forms.ToolStripMenuItem
    $maintenanceRoot.Text = Get-LocalizedString -Key 'Tray.Maintenance'
    $script:MaintenanceRootMenuItem = $maintenanceRoot
    $maintenanceRoot.DropDown = New-Object LenovoDropDownMenu
    $maintenanceRoot.DropDown.TargetWidth = 260
    Initialize-LenovoMenuAppearance -Menu $maintenanceRoot.DropDown
    $maintenanceRoot.Add_DropDownOpening({ Initialize-LenovoMenuAppearance -Menu $this.DropDown })

    $setupItem = New-Object System.Windows.Forms.ToolStripMenuItem
    $setupItem.Text = Get-LocalizedString -Key 'Maintenance.Setup'
    $setupItem.Padding = New-LenovoSubmenuActionPadding
    $setupItem.Add_Click({ Prompt-TaskBrokerInstall })
    $script:TaskBrokerSetupMenuItem = $setupItem
    [void]$maintenanceRoot.DropDownItems.Add($setupItem)

    $removeTasksItem = New-Object System.Windows.Forms.ToolStripMenuItem
    $removeTasksItem.Text = Get-LocalizedString -Key 'Maintenance.Remove'
    $removeTasksItem.Padding = New-LenovoSubmenuActionPadding
    $removeTasksItem.Add_Click({ Prompt-TaskBrokerRemove })
    $script:TaskBrokerRemoveMenuItem = $removeTasksItem
    [void]$maintenanceRoot.DropDownItems.Add($removeTasksItem)

    [void]$maintenanceRoot.DropDownItems.Add((New-Object System.Windows.Forms.ToolStripSeparator))
    $updateCheckItem = New-Object System.Windows.Forms.ToolStripMenuItem
    $updateCheckItem.Text = Get-LocalizedString -Key 'Update.Check'
    $updateCheckItem.Padding = New-LenovoSubmenuActionPadding
    $updateCheckItem.Add_Click({ Start-ManualUpdateCheck })
    $script:UpdateCheckMenuItem = $updateCheckItem
    [void]$maintenanceRoot.DropDownItems.Add($updateCheckItem)

    $updateInstallItem = New-Object System.Windows.Forms.ToolStripMenuItem
    $updateInstallItem.Text = Get-LocalizedString -Key 'Update.Install'
    $updateInstallItem.Padding = New-LenovoSubmenuActionPadding
    $updateInstallItem.Enabled = $false
    $updateInstallItem.Add_Click({ Start-ManualAppUpdate })
    $script:UpdateInstallMenuItem = $updateInstallItem
    [void]$maintenanceRoot.DropDownItems.Add($updateInstallItem)
    Update-UpdateMenuState

    [void]$maintenanceRoot.DropDownItems.Add((New-Object System.Windows.Forms.ToolStripSeparator))
    $diagnosticItem = New-Object System.Windows.Forms.ToolStripMenuItem
    $diagnosticItem.Text = Get-LocalizedString -Key 'Diagnostics.Save'
    $diagnosticItem.Padding = New-LenovoSubmenuActionPadding
    $diagnosticItem.Add_Click({ Save-RuntimeDiagnosticsFromUi })
    $script:RuntimeDiagnosticMenuItem = $diagnosticItem
    [void]$maintenanceRoot.DropDownItems.Add($diagnosticItem)

    $diagnosticUploadItem = New-Object System.Windows.Forms.ToolStripMenuItem
    $diagnosticUploadItem.Text = Get-LocalizedString -Key 'Diagnostics.Upload'
    $diagnosticUploadItem.Padding = New-LenovoSubmenuActionPadding
    $diagnosticUploadItem.Add_Click({ Start-DiagnosticsUploadFromUi })
    $script:DiagnosticsUploadMenuItem = $diagnosticUploadItem
    [void]$maintenanceRoot.DropDownItems.Add($diagnosticUploadItem)

    [void]$context.Items.Add($maintenanceRoot)

    [void]$context.Items.Add((New-Object System.Windows.Forms.ToolStripSeparator))

    $restartItem = New-Object System.Windows.Forms.ToolStripMenuItem
    $restartItem.Text = Get-LocalizedString -Key 'Action.RestartWindows'
    $restartItem.Add_Click({ Restart-Windows })
    $script:RestartMenuItem = $restartItem
    [void]$context.Items.Add($restartItem)

    [void]$context.Items.Add((New-Object System.Windows.Forms.ToolStripSeparator))

    $exitItem = New-Object System.Windows.Forms.ToolStripMenuItem
    $exitItem.Text = Get-LocalizedString -Key 'Tray.Exit'
    $script:TrayExitMenuItem = $exitItem
    $exitItem.Add_Click({
        if ($script:RestartVerification -and $script:RestartVerification.Kind -ceq 'Scene') {return}
        $script:ExitRequested = $true
        try { $context.Close() } catch { }
        try { if ($script:Popup -and -not $script:Popup.IsDisposed) { $script:Popup.Hide() } } catch { }
        try {
            if ($script:TrayIcon) {
                $script:TrayIcon.Visible = $false
                $script:TrayIcon.Dispose()
            }
        } catch { }
        [System.Windows.Forms.Application]::ExitThread()
    })
    [void]$context.Items.Add($exitItem)

    foreach ($menuItem in $context.Items) {
        if ($menuItem -is [System.Windows.Forms.ToolStripMenuItem]) {
            $menuItem.Padding = New-Object System.Windows.Forms.Padding(18, 4, 32, 4)
        }
    }

    # Shell-owned auto-placement jumped to a different monitor in mixed DPI.
    $script:TrayContextMenu = $context
    $script:TrayIcon.ContextMenuStrip = $null
    [void](Show-PendingUpdateResultOnStartup)
    $script:TrayPopupClickUtc = $null
    $script:TrayPopupClickPoint = [Drawing.Point]::Empty
    $script:TrayIcon.Add_MouseClick({
        param($sender, $eventArgs)
        if ($script:PreferencesUiActive) {
            # The native chooser owns focus while no app-owned confirmation is
            # active. Never activate the disabled window beneath it.
            if ($eventArgs.Button -eq [Windows.Forms.MouseButtons]::Right -and
                $script:ActiveOwnedDialog -and -not $script:ActiveOwnedDialog.IsDisposed) {
                [LenovoSettingsWindowInput]::ActivateInitialSurface($script:ActiveOwnedDialog)
            }
            return
        }
        if ($eventArgs.Button -eq [System.Windows.Forms.MouseButtons]::Left -or
            $eventArgs.Button -eq [System.Windows.Forms.MouseButtons]::Right) {
            [LenovoFocusInk]::NotePointerInput()
            # Capture only genuine tray-icon clicks; never borrow arbitrary cursor state.
            $script:TrayPopupClickPoint = [System.Windows.Forms.Cursor]::Position
            $script:TrayPopupClickUtc = [DateTime]::UtcNow
        }
        if ($eventArgs.Button -eq [System.Windows.Forms.MouseButtons]::Left) {
            Show-OrTogglePopup -FromTrayClick
        }
        elseif ($eventArgs.Button -eq [System.Windows.Forms.MouseButtons]::Right) {
            if (Test-ActivateTrayModalSurface) { return }
            if ($script:RestartVerification -and $script:RestartVerification.Kind -ceq 'Scene') {return}
            if ($script:Popup -and $script:Popup.Visible) { $script:Popup.Hide() }
            $point = $script:TrayPopupClickPoint
            $screen = [System.Windows.Forms.Screen]::FromPoint($point)
            if ($script:TrayContextMenu -and $screen) {
                Write-LenovoMonitorTopologyEvent -Phase 'tray-click' -Screen $screen
                Initialize-LenovoMenuAppearance -Menu $script:TrayContextMenu
                $factor = (Get-LenovoUiCoordinateScale -Screen $screen).Factor
                [void](Set-LenovoMenuDpiLayout -Menu $script:TrayContextMenu -Scale ([double]$factor))
                $size = $script:TrayContextMenu.GetPreferredSize([Drawing.Size]::Empty)
                $location = Get-TrayContextMenuLocation -ClickPoint $point -MenuSize $size -WorkingArea $screen.WorkingArea -DisplayBounds $screen.Bounds
                Write-LenovoDpiWindowEvent -Control $script:TrayContextMenu -Role 'tray-root' -Phase 'before-show-call' -Screen $screen -RequestedScale ([double]$factor)
                $script:TrayContextMenu.Show($location)
                Write-LenovoDpiWindowEvent -Control $script:TrayContextMenu -Role 'tray-root' -Phase 'after-show-call' -Screen $screen -RequestedScale ([double]$factor)
                Write-RuntimeDiagnosticEvent -Event 'TRAY_CONTEXT_MENU_LOCATION' -Stage 'ui-layout' -Success $true -Data (New-RuntimeDiagnosticData @{
                    menuWidth = [int]$size.Width
                    menuHeight = [int]$size.Height
                    screenWorkWidth = [int]$screen.WorkingArea.Width
                    screenWorkHeight = [int]$screen.WorkingArea.Height
                    menuShownOnClickMonitor = [bool]($screen.Bounds.Contains($location))
                })
            }
        }
    })

    # v0.2.26 startup fast path: only inspect local metadata synchronously. Exact
    # Scheduled-Task validation and fresh firmware/storage reads are delegated to
    # the background worker so the tray event loop can become responsive first.
    $metadataCompatible = Test-TaskBrokerMetadataCompatible
    Write-RuntimeDiagnosticEvent -Event 'TASKBROKER_METADATA_COMPATIBILITY' -Stage 'startup' -Success $metadataCompatible -Data (New-RuntimeDiagnosticData @{ brokerPresent = [bool](Test-TaskBrokerInstallationPresent) }) -Level $(if ($metadataCompatible) { 'info' } else { 'warning' })
    if (-not $metadataCompatible) {
        $script:TaskBrokerReadyCached = $false
        $script:TaskBrokerReadyCachedUtc = [datetime]::UtcNow
        if (Test-TaskBrokerInstallationPresent) {
            $script:LastStatusText = Get-LocalizedString -Key 'Status.SystemFunctionsRepairRequired'
        }
        else {
            $script:LastStatusText = Get-LocalizedString -Key 'Status.SystemFunctionsSetupRequired'
        }
    }
    else {
        $script:LastStatusText = Get-LocalizedString -Key 'Status.BootTargetsRefreshing'
    }
    Update-TaskBrokerUiState -Fast | Out-Null
    Update-ManageEntriesUiState
    Update-PopupRows
    if (-not $metadataCompatible) {
        # First-run / incomplete-install UX: expose the central setup/repair CTA
        # immediately without launching UAC until the user explicitly confirms.
        Show-OrTogglePopup
    }

    try {
        if ($metadataCompatible) {
            [void](Load-BootStateFromExistingCache)
            [void](Refresh-SystemDefaultState)
            Complete-LegacyDefaultMigration
            Start-BackgroundBootRefresh -RefreshStorage -Origin Startup
        }
    } catch { }
    try { Update-AutostartUi | Out-Null } catch { }
    try { Update-DefaultUi } catch { }

    [System.Windows.Forms.Application]::Run()
}
catch {
    Write-RuntimeDiagnosticEvent -Event 'FATAL_RUNTIME_ERROR' -Stage 'runtime' -Success $false -ErrorRecord $_ -Level error
    $script:RestartAfterFatal = ((Show-FatalMessage $_.Exception.Message) -eq 'retry')
}
finally {
    [LenovoFocusInk]::RemoveInputModality()
    Write-RuntimeDiagnosticEvent -Event 'SESSION_ENDED' -Stage 'shutdown' -Success $true -Data (New-RuntimeDiagnosticData @{ exitRequested = [bool]$script:ExitRequested; errorEvents = $script:RuntimeDiagnosticsErrorCount })
    if ($script:TaskBrokerInstallTimer) {
        try { $script:TaskBrokerInstallTimer.Stop() } catch { }
        try { $script:TaskBrokerInstallTimer.Dispose() } catch { }
    }
    if ($script:TaskBrokerRemoveTimer) {
        try { $script:TaskBrokerRemoveTimer.Stop() } catch { }
        try { $script:TaskBrokerRemoveTimer.Dispose() } catch { }
    }
    if ($script:UpdateState) {
        try { Stop-UpdateCheckWorkflow -State $script:UpdateState } catch { }
        try { Stop-UpdatePrepareWorkflow -State $script:UpdateState } catch { }
    }
    if ($script:RestartVerification -and $script:RestartVerification.Kind -ceq 'Scene') {Close-SceneExecutionProgress -Context $script:RestartVerification}
    Stop-RestartVerification -Shutdown
    Stop-BootNextSelectionWorker -Reason 'shutdown'
    Stop-DefaultTargetChangeWorker -Reason 'shutdown'
    $backgroundRefreshContext = $null
    if ($script:BackgroundRefreshState) {
        $backgroundRefreshContext = Take-BackgroundRefreshCompletionContext -State $script:BackgroundRefreshState
        [void](Take-BackgroundRefreshPendingRequest -State $script:BackgroundRefreshState)
    }
    if ($backgroundRefreshContext -and $backgroundRefreshContext.Timer) {
        try { $backgroundRefreshContext.Timer.Stop() } catch { }
        try { $backgroundRefreshContext.Timer.Dispose() } catch { }
    }
    if ($script:DarkActionTooltip) {
        try { Hide-DarkActionTooltip } catch { }
        try { $script:DarkActionTooltip.Dispose() } catch { }
    }
    if ($backgroundRefreshContext -and $backgroundRefreshContext.Process) {
        try { $backgroundRefreshContext.Process.Refresh() } catch { }
        try { if (-not $backgroundRefreshContext.Process.HasExited) { $backgroundRefreshContext.Process.Kill() } } catch { }
        try { $backgroundRefreshContext.Process.Dispose() } catch { }
    }
    if ($backgroundRefreshContext) {
        Remove-BackgroundRefreshResultFile -Path ([string]$backgroundRefreshContext.ResultPath)
    }
    if ($script:DiagnosticsUploadTimer) {
        try { $script:DiagnosticsUploadTimer.Stop(); $script:DiagnosticsUploadTimer.Dispose() } catch { }
        $script:DiagnosticsUploadTimer = $null
    }
    if ($script:DiagnosticsUploadState) {
        try { $script:DiagnosticsUploadState.Client.CancelPendingRequests() } catch { }
        Dispose-DiagnosticsUploadTransport -Context $script:DiagnosticsUploadState
        $script:DiagnosticsUploadState = $null
    }
    if ($script:TrayIcon) {
        $script:TrayIcon.Visible = $false
        $script:TrayIcon.Dispose()
    }
    if ($activationListener) {
        try { Stop-LbsActivationListener -Listener $activationListener } catch { }
        $activationListener = $null
    }
    if ($activationEvent) {
        try { $activationEvent.Dispose() } catch { }
        $activationEvent = $null
    }
    if ($script:Popup -and -not $script:Popup.IsDisposed) { $script:Popup.Dispose() }
    if ($mutex) {
        if ($mutexOwned) {
            try { $mutex.ReleaseMutex() } catch { }
            $mutexOwned = $false
        }
        try { $mutex.Dispose() } catch { }
        $mutex = $null
    }
    if ($script:RestartAfterFatal) {
        [void](Start-LenovoBootSelectorHidden)
    }
}
