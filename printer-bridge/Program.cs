using System.Collections.Concurrent;
using System.Diagnostics;
using System.Drawing;
using System.Drawing.Printing;
using System.Security.Cryptography;
using System.Text.Json;
using Microsoft.AspNetCore.Http.Json;

var builder = WebApplication.CreateBuilder(args);
builder.Host.UseWindowsService(options => options.ServiceName = "eShokFix Printer Bridge");
var settingsPath = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.CommonApplicationData),
    "eShokFix", "PrinterBridge", "bridge.json");
var initial = BridgeSettingsStore.Load(settingsPath);
builder.WebHost.ConfigureKestrel(options => options.ListenAnyIP(initial.Port));
builder.Services.AddSingleton(new BridgeSettingsStore(settingsPath));
builder.Services.AddSingleton<WindowsPrinterService>();
builder.Services.AddSingleton<PrintJobRegistry>();
builder.Services.Configure<JsonOptions>(options =>
    options.SerializerOptions.PropertyNamingPolicy = JsonNamingPolicy.CamelCase);

var app = builder.Build();
app.Use(async (context, next) =>
{
    if (context.Request.Path == "/health") { await next(); return; }
    var settings = context.RequestServices.GetRequiredService<BridgeSettingsStore>().Read();
    // Accept the custom header used by Mobile and standard Bearer authentication.
    var supplied = context.Request.Headers["X-eShok-Token"].ToString();
    if (string.IsNullOrWhiteSpace(supplied))
    {
        var authorization = context.Request.Headers.Authorization.ToString();
        const string bearerPrefix = "Bearer ";
        if (authorization.StartsWith(bearerPrefix, StringComparison.OrdinalIgnoreCase))
            supplied = authorization[bearerPrefix.Length..].Trim();
    }
    if (!TokenMatches(settings.ApiToken, supplied))
    {
        context.Response.StatusCode = StatusCodes.Status401Unauthorized;
        await context.Response.WriteAsJsonAsync(new { error = "Unauthorized" });
        return;
    }
    await next();
});
app.MapGet("/health", (BridgeSettingsStore store) =>
{
    var s = store.Read();
    return Results.Ok(new { status = "ok", service = "eShokFix Printer Bridge", version = "1.1.0", port = s.Port });
});
app.MapGet("/api/v1/printers", () => Results.Ok(new
{
    printers = PrinterSettings.InstalledPrinters.Cast<string>().OrderBy(x => x, StringComparer.OrdinalIgnoreCase)
        .Select(name => new { name, isDefault = new PrinterSettings { PrinterName = name }.IsDefaultPrinter }).ToArray()
}));
app.MapGet("/api/v1/assignments", (BridgeSettingsStore store) =>
    Results.Ok(new { assignments = store.Read().Assignments }));
app.MapPut("/api/v1/assignments", async (HttpContext context, AssignmentRequest request, BridgeSettingsStore store) =>
{
    var settings = store.Read();
    if (!TokenMatches(settings.AdminToken, context.Request.Headers["X-eShok-Admin-Token"].ToString()))
        return Results.Unauthorized();
    var installed = PrinterSettings.InstalledPrinters.Cast<string>().ToHashSet(StringComparer.OrdinalIgnoreCase);
    foreach (var pair in request.Assignments)
    {
        if (!new[] { "pos", "service", "labels", "quote", "documents" }.Contains(pair.Key, StringComparer.OrdinalIgnoreCase))
            return Results.BadRequest(new { error = $"Unsupported destination: {pair.Key}" });
        if (!string.IsNullOrWhiteSpace(pair.Value) && !installed.Contains(pair.Value))
            return Results.BadRequest(new { error = $"Printer not installed: {pair.Value}" });
    }
    store.Write(settings with { Assignments = request.Assignments });
    return Results.Ok(new { assignments = store.Read().Assignments });
});
app.MapGet("/api/v1/diagnostics", (BridgeSettingsStore store, PrintJobRegistry jobs) =>
{
    var printers = PrinterSettings.InstalledPrinters.Cast<string>().ToArray();
    var settings = store.Read();
    return Results.Ok(new
    {
        status = "ok", version = "1.1.0", port = settings.Port,
        printerCount = printers.Length, printers,
        assignments = settings.Assignments,
        recentJobs = jobs.Recent()
    });
});
app.MapPost("/api/v1/print", (PrintRequest request, BridgeSettingsStore store,
    WindowsPrinterService printer, PrintJobRegistry jobs) =>
{
    if (!new[] { "pos", "service", "labels", "quote", "documents" }.Contains(request.Destination, StringComparer.OrdinalIgnoreCase))
        return Results.BadRequest(new { error = "Destination must be pos, service, labels, quote or documents." });
    if (request.ContentType is not ("image/png" or "image/jpeg"))
        return Results.BadRequest(new { error = "Only image/png and image/jpeg are supported." });
    if (string.IsNullOrWhiteSpace(request.DataBase64) || request.DataBase64.Length > 24 * 1024 * 1024)
        return Results.BadRequest(new { error = "Image payload is missing or too large." });
    var settings = store.Read();
    if (!settings.Assignments.TryGetValue(request.Destination, out var printerName) || string.IsNullOrWhiteSpace(printerName))
        return Results.Conflict(new { error = $"No printer assigned for destination {request.Destination}." });
    try
    {
        var bytes = Convert.FromBase64String(request.DataBase64);
        if (bytes.Length > 18 * 1024 * 1024) return Results.BadRequest(new { error = "Image exceeds 18 MB." });
        var id = jobs.Start(printerName, request.Destination, request.JobName ?? $"eShokFix-{request.Destination}");
        printer.PrintImage(printerName, bytes, request.JobName ?? $"eShokFix-{request.Destination}",
            request.Copies is > 0 and <= 5 ? request.Copies : 1, request.Landscape);
        jobs.Complete(id, "accepted_by_windows");
        return Results.Ok(new { id, status = "accepted_by_windows", printer = printerName, destination = request.Destination });
    }
    catch (FormatException) { return Results.BadRequest(new { error = "Invalid base64 image." }); }
    catch (Exception error) { return Results.Problem(title: "Print failed", detail: error.Message, statusCode: 500); }
});
app.Run();

static bool TokenMatches(string expected, string supplied)
{
    var a = System.Text.Encoding.UTF8.GetBytes(expected);
    var b = System.Text.Encoding.UTF8.GetBytes(supplied);
    return a.Length > 0 && a.Length == b.Length && CryptographicOperations.FixedTimeEquals(a, b);
}

record AssignmentRequest(Dictionary<string, string> Assignments);
record PrintRequest(string Destination, string ContentType, string DataBase64, string? JobName, int Copies = 1, bool Landscape = false);
record BridgeSettings(int Port, string ApiToken, string AdminToken, Dictionary<string, string> Assignments);

sealed class BridgeSettingsStore(string path)
{
    public BridgeSettings Read() => Load(path);
    public void Write(BridgeSettings settings)
    {
        Directory.CreateDirectory(Path.GetDirectoryName(path)!);
        var temporary = path + ".tmp";
        File.WriteAllText(temporary, JsonSerializer.Serialize(settings, new JsonSerializerOptions { WriteIndented = true }));
        File.Move(temporary, path, true);
    }
    public static BridgeSettings Load(string path)
    {
        if (!File.Exists(path))
            return new BridgeSettings(8790, "", "", new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase));
        return JsonSerializer.Deserialize<BridgeSettings>(File.ReadAllText(path),
            new JsonSerializerOptions { PropertyNameCaseInsensitive = true })
            ?? new BridgeSettings(8790, "", "", new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase));
    }
}
sealed class PrintJobRegistry
{
    private readonly ConcurrentQueue<object> _recent = new();
    public string Start(string printer, string destination, string name)
    {
        var id = Guid.NewGuid().ToString("N");
        _recent.Enqueue(new { id, printer, destination, name, status = "processing", at = DateTimeOffset.UtcNow });
        Trim(); return id;
    }
    public void Complete(string id, string status)
    {
        _recent.Enqueue(new { id, status, at = DateTimeOffset.UtcNow }); Trim();
    }
    public object[] Recent() => _recent.ToArray();
    private void Trim() { while (_recent.Count > 50) _recent.TryDequeue(out _); }
}
sealed class WindowsPrinterService
{
    public void PrintImage(string printerName, byte[] bytes, string jobName, int copies, bool landscape)
    {
        using var stream = new MemoryStream(bytes);
        using var image = Image.FromStream(stream, useEmbeddedColorManagement: false, validateImageData: true);
        using var document = new PrintDocument();
        document.DocumentName = jobName;
        document.PrinterSettings.PrinterName = printerName;
        document.PrinterSettings.Copies = (short)copies;
        document.DefaultPageSettings.Landscape = landscape;
        if (!document.PrinterSettings.IsValid) throw new InvalidOperationException($"Printer unavailable: {printerName}");
        document.PrintPage += (_, args) =>
        {
            var bounds = args.MarginBounds;
            var scale = Math.Min((double)bounds.Width / image.Width, (double)bounds.Height / image.Height);
            var target = new Rectangle(bounds.Left, bounds.Top,
                (int)Math.Round(image.Width * scale), (int)Math.Round(image.Height * scale));
            args.Graphics.DrawImage(image, target);
            args.HasMorePages = false;
        };
        document.Print();
    }
}