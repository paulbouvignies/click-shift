// Ride values above the other windows. Same design as app/Overlay.swift, with the symbols of Windows.
using System.Diagnostics;
using System.Globalization;
using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Threading;

namespace ClickShift;

sealed record Cell(string Name, string Symbol, string Unit, double Room);  // room: width kept for the text, in font sizes

/// One slanted bar with its cells, measured in pixels of the screen.
sealed class Bar : FrameworkElement
{
    const double Icon = 0.9, IconGap = 0.3, Padding = 0.55;
    static readonly Color Dark = Color.FromRgb(0x1f, 0x24, 0x30);
    static readonly Color[] Zones = [.. new[] { 0xb2bbc6, 0x5bb8f5, 0x5fd38a, 0xffd23f, 0xff9a3d, 0xff6b6b }
        .Select(c => Color.FromRgb((byte)(c >> 16), (byte)(c >> 8), (byte)c))];
    static readonly Uri Fonts = new("pack://application:,,,/");
    static readonly Typeface SemiBold = new(new FontFamily(Fonts, "./fonts/#HudSemiBold"), FontStyles.Normal, FontWeights.Normal, FontStretches.Normal);
    static readonly Typeface ExtraBold = new(new FontFamily(Fonts, "./fonts/#HudExtraBold"), FontStyles.Normal, FontWeights.Normal, FontStretches.Normal);
    static readonly Typeface Symbols = new("Segoe Fluent Icons, Segoe MDL2 Assets");

    public Cell[] Cells { get; }
    public double BarWidth { get; }
    public double BarHeight { get; }
    readonly double size;
    readonly bool onWhite, atBottom;
    RideValues values = new();
    string? oldGear, oldZone;
    long gearChanged = long.MinValue, zoneChanged = long.MinValue;
    bool moving;

    public Bar(Cell[] cells, double height, double size, bool onWhite = false, bool atBottom = false)
    {
        (Cells, BarHeight, this.size, this.onWhite, this.atBottom) = (cells, height, size, onWhite, atBottom);
        BarWidth = Math.Ceiling(height * 0.56 + cells.Sum(c => CellWidth(c, size)));
        (Width, Height, ClipToBounds) = (BarWidth, BarHeight, true);
    }

    static double CellWidth(Cell cell, double size) => cell.Name == "profile" ? cell.Room * size : (cell.Room + Icon + IconGap + Padding * 2) * size;

    public void Show(RideValues now)
    {
        if (Cells.Any(c => c.Name == "gear") && values["gear"] is string gear && now["gear"] is string newGear && gear != newGear)
            (oldGear, gearChanged) = (gear, Stopwatch.GetTimestamp());
        if (Cells.Any(c => c.Name == "power") && values["zone"] is string zone && now["zone"] is string newZone && zone != newZone)
            (oldZone, zoneChanged) = (zone, Stopwatch.GetTimestamp());
        values = now;
        InvalidateVisual();
        if (!moving && (Since(gearChanged) < 1 || Since(zoneChanged) < 0.5))
        {
            moving = true;
            CompositionTarget.Rendering += Frame;
        }
    }

    void Frame(object? sender, EventArgs e)
    {
        InvalidateVisual();
        if (Since(gearChanged) < 1 || Since(zoneChanged) < 0.5) return;
        moving = false;
        CompositionTarget.Rendering -= Frame;
    }

    static double Since(long start) => start == long.MinValue ? double.MaxValue : Stopwatch.GetElapsedTime(start).TotalSeconds;
    /// From 0 to 1, fast at first and slow at the end.
    static double Progress(long start, double after, double duration) => 1 - Math.Pow(1 - Math.Clamp((Since(start) - after) / duration, 0, 1), 3);
    static Color Mix(Color a, Color b, double part)
    {
        byte M(byte x, byte y) => (byte)Math.Round(x + (y - x) * part);
        return Color.FromArgb(M(a.A, b.A), M(a.R, b.R), M(a.G, b.G), M(a.B, b.B));
    }

    /// White right after a gear change, then back to dark.
    double Highlight => 1 - Progress(gearChanged, 0.6, 0.35);
    Color Ink => onWhite || Highlight > 0.5 ? Dark : Colors.White;

    FormattedText Styled(string text, double fontSize, Typeface face, Color? color = null) =>
        new(text, CultureInfo.InvariantCulture, FlowDirection.LeftToRight, face, fontSize, new SolidColorBrush(color ?? Ink), 1);

    static Geometry Polygon(params Point[] points)
    {
        var geometry = new StreamGeometry();
        using (StreamGeometryContext context = geometry.Open())
        {
            context.BeginFigure(points[0], true, true);
            context.PolyLineTo(points[1..], false, false);
        }
        geometry.Freeze();
        return geometry;
    }

    Geometry Shape()
    {
        double w = BarWidth, h = BarHeight, slant = h * 0.28, radius = h * 0.16;
        Point[] corners = atBottom ? [new(slant, 0), new(w - slant, 0), new(w, h), new(0, h)] : [new(0, 0), new(w, 0), new(w - slant, h), new(slant, h)];
        var geometry = new StreamGeometry();
        using (StreamGeometryContext context = geometry.Open())
            for (int i = 0; i < 4; i++)
            {
                Point corner = corners[i];
                Vector before = corners[(i + 3) % 4] - corner, after = corners[(i + 1) % 4] - corner;
                before.Normalize();
                after.Normalize();
                if (i == 0) context.BeginFigure(corner + before * radius, true, true); else context.LineTo(corner + before * radius, false, false);
                context.QuadraticBezierTo(corner, corner + after * radius, false, false);
            }
        geometry.Freeze();
        return geometry;
    }

    protected override void OnRender(DrawingContext draw)
    {
        Geometry shape = Shape();
        Color back = onWhite ? Colors.White : Mix(Color.FromArgb(224, Dark.R, Dark.G, Dark.B), Colors.White, Highlight);
        draw.DrawGeometry(new SolidColorBrush(back), null, shape);
        draw.PushClip(shape);
        double left = BarHeight * 0.28;
        foreach (Cell cell in Cells)
        {
            double width = CellWidth(cell, size);
            if (cell.Name == "profile") DrawProfile(draw, left, left + width); else DrawCell(draw, cell, left, width);
            left += width;
        }
        draw.Pop();
    }

    void DrawCell(DrawingContext draw, Cell cell, double left, double width)
    {
        double height = BarHeight;
        int zone = cell.Name == "power" && int.TryParse(values["zone"], out int z) && z is >= 1 and <= 6 ? z : 0;
        if (zone > 0)
        {
            double lean = height * 0.12;
            Color color = Zones[zone - 1];
            if (int.TryParse(oldZone, out int old) && old is >= 1 and <= 6) color = Mix(Zones[old - 1], color, Progress(zoneChanged, 0, 0.4));
            draw.DrawGeometry(new SolidColorBrush(color), null, Polygon(new(left + lean, 0), new(left + width + lean, 0), new(left + width - lean, height), new(left - lean, height)));
        }

        double iconSize = Icon * size, iconLeft = left + Padding * size, middle = height / 2;
        if (cell.Symbol == "")  // the grade: Windows has no mountain
        {
            double l = iconLeft, b = middle + iconSize * 0.34, t = middle - iconSize * 0.34;
            draw.DrawGeometry(new SolidColorBrush(Ink), null, Polygon(new(l, b), new(l + iconSize * 0.62, t), new(l + iconSize, b)));
        }
        else
        {
            FormattedText symbol = Styled(cell.Symbol, iconSize * 0.92, Symbols);
            draw.DrawText(symbol, new(iconLeft + (iconSize - symbol.Width) / 2, middle - symbol.Height / 2));
        }

        string? value = values[cell.Name] == "-0" ? "0" : values[cell.Name];
        FormattedText text = Styled(value ?? "–", size, cell.Name == "power" ? ExtraBold : SemiBold);
        double x = left + (Padding + Icon + IconGap) * size, y = middle - text.Height / 2;
        double push = Progress(gearChanged, 0, 0.28);
        if (cell.Name == "gear" && oldGear != null && push < 1 && SystemParameters.ClientAreaAnimation)
        {
            // the new gear pushes the old one, upwards for a harder gear
            double way = int.TryParse(value, out int a) && int.TryParse(oldGear, out int o) && a > o ? 1 : -1;
            draw.DrawText(Styled(oldGear, size, SemiBold), new(x, y - push * height * way));
            draw.DrawText(text, new(x, y + (1 - push) * height * way));
        }
        else draw.DrawText(text, new(x, y));
        // the smaller texts sit on the same baseline
        if (cell.Unit != "")
        {
            FormattedText unit = Styled(cell.Unit, size * 0.56, SemiBold);
            draw.DrawText(unit, new(x + text.WidthIncludingTrailingWhitespace + size * 0.14, y + text.Baseline - unit.Baseline));
        }
        if (zone > 0)
        {
            FormattedText label = Styled($"Z{zone}", size * 0.75, ExtraBold);
            draw.DrawText(label, new(x + 2.85 * size, y + text.Baseline - label.Baseline));
        }
    }

    /// Elevation graph: behind the rider in grey, ahead in orange.
    void DrawProfile(DrawingContext draw, double left, double right)
    {
        if (values.Profile is not { Heights.Length: > 1 } profile) return;
        double top = BarHeight * 0.16, bottom = BarHeight * 0.86;
        int last = profile.Heights.Length - 1;
        Point At(double t)
        {
            double index = Math.Clamp(t, 0, 1) * last;
            int i = Math.Min((int)index, last - 1);
            double level = profile.Heights[i] + (profile.Heights[i + 1] - profile.Heights[i]) * (index - i);
            return new(left + (right - left) * t, bottom - (bottom - top) * (0.12 + 0.88 * level / 100));
        }
        void Fill(double from, double to, Color color)
        {
            List<Point> points = [new(At(from).X, bottom), At(from)];
            for (int i = 0; i <= last; i++) if ((double)i / last is var t && t > from && t < to) points.Add(At(t));
            points.AddRange([At(to), new(At(to).X, bottom)]);
            draw.DrawGeometry(new SolidColorBrush(color), null, Polygon([.. points]));
        }
        double position = Math.Clamp(profile.Position, 0, 1), width = (bottom - top) * 0.08;
        Fill(0, position, Color.FromRgb(0x8b, 0x94, 0xa3));
        Fill(position, 1, Color.FromRgb(0xff, 0x8a, 0x4c));
        draw.DrawRectangle(new SolidColorBrush(Color.FromRgb(0xff, 0xd2, 0x3f)), null, new Rect(At(position).X - width / 2, top * 0.6, width, bottom - top * 0.6));
    }
}

/// A window that shows above the others, lets clicks through and never takes the focus.
sealed class Floating : Window
{
    readonly Native.Rect place;

    public Floating(FrameworkElement content, int x, int y, int width, int height)
    {
        place = new() { Left = x, Top = y, Right = x + width, Bottom = y + height };
        (WindowStyle, AllowsTransparency, Background) = (WindowStyle.None, true, Brushes.Transparent);
        (ShowInTaskbar, ShowActivated, Topmost, ResizeMode) = (false, false, true, ResizeMode.NoResize);
        (Left, Top, Width, Height) = (x, y, width, height);
        Content = content;
        SourceInitialized += (_, _) =>
        {
            const int style = -20, clickThrough = 0x20, noActivate = 0x08000000, tool = 0x80;
            nint handle = new WindowInteropHelper(this).Handle;
            Native.SetWindowLongPtr(handle, style, Native.GetWindowLongPtr(handle, style) | clickThrough | noActivate | tool);
            Place();
        };
        DpiChanged += (_, _) => Dispatcher.BeginInvoke(Place);
    }

    /// Positions are in pixels of the screen, so undo the scale that Windows applies to this monitor.
    public void Place()
    {
        nint handle = new WindowInteropHelper(this).Handle;
        if (handle == 0) return;
        Native.SetWindowPos(handle, -1, place.Left, place.Top, place.Width, place.Height, 0x10);  // topmost, no activation
        double scale = VisualTreeHelper.GetDpi(this).DpiScaleX;
        ((FrameworkElement)Content).LayoutTransform = new ScaleTransform(1 / scale, 1 / scale);
    }
}

sealed class Overlay
{
    static readonly Cell[] Ride = [new("speed", "", "km/h", 3.1), new("distance", "", "km", 3.9), new("time", "", "", 3.8)];
    static readonly Cell[] Climb = [new("grade", "", "%", 3.2), new("profile", "", "", 8)];
    static readonly Cell[] Effort = [new("heart_rate", "", "", 2.1), new("power", "", "", 4.6), new("cadence", "", "", 2.1)];
    static readonly Cell[] GearCells = [new("gear", "", "", 1.5)];

    readonly Func<nint> game;
    readonly List<(Floating Window, Bar Bar)> bars = [];
    Native.Rect screen;
    RideValues values = new();
    DateTime updated = DateTime.MinValue;
    bool enabled = true, shown;
    Floating? toast;

    public Overlay(Func<nint> game)
    {
        this.game = game;
        var timer = new DispatcherTimer { Interval = TimeSpan.FromSeconds(1) };
        timer.Tick += (_, _) => Refresh();
        timer.Start();
    }

    static Native.Rect Monitor(nint monitor)
    {
        var info = new Native.MonitorInfo { Size = Marshal.SizeOf<Native.MonitorInfo>() };
        Native.GetMonitorInfo(monitor, ref info);
        return info.Monitor;
    }

    /// The screen without the game when there are several, such as a TV. Else the only screen.
    (Native.Rect Screen, bool HasGame) Target()
    {
        nint window = game();
        nint gameMonitor = window == 0 ? 0 : Native.MonitorFromWindow(window, 2);
        var others = new List<nint>();
        Native.EnumDisplayMonitors(0, 0, (monitor, _, _, _) => { if (monitor != gameMonitor) others.Add(monitor); return true; }, 0);
        if (others.Count == 0) return (Monitor(gameMonitor), true);
        // the biggest one is the most likely to show the video
        return (others.Select(Monitor).MaxBy(m => (long)m.Width * m.Height), gameMonitor == 0);
    }

    /// Bars with their place from the top left of the screen, in pixels.
    public static List<(Bar Bar, double X, double Y)> Layout(double width, double height)
    {
        // the two bars at the top need a screen at least 1.78 times wider than high: smaller on the others
        double unit = Math.Min(height, width / 1.78);
        double margin = Math.Round(unit * 0.015), bar = Math.Round(unit * 0.072), top = unit * 0.052, low = unit * 0.054, y = height - margin - bar;
        Bar ride = new(Ride, bar, top), climb = new(Climb, bar, top);
        Bar effort = new(Effort, bar, low, onWhite: true, atBottom: true), gear = new(GearCells, bar, low, atBottom: true);
        return [(ride, margin, margin), (climb, width - margin - climb.BarWidth, margin),
                (effort, (width - effort.BarWidth) / 2, y), (gear, width - margin - gear.BarWidth, y)];
    }

    void Build(Native.Rect target)
    {
        foreach ((Floating window, _) in bars) window.Close();
        bars.Clear();
        (screen, shown) = (target, false);
        foreach ((Bar bar, double x, double y) in Layout(target.Width, target.Height))
        {
            bar.Show(values);
            bars.Add((new Floating(bar, target.Left + (int)x, target.Top + (int)y, (int)bar.BarWidth, (int)bar.BarHeight), bar));
        }
    }

    public void Update(RideValues now)
    {
        (values, updated) = (now, DateTime.UtcNow);
        foreach ((_, Bar bar) in bars) bar.Show(now);
        Refresh();
    }

    bool HiddenByGame(bool sameScreen) => sameScreen && Game.IsInFront(game());

    void Refresh()
    {
        (Native.Rect target, bool sameScreen) = Target();
        bool visible = enabled && DateTime.UtcNow - updated < TimeSpan.FromSeconds(5) && !HiddenByGame(sameScreen);
        if (visible && (bars.Count == 0 || !target.Equals(screen))) Build(target);
        if (visible)
            foreach ((Floating window, _) in bars)
                if (shown) window.Place(); else window.Show();  // a full-screen video can come above: take the top again
        else if (shown)
            foreach ((Floating window, _) in bars) window.Hide();
        shown = visible;
    }

    public void Toggle()
    {
        enabled = !enabled;
        Refresh();
        Toast(Settings.Text(!enabled ? "hud_off" : HiddenByGame(Target().HasGame) ? "hud_elsewhere" : "hud_on"));
    }

    public void Toast(string message)
    {
        toast?.Close();
        Native.Rect target = Target().Screen;
        double size = Math.Max(22, target.Height * 0.028);
        var label = new System.Windows.Controls.TextBlock { Text = message, FontSize = size, FontWeight = FontWeights.SemiBold, Foreground = Brushes.White };
        var box = new System.Windows.Controls.Border
        {
            Child = label, CornerRadius = new(14), Padding = new(26, 16, 26, 16), Background = new SolidColorBrush(Color.FromArgb(235, 0x1f, 0x24, 0x30)),
        };
        box.Measure(new Size(double.PositiveInfinity, double.PositiveInfinity));
        int width = (int)Math.Ceiling(box.DesiredSize.Width), height = (int)Math.Ceiling(box.DesiredSize.Height);
        var window = new Floating(box, target.Left + (target.Width - width) / 2, target.Top + (target.Height - height) / 2, width, height);
        toast = window;
        window.Show();
        var timer = new DispatcherTimer { Interval = TimeSpan.FromSeconds(Math.Max(1.5, message.Length * 0.06)) };
        timer.Tick += (_, _) => { timer.Stop(); window.Close(); if (toast == window) toast = null; };
        timer.Start();
    }
}
