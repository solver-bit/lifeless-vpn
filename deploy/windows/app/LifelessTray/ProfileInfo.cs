using System.IO;
using System.Text;

namespace LifelessTray;

/// <summary>
/// Читает адрес сервера из профиля lifeless, чтобы показать его в панели.
/// Понимает и открытую строку lifeless://..., и base64url-файл с несколькими
/// профилями, разделёнными символом U+0822.
/// </summary>
public static class ProfileInfo
{
    public const string DefaultAddress = "5.42.199.236:24443";

    public static string AddressFor(string profilePath)
    {
        try
        {
            if (!File.Exists(profilePath)) return DefaultAddress;
            var text = File.ReadAllText(profilePath).Trim();
            if (!text.StartsWith("lifeless://", StringComparison.Ordinal))
            {
                text = DecodeBase64Url(text);
            }
            if (!text.StartsWith("lifeless://", StringComparison.Ordinal)) return DefaultAddress;

            var first = text.Split('\u0822')[0];
            var q = first.IndexOf('?');
            if (q < 0) return DefaultAddress;
            foreach (var pair in first[(q + 1)..].Split('&'))
            {
                var eq = pair.IndexOf('=');
                if (eq <= 0) continue;
                if (pair[..eq] == "addr")
                {
                    var value = Uri.UnescapeDataString(pair[(eq + 1)..]);
                    return string.IsNullOrWhiteSpace(value) ? DefaultAddress : value;
                }
            }
        }
        catch
        {
            // повреждённый профиль — показываем адрес по умолчанию
        }
        return DefaultAddress;
    }

    private static string DecodeBase64Url(string s)
    {
        s = s.Trim().Replace('-', '+').Replace('_', '/');
        switch (s.Length % 4)
        {
            case 2: s += "=="; break;
            case 3: s += "="; break;
            case 1: return "";
        }
        return Encoding.UTF8.GetString(Convert.FromBase64String(s));
    }
}
