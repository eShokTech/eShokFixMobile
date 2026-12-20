using System.Drawing;
using System.Drawing.Printing;
using System.Security.Cryptography;
using System.Text.Json;
using Microsoft.AspNetCore.Http.Json;

var builder = WebApplication.CreateBuilder(args);
builder.Host.UseWindowsService(options => options.ServiceName = "eShokFix Printer Bridge");
var port = builder.Configuration.GetValue<int>("Bridge:Port", 8787);
builder.WebHost.ConfigureKestrel(options => options.ListenAnyIP(port));
builder.Services.AddSingleton<BridgeSettingsStore>();
builder.Services.AddSingleton<WindowsPrinterService>();
builder.Services.Configure<JsonOptions>(options =>
    options.SerializerOptions.PropertyNamingPolicy = JsonNamingPolicy.CamelCase);

var app = builder.Build();
app.Use(async (context, next) =>
{
    if (context.Request.Path == "/health") { await next(); return; }
    var settings = context.RequestServices.GetRequiredService<BridgeSettingsStore>().Read();
    var supplied = context.Request.Headers["X-eShok-Token"].ToString();
    var expectedBytes = System.Text.Encoding.UTF8.GetBytes(settings.ApiToken);
    var suppliedBytes = System.Text.Encoding.UTF8.GetBytes(supplied);
    if (expectedBytes.Length == 0 || suppliedBytes.Length != expectedBytes.Length ||
        !CryptographicOperations.FixedTimeEquals(expectedBytes, suppliedBytes))
    {
        context.Response.StatusCode = StatusCodes.Status401Unauthorized;
        await context.Response.WriteAsJsonAsync(new { error = "Unauthorized" });
        return;
    }
    await next();
});

app.MapGet("/health", () => Results.Ok(new { status = "ok", service = "eShokFix Printer Bridge", version = "1.0.0" }));
app.MapGet("/api/v1/printers", () =>
{
    var printers = PrinterSettings.InstalledPrinters.Cast<string>()
        .OrderBy(name => name, StringComparer.OrdinalIgnoreCase)
        .Select(name => new { name, isDefault = new PrinterSettings { PrinterName = name }.IsDefaultPrinter })
        .ToArray();
    return Results.Ok(new { printers });
});
app.MapGet("/api/v1/assignments", (BridgeSettingsStore store) =>
    Results.Ok(new { assignments = store.Read().Assignments }));
app.MapPut("/api/v1/assignments", (AssignmentRequest request, BridgeSettingsStore store) =>
{
    var installed = PrinterSettings.InstalledPrinters.Cast<string>().ToHashSet(StringComparer.OrdinalIgnoreCase);
    foreach (var pair in request.Assignments)
    {
        if (!new[] { "pos", "service", "labels" }.Contains(pair.Key, StringComparer.OrdinalIgnoreCase))
            return Results.BadRequest(new { error = $"Unsupported destination: {pair.Key}" });
        if (!string.IsNullOrWhiteSpace(pair.Value) && !installed.Contains(pair.Value))
            return Results.BadRequest(new { error = $"Printer not installed: {pair.Value}" });
    }
    var current = store.Read();
    store.Write(current with { Assignments = request.Assignments });
    return Results.Ok(new { assignments = store.Read().Assignments });
});
app.MapPost("/api/v1/print", (PrintRequest request, BridgeSettingsStore store, WindowsPrinterService printer) =>
{
    if (!new[] { "pos", "service", "labels" }.Contains(request.Destination, StringComparer.OrdinalIgnoreCase))
        return Results.BadRequest(new { error = "Destination must be pos, service or labels." });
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
        printer.PrintImage(printerName, bytes, request.JobName ?? $"eShokFix-{request.Destination}", request.Copies is > 0 and <= 5 ? request.Copies : 1, request.Landscape);
        return Results.Ok(new { status = "queued", printer = printerName, destination = request.Destination });
    }
    catch (FormatException) { return Results.BadRequest(new { error = "Invalid base64 image." }); }
    catch (Exception error) { return Results.Problem(title: "Print failed", detail: error.Message, statusCode: 500); }
});
app.Run();

record AssignmentRequest(Dictionary<string, string> Assignments);
record PrintRequest(string Destination, string ContentType, string DataBase64, string? JobName, int Copies = 1, bool Landscape = false);
record BridgeSettings(int Port, string ApiToken, Dictionary<string, string> Assignments);

sealed class BridgeSettingsStore
{
    private readonly string _directory = Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.CommonApplicationData), "eShokFix", "PrinterBridge");
    private string FilePath => Path.Combine(_directory, "bridge.json");
    public BridgeSettings Read()
    {
        Directory.CreateDirectory(_directory);
        if (!File.Exists(FilePath))
            return new BridgeSettings(8787, "", new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase));
        return JsonSerializer.Deserialize<BridgeSettings>(File.ReadAllText(FilePath),
            new JsonSerializerOptions { PropertyNameCaseInsensitive = true })
            ?? new BridgeSettings(8787, "", new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase));
    }
    public void Write(BridgeSettings settings)
    {
        Directory.CreateDirectory(_directory);
        var temporary = FilePath + ".tmp";
        File.WriteAllText(temporary, JsonSerializer.Serialize(settings, new JsonSerializerOptions { WriteIndented = true }));
        File.Move(temporary, FilePath, true);
    }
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
