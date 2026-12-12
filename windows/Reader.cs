// Reads the live values from a picture of the MyWhoosh HUD. Same method as app/Reader.swift,
// where each step is explained. The digit templates come from that code (templates.txt).
using System.Globalization;
using System.Text.RegularExpressions;

namespace ClickShift;

public sealed record Profile(double[] Heights, double Position);

/// Values shown in the overlay. A value that cannot be read is null.
public sealed class RideValues
{
    public static readonly string[] Names = ["power", "cadence", "speed", "grade", "distance", "gear", "time", "zone", "heart_rate"];
    readonly Dictionary<string, string> texts = [];

    public string? this[string name]
    {
        get => texts.GetValueOrDefault(name);
        set { if (value == null) texts.Remove(name); else texts[name] = value; }
    }
    public Profile? Profile { get; set; }
    public int Count => texts.Count + (Profile == null ? 0 : 1);
    /// None of these can be read in a menu or a loading screen.
    public bool IsRide => this["power"] != null || this["cadence"] != null || this["speed"] != null || this["time"] != null;
}

/// Picture with 4 bytes per pixel: blue, green, red, unused. Row by row from the top.
public sealed record Pixels(int Width, int Height, byte[] Bytes)
{
    public (int R, int G, int B) this[int x, int y]
    {
        get { int i = (y * Width + x) * 4; return (Bytes[i + 2], Bytes[i + 1], Bytes[i]); }
    }
}

public sealed class Reader
{
    sealed record Zone(int X0, int Y0, int X1, int Y1, int Low, int High, bool Dark = false, bool FromBottom = false, double MinScore = 0.84);
    sealed record Mask(int Width, int Height, bool[] On);
    sealed record Template(char Digit, double Ratio, double[] Picture);
    readonly record struct Box(int X0, int X1, int Y0, int Y1) { public int Width => X1 - X0; public int Height => Y1 - Y0; }
    readonly record struct Step(int First, double[] Weights);

    // Zones in pixels of a 3024 px wide game picture, see app/Reader.swift
    const int FullWidth = 3024, FullHeight = 1898;
    static readonly Zone Time = new(1300, 74, 1730, 150, 46, 62);
    static readonly Zone HeartRate = new(1110, 162, 1340, 254, 46, 62, Dark: true, MinScore: 0.80);
    static readonly Zone Power = new(1345, 162, 1665, 254, 54, 74, Dark: true);
    static readonly Zone Cadence = new(1670, 162, 1900, 254, 46, 62, Dark: true, MinScore: 0.80);
    static readonly Zone Line = new(1225, 266, 1815, 318, 21, 34, MinScore: 0.77);
    static readonly Zone Grade = new(2790, 334, 2985, 396, 28, 44);
    static readonly Zone Gear = new(2460, 1706, 2890, 1796, 50, 76, FromBottom: true);
    const int StripLeft = 2356, StripWidth = 102, StripExtra = 24;
    static readonly int[] StripRows = [.. Enumerable.Range(397, 11), .. Enumerable.Range(442, 10)];
    const int ProfileX0 = 2362, ProfileY0 = 232, ProfileX1 = 2986, ProfileY1 = 392, ProfileStep = 6;
    const double ProfileMinSpan = 40;
    const int GlyphWidth = 24, GlyphHeight = 32;

    readonly Template[] templates;

    public Reader(string templateText)
    {
        templates = [.. templateText.Split('\n', StringSplitOptions.RemoveEmptyEntries).Select(line =>
        {
            string[] parts = line.Trim().Split(' ');
            return new Template(parts[0][0], double.Parse(parts[1], CultureInfo.InvariantCulture),
                                [.. Convert.FromHexString(parts[2]).Select(b => b / 255.0)]);
        })];
    }

    // ---- scaling

    static double Linear(double x) => Math.Max(0, 1 - x);
    static double Cubic(double x) => x < 1 ? (1.5 * x - 2.5) * x * x + 1 : x < 2 ? ((-0.5 * x + 2.5) * x - 4) * x + 2 : 0;

    /// Weights of the source pixels for each target pixel.
    static Step[] Steps(int from, int to, double scale, int limit, double reach, Func<double, double> kernel)
    {
        double wide = Math.Max(scale, 1);
        var steps = new Step[to - from];
        for (int target = from; target < to; target++)
        {
            double centre = (target + 0.5) * scale;
            int first = Math.Min(limit - 1, Math.Max(0, (int)(centre - reach * wide + 0.5)));
            int last = Math.Max(first + 1, Math.Min(limit, (int)(centre + reach * wide + 0.5)));
            var weights = new double[last - first];
            for (int i = 0; i < weights.Length; i++) weights[i] = kernel(Math.Abs(first + i + 0.5 - centre) / wide);
            double sum = weights.Sum();
            for (int i = 0; i < weights.Length; i++) weights[i] /= sum;
            steps[target - from] = new Step(first, weights);
        }
        return steps;
    }

    static byte Level(double value) => (byte)Math.Clamp(Math.Round(value, MidpointRounding.AwayFromZero), 0, 255);

    /// The game picture without its title bar, seen as if it were as wide as the reference.
    sealed class GamePicture
    {
        readonly Pixels pixels;
        readonly int top;
        readonly double scale;
        public int Height { get; }

        public GamePicture(Pixels pixels, int top)
        {
            this.pixels = pixels;
            this.top = top;
            scale = (double)pixels.Width / FullWidth;
            Height = (int)Math.Round((pixels.Height - top) / scale, MidpointRounding.AwayFromZero);
        }

        /// One part of the game, at the reference size. Rows outside of the picture are black.
        public Pixels Part(int x0, int x1, int y0, int y1)
        {
            int width = x1 - x0, height = y1 - y0;
            var bytes = new byte[width * height * 4];
            int from = Math.Clamp(y0, 0, Height), to = Math.Clamp(y1, 0, Height);
            if (from >= to) return new Pixels(width, height, bytes);
            Step[] xs = Steps(x0, x1, scale, pixels.Width, 2, Cubic), ys = Steps(from, to, scale, pixels.Height - top, 2, Cubic);
            int firstRow = ys[0].First, lastRow = ys[^1].First + ys[^1].Weights.Length;
            var wide = new double[width * (lastRow - firstRow) * 3];
            for (int y = firstRow; y < lastRow; y++)
                for (int x = 0; x < width; x++)
                {
                    int source = ((y + top) * pixels.Width + xs[x].First) * 4, target = ((y - firstRow) * width + x) * 3;
                    double[] weights = xs[x].Weights;
                    for (int c = 0; c < 3; c++)
                    {
                        double sum = 0;
                        for (int i = 0; i < weights.Length; i++) sum += weights[i] * pixels.Bytes[source + i * 4 + c];
                        wide[target + c] = Level(sum);
                    }
                }
            for (int row = 0; row < ys.Length; row++)
                for (int x = 0; x < width; x++)
                    for (int c = 0; c < 3; c++)
                    {
                        double sum = 0;
                        for (int i = 0; i < ys[row].Weights.Length; i++)
                            sum += ys[row].Weights[i] * wide[((ys[row].First + i - firstRow) * width + x) * 3 + c];
                        bytes[((from + row - y0) * width + x) * 4 + c] = Level(sum);
                    }
            return new Pixels(width, height, bytes);
        }
    }

    // ---- digits

    static double[] Normalise(Mask mask)
    {
        Step[] columns = Steps(0, GlyphWidth, (double)mask.Width / GlyphWidth, mask.Width, 1, Linear);
        Step[] rows = Steps(0, GlyphHeight, (double)mask.Height / GlyphHeight, mask.Height, 1, Linear);
        var wide = new double[GlyphWidth * mask.Height];
        for (int y = 0; y < mask.Height; y++)
            for (int x = 0; x < GlyphWidth; x++)
                for (int i = 0; i < columns[x].Weights.Length; i++)
                    if (mask.On[y * mask.Width + columns[x].First + i]) wide[y * GlyphWidth + x] += columns[x].Weights[i];
        var result = new double[GlyphWidth * GlyphHeight];
        for (int y = 0; y < GlyphHeight; y++)
            for (int i = 0; i < rows[y].Weights.Length; i++)
                for (int x = 0; x < GlyphWidth; x++)
                    result[y * GlyphWidth + x] += rows[y].Weights[i] * wide[(rows[y].First + i) * GlyphWidth + x];
        return result;
    }

    (char Digit, double Score) Match(Mask mask)
    {
        double ratio = (double)mask.Width / mask.Height;
        double[] picture = Normalise(mask);
        (char Digit, double Score) best = ('?', 0);
        foreach (Template template in templates)
        {
            if (Math.Abs(ratio - template.Ratio) > 0.17) continue;
            double common = 0, total = 0;
            for (int i = 0; i < picture.Length; i++)
            {
                common += Math.Min(picture[i], template.Picture[i]);
                total += Math.Max(picture[i], template.Picture[i]);
            }
            if (common / total > best.Score) best = (template.Digit, common / total);
        }
        return best;
    }

    /// Groups of touching pixels, corners included.
    static List<(Box Box, Mask Mask)> Shapes(Mask mask)
    {
        var seen = new bool[mask.On.Length];
        var result = new List<(Box, Mask)>();
        for (int start = 0; start < mask.On.Length; start++)
        {
            if (!mask.On[start] || seen[start]) continue;
            var pixels = new List<int> { start };
            seen[start] = true;
            int x0 = mask.Width, x1 = 0, y0 = mask.Height, y1 = 0;
            for (int next = 0; next < pixels.Count; next++)
            {
                int x = pixels[next] % mask.Width, y = pixels[next] / mask.Width;
                (x0, x1, y0, y1) = (Math.Min(x0, x), Math.Max(x1, x + 1), Math.Min(y0, y), Math.Max(y1, y + 1));
                for (int ny = Math.Max(0, y - 1); ny <= Math.Min(mask.Height - 1, y + 1); ny++)
                    for (int nx = Math.Max(0, x - 1); nx <= Math.Min(mask.Width - 1, x + 1); nx++)
                    {
                        int index = ny * mask.Width + nx;
                        if (!mask.On[index] || seen[index]) continue;
                        seen[index] = true;
                        pixels.Add(index);
                    }
            }
            var box = new Box(x0, x1, y0, y1);
            var shape = new bool[box.Width * box.Height];
            foreach (int pixel in pixels) shape[(pixel / mask.Width - y0) * box.Width + pixel % mask.Width - x0] = true;
            result.Add((box, new Mask(box.Width, box.Height, shape)));
        }
        return result;
    }

    /// Numbers found in a text mask, left to right. Colons come out as dots.
    List<string> Numbers(Mask mask, Zone zone)
    {
        var glyphs = new List<(Box Box, char Digit)>();
        var small = new List<Box>();
        foreach ((Box box, Mask shape) in Shapes(mask))
        {
            if (box.Height >= zone.Low && box.Height <= zone.High)
            {
                (char digit, double score) = Match(shape);
                if (score >= zone.MinScore) glyphs.Add((box, digit));
                else if (score >= zone.MinScore - 0.06) glyphs.Add((box, '?'));
            }
            else if (box.Height < zone.Low * 0.45 && box.Height * box.Width >= 6) small.Add(box);
        }
        glyphs.Sort((a, b) => a.Box.X0.CompareTo(b.Box.X0));

        var found = new List<(int End, string Text)>();
        foreach ((Box box, char digit) in glyphs)
        {
            double size = box.Height, x0 = box.X0, y0 = box.Y0;
            if (found.Count > 0 && x0 - found[^1].End < size * 0.7)
            {
                (int end, string text) = found[^1];
                bool dot = small.Any(b =>
                {
                    double middle = (b.X0 + b.X1) / 2.0;
                    return middle >= end - size * 0.15 && middle <= x0 + size * 0.15 && b.Y0 > y0 + size * 0.6 && b.Width < size * 0.4;
                });
                if (dot || x0 - end < size * 0.25)
                {
                    found[^1] = (box.X1, text + (dot ? "." : "") + digit);
                    continue;
                }
            }
            bool minus = small.Any(b =>
            {
                double gap = x0 - b.X1 + size * 0.1, middle = (b.Y0 + b.Y1) / 2.0;
                return gap >= 0 && gap < size * 0.45 && b.Width > 1.4 * b.Height && middle > y0 + size * 0.25 && middle < y0 + size * 0.75;
            });
            found.Add((box.X1, (minus ? "-" : "") + digit));
        }
        // no value is better than a number with a missing digit
        return [.. found.Select(f => f.Text).Where(text => !text.Contains('?'))];
    }

    // ---- picture

    public RideValues Read(Pixels pixels)
    {
        // a plain sky looks like a title bar too: keep the reading that finds the most values
        int band = BandHeight(pixels);
        RideValues best = Read(new GamePicture(pixels, band));
        if (band > 0 && Read(new GamePicture(pixels, 0)) is var other && other.Count > best.Count) best = other;
        return best;
    }

    static int BandHeight(Pixels pixels)
    {
        int from = (int)(pixels.Width * 0.6), to = (int)(pixels.Width * 0.95);
        if (to - from < 2) return 0;
        int[] Row(int y)
        {
            var row = new int[to - from];
            for (int x = from; x < to; x++)
            {
                (int r, int g, int b) = pixels[x, y];
                row[x - from] = (r * 299 + g * 587 + b * 114) / 1000;
            }
            return row;
        }
        double first = Row(0).Average();
        int top = 0;
        while (top < pixels.Height / 12)
        {
            int[] row = Row(top);
            if (row.Max() - row.Min() >= 12 || Math.Abs(row.Average() - first) >= 6) break;
            top++;
        }
        if (top < 10 || top + 1 >= pixels.Height) return 0;
        return Row(top + 1).Zip(Row(top - 1), (a, b) => Math.Abs(a - b)).Average() < 8 ? 0 : top;
    }

    RideValues Read(GamePicture game)
    {
        List<string> Found(Zone zone, int brightness = 200)
        {
            int shift = zone.FromBottom ? game.Height - FullHeight : 0;
            Pixels part = game.Part(zone.X0, zone.X1, zone.Y0 + shift, zone.Y1 + shift);
            var on = new bool[part.Width * part.Height];
            for (int y = 0; y < part.Height; y++)
                for (int x = 0; x < part.Width; x++)
                {
                    (int r, int g, int b) = part[x, y];
                    on[y * part.Width + x] = zone.Dark ? Math.Max(r, Math.Max(g, b)) < 150 : Math.Min(r, Math.Min(g, b)) > brightness;
                }
            return Numbers(new Mask(part.Width, part.Height, on), zone);
        }
        string? Single(Zone zone) => Found(zone) is [var only] ? only : null;

        var values = new RideValues
        {
            ["heart_rate"] = Single(HeartRate), ["power"] = Single(Power), ["cadence"] = Single(Cadence),
            ["grade"] = Single(Grade), ["gear"] = Single(Gear),
        };
        List<string> line = Found(Line);
        if (line.Count != 3) line = Found(Line, 170);  // digits cut in two: accept greyer pixels
        if (line.Count == 3) (values["speed"], values["distance"]) = (line[0], line[2]);
        if (Single(Time)?.Replace('.', ':') is string clock && Regex.IsMatch(clock, @"^(\d+:)?\d{1,2}:\d\d$")) values["time"] = clock;
        if (game.Height > ProfileY1 + 70)
        {
            values["zone"] = ReadZone(game);
            values.Profile = ReadProfile(game);
        }
        return values;
    }

    /// Find the current power zone from the position of the five colour borders.
    static string? ReadZone(GamePicture game)
    {
        int top = StripRows[0];
        Pixels strip = game.Part(StripLeft, FullWidth, top, StripRows[^1] + 1);
        double[] Mean(int from, int to)
        {
            var sum = new double[3];
            foreach (int y in StripRows)
                for (int x = from; x < to; x++)
                {
                    (int r, int g, int b) = strip[x - StripLeft, y - top];
                    sum[0] += r; sum[1] += g; sum[2] += b;
                }
            return [.. sum.Select(s => s / (StripRows.Length * (to - from)))];
        }
        double Border(int x) => Mean(x - 6, x - 1).Zip(Mean(x + 2, x + 7), (a, b) => Math.Abs(a - b)).Sum();
        double[] plain = [.. Enumerable.Range(1, 5).Select(i => Border(StripLeft + StripWidth * i))];
        double[] moved = [.. Enumerable.Range(1, 5).Select(i => Border(StripLeft + StripWidth * i + StripExtra))];
        double[] scores = [.. Enumerable.Range(0, 6).Select(zone => plain.Take(zone).Sum() + moved.Skip(zone).Sum())];
        double[] sorted = [.. scores.OrderDescending()];
        if (sorted[0] < 120 || sorted[0] - sorted[1] < 15) return null;
        return (Array.IndexOf(scores, sorted[0]) + 1).ToString(CultureInfo.InvariantCulture);
    }

    /// Follow the dotted orange elevation line.
    static Profile? ReadProfile(GamePicture game)
    {
        Pixels part = game.Part(ProfileX0, ProfileX1, ProfileY0, ProfileY1);
        int width = part.Width, height = part.Height, steps = width / ProfileStep;
        var yellow = new int[width];
        var hits = new double[steps][];
        for (int step = 0; step < steps; step++) hits[step] = new double[height];
        for (int y = 0; y < height; y++)
            for (int x = 0; x < width; x++)
            {
                (int r, int g, int b) = part[x, y];
                if (r > 200 && g > 160 && b < 130) { yellow[x]++; continue; }
                bool triangle = y >= height - 50 && x >= 2795 - ProfileX0 && x < 2845 - ProfileX0;  // next to the grade
                if (r > 150 && r - b > 75 && r - g > 50 && !triangle && x / ProfileStep < steps) hits[x / ProfileStep][y]++;
            }
        int[] marker = [.. Enumerable.Range(0, width).Where(x => (double)yellow[x] / height > 0.6)];
        if (marker.Length == 0) return null;

        static double[] Smooth(double[] v) =>
            [.. v.Select((_, i) => (v[Math.Max(i - 1, 0)] + v[i] + v[Math.Min(i + 1, v.Length - 1)]) / 3)];
        for (int step = 0; step < steps; step++) hits[step] = [.. Smooth(hits[step]).Select(h => Math.Min(h, 3))];
        if ((double)hits.Count(h => h.Max() > 0.5) / steps < 0.6) return null;

        // smoothest path through the orange dots (other riders are orange spots too)
        double[] score = hits[0];
        var origins = new List<int[]>();
        for (int step = 1; step < steps; step++)
        {
            var origin = new int[height];
            var next = new double[height];
            for (int row = 0; row < height; row++)
            {
                double best = double.NegativeInfinity;
                for (int from = 0; from < height; from++)
                {
                    double total = score[from] - 0.12 * Math.Abs(row - from);
                    if (total > best) { best = total; origin[row] = from; }
                }
                next[row] = hits[step][row] + best;
            }
            origins.Add(origin);
            score = next;
        }
        var path = new List<int> { Array.IndexOf(score, score.Max()) };
        for (int i = origins.Count - 1; i >= 0; i--) path.Add(origins[i][path[^1]]);
        path.Reverse();
        double[] heights = Smooth([.. path.Select(p => (double)-p)]);
        double low = heights.Min(), span = Math.Max(heights.Max() - low, ProfileMinSpan);
        return new Profile([.. heights.Select(h => Math.Round((h - low) / span * 100, MidpointRounding.AwayFromZero))],
                           Math.Round(marker.Average() / width, 3));
    }
}
