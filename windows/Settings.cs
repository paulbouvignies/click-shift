// Button choices, texts and log. Files are in %AppData%\Click Shift.
using System.Globalization;
using System.IO;
using System.Reflection;
using System.Text.Json;
using System.Text.RegularExpressions;

namespace ClickShift;

static class Settings
{
    public static readonly string Folder = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "Click Shift");
    public static readonly string Version = Assembly.GetExecutingAssembly().GetName().Version?.ToString(3) ?? "?";

    /// What a button can do, in the order of the menus. A choice can also be "key:x".
    public static readonly string[] Actions =
        ["shift_up", "shift_down", "steer_left", "steer_right", "volume_up", "volume_down", "mute", "play_pause", "next_track", "previous_track", "hud_toggle"];
    /// "b" is a simple press on B, "b:double" a double press and "b:long" a long one.
    public static readonly Dictionary<string, string> Defaults = new()
        { ["b"] = "shift_up", ["plus"] = "shift_down", ["left"] = "steer_left", ["right"] = "steer_right", ["up"] = "volume_up", ["down"] = "volume_down", ["minus"] = "play_pause" };

    sealed class Saved
    {
        public Dictionary<string, string>? Buttons { get; set; }
        public string? Language { get; set; }
        public bool AutoOpen { get; set; }
    }

    static readonly string File_ = Path.Combine(Folder, "settings.json");
    static readonly Saved saved = Load();
    static readonly Dictionary<string, Dictionary<string, string>> texts =
        JsonSerializer.Deserialize<Dictionary<string, Dictionary<string, string>>>(Resource("strings.json"))!;

    public static Dictionary<string, string> Buttons => saved.Buttons ?? Defaults;
    public static bool AutoOpen { get => saved.AutoOpen; set { saved.AutoOpen = value; Save(); } }

    /// The one chosen in the window, else the language of Windows, else English.
    public static string Language
    {
        get
        {
            string wanted = saved.Language ?? CultureInfo.CurrentUICulture.TwoLetterISOLanguageName;
            return texts.ContainsKey(wanted) ? wanted : "en";
        }
        set { if (texts.ContainsKey(value)) { saved.Language = value; Save(); } }
    }

    public static Dictionary<string, string> Texts => texts[Language];
    public static string[][] Languages => [.. texts.Select(t => new[] { t.Key, t.Value["name"] }).OrderBy(t => t[1])];
    public static string Text(string key, int? number = null) =>
        Texts.GetValueOrDefault(key, key).Replace("{n}", number?.ToString(CultureInfo.InvariantCulture));

    public static void SetButtons(Dictionary<string, string> mapping)
    {
        var names = Protocol.ButtonsOf(Side.Left).Values.Concat(Protocol.ButtonsOf(Side.Right).Values)
            .SelectMany(b => new[] { b, $"{b}:double", $"{b}:long" }).ToHashSet();
        saved.Buttons = mapping.Where(m => names.Contains(m.Key)
            && (Actions.Contains(m.Value) || Regex.IsMatch(m.Value, @"^key:([a-z0-9]|up|down|left|right|space)\z"))).ToDictionary();
        Save();
    }

    public static string Resource(string name)
    {
        using Stream stream = Assembly.GetExecutingAssembly().GetManifestResourceStream(name)!;
        using var reader = new StreamReader(stream);
        return reader.ReadToEnd();
    }

    static Saved Load()
    {
        try { return JsonSerializer.Deserialize<Saved>(File.ReadAllText(File_)) ?? new Saved(); }
        catch (Exception e) when (e is IOException or JsonException or UnauthorizedAccessException) { return new Saved(); }
    }

    static void Save()
    {
        Directory.CreateDirectory(Folder);
        File.WriteAllText(File_, JsonSerializer.Serialize(saved, new JsonSerializerOptions { WriteIndented = true }));
    }
}

/// %AppData%\Click Shift\log.txt, started again at each launch.
static class Log
{
    static readonly object gate = new();
    static StreamWriter? file;

    public static void Start()
    {
        try
        {
            Directory.CreateDirectory(Settings.Folder);
            file = new StreamWriter(Path.Combine(Settings.Folder, "log.txt")) { AutoFlush = true };
        }
        catch (IOException) { }  // another copy is running: go on without a log
    }

    public static void Write(string text)
    {
        lock (gate) file?.WriteLine($"{DateTime.Now:HH:mm:ss} {text}");
    }
}
