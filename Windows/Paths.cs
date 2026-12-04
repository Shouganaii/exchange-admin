namespace ExchangeAdmin;

/// Where things live. The exe itself never writes next to itself, so it can run from a
/// USB stick, Downloads or a read-only share; each Windows user gets their own data.
internal static class Paths
{
    /// Extracted payload (engine scripts, interface, modules), next to the extracted app files.
    public static string Payload => Path.Combine(AppContext.BaseDirectory, "Payload");
    public static string Engine => Path.Combine(Payload, "Engine");
    public static string Ui => Path.Combine(Payload, "ui");
    public static string Modules => Path.Combine(Payload, "Modules");

    /// %LOCALAPPDATA%\Exchange Admin: activity log, reports, license, browser profile.
    public static string Data
    {
        get
        {
#if XA_TESTING
            var test = Environment.GetEnvironmentVariable("XA_DATA");
            if (!string.IsNullOrEmpty(test)) return Directory.CreateDirectory(test).FullName;
#endif
            return Directory.CreateDirectory(Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Exchange Admin")).FullName;
        }
    }

    /// Documents\Exchange Admin: the users_distro / users_calendar workbooks.
    public static string Workspace
    {
        get
        {
#if XA_TESTING
            var test = Environment.GetEnvironmentVariable("XA_WORKSPACE");
            if (!string.IsNullOrEmpty(test)) return Directory.CreateDirectory(test).FullName;
#endif
            var root = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.MyDocuments), "Exchange Admin");
            Directory.CreateDirectory(Path.Combine(root, "DistributionList"));
            Directory.CreateDirectory(Path.Combine(root, "SharedCalendar"));
            return root;
        }
    }

    public static string WebViewData => Directory.CreateDirectory(Path.Combine(Data, "WebView2")).FullName;
    public static string EngineLog => Path.Combine(Directory.CreateDirectory(Path.Combine(Data, "Logs")).FullName, "engine.log");
}
