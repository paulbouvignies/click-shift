// The MyWhoosh window: finding it, taking its picture and reading the values.
using System.Diagnostics;
using System.IO;
using System.Runtime.InteropServices;
using Windows.Graphics.Capture;
using Windows.Graphics.DirectX;
using Windows.Graphics.DirectX.Direct3D11;
using Windows.Graphics.Imaging;
using Windows.Security.Cryptography;
using WinRT;

namespace ClickShift;

static class Game
{
    /// Biggest visible window of a program whose name starts with "MyWhoosh", or 0.
    public static nint Window
    {
        get
        {
            var processes = new HashSet<uint>();
            foreach (Process process in Process.GetProcesses())
                using (process)
                    if (process.ProcessName.StartsWith("MyWhoosh", StringComparison.OrdinalIgnoreCase)) processes.Add((uint)process.Id);
            if (processes.Count == 0) return 0;
            nint best = 0;
            long area = 600 * 300;
            Native.EnumWindows((window, _) =>
            {
                Native.GetWindowThreadProcessId(window, out uint id);
                if (processes.Contains(id) && Native.IsWindowVisible(window) && Native.GetClientRect(window, out var rect)
                    && (long)rect.Width * rect.Height > area) (best, area) = (window, (long)rect.Width * rect.Height);
                return true;
            }, 0);
            return best;
        }
    }

    public static bool IsInFront(nint window) => window != 0 && Native.GetForegroundWindow() == window;

    /// Open MyWhoosh, or bring it to the front. Works for the Microsoft Store and the classic installation.
    public static bool Open()
    {
        nint window = Window;
        if (window != 0)
        {
            if (Native.IsIconic(window)) Native.ShowWindow(window, 9);  // restore
            return Native.SetForegroundWindow(window);
        }
        try
        {
            dynamic shell = Activator.CreateInstance(Type.GetTypeFromProgID("Shell.Application")!)!;
            foreach (dynamic item in shell.NameSpace("shell:AppsFolder").Items())
                if (((string)item.Name).StartsWith("MyWhoosh", StringComparison.OrdinalIgnoreCase)) { item.InvokeVerb("open"); return true; }
        }
        catch (Exception e) { Log.Write($"open MyWhoosh: {e.Message}"); }
        return false;
    }
}

/// Pictures of one window, even when other windows cover it. A minimised window gives none.
sealed class WindowCapture : IDisposable
{
    [ComImport, Guid("3628E81B-3CAC-4C60-B7F4-23CE0E0C3356"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IItemInterop
    {
        nint CreateForWindow(nint window, in Guid type);
        nint CreateForMonitor(nint monitor, in Guid type);
    }

    static readonly Guid ItemType = new("79C3F95B-31F7-4EC2-A464-632EF5D30760"), DxgiDevice = new("54EC77FA-1377-44E6-8C32-88FD5F44C84C");
    static readonly IDirect3DDevice device = CreateDevice();

    public nint Window { get; }
    public bool Closed { get; private set; }
    readonly Direct3D11CaptureFramePool pool;
    readonly GraphicsCaptureSession session;
    readonly object gate = new();
    Windows.Graphics.SizeInt32 size;
    TaskCompletionSource<Direct3D11CaptureFrame>? wanted;

    public WindowCapture(nint window)
    {
        Window = window;
        nint pointer = GraphicsCaptureItem.As<IItemInterop>().CreateForWindow(window, ItemType);
        GraphicsCaptureItem item = GraphicsCaptureItem.FromAbi(pointer);
        Marshal.Release(pointer);
        item.Closed += (_, _) => Closed = true;
        size = item.Size;
        pool = Direct3D11CaptureFramePool.CreateFreeThreaded(device, DirectXPixelFormat.B8G8R8A8UIntNormalized, 2, size);
        pool.FrameArrived += OnFrame;
        session = pool.CreateCaptureSession(item);
        session.IsCursorCaptureEnabled = false;
        // no yellow frame around the game, where Windows allows it (Windows 11)
        if (Windows.Foundation.Metadata.ApiInformation.IsPropertyPresent("Windows.Graphics.Capture.GraphicsCaptureSession", "IsBorderRequired"))
            try { session.IsBorderRequired = false; } catch (UnauthorizedAccessException) { }
        session.StartCapture();
    }

    static IDirect3DDevice CreateDevice()
    {
        const uint bgra = 0x20, sdk = 7;
        int result = Native.D3D11CreateDevice(0, 1, 0, bgra, 0, 0, sdk, out nint d3d, 0, 0);
        if (result < 0) result = Native.D3D11CreateDevice(0, 5, 0, bgra, 0, 0, sdk, out d3d, 0, 0);  // without a graphics card
        Marshal.ThrowExceptionForHR(result);
        Marshal.ThrowExceptionForHR(Marshal.QueryInterface(d3d, in DxgiDevice, out nint dxgi));
        Marshal.ThrowExceptionForHR(Native.CreateDirect3D11DeviceFromDXGIDevice(dxgi, out nint graphics));
        IDirect3DDevice created = MarshalInterface<IDirect3DDevice>.FromAbi(graphics);
        Marshal.Release(graphics);
        Marshal.Release(dxgi);
        Marshal.Release(d3d);
        return created;
    }

    void OnFrame(Direct3D11CaptureFramePool sender, object args)
    {
        Direct3D11CaptureFrame? frame = sender.TryGetNextFrame();
        if (frame == null) return;
        lock (gate)
        {
            if (frame.ContentSize.Width != size.Width || frame.ContentSize.Height != size.Height)
            {
                size = frame.ContentSize;
                frame.Dispose();
                if (size.Width > 0 && size.Height > 0) sender.Recreate(device, DirectXPixelFormat.B8G8R8A8UIntNormalized, 2, size);
                return;
            }
            // the game draws many times per second: drop every frame that nobody asked for
            if (wanted?.TrySetResult(frame) != true) frame.Dispose();
            wanted = null;
        }
    }

    /// The inside of the window, without its title bar. Null when the window shows nothing new for a while.
    public async Task<Pixels?> Picture()
    {
        var next = new TaskCompletionSource<Direct3D11CaptureFrame>(TaskCreationOptions.RunContinuationsAsynchronously);
        lock (gate) wanted = next;
        if (await Task.WhenAny(next.Task, Task.Delay(1500)) != next.Task)
        {
            lock (gate) wanted = null;
            if (!next.Task.IsCompleted) return null;
        }
        using Direct3D11CaptureFrame frame = await next.Task;
        using SoftwareBitmap raw = await SoftwareBitmap.CreateCopyFromSurfaceAsync(frame.Surface);
        using SoftwareBitmap bitmap = SoftwareBitmap.Convert(raw, BitmapPixelFormat.Bgra8, BitmapAlphaMode.Premultiplied);
        int width = bitmap.PixelWidth, height = bitmap.PixelHeight;
        var buffer = new Windows.Storage.Streams.Buffer((uint)(width * height * 4));
        bitmap.CopyToBuffer(buffer);
        CryptographicBuffer.CopyToByteArray(buffer, out byte[] bytes);
        return Inside(new Pixels(width, height, bytes));
    }

    Pixels Inside(Pixels all)
    {
        var corner = new Native.Point();
        if (Native.DwmGetWindowAttribute(Window, 9, out Native.Rect frame, Marshal.SizeOf<Native.Rect>()) != 0  // visible frame
            || !Native.GetClientRect(Window, out Native.Rect client) || !Native.ClientToScreen(Window, ref corner)) return all;
        int left = corner.X - frame.Left, top = corner.Y - frame.Top;
        if (left < 0 || top < 0 || client.Width < 1 || client.Height < 1
            || left + client.Width > all.Width || top + client.Height > all.Height) return all;
        if (left == 0 && top == 0 && client.Width == all.Width && client.Height == all.Height) return all;
        var bytes = new byte[client.Width * client.Height * 4];
        for (int y = 0; y < client.Height; y++)
            Array.Copy(all.Bytes, ((y + top) * all.Width + left) * 4, bytes, y * client.Width * 4, client.Width * 4);
        return new Pixels(client.Width, client.Height, bytes);
    }

    public void Dispose()
    {
        pool.FrameArrived -= OnFrame;
        session.Dispose();
        pool.Dispose();
    }
}

/// Reads the game every second, and right after each gear change. Events come on the thread that calls Run.
sealed class GameWatcher(Reader reader)
{
    const int Interval = 1000, ShiftDelay = 250, MinWidth = 1280;
    static readonly TimeSpan Hold = TimeSpan.FromSeconds(4);

    /// closed, waiting, reading, small or error: shown in the window.
    public string State { get; private set; } = "closed";
    public bool IsRiding => State is "reading" or "small";
    public nint Window { get; private set; }
    public event Action<string>? StateChanged;
    public event Action<RideValues>? ValuesRead;

    readonly Dictionary<string, (string Text, DateTime At)> last = [];
    (Profile Profile, DateTime At)? lastProfile;
    TaskCompletionSource shifted = new();
    WindowCapture? capture;

    public void GearChanged() => shifted.TrySetResult();

    public async Task Run()
    {
        while (true)
        {
            string state;
            try { state = await ReadOnce(); }
            catch (Exception e)  // the reading must never stop the shifting
            {
                if (State != "error") Log.Write($"game: {e}");
                capture?.Dispose();
                capture = null;
                state = "error";
            }
            if (state != State)
            {
                State = state;
                Log.Write($"game {state}");
                StateChanged?.Invoke(state);
            }
            if (await Task.WhenAny(shifted.Task, Task.Delay(Interval)) == shifted.Task) await Task.Delay(ShiftDelay);
            if (shifted.Task.IsCompleted) shifted = new();
        }
    }

    async Task<string> ReadOnce()
    {
        Window = await Task.Run(() => Game.Window);
        if (capture != null && (capture.Closed || capture.Window != Window))
        {
            capture.Dispose();
            capture = null;
        }
        if (Window == 0) return "closed";
        capture ??= new WindowCapture(Window);
        WindowCapture current = capture;
        (RideValues? values, int width) = await Task.Run(async () =>
            await current.Picture() is Pixels picture ? (reader.Read(picture), picture.Width) : (null, 0));
        if (values is not { IsRide: true }) return "waiting";
        ValuesRead?.Invoke(Held(values));
        return width < MinWidth ? "small" : "reading";
    }

    /// Fill the gaps with recent values.
    RideValues Held(RideValues values)
    {
        DateTime now = DateTime.UtcNow;
        foreach (string name in RideValues.Names)
        {
            if (values[name] is string text) last[name] = (text, now);
            else if (last.TryGetValue(name, out var old) && now - old.At < Hold) values[name] = old.Text;
        }
        if (values.Profile != null) lastProfile = (values.Profile, now);
        else if (lastProfile is { } old && now - old.At < Hold) values.Profile = old.Profile;
        return values;
    }
}
