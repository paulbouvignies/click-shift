// What the Zwift Click v2 controllers send and expect. Same rules as app/Protocol.swift,
// where the notes about the protocol are.
namespace ClickShift;

public enum Side { Left, Right }

public abstract record Frame
{
    public sealed record Buttons(HashSet<string> Pressed) : Frame;
    public sealed record Battery(int Level) : Frame;
    public sealed record Stopped : Frame;  // locked by Zwift
}

public static class Protocol
{
    public const ushort Manufacturer = 0x094A;
    public static readonly byte[] Reset = [0x18];

    /// First byte after the manufacturer id.
    public static Side? SideOf(byte[] data) => data.Length == 0 ? null : data[0] switch { 0x0A => Side.Right, 0x0B => Side.Left, _ => null };

    // The left controller also relays the buttons of the right one: keep each side to its own.
    static readonly Dictionary<ulong, string> LeftButtons = new() { [0x1] = "left", [0x2] = "up", [0x4] = "right", [0x8] = "down", [0x100] = "minus" };
    static readonly Dictionary<ulong, string> RightButtons = new() { [0x10] = "a", [0x20] = "b", [0x40] = "y", [0x80] = "z", [0x1000] = "plus" };
    public static Dictionary<ulong, string> ButtonsOf(Side side) => side == Side.Left ? LeftButtons : RightButtons;

    /// Frames to send once connected.
    public static byte[][] Greeting(Side side)
    {
        byte[] rideOn = "RideOn"u8.ToArray();
        return side == Side.Left ? [[.. rideOn, 0x02, 0x03], [0xFF, 0x04, 0x00]] : [rideOn];
    }

    public static Frame? Read(byte[] data, Side side)
    {
        if (data is [0xFF, 0x05, 0x00, ..]) return new Frame.Stopped();
        if (data is [0x23, ..] && Field(1, data) is ulong map)
            return new Frame.Buttons([.. ButtonsOf(side).Where(b => (map & b.Key) == 0).Select(b => b.Value)]);
        if (data is [0x19, ..] && Field(2, data) is ulong level && level <= 100) return new Frame.Battery((int)level);
        return null;
    }

    /// Value of a number field in the protobuf message after the first byte.
    static ulong? Field(ulong wanted, byte[] data)
    {
        int at = 1;
        ulong? Number()
        {
            ulong result = 0;
            for (int shift = 0; at < data.Length && shift < 64; shift += 7)
            {
                byte b = data[at++];
                result |= (ulong)(b & 0x7F) << shift;
                if ((b & 0x80) == 0) return result;
            }
            return null;
        }
        while (Number() is ulong tag)
        {
            switch (tag & 7)
            {
                case 0:
                    if (Number() is not ulong value) return null;
                    if (tag >> 3 == wanted) return value;
                    break;
                case 2:
                    if (Number() is not ulong length || length > (ulong)(data.Length - at)) return null;
                    at += (int)length;
                    break;
                default:
                    return null;
            }
        }
        return null;
    }
}
