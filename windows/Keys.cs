// Sends keys to MyWhoosh and media keys to Windows.
using System.Runtime.InteropServices;

namespace ClickShift;

static class Keys
{
    static readonly Dictionary<string, ushort> Media = new()
    {
        ["volume_up"] = 0xAF, ["volume_down"] = 0xAE, ["mute"] = 0xAD, ["play_pause"] = 0xB3, ["next_track"] = 0xB0, ["previous_track"] = 0xB1,
    };
    static readonly Dictionary<string, string> Shortcuts = new() { ["shift_up"] = "k", ["shift_down"] = "i" };
    static readonly Dictionary<string, ushort> Named = new() { ["up"] = 0x26, ["down"] = 0x28, ["left"] = 0x25, ["right"] = 0x27, ["space"] = 0x20 };

    public static async Task Run(string action, nint game)
    {
        if (Media.TryGetValue(action, out ushort media))
        {
            Send(media, 1);       // extended key
            Send(media, 1 | 2);   // up
            return;
        }
        string? name = Shortcuts.GetValueOrDefault(action) ?? (action.StartsWith("key:") ? action[4..] : null);
        if (name == null || game == 0) return;
        ushort key = Code(name);
        uint scan = Native.MapVirtualKey(key, 0), extended = key is >= 0x25 and <= 0x28 ? 1u : 0;
        if (Game.IsInFront(game))
        {
            Send(key, extended);
            await Task.Delay(30);
            Send(key, extended | 2);
        }
        else
        {
            // Straight to the window when another app is in front. Not every game listens to this.
            nint down = (nint)(1 | scan << 16 | extended << 24);
            Native.PostMessage(game, 0x100, key, down);
            await Task.Delay(30);
            Native.PostMessage(game, 0x101, key, unchecked((nint)(down | 0xC0000000)));
        }
    }

    /// Key that types this character with the current keyboard layout, or the key of the number row for a digit.
    static ushort Code(string name)
    {
        if (Named.TryGetValue(name, out ushort code)) return code;
        char character = name[0];
        if (char.IsAsciiDigit(character)) return character;
        short found = Native.VkKeyScan(character);
        return found == -1 ? char.ToUpperInvariant(character) : (ushort)(found & 0xFF);
    }

    static void Send(ushort key, uint flags)
    {
        var input = new Native.Input { Type = 1, Key = new() { Key = key, Scan = (ushort)Native.MapVirtualKey(key, 0), Flags = flags } };
        if (Native.SendInput(1, [input], Marshal.SizeOf<Native.Input>()) == 0) Log.Write($"key {key} refused by Windows");
    }
}
