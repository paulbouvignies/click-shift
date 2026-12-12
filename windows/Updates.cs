// Looks for a newer version on GitHub, at launch and then once a day. Same rules as app/Updates.swift.
using System.Net.Http;
using System.Text.Json;

namespace ClickShift;

sealed class Updates
{
    public const string Releases = "https://github.com/paulbouvignies/click-shift/releases";
    const string Latest = "https://api.github.com/repos/paulbouvignies/click-shift/releases/latest";

    public string? Version { get; private set; }
    public string Page { get; private set; } = Releases;
    public event Action? Available;

    public async Task Run()
    {
        using var client = new HttpClient { Timeout = TimeSpan.FromSeconds(15) };
        client.DefaultRequestHeaders.UserAgent.ParseAdd("ClickShift");  // GitHub refuses requests without a name
        while (true)
        {
            try
            {
                using JsonDocument answer = JsonDocument.Parse(await client.GetStringAsync(Latest));
                string version = answer.RootElement.GetProperty("tag_name").GetString()!.TrimStart('v');
                string page = answer.RootElement.GetProperty("html_url").GetString()!;
                // the same release holds the Mac and the Windows files: only tell when there is one for Windows
                bool windows = answer.RootElement.GetProperty("assets").EnumerateArray()
                    .Any(a => a.GetProperty("name").GetString()!.EndsWith(".exe", StringComparison.OrdinalIgnoreCase));
                Log.Write($"updates: latest is {version}");
                if (windows && page.StartsWith(Releases + "/") && IsNewer(version, Settings.Version) && version != Version)
                {
                    (Version, Page) = (version, page);
                    Available?.Invoke();
                }
            }
            catch (Exception e) { Log.Write($"updates: no answer ({e.Message})"); }
            await Task.Delay(TimeSpan.FromDays(1));
        }
    }

    static bool IsNewer(string version, string current) =>
        System.Version.TryParse(version, out var a) && System.Version.TryParse(current, out var b) && a > b;
}
