using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Windows.Interop;
using UWSCSharp.Core;
using UWSCSharp.Windows;
using static UWSCSharp.Windows.NativeInputSender;

namespace UWSCSharp.Wpf;

internal static class ScriptHotkeyPauseVerification
{
    // OSの一時停止キーと通知を使い、停止済みの状態で配送が保留されることを確認します。
    internal static async Task<string[]> RunAsync(MainWindow window)
    {
        var playback = new MainWindow.PlaybackVerificationAccess(window);
        List<string> checks = [];
        foreach (int key in new[] { 122, 0 })
        {
            Task<int> run = window.RunCommandLineAsync($$"""
                IF !SETHOTKEY({{key}},6,"Pressed") THEN EXITEXIT(99)
                PRINT "pause-hotkey-ready"
                WHILE TRUE
                    SLEEP(0.02)
                WEND
                PROCEDURE Pressed()
                    PRINT "pause-hotkey-delivered"
                    EXITEXIT(7)
                FEND
                """, new ScriptRunOptions([]));
            try
            {
                await WaitAsync(() => playback.Output.Contains("pause-hotkey-ready", StringComparison.Ordinal));
                window.Activate();
                if (Native.GetForegroundWindow() != new WindowInteropHelper(window).Handle)
                {
                    throw new InvalidOperationException("検証画面を入力先にできません。");
                }

                await SendPauseProbeAsync([CreateKeyboardInput(164, 0), CreateKeyboardInput(120, 0),
                    CreateKeyboardInput(120, 2), CreateKeyboardInput(164, 2)]);
                await WaitAsync(() => playback.IsPaused);
                List<Native.Input> inputs = [CreateKeyboardInput(162, 0), CreateKeyboardInput(160, 0)];
                if (key != 0)
                {
                    inputs.Add(CreateKeyboardInput((ushort)key, 0));
                    inputs.Add(CreateKeyboardInput((ushort)key, 2));
                }

                inputs.Add(CreateKeyboardInput(160, 2));
                inputs.Add(CreateKeyboardInput(162, 2));
                await SendPauseProbeAsync([.. inputs]);
                await Task.Delay(300);
                if (run.IsCompleted || !playback.IsPaused
                    || playback.Output.Contains("pause-hotkey-delivered", StringComparison.Ordinal))
                {
                    throw new InvalidOperationException("一時停止中に通知が配送されました。");
                }

                await SendPauseProbeAsync([CreateKeyboardInput(164, 0), CreateKeyboardInput(120, 0),
                    CreateKeyboardInput(120, 2), CreateKeyboardInput(164, 2)]);
                int exit = await run.WaitAsync(TimeSpan.FromSeconds(10));
                if (exit != 7 || !playback.Output.Contains("pause-hotkey-delivered", StringComparison.Ordinal))
                {
                    throw new InvalidOperationException($"再開後の通知を確認できません: {exit}");
                }

                checks.Add($"paused-hotkey-{key}-delivered-after-resume");
            }
            finally
            {
                // 途中失敗でも注入したキーを解放し、実行の取消と回収を行います。
                try
                {
                    await SendPauseProbeAsync([CreateKeyboardInput(120, 2), CreateKeyboardInput(122, 2),
                        CreateKeyboardInput(160, 2), CreateKeyboardInput(162, 2), CreateKeyboardInput(164, 2)]);
                }
                finally
                {
                    playback.RequestStop();
                    await run.WaitAsync(TimeSpan.FromSeconds(10));
                }
            }

            async Task WaitAsync(Func<bool> ready)
            {
                var elapsed = Stopwatch.StartNew();
                while (!ready())
                {
                    if (run.IsCompleted || elapsed.Elapsed > TimeSpan.FromSeconds(10))
                    {
                        throw new InvalidOperationException("一時停止検証の準備が完了しません。");
                    }

                    await Task.Delay(10);
                }
            }
        }

        return [.. checks];
    }

    private static Task SendPauseProbeAsync(Native.Input[] inputs) => Task.Run(() =>
    {
        if (Native.SendInput((uint)inputs.Length, inputs, Marshal.SizeOf<Native.Input>()) != inputs.Length)
        {
            throw new InvalidOperationException("検証用キーを送信できません。");
        }
    });
}
