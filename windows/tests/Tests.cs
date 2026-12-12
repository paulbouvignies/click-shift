// Compares the Windows reader with the results of the Mac one, on the same pictures, and checks the
// controller frames. Run from the project folder: dotnet run --project windows/tests
using System.IO;
using System.Text.Json;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using ClickShift;

int checks = 0, failures = 0;
void Expect(object? value, object? expected, string name)
{
    checks++;
    if (Equals(value, expected)) return;
    failures++;
    Console.WriteLine($"FAILED {name}: {value ?? "nothing"}, expected {expected ?? "nothing"}");
}

string folder = Path.Combine("windows", "tests", "pictures");
var reader = new Reader(File.ReadAllText(Path.Combine("windows", "templates.txt")));
using JsonDocument expected = JsonDocument.Parse(File.ReadAllText(Path.Combine(folder, "expected.json")));
foreach (JsonProperty picture in expected.RootElement.EnumerateObject())
{
    using FileStream file = File.OpenRead(Path.Combine(folder, picture.Name + ".png"));
    BitmapSource source = BitmapFrame.Create(file, BitmapCreateOptions.IgnoreColorProfile | BitmapCreateOptions.PreservePixelFormat, BitmapCacheOption.OnLoad);
    var bitmap = new FormatConvertedBitmap(source, PixelFormats.Bgra32, null, 0);
    var bytes = new byte[bitmap.PixelWidth * bitmap.PixelHeight * 4];
    bitmap.CopyPixels(bytes, bitmap.PixelWidth * 4, 0);
    var clock = System.Diagnostics.Stopwatch.StartNew();
    RideValues values = reader.Read(new Pixels(bitmap.PixelWidth, bitmap.PixelHeight, bytes));
    Console.WriteLine($"{picture.Name}: {bitmap.PixelWidth} px wide, {clock.ElapsedMilliseconds} ms");
    foreach (string name in RideValues.Names)
        Expect(values[name], picture.Value.TryGetProperty(name, out JsonElement text) ? text.GetString() : null, $"{picture.Name} {name}");
    bool climb = picture.Value.TryGetProperty("profile", out JsonElement profile);
    Expect(values.Profile != null, climb, $"{picture.Name} profile");
    if (!climb || values.Profile == null) continue;
    double[] heights = profile.GetProperty("heights").Deserialize<double[]>()!;
    Expect(values.Profile.Heights.Length, heights.Length, $"{picture.Name} profile length");
    Expect(values.Profile.Heights.Zip(heights, (a, b) => Math.Abs(a - b)).Max() <= 3, true, $"{picture.Name} heights");
    Expect(Math.Abs(values.Profile.Position - profile.GetProperty("position").GetDouble()) < 0.01, true, $"{picture.Name} position");
}
Expect(reader.Read(new Pixels(1512, 949, new byte[1512 * 949 * 4])).Count, 0, "empty picture");
Expect(reader.Read(new Pixels(40, 20, new byte[40 * 20 * 4])).Count, 0, "tiny picture");

string? Describe(string hex, Side side) => Protocol.Read(Convert.FromHexString(hex.Replace(" ", "")), side) switch
{
    Frame.Buttons b => "buttons " + string.Join("+", b.Pressed.Order()), Frame.Battery b => $"battery {b.Level}", Frame.Stopped => "stopped", _ => null,
};
Expect(Describe("23 08 ff ff ff ff 0f", Side.Right), "buttons ", "nothing pressed");
Expect(Describe("23 08 ef ff ff ff 0f", Side.Right), "buttons a", "A");
Expect(Describe("23 08 df ff ff ff 0f", Side.Right), "buttons b", "B");
Expect(Describe("23 08 ff fe ff ff 0f", Side.Right), "buttons z", "Z");
Expect(Describe("23 08 ff df ff ff 0f", Side.Right), "buttons plus", "+");
Expect(Describe("23 08 ff df ff ff 0f", Side.Left), "buttons ", "+ relayed by the left one");
Expect(Describe("23 08 fc ff ff ff 0f", Side.Left), "buttons left+up", "two buttons");
Expect(Describe("19 10 4c", Side.Right), "battery 76", "battery");
Expect(Describe("ff 05 00 01", Side.Left), "stopped", "locked");
foreach (string broken in new[] { "", "23", "23 08", "23 08 ff ff", "23 12 ff", "19", "19 10", "52 69 64 65 4f 6e" })
    Expect(Describe(broken, Side.Right), null, $"broken frame {broken}");
Expect(Protocol.SideOf([0x0A, 1]), Side.Right, "right controller");
Expect(Protocol.SideOf([0x0B]), Side.Left, "left controller");
Expect(Protocol.SideOf([]), null, "no data");

Console.WriteLine(failures == 0 ? $"OK, {checks} checks" : $"{failures} of {checks} checks failed");
return failures == 0 ? 0 : 1;
