using System.IO;
using System.Text;

namespace LifelessTray;

/// <summary>
/// Простой файловый журнал оболочки. Пишет в
/// %LOCALAPPDATA%\Lifeless\logs\lifeless-tray.log.
/// </summary>
public static class AppLog
{
    private static readonly object Sync = new();
    private static readonly Encoding Utf8NoBom = new UTF8Encoding(false);

    public static string DataDir => Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Lifeless");

    public static string LogDir => Path.Combine(DataDir, "logs");
    public static string TrayLogPath => Path.Combine(LogDir, "lifeless-tray.log");
    public static string LifelessLogPath => Path.Combine(LogDir, "lifeless.log");
    public static string SingBoxLogPath => Path.Combine(LogDir, "sing-box.log");

    public static void Init()
    {
        try
        {
            Directory.CreateDirectory(LogDir);
            foreach (var p in new[] { TrayLogPath })
            {
                if (File.Exists(p) && new FileInfo(p).Length > 2 * 1024 * 1024)
                {
                    File.Delete(p);
                }
            }
        }
        catch
        {
            // журнал — не критичная часть
        }
    }

    public static void Info(string message) => Write("INFO", message);
    public static void Error(string message) => Write("ERROR", message);

    private static void Write(string level, string message)
    {
        try
        {
            lock (Sync)
            {
                Directory.CreateDirectory(LogDir);
                File.AppendAllText(
                    TrayLogPath,
                    $"{DateTime.Now:yyyy-MM-dd HH:mm:ss} [{level}] {message}{Environment.NewLine}",
                    Utf8NoBom);
            }
        }
        catch
        {
            // не роняем приложение из-за журнала
        }
    }

    /// <summary>Последние maxLines строк файла; читает, даже пока в него пишут.</summary>
    public static string ReadTail(string path, int maxLines)
    {
        try
        {
            if (!File.Exists(path)) return "";
            using var fs = new FileStream(path, FileMode.Open, FileAccess.Read,
                FileShare.ReadWrite | FileShare.Delete);
            using var sr = new StreamReader(fs, Encoding.UTF8);
            var lines = new List<string>();
            string? line;
            while ((line = sr.ReadLine()) != null)
            {
                lines.Add(line);
                if (lines.Count > maxLines * 2)
                {
                    lines.RemoveRange(0, lines.Count - maxLines);
                }
            }
            if (lines.Count > maxLines)
            {
                lines.RemoveRange(0, lines.Count - maxLines);
            }
            return string.Join(Environment.NewLine, lines);
        }
        catch
        {
            return "";
        }
    }
}
