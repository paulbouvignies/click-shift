// Click Shift for Windows: Zwift Click v2 controllers and ride overlay for MyWhoosh.
using System.Diagnostics;
using System.IO;
using System.Text.Json;
using System.Windows;
using System.Windows.Interop;
using Microsoft.Web.WebView2.Core;
using Microsoft.Web.WebView2.Wpf;

namespace ClickShift;

static class Program
{
    [STAThread]
    static int Main(string[] arguments)
    {
        // a controller talks to one app at a time, so one copy is enough
        using var single = new Mutex(true, "ClickShift", out bool first);
        if (!first) return 0;
        Log.Start();
        Log.Write($"Click Shift {Settings.Version}, {Environment.OSVersion}");
        AppDomain.CurrentDomain.UnhandledException += (_, e) => Log.Write($"crash: {e.ExceptionObject}");
        // the overlay has its own windows: without this, they would keep the app open
        var app = new Application { ShutdownMode = ShutdownMode.OnMainWindowClose };
        var window = new MainWindow();
        // used by the automatic build: show everything, then close the window
        bool test = arguments is ["--smoke-test"];
        if (test) window.Loaded += async (_, _) => await window.SmokeTest();
        app.Run(window);
        Log.Write("closed");
        return test && !window.PageReady ? 3 : 0;
    }
}

sealed class MainWindow : Window
{
    readonly WebView2 web = new() { CreationProperties = new() { UserDataFolder = Path.Combine(Settings.Folder, "WebView2") } };
    readonly Controllers controllers = new();
    readonly GameWatcher watcher = new(new Reader(Settings.Resource("templates.txt")));
    readonly Updates updates = new();
    readonly Presses presses = new();
    readonly Overlay overlay;
    readonly HashSet<Side> lowBattery = [];
    public bool PageReady { get; private set; }

    public MainWindow()
    {
        (Title, ResizeMode, SizeToContent) = ("Click Shift", ResizeMode.CanMinimize, SizeToContent.WidthAndHeight);
        // smaller on a small screen, with room for the title bar
        double scale = Math.Min(1, Math.Min((SystemParameters.WorkArea.Height - 48) / 820, (SystemParameters.WorkArea.Width - 16) / 1080));
        (web.Width, web.Height, web.ZoomFactor, Content) = (1080 * scale, 820 * scale, scale, web);
        WindowStartupLocation = WindowStartupLocation.CenterScreen;
        overlay = new Overlay(() => watcher.Window);
        Loaded += async (_, _) => await Start();
    }

    public async Task SmokeTest()
    {
        await Task.Delay(8000);
        var values = new RideValues
        {
            ["speed"] = "31", ["distance"] = "12.4", ["time"] = "32:33", ["grade"] = "4", ["heart_rate"] = "148", ["power"] = "236",
            ["zone"] = "4", ["cadence"] = "88", ["gear"] = "15", Profile = new([10, 20, 15, 40, 70, 60, 90, 80], 0.2),
        };
        for (int i = 0; i < 12; i++)
        {
            overlay.Update(values);
            await Task.Delay(1000);
        }
        Log.Write("smoke test done");
        Close();
    }

    async Task Start()
    {
        watcher.ValuesRead += overlay.Update;
        watcher.StateChanged += state => Send(new { type = "game", state });
        controllers.Changed += OnController;
        presses.Action = button => Settings.Buttons.GetValueOrDefault(button);
        presses.Start = StartAction;
        controllers.Pressed += OnPress;
        controllers.Released += (_, button) => presses.Up(button);
        Closing += (_, _) => presses.ReleaseAll();
        updates.Available += SendConfig;
        RegisterHotKey();
        _ = watcher.Run();
        _ = updates.Run();
        controllers.Start();
        if (Settings.AutoOpen && Game.Window == 0) Game.Open();
        try
        {
            await web.EnsureCoreWebView2Async();
            web.CoreWebView2.Settings.AreDefaultContextMenusEnabled = false;
            web.CoreWebView2.WebMessageReceived += OnMessage;
            web.NavigationCompleted += (_, _) => ShowAll();
            web.NavigateToString(Settings.Resource("ui.html"));
        }
        catch (WebView2RuntimeNotFoundException)
        {
            Log.Write("WebView2 is missing");
            MessageBox.Show(this, "Microsoft Edge WebView2 Runtime is missing.\nhttps://developer.microsoft.com/microsoft-edge/webview2", Title);
        }
    }

    /// Ctrl+Alt+H from any app.
    void RegisterHotKey()
    {
        nint handle = new WindowInteropHelper(this).Handle;
        HwndSource.FromHwnd(handle)!.AddHook((nint _, int message, nint _, nint _, ref bool handled) =>
        {
            if (message == 0x312) { overlay.Toggle(); handled = true; }
            return 0;
        });
        if (!Native.RegisterHotKey(handle, 1, 1 | 2 | 0x4000, 'H')) Log.Write("Ctrl+Alt+H is used by another app");
    }

    // ---- controllers

    void OnPress(Side side, string button)
    {
        Log.Write($"{side}: {button}");
        Send(new { type = "press", side = SideName(side), button });
        presses.Down(button);
    }

    /// Returns how to end an action that lasts as long as the button.
    Action? StartAction(string action)
    {
        Log.Write($"action {action}");
        if (action == "hud_toggle") { overlay.Toggle(); return null; }
        Action? release = Keys.Start(action, watcher.Window);
        if (action is "shift_up" or "shift_down") watcher.GearChanged();
        return release;
    }

    async void OnController(Side side, ControllerState state)
    {
        SendState(side, state);
        if (state.Battery is <= 15 and int battery && lowBattery.Add(side)) overlay.Toast(Settings.Text($"low_{SideName(side)}", battery));
        if (state.Status != "disconnected") return;
        // warn during a ride only, and not for a short cut
        await Task.Delay(10000);
        if (watcher.IsRiding && controllers[side].Status is "disconnected" or "scanning") overlay.Toast(Settings.Text($"lost_{SideName(side)}"));
    }

    static string SideName(Side side) => side == Side.Left ? "left" : "right";

    // ---- page

    void Send(object message)
    {
        if (PageReady) _ = web.CoreWebView2.ExecuteScriptAsync($"receive({JsonSerializer.Serialize(message)})");
    }

    void SendConfig() => Send(new
    {
        type = "config", mapping = Settings.Buttons, defaults = Settings.Defaults, actions = Settings.Actions, texts = Settings.Texts,
        language = Settings.Language, languages = Settings.Languages, version = Settings.Version, update = updates.Version, autoOpen = Settings.AutoOpen,
    });

    void SendState(Side side, ControllerState state) =>
        Send(new { type = "state", puck = new { side = SideName(side), status = state.Status, battery = state.Battery, pressed = state.Pressed } });

    void ShowAll()
    {
        PageReady = true;
        Log.Write("window ready");
        SendConfig();
        Send(new { type = "game", state = watcher.State });
        foreach (Side side in Enum.GetValues<Side>()) SendState(side, controllers[side]);
    }

    void OnMessage(object? sender, CoreWebView2WebMessageReceivedEventArgs e)
    {
        using JsonDocument message = JsonDocument.Parse(e.WebMessageAsJson);
        JsonElement body = message.RootElement;
        switch (body.GetProperty("type").GetString())
        {
            case "mapping":
                try { Settings.SetButtons(body.GetProperty("mapping").Deserialize<Dictionary<string, string>>()!); }
                catch (Exception error) when (error is IOException or UnauthorizedAccessException) { MessageBox.Show(this, Settings.Text("save_failed"), Title); }
                SendConfig();
                break;
            case "language":
                Settings.Language = body.GetProperty("language").GetString()!;
                SendConfig();
                break;
            case "auto-open":
                Settings.AutoOpen = body.GetProperty("on").GetBoolean();
                break;
            case "open-game":
                if (!Game.Open()) MessageBox.Show(this, Settings.Text("game_missing"), Title);
                break;
            case "releases":
                Process.Start(new ProcessStartInfo(updates.Page) { UseShellExecute = true });
                break;
        }
    }
}
