part of '../ui/app.dart';

class DirectPrinterService {
  static Future<List<BluetoothInfo>> pairedBluetoothPrinters() async {
    // Android 12+ requires both CONNECT and SCAN for the plugin's
    // paired-device query. Request them together to avoid a false "disabled" state.
    if (Platform.isAndroid) {
      final statuses = await [Permission.bluetoothConnect, Permission.bluetoothScan].request();
      if (statuses.values.any((status) => !status.isGranted)) {
        throw StateError('Concede los permisos de Dispositivos cercanos para eShokFix.');
      }
      final pluginPermission = await PrintBluetoothThermal.isPermissionBluetoothGranted;
      if (!pluginPermission) {
        throw StateError('Android no concedió el permiso Bluetooth. Revisa Ajustes > Aplicaciones > eShokFix > Permisos.');
      }
    }
    // Do not gate discovery on bluetoothEnabled: some Android vendor builds
    // report a stale false value even while the adapter is active. The bonded
    // device query is the authoritative operation and surfaces real permission
    // or adapter errors itself.
    return PrintBluetoothThermal.pairedBluetooths;
  }

  static Future<void> printPdfBluetooth(
    Uint8List pdfBytes, {
    required String macAddress,
    required String paperWidth,
  }) async {
    final bytes = await _escPosBytes(pdfBytes, paperWidth);
    final connected = await PrintBluetoothThermal.connect(macPrinterAddress: macAddress);
    if (!connected) throw StateError('No se pudo conectar con la impresora Bluetooth.');
    try {
      final sent = await PrintBluetoothThermal.writeBytes(bytes);
      if (!sent) throw StateError('La impresora Bluetooth no confirmó el envío.');
    } finally {
      await PrintBluetoothThermal.disconnect;
    }
  }

  static Future<void> printPdfNetwork(
    Uint8List pdfBytes, {
    required String host,
    required int port,
    required String paperWidth,
  }) async {
    final bytes = await _escPosBytes(pdfBytes, paperWidth);
    final socket = await Socket.connect(host, port, timeout: const Duration(seconds: 8));
    try {
      socket.add(bytes);
      await socket.flush().timeout(const Duration(seconds: 20));
    } finally {
      await socket.close();
    }
  }

  static Future<List<int>> _escPosBytes(Uint8List pdfBytes, String paperWidth) async {
    PdfRaster? raster;
    await for (final page in Printing.raster(pdfBytes, pages: const [0], dpi: 203)) {
      raster = page;
      break;
    }
    if (raster == null) throw StateError('No se pudo rasterizar el documento.');
    final png = await raster.toPng();
    final decoded = img.decodeImage(png);
    if (decoded == null) throw StateError('No se pudo preparar la imagen para ESC/POS.');
    final printerImage = img.copyResize(decoded, width: paperWidth == '58' ? 384 : 576);
    final profile = await CapabilityProfile.load();
    final generator = Generator(paperWidth == '58' ? PaperSize.mm58 : PaperSize.mm80, profile);
    return <int>[
      ...generator.reset(),
      ...generator.image(printerImage),
      ...generator.feed(3),
      ...generator.cut(),
    ];
  }
}
