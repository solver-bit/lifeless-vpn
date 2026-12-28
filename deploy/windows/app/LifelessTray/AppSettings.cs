using System.IO;
using System.Text.Json;

namespace LifelessTray;

public sealed class AppSettings
{
    /// <summary>"quic" или "tcp".</summary>
    public string Transport { get; set; } = "quic";

    /// <summary>Подключаться автоматически при запуске приложения.</summary>
    public bool AutoConnect { get; set; } = true;
}

public static class SettingsStore
{
    private static readonly JsonSerializerOptions JsonOptions = new() { WriteIndented = true };

    public static string FilePath => Path.Combine(AppLog.DataDir, "settings.json");

    public static AppSettings Load()
    {
        try
        {
            if (File.Exists(FilePath))
            {
                var s = JsonSerializer.Deserialize<AppSettings>(File.ReadAllText(FilePath));
                if (s != null)
                {
                    s.Transport = s.Transport == "tcp" ? "tcp" : "quic";
                    return s;
                }
            }
        }
        catch
        {
            // битый settings.json — берём значения по умолчанию
        }
        return new AppSettings();
    }

    public static void Save(AppSettings settings)
    {
        try
        {
            Directory.CreateDirectory(AppLog.DataDir);
            File.WriteAllText(FilePath, JsonSerializer.Serialize(settings, JsonOptions));
        }
        catch
        {
            // не критично
        }
    }
}
