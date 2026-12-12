// Finds the two controllers, keeps them connected and reports their buttons.
// The rules are explained in app/Controllers.swift. Everything runs on the thread that calls Start.
using System.Collections.Concurrent;
using System.Windows.Threading;
using Windows.Devices.Bluetooth;
using Windows.Devices.Bluetooth.Advertisement;
using Windows.Devices.Bluetooth.GenericAttributeProfile;
using Windows.Devices.Radios;
using Windows.Security.Cryptography;

namespace ClickShift;

sealed record ControllerState(string Status = "scanning", int? Battery = null)
{
    public HashSet<string> Pressed { get; init; } = [];
}

sealed class Controllers
{
    static readonly Guid Events = new("00000002-19ca-4651-86e5-fa29dcdd09d1");
    static readonly Guid Input = new("00000003-19ca-4651-86e5-fa29dcdd09d1");
    static readonly Guid Answers = new("00000004-19ca-4651-86e5-fa29dcdd09d1");
    static readonly TimeSpan LeftResetInterval = TimeSpan.FromSeconds(40);

    public event Action<Side, ControllerState>? Changed;
    public event Action<Side, string>? Pressed;
    public event Action<Side, string>? Released;  // also when the controller is lost

    readonly Dictionary<Side, ControllerState> states = new() { [Side.Left] = new(), [Side.Right] = new() };
    readonly ConcurrentDictionary<Side, TaskCompletionSource<BluetoothLEAdvertisementReceivedEventArgs>> wanted = new();
    readonly BluetoothLEAdvertisementWatcher watcher = new() { ScanningMode = BluetoothLEScanningMode.Active };
    readonly Dispatcher dispatcher = Dispatcher.CurrentDispatcher;

    public ControllerState this[Side side] => states[side];

    public void Start()
    {
        watcher.Received += (_, args) => OnAdvertisement(args);
        _ = Run(Side.Left);
        _ = Run(Side.Right);
    }

    void OnAdvertisement(BluetoothLEAdvertisementReceivedEventArgs args)
    {
        foreach (BluetoothLEManufacturerData data in args.Advertisement.ManufacturerData)
        {
            if (data.CompanyId != Protocol.Manufacturer) continue;
            CryptographicBuffer.CopyToByteArray(data.Data, out byte[] bytes);
            if (Protocol.SideOf(bytes ?? []) is Side side && wanted.TryRemove(side, out var search)) search.TrySetResult(args);
        }
    }

    void Set(Side side, Func<ControllerState, ControllerState> change)
    {
        ControllerState old = states[side], now = change(old);
        if (old.Status == now.Status && old.Battery == now.Battery && old.Pressed.SetEquals(now.Pressed)) return;
        states[side] = now;
        foreach (string button in old.Pressed.Except(now.Pressed).Order().ToList()) Released?.Invoke(side, button);
        Changed?.Invoke(side, now);
    }

    async Task Run(Side side)
    {
        while (true)
        {
            string ended = "disconnected";
            try
            {
                if (!await BluetoothIsOn())
                {
                    Set(side, s => s with { Status = "off", Pressed = [] });
                    await Task.Delay(2000);
                    continue;
                }
                if (states[side].Status == "off") Set(side, s => s with { Status = "scanning" });
                ulong? address = await Find(side);
                if (address == null)
                {
                    // a restarting controller is shown as connected, unless it does not come back
                    if (states[side].Status == "resetting") Set(side, s => s with { Status = "disconnected" });
                    continue;
                }
                if (await Session(side, address.Value)) ended = "resetting";
            }
            catch (Exception e) { Log.Write($"{side}: {e.Message}"); }
            Set(side, s => s with { Status = ended, Pressed = [] });
            await Task.Delay(1000);
        }
    }

    static async Task<bool> BluetoothIsOn()
    {
        BluetoothAdapter? adapter = await BluetoothAdapter.GetDefaultAsync();
        if (adapter == null) return false;
        Radio? radio = await adapter.GetRadioAsync();
        return radio?.State == RadioState.On;
    }

    /// Wait for the controller to show up: it does after a press on one of its buttons.
    async Task<ulong?> Find(Side side)
    {
        var search = new TaskCompletionSource<BluetoothLEAdvertisementReceivedEventArgs>(TaskCreationOptions.RunContinuationsAsynchronously);
        wanted[side] = search;
        if (watcher.Status is not (BluetoothLEAdvertisementWatcherStatus.Started)) watcher.Start();
        bool found = await Task.WhenAny(search.Task, Task.Delay(15000)) == search.Task;
        if (!found) wanted.TryRemove(side, out _);
        if (wanted.IsEmpty && watcher.Status == BluetoothLEAdvertisementWatcherStatus.Started) watcher.Stop();
        return found ? (await search.Task).BluetoothAddress : null;
    }

    /// One connection. Returns true when it ends with a restart of the left controller.
    async Task<bool> Session(Side side, ulong address)
    {
        Log.Write($"{side}: found, connecting");
        if (states[side].Status != "resetting") Set(side, s => s with { Status = "connecting" });
        using BluetoothLEDevice device = await BluetoothLEDevice.FromBluetoothAddressAsync(address) ?? throw new InvalidOperationException("no device");
        using GattSession session = await GattSession.FromDeviceIdAsync(device.BluetoothDeviceId);
        session.MaintainConnection = true;

        GattDeviceServicesResult services = await device.GetGattServicesAsync(BluetoothCacheMode.Uncached);
        if (services.Status != GattCommunicationStatus.Success) throw new InvalidOperationException($"services {services.Status}");
        var found = new Dictionary<Guid, GattCharacteristic>();
        try
        {
            foreach (GattDeviceService service in services.Services)
            {
                GattCharacteristicsResult result = await service.GetCharacteristicsAsync(BluetoothCacheMode.Uncached);
                if (result.Status != GattCommunicationStatus.Success) continue;
                foreach (GattCharacteristic c in result.Characteristics) found.TryAdd(c.Uuid, c);
            }
            if (!found.TryGetValue(Input, out GattCharacteristic? input)) throw new InvalidOperationException("not a Click v2");

            var stopped = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            var gone = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            DateTime lastPress = DateTime.MinValue;
            device.ConnectionStatusChanged += (d, _) => { if (d.ConnectionStatus == BluetoothConnectionStatus.Disconnected) gone.TrySetResult(); };

            foreach (Guid id in new[] { Events, Answers })
            {
                if (!found.TryGetValue(id, out GattCharacteristic? source)) continue;
                source.ValueChanged += (_, args) =>
                {
                    CryptographicBuffer.CopyToByteArray(args.CharacteristicValue, out byte[] bytes);
                    Frame? frame = Protocol.Read(bytes ?? [], side);
                    if (frame is Frame.Stopped) stopped.TrySetResult();
                    if (frame is Frame.Buttons { Pressed.Count: > 0 }) lastPress = DateTime.UtcNow;
                    if (frame != null) dispatcher.BeginInvoke(() => { if (!gone.Task.IsCompleted) Receive(side, frame); });
                };
                var kind = source.CharacteristicProperties.HasFlag(GattCharacteristicProperties.Notify)
                    ? GattClientCharacteristicConfigurationDescriptorValue.Notify : GattClientCharacteristicConfigurationDescriptorValue.Indicate;
                GattCommunicationStatus status = await source.WriteClientCharacteristicConfigurationDescriptorAsync(kind);
                if (status != GattCommunicationStatus.Success) throw new InvalidOperationException($"notifications {status}");
            }
            foreach (byte[] greeting in Protocol.Greeting(side)) await Write(input, greeting);
            Log.Write($"{side}: connected");
            Set(side, s => s with { Status = "connected" });

            DateTime start = DateTime.UtcNow;
            while (true)
            {
                Task first = await Task.WhenAny(gone.Task, stopped.Task, Task.Delay(500));
                if (first == gone.Task)
                {
                    Log.Write($"{side}: connection ended");
                    return false;
                }
                DateTime now = DateTime.UtcNow;
                bool locked = stopped.Task.IsCompleted;
                if (side == Side.Right)
                {
                    if (locked) await Task.Delay(500);  // nothing to do for this one
                    continue;
                }
                // not while its buttons are in use, but soon enough for a button held since a long time
                double quiet = states[side].Pressed.Count == 0 ? 1.5 : 6;
                if (!locked && (now - start < LeftResetInterval || now - lastPress < TimeSpan.FromSeconds(quiet))) continue;
                Log.Write($"{side}: restart");
                Set(side, s => s with { Status = "resetting" });
                await Write(input, Protocol.Reset);
                await Task.WhenAny(gone.Task, Task.Delay(1000));
                gone.TrySetResult();  // ignore late frames
                return true;
            }
        }
        finally
        {
            // Windows keeps the connection open until every service is released
            foreach (GattDeviceService service in services.Services) service.Dispose();
        }
    }

    static async Task Write(GattCharacteristic input, byte[] data) =>
        await input.WriteValueAsync(CryptographicBuffer.CreateFromByteArray(data), GattWriteOption.WriteWithoutResponse);

    void Receive(Side side, Frame frame)
    {
        switch (frame)
        {
            case Frame.Stopped:
                Log.Write($"{side}: locked");
                Set(side, s => s with { Status = "locked" });
                break;
            case Frame.Battery battery:
                Set(side, s => s with { Battery = battery.Level });
                break;
            case Frame.Buttons buttons:
                foreach (string button in buttons.Pressed.Except(states[side].Pressed).Order().ToList()) Pressed?.Invoke(side, button);
                Set(side, s => s with { Pressed = buttons.Pressed });
                break;
        }
    }
}
