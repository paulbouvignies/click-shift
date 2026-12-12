// Tells a press, a double press and a long press apart. The rules are explained in app/Presses.swift.
namespace ClickShift;

sealed class Presses
{
    public const double DoubleDelay = 0.3, LongDelay = 0.5, TapLength = 0.25;  // seconds

    /// Action of a button. The names are "a", "a:double" and "a:long".
    public Func<string, string?> Action = _ => null;
    /// Start an action. Returns what to do when the button is released, for an action that lasts.
    public Func<string, Action?> Start = _ => null;
    /// Run something later, on the same thread. Returns a way to cancel it. Replaced in the tests.
    public Func<double, Action, Action> Later = (delay, work) =>
    {
        bool cancelled = false;
        async void Wait()
        {
            await Task.Delay(TimeSpan.FromSeconds(delay));
            if (!cancelled) work();
        }
        Wait();
        return () => cancelled = true;
    };

    abstract record State
    {
        public sealed record Waiting(Action Cancel) : State;  // held down, not long enough yet for a long press
        public sealed record Tapped(Action Cancel) : State;   // released, a second press can come
        public sealed record Started(Action? Release) : State;
    }
    readonly Dictionary<string, State> states = [];

    public void Down(string button)
    {
        string? twice = Action($"{button}:double"), hold = Action($"{button}:long");
        states.Remove(button, out State? before);
        End(before);
        if (before is State.Tapped && twice != null) Begin(twice, button);
        else if (twice == null && hold == null) Begin(Action(button), button);
        else states[button] = new State.Waiting(Later(LongDelay, () => Begin(hold ?? Action(button), button)));
    }

    public void Up(string button)
    {
        if (!states.Remove(button, out State? before)) return;
        End(before);
        if (before is not State.Waiting) return;
        if (Action($"{button}:double") == null) { Tap(button); return; }
        states[button] = new State.Tapped(Later(DoubleDelay, () =>
        {
            states.Remove(button);
            Tap(button);
        }));
    }

    /// Let go of everything, before the app closes.
    public void ReleaseAll()
    {
        foreach (State state in states.Values) End(state);
        states.Clear();
    }

    static void End(State? state)
    {
        if (state is State.Waiting waiting) waiting.Cancel();
        else if (state is State.Tapped tapped) tapped.Cancel();
        else if (state is State.Started started) started.Release?.Invoke();
    }

    void Begin(string? action, string button) => states[button] = new State.Started(action == null ? null : Start(action));

    void Tap(string button)
    {
        if (Action(button) is string action && Start(action) is Action release) Later(TapLength, release);
    }
}
